import Foundation

/// Drag is measured in physical screen directions. Only the atlas and its
/// lights are mirrored. The foil sits above them in screen coordinates.
struct OrbitTilt {
    let x: CGFloat
    let y: CGFloat
    let strength: CGFloat

    init(_ travel: CGSize) {
        let dx = travel.width.isFinite ? min(1, max(-1, travel.width)) : 0
        let dy = travel.height.isFinite ? min(1, max(-1, travel.height)) : 0
        let length = sqrt(dx * dx + dy * dy)
        strength = min(1, length)
        x = dx / max(1, length)
        y = dy / max(1, length)
    }

    // Preserve overscan even at the extremities of the gesture. Keep the
    // actual face and the text fixed, including during a change of direction.
    var cropScale: CGFloat { 1 + 0.06 * strength }
    var pitch: Double { -Double(y) * 2.25 }
    var yaw: Double { Double(x) * 2.25 }
    var reflection: CGFloat { 0.72 - 0.40 * x - 0.13 * y }
    func displacement(in size: CGSize, mirrored: Bool) -> CGSize {
        let depth = min(size.width, size.height) * 0.016
        return CGSize(width: x * depth * (mirrored ? 1 : -1), height: -y * depth)
    }
}

// Other collections keep their own material language. A short reflected
// highlight or a wave follows the motif, with a deterministic phase per card.
enum CoverMaterial: CaseIterable {
    case lacquer, horizon, wave, mist, fireflies, aurora, prism, metal, ripple, grid, fiber, gradient
}

extension OrbitScene {
    init(material: CoverMaterial, accent: UInt32, seed: UInt64) {
        duration = 3.6
        let f = Double(seed % 101) / 101
        let tilt = 0.16 + f * 0.35
        switch material {
        case .lacquer, .metal:
            let burnished = material == .metal
            for i in 0..<(burnished ? 4 : 2) {
                let n = Double(i)
                add(.glow, i == 0 ? accent : 0xFFFFFF, 1140, i == 0 ? 0.56 : 0.33,
                    n * 0.2, 2.85, aspect: i == 0 ? 0.20 : 0.04, angle: .pi / 2 + tilt, samples: 1) {
                    (282 + $0 * 1010, 268)
                }
            }
        case .gradient, .mist:
            for i in 0..<5 {
                let k = Double(i)
                add(.glow, i == 3 ? 0xFFFFFF : accent, 367 + 77 * sin(k),
                    0.37, k * 0.14, 3, aspect: material == .mist ? 0.48 : 1, angle: -tilt) { t in
                    (446 + 443 * t + 83 * cos(k), 396 + 74 * cos(k + 6 * t) - 247 * t)
                }
            }
        case .horizon:
            add(.glow, accent, 470, 0.77, 0, 3.6) { t in (656 + 36 * f + t * 58, 333 - 254 * t) }
            add(.ray, 0xFFF2D0, 530, 0.83, 0.3, 2.8, aspect: 0.13) { t in (669 + 36 * f, 260 - t * 87) }
        case .wave, .fiber:
            for i in 0..<9 {
                let n = Double(i)
                let y = material == .wave ? 328 + 14 * n : 94 + 40 * n
                add(.trail, accent, i % 3 == 0 ? 4.1 : 2, 0.6, n * 0.121,
                    2.21 + 0.28 * sin(n * 11), tail: 0.29) { t in
                    (360 + 552 * t, y + 43 * sin(5.87 * t + f + 0.09 * n))
                }
            }
        case .fireflies:
            for i in 0..<31 {
                let n = Double(i)
                let x = 664 + 214 * sin(12.34 * n + f), y = 336 + 173 * cos(4.6 * n)
                add(i % 8 == 1 ? .star : .dust, accent, i % 8 == 1 ? 72 : 16, 0.88, 0.049 * n,
                    1.6 + 0.46 * cos(9 * n), samples: 12) { t in
                    (x + 25 * sin(5 * t + n), y - 108 * t)
                }
            }
        case .aurora:
            for i in 0..<17 {
                let n = Double(i)
                add(.glow, accent, 370, 0.48, 0.075 * n, 2.32, aspect: 0.19, angle: 1.87) { t in
                    (364 + 33 * n + 71 * t, 195 + 82 * cos(n * 0.31 + f + 3.1 * t))
                }
            }
        case .prism:
            for i in 0..<4 {
                let k = Double(i)
                add(.ray, i == 2 ? 0xFFFFFF : accent, 689, 0.72, k * 0.23, 2.8,
                    aspect: 0.085, angle: k < 2 ? 1.14 : -0.69, samples: 1) { (420 + 480 * $0 + f * 80, 240) }
            }
        case .ripple:
            for i in 0..<5 {
                let n = Double(i)
                add(.trail, accent, 4, 0.78, n * 0.23, 2.22, tail: 0.4) {
                    orbitPoint(774, 475, 165 + n * 72, 3.05 + f * 0.2 + 1.88 * $0)
                }
            }
        case .grid:
            for i in 0..<11 {
                let n = Double(i)
                add(.trail, accent, 4, 0.74, 0.157 * n, 1.83, tail: 0.32, samples: 1) {
                    (675 + (n * 144 - 1170) * $0, 194 + 395 * $0)
                }
            }
        }
    }
}
