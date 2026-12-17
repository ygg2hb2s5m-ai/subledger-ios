import Foundation

// Asset names, printed colours and movement stay together. The persisted ID belongs
// to CardBackgroundCatalog so adding covers never renumbers an existing ledger.
enum OrbitDissolve: String, CaseIterable {
    case rings = "OrbitRings"
    case ocean = "OrbitBluePlanet"
    case corona = "OrbitCorona"
    case nebula = "OrbitNebula"
    case moon = "OrbitRoseMoon"
    case aurora = "OrbitAurora"
    case comet = "OrbitComet"
    case spiral = "OrbitSpiral"
    case singularity = "OrbitSingularity"
    case binary = "OrbitBinary"
    case ice = "OrbitIce"
    case ember = "OrbitEmber"

    static func duration(for speed: String) -> TimeInterval {
        switch speed {
        case "simple": return 1.85
        case "immersive": return 3.05
        default: return 2.60
        }
    }

    var title: String { LedgerLocalization.text(ink.motion) }

    // Change the speed along each trajectory, never the mask or detachment
    // time. A black hole pulls late, while a comet carries its initial speed
    // into a long tail. Values below one keep travel monotonic.
    var releaseBias: CGFloat {
        switch self {
        case .rings: return 0.51
        case .ocean: return 0.19
        case .corona: return 0.73
        case .nebula: return 0.36
        case .moon: return 0.62
        case .aurora: return -0.16
        case .comet: return 0.86
        case .spiral: return -0.28
        case .singularity: return -0.63
        case .binary: return 0.08
        case .ice: return -0.12
        case .ember: return 0.43
        }
    }

    var ink: (cover: String, motion: String, badge: UInt32, accent: UInt32) {
        switch self {
        case .rings: return ("星环", "星环弧线", 0x352920, 0xFFDAA5)
        case .ocean: return ("蓝星", "潮汐波纹", 0x162D4E, 0x9DDCFF)
        case .corona: return ("日冕", "日冕耀斑", 0x3E1D18, 0xFFAD70)
        case .nebula: return ("星云", "星云涡流", 0x2D2046, 0xD6C0FF)
        case .moon: return ("绯月", "月尘", 0x45243C, 0xFFA8C4)
        case .aurora: return ("极光", "极光帷幕", 0x10362F, 0x82F6DB)
        case .comet: return ("彗星", "彗尾", 0x16344A, 0x8AE7FF)
        case .spiral: return ("旋涡星系", "旋臂", 0x30284C, 0xC6BCFF)
        case .singularity: return ("黑洞", "引力坍缩", 0x432315, 0xFFB276)
        case .binary: return ("双星", "双星交汇", 0x202D4F, 0x91CFFF)
        case .ice: return ("冰封星", "冰晶", 0x193743, 0xB3F6FF)
        case .ember: return ("熔岩星", "余烬", 0x441C18, 0xFF8350)
        }
    }

    // Perturb a single right-to-left wavefront, keeping the offset inside ±0.045
    // so the partial-mask update can skip the rest of the bitmap.
    func edge(at y: CGFloat) -> CGFloat {
        switch self {
        case .rings: return 0.035 * sin(8.1 * y + 0.1) + 0.010 * sin(29 * y - 1.2)
        case .ocean: return 0.032 * sin(15 * y) + 0.012 * cos(30 * y)
        case .corona: return 0.042 * cos(6.28 * y)
        case .nebula: return 0.037 * sin(11 * y + sin(7 * y))
        case .moon: return 0.042 * sin(4.2 * y)
        case .aurora: return 0.027 * sin(23 * y) + 0.017 * sin(9 * y)
        case .comet: return 0.086 * (0.5 - y)
        case .spiral: return 0.043 * sin(8.3 * y + 2.2)
        case .singularity: return -0.044 * cos(6.28 * y)
        case .binary: return 0.042 * sin(12.57 * y - 1.57)
        case .ice: return 0.042 * (4 * abs((y * 5).truncatingRemainder(dividingBy: 1) - 0.5) - 1)
        case .ember: return 0.024 * cos(19 * y) + 0.020 * sin(45 * y)
        }
    }

    // Work in fractions of the card, including the narrow collapsed face.
    // Solve all trigonometry at setup. The display-link loop evaluates only
    // a cubic per axis, independently of the refresh rate.
    func path(x: CGFloat, y: CGFloat, family f: CGFloat, variation v: CGFloat, jitter j: CGFloat) -> OrbitPath {
        let side: CGFloat = f < 0.5 ? -1 : 1
        let speed = 0.80 + 0.40 * v
        let free = f > 0.83
        let spread: CGFloat = j * (free ? 0.18 : 0.034)
        let span = speed * (1 - 0.58 * x)
        let dx = x - 0.69
        let dy = y - 0.48
        switch self {
        case .rings:
            // Two families of tilted parabolas, pulled into narrow parallel bands.
            let far = f < 0.22
            let slope: CGFloat = far ? -2.34 : 0.27
            let bend: CGFloat = far ? 1.02 : -0.93
            let gap: CGFloat = far ? 0.285 : 0.21
            let d = (far ? 0.70 : 0.57) * span
            let lane = (y - x * (slope + bend * x)) / gap
            let offset = (lane.rounded() - lane) * gap + spread
            let rise = d * (slope + 2 * bend * x)
            let curve = bend * d * d
            return OrbitPath(d / 3, rise / 3 + offset, 2 * d / 3, (2 * rise + curve) / 3 + offset, d, rise + curve + j * 0.17)
        case .ocean:
            let swell = 0.26 * sin(10 * x + 2 * y)
            let crest = (y * 4).rounded() / 4 - y
            return OrbitPath(0.09, crest + swell + spread, 0.29 * span, crest - 0.43 + spread, 0.58 * span, 0.23 + swell)
        case .corona:
            let angle = atan2(dy, 1.55 * (x - 0.74))
            let ray = (angle * 5).rounded() / 5 + spread
            let u = cos(ray) * speed
            let w = sin(ray) * speed
            return OrbitPath(0.08 * u, 0.16 * w, 0.32 * u + 0.09 * w, 0.53 * w, 0.38 * u + 0.15, 0.81 * w + spread)
        case .nebula:
            let field = (y * 2.6).rounded() / 2.6 - y
            let curl = side * (0.30 + 0.24 * v)
            return OrbitPath(0.19 * span, field + spread, 0.45 * span, field + curl, 0.11 * span + spread, 1.18 * curl)
        case .moon:
            return OrbitPath(0.04 + 0.04 * j, -0.34 * speed, 0.17 * span, -0.54 * speed + 0.24 * f, 0.34 * span + 0.12 * j, 0.50 + 0.23 * j)
        case .aurora:
            let curtain = 0.18 * sin(x * 16) + 0.08 * sin(x * 29)
            let fold = (x * 14).rounded() / 14 - x
            return OrbitPath(fold, -0.22 + curtain, fold + 0.17 + spread, -0.56 + curtain, -0.06 + 0.14 * f, -1.1 * speed)
        case .comet:
            let wind = 0.61 * span
            let slope: CGFloat = f < 0.66 ? -1.06 : -0.76
            return OrbitPath(0.13, -0.13, wind * 0.74, wind * slope + spread, wind, -0.98 * speed + 0.19 * j)
        case .spiral:
            // Advect each grain around the same core. Radius grows with age.
            let arm: CGFloat = 0.84 * speed
            return OrbitPath(-dy * 0.46, dx * 1.05, -dx - dy * arm, -dy + 1.9 * dx, -2.32 * dx + spread, -2.32 * dy + spread)
        case .singularity:
            // Hook around the accretion disk and collapse into its centre.
            return OrbitPath(-dx * 0.30 + dy * 0.47, -dy * 0.30 - dx, -dx + dy * 0.28, -dy - 0.60 * dx, -dx, -dy)
        case .binary:
            let waist = 0.5 - y
            return OrbitPath(0.13 * span, waist + side * 0.72, 0.40 * span, waist - side * 0.68 + spread, 0.64 * span, waist - side * 0.25)
        case .ice:
            let angle = (f * 6).rounded(.down) * .pi / 3 + 0.25
            let u = cos(angle) * speed
            let w = sin(angle) * speed
            return OrbitPath(0.08 * u, 0.14 * w, 0.19 * u + spread, 0.30 * w + 0.15, 0.28 * u, 0.46 * w + 0.61)
        case .ember:
            let flicker = 0.16 * sin(22 * x + y * 4)
            return OrbitPath(flicker + 0.06, -0.24 * speed, -flicker + 0.17, -0.70 + 0.22 * j, 0.20 * span + 0.21 * j, -1.23 * speed)
        }
    }
}

struct OrbitPath {
    // Relative Bézier control points converted once to polynomial coefficients.
    private let a: CGPoint
    private let b: CGPoint
    private let c: CGPoint

    init(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x3: CGFloat, _ y3: CGFloat) {
        a = CGPoint(x: x1 * 3, y: y1 * 3)
        b = CGPoint(x: 3 * (x2 - 2 * x1), y: 3 * (y2 - 2 * y1))
        c = CGPoint(x: x3 - a.x - b.x, y: y3 - a.y - b.y)
    }

    func offset(at t: CGFloat) -> CGPoint {
        CGPoint(x: t * (a.x + t * (b.x + t * c.x)), y: t * (a.y + t * (b.y + t * c.y)))
    }
}
