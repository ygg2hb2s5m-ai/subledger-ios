import Foundation

// Coordinates refer to the original 900 × 540 print, before aspect fill or
// mirroring. Movements are sampled once, never by the SwiftUI render loop.
typealias OrbitXY = (Double, Double)

/// The short lead-in can be interrupted by the next selection. Resting light
/// uses separate, small tracks so the focus animation can be released.
enum OrbitCue: CaseIterable {
    case arrive, select, transfer, idle

    var duration: TimeInterval {
        switch self {
        case .arrive: return 0.92
        case .select: return 4.8
        case .transfer: return 0.56
        case .idle: return 11.4
        }
    }
}

struct OrbitTrack: Encodable, Equatable {
    enum Kind: String, Encodable {
        case trail, beam, glow, star, dust, ray
    }

    let kind: Kind
    let color: UInt32
    let width: Double
    let alpha: Double
    let start: Double
    let duration: Double
    let aspect: Double
    let angle: Double
    let tail: Double
    let points: [Double]
}

func orbitPoint(_ x: Double, _ y: Double, _ r: Double, _ angle: Double) -> OrbitXY {
    (x + r * cos(angle), y + r * sin(angle))
}

private func curve(_ p: OrbitXY, _ q: OrbitXY, _ r: OrbitXY, _ s: OrbitXY, _ t: Double) -> OrbitXY {
    let u = 1 - t
    let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
    return (a * p.0 + b * q.0 + c * r.0 + d * s.0,
            a * p.1 + b * q.1 + c * r.1 + d * s.1)
}

struct OrbitScene: Encodable, Equatable {
    let duration: Double
    private(set) var tracks: [OrbitTrack] = []

    init(_ print: OrbitDissolve, cue: OrbitCue = .select) {
        duration = cue.duration
        switch cue {
        case .arrive, .transfer: introduce(print, switching: cue == .transfer); return
        case .idle: restingLight(print); return
        case .select: break
        }
        switch print {
        case .rings: rings()
        case .ocean: ocean()
        case .corona: corona()
        case .nebula: nebula()
        case .moon: moon()
        case .aurora: aurora()
        case .comet: comet()
        case .spiral: spiral()
        case .singularity: singularity()
        case .binary: binary()
        case .ice: ice()
        case .ember: ember()
        }
    }

    // Follow landmarks in the individual illustrations. On entry the light
    // finds its source. Switching cards picks up a second, shorter trajectory
    // so the first glint is visible while the new pass is still travelling.
    private mutating func introduce(_ profile: OrbitDissolve, switching: Bool) {
        let ink = profile.ink.accent
        let span = duration
        func path(_ t: Double) -> OrbitXY {
            switch profile {
            case .rings:
                if switching { return curve((906, 266), (783, 329), (620, 392), (455, 397), t) }
                return curve((394, 385), (349, 322), (477, 285), (524, 244), t)
            case .ocean:
                let angle = switching ? -1.51 - t * 1.13 : -3.49 + t * 0.85
                return orbitPoint(762, 343, 300, angle)
            case .corona:
                if switching { return orbitPoint(683, 278, 192 + 40 * sin(t * .pi), 5.58 - t * 1.29) }
                return orbitPoint(683, 278, 192, 2.18 + t * 1.24)
            case .nebula:
                if switching { return curve((890, 288), (736, 180), (790, 100), (703, 150), t) }
                return curve((490, 455), (617, 424), (432, 234), (577, 262), t)
            case .moon:
                if switching { return orbitPoint(691, 284, 208, 4.76 - 1.41 * t) }
                return curve((478, 73), (408, 116), (570, 180), (487, 246), t)
            case .aurora:
                if switching { return curve((828, 80), (707, 88), (736, 236), (666, 211), t) }
                return curve((401, 442), (496, 373), (472, 288), (521, 211), t)
            case .comet:
                if switching { return curve((918, 39), (766, 125), (710, 208), (554, 309), t) }
                return curve((382, 423), (412, 418), (516, 356), (554, 309), t)
            case .spiral:
                if switching { return curve((815, 234), (817, 170), (702, 176), (666, 269), t) }
                return curve((355, 480), (540, 484), (693, 409), (758, 342), t)
            case .singularity:
                if switching { return curve((870, 190), (770, 249), (564, 312), (399, 337), t) }
                return orbitPoint(665, 262, 111, 3.39 + t * 2.62)
            case .binary:
                if switching { return orbitPoint(740, 224, 129, 5.13 - 2.45 * t) }
                return orbitPoint(480, 324, 58, 2.71 + 3.12 * t)
            case .ice:
                let points: [OrbitXY] = switching
                    ? [(809, 143), (799, 167), (754, 193), (734, 193), (701, 211), (685, 208)]
                    : [(508, 289), (536, 253), (566, 240), (600, 205), (598, 182), (635, 177)]
                let step = min(4, Int(t * 5)), f = t * 5 - Double(step)
                let a = points[step], b = points[step + 1]
                return (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f)
            case .ember:
                if switching { return curve((813, 453), (709, 466), (670, 456), (639, 404), t) }
                return curve((490, 344), (400, 217), (469, 130), (503, 181), t)
            }
        }
        let color: UInt32 = profile == .binary && !switching ? 0xFFB767 : ink
        add(.trail, color, switching ? 3 : 2.4, 0.74, 0, span, tail: 0.30, samples: 30, path: path)
        add(.glow, color, switching ? 142 : 185, 0.42, 0, span, path: path)
        add(.star, color, switching ? 64 : 98, 0.93, 0, span / 1.30, samples: 30, path: path)
    }

    // Two translucent sprites only. Both fade to zero well before the end
    // of the cycle. The long dark interval leaves the typography undisturbed.
    private mutating func restingLight(_ profile: OrbitDissolve) {
        let ink = profile.ink.accent
        switch profile {
        case .rings:
            add(.dust, ink, 17, 0.69, 0, 4.7) { curve((443, 398), (547, 402), (653, 380), (768, 329), $0) }
            add(.star, ink, 54, 0.52, 5.5, 2.4) { (449 + 6 * $0, 119 - 2 * $0) }
        case .ocean:
            add(.glow, ink, 99, 0.30, 0, 5.1) { orbitPoint(762, 343, 301, -2.67 + 0.49 * $0) }
            add(.dust, 0xFFDD92, 19, 0.76, 4.5, 3.1) { (724 + 24 * $0, 364 - 7 * $0) }
        case .corona:
            add(.glow, ink, 134, 0.37, 0, 4.7) { orbitPoint(683, 278, 190, 3.52 + 0.72 * $0) }
            add(.ray, ink, 103, 0.34, 4.6, 3.8, aspect: 0.14, angle: 5.14) { orbitPoint(683, 278, 201 + 26 * $0, 5.14) }
        case .nebula:
            add(.glow, ink, 142, 0.27, 0, 6.3) { orbitPoint(577, 262, 36, 2.8 + 2.3 * $0) }
            add(.glow, 0xBD94FF, 125, 0.34, 3.9, 4.8) { orbitPoint(703, 150, 26, 1.2 - 3.3 * $0) }
        case .moon:
            add(.dust, ink, 18, 0.68, 0, 3.8) { orbitPoint(691, 284, 206 + 55 * $0, 2.82 + 0.19 * $0) }
            add(.glow, ink, 113, 0.32, 4.1, 4.8) { orbitPoint(691, 284, 208, 3.51 + 0.67 * $0) }
        case .aurora:
            add(.ray, ink, 191, 0.30, 0, 5.8, aspect: 0.23, angle: 1.22) { (496 + 68 * $0, 188 - 77 * $0) }
            add(.glow, 0x54FFC2, 123, 0.33, 4.2, 4.4) { curve((665, 308), (602, 347), (543, 299), (516, 388), $0) }
        case .comet:
            add(.glow, ink, 159, 0.35, 0, 4.6) { (554 + 18 * $0, 309 - 9 * $0) }
            add(.dust, ink, 15, 0.75, 4.0, 3.6) { curve((554, 312), (664, 251), (757, 231), (862, 197), $0) }
        case .spiral:
            add(.dust, ink, 16, 0.74, 0, 5.6) { curve((628, 417), (719, 384), (795, 323), (812, 271), $0) }
            add(.star, 0xFFCC86, 56, 0.39, 4.9, 3.8) { orbitPoint(666, 269, 12, 1.7 + 3.9 * $0) }
        case .singularity:
            add(.dust, ink, 15, 0.78, 0, 5.4) { orbitPoint(665, 262, 111, 0.11 + 2.65 * $0) }
            add(.glow, ink, 116, 0.39, 4.3, 4.6) { curve((751, 234), (660, 267), (597, 289), (511, 310), $0) }
        case .binary:
            add(.glow, 0xFFAB56, 128, 0.35, 0, 4.8) { orbitPoint(480, 324, 58, 4.67 + 1.31 * $0) }
            add(.glow, ink, 136, 0.39, 3.4, 4.8) { orbitPoint(740, 224, 129, 2.68 + 0.93 * $0) }
        case .ice:
            add(.star, ink, 65, 0.47, 0, 3.2, angle: 0.4) { (635 + 19 * $0, 177 - $0) }
            add(.dust, ink, 16, 0.62, 4.0, 4.2) { (709 + 28 * $0, 284 + $0) }
        case .ember:
            add(.glow, 0xFF6418, 107, 0.42, 0, 5.7) { curve((614, 210), (582, 247), (569, 302), (514, 296), $0) }
            add(.dust, ink, 18, 0.74, 4.2, 3.6) { orbitPoint(719, 288, 241 + 46 * sin(.pi * $0), 3.3 + 0.38 * $0) }
        }
    }

    mutating func add(_ kind: OrbitTrack.Kind, _ color: UInt32, _ width: Double, _ alpha: Double,
                      _ start: Double, _ duration: Double, aspect: Double = 1, angle: Double = 0,
                      tail: Double = 0.28, samples: Int = 24, path: (Double) -> OrbitXY) {
        var points = [Double]()
        points.reserveCapacity(2 * (samples + 1))
        for index in 0...samples {
            let (x, y) = path(Double(index) / Double(samples))
            points.append((x * 10).rounded() / 10)
            points.append((y * 10).rounded() / 10)
        }
        tracks.append(OrbitTrack(kind: kind, color: color, width: width, alpha: alpha,
                                 start: start, duration: duration, aspect: aspect,
                                 angle: angle, tail: tail, points: points))
    }

    // The moving caustic has a soft core, a sharp glint and a directional
    // diffraction streak. Vary each independently on the individual prints.
    private mutating func flare(_ color: UInt32, diameter: Double, start: Double, span: Double,
                                angle: Double = 0, path: (Double) -> OrbitXY) {
        add(.glow, color, diameter, 0.77, start, span, path: path)
        add(.ray, color, diameter * 1.5, 0.86, start, span, aspect: 0.046, angle: angle, path: path)
        add(.star, color, diameter * 0.54, 1, start, span, angle: angle, path: path)
    }

    private mutating func rings() {
        // Start behind the planet, loop round the left ansa, then cross in
        // front. The endpoints stop exactly at the occluding edge and crop.
        func orbit(_ t: Double, lane: Double) -> OrbitXY {
            let point: OrbitXY
            if t < 0.38 {
                point = curve((524, 244), (430, 295), (343, 360), (400, 390), t / 0.38)
            } else {
                point = curve((400, 390), (465, 426), (712, 372), (921, 258), (t - 0.38) / 0.62)
            }
            let theta = min(1, max(0, (t - 0.21) * 3.1)) * .pi
            return (point.0 - lane * sin(theta), point.1 - lane * cos(theta))
        }
        let gold: UInt32 = 0xFFD084
        add(.glow, gold, 224, 0.52, 0, 3.9) { orbit($0, lane: 0) }
        flare(0xFFE4A8, diameter: 170, start: 0.12, span: 3.55, angle: -0.3) { orbit($0, lane: 0) }
        for i in 0..<6 {
            let k = Double(i)
            add(.trail, i % 2 == 0 ? 0xFFF6D8 : gold, i == 2 ? 4.8 : 2.5,
                0.88, 0.08 + 0.14 * k, 3.4 + k * 0.08, tail: 0.28 + 0.015 * k, samples: 42) {
                orbit($0, lane: k * 5 - 11)
            }
        }
        for i in 0..<24 {
            let d = Double(i)
            add(.dust, 0xFFEDCB, 7 + Double(i % 4) * 3, 0.94, 0.06 * d,
                2.4 + Double(i % 6) * 0.16, samples: 32) {
                orbit($0, lane: 18 * sin(d * 3.8))
            }
        }
        add(.glow, 0xFFAE64, 168, 0.48, 1.2, 3.6) { orbitPoint(702, 267, 184, 3.12 + 1.2 * $0) }
        add(.star, 0xFFDFB4, 64, 0.84, 2.9, 1.7, samples: 1) { _ in (448, 120) }
    }

    private mutating func comet() {
        // A sharp ion tail and fan of slower dust tails curve away from
        // the fixed nucleus, followed by a small fragment separating below.
        let cyan: UInt32 = 0x77EBFF
        flare(cyan, diameter: 215, start: 0, span: 2.35) { t in (554 - 11 * t, 309 + 8 * t) }
        add(.glow, cyan, 236, 0.74, 1.75, 2.95) { t in (553 + 36 * t, 312 - 20 * t) }
        for i in 0..<8 {
            let k = Double(i)
            let y = i < 3 ? -54 + k * 28 : 130 + 26 * (k - 3)
            add(.trail, i % 3 == 0 ? 0xFCFDFF : cyan, i == 0 ? 6 : 2.6, 0.87 - k * 0.05,
                k * 0.19, 2.18 + 0.07 * k, tail: 0.38) {
                curve((550, 311), (660, 242 + k * 4), (755, y + 14), (928, y), $0)
            }
        }
        for i in 0..<29 {
            let k = Double(i)
            let y = 75 + 183 * sin(k * 4.61)
            add(.dust, i % 4 == 1 ? 0xFDF3D4 : 0x89DDFF, 6 + Double(i % 6) * 2.1,
                0.91, Double(i % 11) * 0.24, 1.1 + 0.21 * Double(i % 7), samples: 12) {
                curve((554, 312), (658, 268), (767, y + 47), (931 + k, y), $0)
            }
        }
        add(.trail, 0xA2EAFF, 2.4, 0.84, 1.8, 2.9, tail: 0.32) {
            curve((555, 313), (518, 347), (477, 377), (395, 386), $0)
        }
        add(.star, 0xC3F6FF, 64, 0.92, 1.79, 2.26) {
            curve((555, 313), (518, 347), (477, 377), (395, 386), $0)
        }
    }

    private mutating func corona() {
        func limb(_ t: Double, offset: Double = 0) -> OrbitXY {
            orbitPoint(683, 278, 192 + offset, 3.42 + 2.26 * t)
        }
        flare(0xFFAE59, diameter: 265, start: 0, span: 3.85) { limb($0) }
        add(.trail, 0xFFE29B, 7, 1, 0.06, 4.35, tail: 0.16, samples: 42) { limb($0) }
        add(.glow, 0xFF5B17, 298, 0.74, 0.44, 4.32) { limb($0, offset: 31) }
        for i in 0..<16 {
            let u = Double(i) / 16
            let angle = 3.42 + 2.26 * u
            let size = 120 + 119 * pow(sin(19 * u), 2)
            add(.ray, 0xFF8836, size, 0.52, u * 3.36, 1.43, aspect: 0.11, angle: angle, samples: 1) {
                orbitPoint(683, 278, 192 + size * (0.1 + 0.23 * $0), angle)
            }
        }
        // Magnetic loops rise and fall outside the limb of the eclipse.
        for i in 0..<18 {
            let k = Double(i)
            let a = 3.36 + 0.126 * k
            let height = 35 + 50 * pow(sin(k * 1.84), 2)
            add(.trail, i % 2 == 0 ? 0xFFA037 : 0xFFEAB1, 2.3, 0.81, k * 0.17, 1.28,
                tail: 0.56, samples: 18) { t in
                orbitPoint(683, 278, 192 + height * sin(.pi * t), a + 0.17 * t)
            }
        }
    }

    private mutating func binary() {
        let warm: UInt32 = 0xFF8E39, cold: UInt32 = 0x76BFFF
        func bridge(_ t: Double, lane: Double) -> OrbitXY {
            curve((523, 298), (562, 263 - lane), (588, 262 + lane), (643, 297), t)
        }
        add(.glow, warm, 225, 0.65, 0, 2.2) { orbitPoint(480, 324, 58, 3.92 + $0 * 2.1) }
        for i in 0..<12 {
            let k = Double(i)
            add(.trail, i % 2 == 0 ? 0xFFF5CB : warm, i % 3 == 0 ? 4 : 2, 0.96, 0.22 + k * 0.13,
                1.22 + 0.22 * sin(k), tail: 0.42) { t in bridge(t, lane: 31 * sin(k * 2.45)) }
        }
        flare(0xFFE3AC, diameter: 122, start: 0.44, span: 1.68, angle: 0.25) { bridge($0, lane: 0) }
        flare(cold, diameter: 177, start: 2.1, span: 2.51) { orbitPoint(740, 224, 129, 2.68 + 2.37 * $0) }
        for i in 0..<17 {
            let k = Double(i), a = 2.51 + k * 0.16
            let h = 18 + 39 * pow(cos(k * 1.54), 2)
            add(.trail, i % 2 == 0 ? cold : 0xDEF3FF, 2.6, 0.8, 1.78 + 0.10 * k, 1.22, tail: 0.6, samples: 16) {
                orbitPoint(740, 224, 129 + h * sin(.pi * $0), a + $0 * 0.27)
            }
        }
    }


    private mutating func nebula() {
        // Two storms on an oblique axis. Differential rotation pulls inner
        // clouds into a tight curl before the outer bands have turned once.
        func storm(_ t: Double, small: Bool, phase: Double) -> OrbitXY {
            let r = (small ? 76.0 : 105.0) * (1 - 0.88 * t)
            let a = phase + t * (small ? -1 : 1) * (3.6 + 4.3 * t)
            let dx = r * cos(a), dy = r * sin(a) * (small ? 0.44 : 0.56)
            let x = small ? 703.0 : 577.0, y = small ? 150.0 : 262.0
            return (x + dx * 0.88 - dy * 0.47, y + dx * 0.47 + dy * 0.88)
        }
        for i in 0..<2 {
            let small = i == 1, delay = small ? 0.61 : 0
            let ink: UInt32 = small ? 0xAB8CFF : 0xEDA7FF
            add(.glow, ink, small ? 122 : 175, 0.57, delay, 4) { storm($0, small: small, phase: 0) }
            for j in 0..<7 {
                let k = Double(j)
                let a = 3.04 + 0.15 * k + (j > 3 ? 2.9 : 0)
                add(.trail, j % 3 == 1 ? 0xFBE1FF : ink, 2.1 + Double(j % 3), 0.68,
                    delay + k * 0.16, 3.14, tail: 0.22, samples: 44) { storm($0, small: small, phase: a) }
            }
            for j in 0..<13 {
                let k = Double(j)
                add(.dust, 0xF2CDFD, 7 + Double(j % 4) * 3, 0.91, delay + 0.08 * k,
                    2.26 + 0.16 * Double(j % 5), samples: 34) { storm($0, small: small, phase: k * 2.39) }
            }
        }
        add(.glow, 0xCD8EFF, 136, 0.65, 0.05, 4.74) { orbitPoint(714, 258, 216, 4.74 - 1.79 * $0) }
    }

    private mutating func moon() {
        // Rose-gold dust rises off the illuminated hemisphere into a long,
        // curved plume. Leave the smaller moon dark except at its limb.
        let rose: UInt32 = 0xFF96C6
        flare(0xFFB6E6, diameter: 148, start: 0, span: 3.7, angle: -0.25) {
            orbitPoint(691, 284, 208, 2.41 + $0 * 2.31)
        }
        for i in 0..<3 {
            let d = Double(i)
            add(.trail, rose, 3.3 - d * 0.6, 0.88, 0.14 + d * 0.15, 3.8, tail: 0.24, samples: 44) {
                orbitPoint(691, 284, 208 + d * 4, 2.41 + $0 * 2.31)
            }
        }
        for i in 0..<33 {
            let n = Double(i), a = 2.52 + 1.49 * n / 33
            let h = 36 + 97 * pow(sin(n * 12.69), 2)
            let span = 1.65 + 0.6 * sin(n * 2.4)
            add(.dust, i % 4 == 0 ? 0xFFF6D4 : rose, 7 + Double(i % 6) * 2.1, 0.89,
                n * 0.077, span, samples: 15) { t in
                orbitPoint(691, 284, 207 + h * t, a + t * t * 0.49)
            }
        }
        add(.trail, 0xFFCFEC, 3.3, 1, 2.9, 1.84, tail: 0.47) { orbitPoint(495, 94, 27, 2.7 + 2.2 * $0) }
        add(.star, 0xFFD6E4, 85, 0.96, 3.25, 1.55, samples: 1) { _ in (478, 73) }
    }

    private mutating func spiral() {
        func arm(_ t: Double, second: Bool, spread: Double) -> OrbitXY {
            let p: OrbitXY
            if t < 0.6 {
                p = curve((352, 479), (559, 488), (777, 378), (812, 271), t / 0.6)
            } else {
                p = curve((812, 271), (839, 180), (717, 167), (661, 277), (t - 0.6) / 0.4)
            }
            let x = p.0 - 666, y = p.1 - 269
            let scale = (second ? -1.0 : 1.0) * (1 + spread)
            return (666 + x * scale, 269 + y * scale)
        }
        for side in 0...1 {
            let other = side == 1
            let shade: UInt32 = other ? 0xB4D2FF : 0xE2B3FF
            add(.glow, shade, 182, 0.57, 0.15 * Double(side), 4.41) { arm($0, second: other, spread: 0) }
            for i in 0..<4 {
                let k = Double(i)
                add(.trail, shade, 2.8, 0.64, 0.21 * k, 3.45 + k * 0.21, tail: 0.13, samples: 38) {
                    arm($0, second: other, spread: 0.067 * (k - 1.5))
                }
            }
            for i in 0..<24 {
                let k = Double(i)
                let twinkle = i % 8 == 0
                add(twinkle ? .star : .dust, i % 3 == 0 ? 0xFFDBBC : shade, twinkle ? 48 : 10 + 6 * sin(k),
                    0.96, 0.085 * k, 2.1 + 0.65 * sin(7 * k), samples: 26) {
                    arm(0.29 * abs(sin(6 * k)) + 0.71 * $0, second: other, spread: 0.13 * cos(k * 1.39))
                }
            }
        }
        add(.ray, 0xFFCE8A, 268, 0.84, 2.06, 2.74, aspect: 0.26, angle: -0.61, samples: 1) { _ in (666, 269) }
    }

    private mutating func singularity() {
        let amber: UInt32 = 0xFF8C3A
        // The lensed far side arches over the shadow, then sweeps leftward
        // as the foreground stream cuts across the dark photon sphere.
        func lens(_ t: Double, lane: Double) -> OrbitXY {
            if t < 0.5 {
                return curve((399 - lane, 337), (530 - lane, 28 - lane),
                             (696, 34 - lane), (875, 184 + lane), 2 * t)
            }
            return curve((875, 184 + lane), (745, 263 + lane), (527, 322 + lane),
                         (313, 354 + lane), 2 * t - 1)
        }
        for i in 0..<6 {
            let k = Double(i)
            add(.trail, i % 2 == 0 ? 0xFFF2B3 : amber, 2.8 + Double(i % 3), 0.92, k * 0.28,
                3.08 + 0.16 * sin(k), tail: 0.17, samples: 48) { lens($0, lane: (k - 2.5) * 3.7) }
        }
        add(.glow, amber, 217, 0.8, 0, 3.92, samples: 42) { lens($0, lane: 0) }
        flare(0xFFD790, diameter: 156, start: 1.44, span: 2.52, angle: -0.32) { lens(0.5 + $0 * 0.42, lane: 0) }
        for i in 0..<24 {
            let k = Double(i)
            add(.dust, 0xFFD388, 9 + Double(i % 4) * 3, 0.94, 0.091 * k, 1.86 + 0.54 * cos(k), samples: 32) {
                lens($0, lane: sin(2.45 * k) * 14)
            }
        }
        for i in 0...3 {
            let n = Double(i)
            add(.trail, i == 1 ? 0xFFEFBE : amber, 3.7, 0.87, 0.31 + n * 0.62, 2.2, tail: 0.21) {
                orbitPoint(665, 262, 110 + 2 * n, -0.32 + 3.35 * $0)
            }
        }
    }
}
