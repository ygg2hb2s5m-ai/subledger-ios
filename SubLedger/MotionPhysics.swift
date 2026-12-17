import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Distances are in physical screen points. Only the edge gesture and the
/// page index are mirrored. Drag deltas always follow the physical finger.
enum MotionPhysics {
    enum Axis { case page, down, leadingEdge, scroll }

    struct Frame: Equatable {
        var page: CGFloat = 0
        var dismissal: CGSize = .zero

        var pull: CGFloat { max(abs(dismissal.width), dismissal.height) }

        // The committed page may already be advancing again when the
        // previous one is still visible. Render only the two closest faces.
        func neighbors(pitch: CGFloat) -> (near: Int, far: Int, fraction: Double) {
            let position = -page / max(1, pitch)
            let near = Int(position)
            return (near, near + (position < 0 ? -1 : 1), Double(abs(position - CGFloat(near))))
        }

        func travel(in size: CGSize) -> CGSize {
            func unit(_ value: CGFloat, _ length: CGFloat) -> CGFloat {
                max(-1, min(1, value / max(1, length * 0.4)))
            }
            return CGSize(width: unit(page + dismissal.width, size.width),
                          height: unit(dismissal.height, size.height))
        }
    }

    struct Release {
        var pageStep = 0
        var dismiss = false
        var velocity = Frame()
    }

    struct Drag {
        let origin: Frame
        let axis: Axis
        let pitch: CGFloat
        let rtl: Bool
        let canPage: Bool
        private var sampleTime: TimeInterval?
        private var sampleDistance: CGFloat = 0
        private(set) var speed: CGFloat = 0

        init(origin: Frame, translation: CGSize, edge: Bool, pitch: CGFloat, rtl: Bool, canPage: Bool) {
            self.origin = origin
            self.pitch = max(1, pitch)
            self.rtl = rtl
            self.canPage = canPage
            // Lock a single axis for this contact, even if a later reversal
            // crosses zero. An upward scroll still belongs to ScrollView.
            if edge {
                axis = .leadingEdge
            } else if abs(translation.width) > abs(translation.height) * 1.12 {
                axis = .page
            } else {
                axis = translation.height > 0 || origin.dismissal.height > 0 ? .down : .scroll
            }
        }

        private var sign: CGFloat { rtl ? -1 : 1 }
        private func distance(_ translation: CGSize) -> CGFloat {
            switch axis {
            case .page: return translation.width
            case .down: return translation.height
            case .leadingEdge: return translation.width * sign
            case .scroll: return 0
            }
        }

        mutating func update(_ translation: CGSize, at time: TimeInterval) -> Frame {
            let distance = distance(translation)
            if let prior = sampleTime, time > prior {
                let dt = CGFloat(time - prior)
                let instant = max(-4000, min(4000, (distance - sampleDistance) / max(0.004, dt)))
                // Forget old momentum on reversal or a stationary hold.
                if dt >= 0.075 { speed = 0 }
                else if speed * instant <= 0 { speed = instant }
                else { speed += (instant - speed) * min(1, dt / 0.025) }
            }
            sampleDistance = distance
            sampleTime = time
            var result = origin
            switch axis {
            case .page:
                let x = origin.page + distance
                if canPage {
                    let start = max(abs(origin.page), pitch * 0.92)
                    result.page = Self.resist(x, after: start, range: max(1, pitch - start))
                } else {
                    result.page = Self.resist(x * 0.25, after: 0, range: pitch * 0.12)
                }
            case .down:
                result.dismissal.height = Self.pull(origin.dismissal.height, delta: distance)
            case .leadingEdge:
                result.dismissal.width = sign * Self.pull(origin.dismissal.width * sign, delta: distance)
            case .scroll: break
            }
            return result
        }

        private static func pull(_ initial: CGFloat, delta: CGFloat) -> CGFloat {
            // The initial value is already a displayed position. Don't apply
            // resistance to it twice when catching a spring mid-flight.
            let free = max(0, 144 - initial)
            return max(0, initial + (delta > 0 ? resist(delta, after: free, range: 140) : delta))
        }

        private static func resist(_ x: CGFloat, after: CGFloat, range: CGFloat) -> CGFloat {
            let extra = max(0, abs(x) - after)
            guard extra > 0 else { return x }
            return (x < 0 ? -1 : 1) * (after + range * extra / (range + extra))
        }

        func release(_ frame: Frame, predicted: CGSize) -> Release {
            // iOS prediction is useful for short flicks, but can still
            // describe the previous direction after a rapid reversal.
            let system = max(-4000, min(4000, (distance(predicted) - sampleDistance) * 2))
            let velocity = speed * system < 0 ? speed : speed * 0.68 + system * 0.32
            let coast = min(pitch * 0.36, max(-pitch * 0.36, velocity * 0.14))
            var release = Release()
            switch axis {
            case .page:
                release.velocity.page = velocity
                let projected = frame.page + coast
                let threshold = min(125, pitch * 0.31)
                // A new drag on a settling card must not advance it twice
                // just because the previous spring still has far to travel.
                guard canPage, abs(sampleDistance) >= 14 else { break }
                let ordinary = abs(projected) >= threshold && projected * sampleDistance > 0 &&
                    projected * frame.page >= 0 && projected * velocity >= -abs(projected) * 280
                // Two rapid flicks can arrive before the first card settles.
                // Count the second only when its own impulse is sufficient.
                let repeated = sampleDistance * origin.page < 0 && abs(frame.page) < pitch &&
                    abs(velocity) >= 650 && velocity * sampleDistance > 0 && abs(sampleDistance + coast) >= threshold
                if ordinary || repeated {
                    release.pageStep = sampleDistance * sign < 0 ? 1 : -1
                }
            case .down, .leadingEdge:
                if axis == .down { release.velocity.dismissal.height = velocity }
                else { release.velocity.dismissal.width = velocity * sign }
                let pull = axis == .down ? frame.dismissal.height : frame.dismissal.width * sign
                release.dismiss = sampleDistance >= 16 && pull + coast >= min(112, pitch * 0.31) && velocity > -240
            case .scroll: break
            }
            return release
        }
    }

    /// Damped oscillator solved from elapsed time, rather than integrating
    /// once per frame. A 30 Hz thermal cap and ProMotion land at the same time.
    struct Spring {
        let initial: Frame
        let velocity: Frame
        let response: Double
        let damping: Double

        init(initial: Frame, velocity: Frame, speedFactor: Double) {
            self.initial = initial
            self.velocity = velocity
            response = (initial.page == 0 ? 0.34 : 0.38) * min(1.4, max(0.6, speedFactor))
            damping = abs(initial.page) > 100 ? 0.92 : 0.87
        }

        func sample(at elapsed: TimeInterval) -> Frame {
            let t = max(0, elapsed)
            if t >= response * 1.8 { return Frame() }
            let omega = 2 * Double.pi / response
            let decay = omega * damping
            let oscillation = omega * sqrt(1 - damping * damping)
            let envelope = exp(-decay * t)
            let c = cos(oscillation * t)
            let s = sin(oscillation * t) / oscillation
            func value(_ x: CGFloat, _ v: CGFloat) -> CGFloat {
                guard x != 0 else { return 0 }
                // Limit the release impulse so a fast throw cannot expose
                // another page or send a returning card through the top bar.
                let cap = min(3200, abs(x) * 21)
                let speed = Double(max(-cap, min(cap, v)))
                return CGFloat(envelope * (Double(x) * c + (speed + decay * Double(x)) * s))
            }
            return Frame(page: value(initial.page, velocity.page),
                         dismissal: CGSize(width: value(initial.dismissal.width, velocity.dismissal.width),
                                           height: max(0, value(initial.dismissal.height, velocity.dismissal.height))))
        }
    }

    /// Limit inertial coasting along the date rail to two extra positions.
    static func railTarget(index: Int, count: Int, step: CGFloat, y: CGFloat, predicted: CGFloat?) -> Int {
        let unit = max(1, step)
        let coast = predicted.map { min(2, max(-2, ($0 - y) / unit * 0.32)) } ?? 0
        return max(0, min(count - 1, index + Int((y / unit + coast).rounded())))
    }
}
