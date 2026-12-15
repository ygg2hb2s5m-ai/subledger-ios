import Foundation

// Anchors follow the actual fractures and light fronts on the 900 × 540 prints.
// Sample once per segment for a sharp seam, or interpolate along it for a sprite.
private func along(_ anchors: [OrbitXY], _ progress: Double) -> OrbitXY {
    let index = max(0, min(1, progress)) * Double(anchors.count - 1)
    let i = min(Int(index), anchors.count - 2)
    let f = index - Double(i)
    let a = anchors[i], b = anchors[i + 1]
    return (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f)
}

extension OrbitScene {
    mutating func aurora() {
        let crest: [OrbitXY] = [
            (395, 449), (437, 411), (466, 370), (483, 306), (510, 253), (520, 222),
            (516, 192), (549, 147), (608, 119), (654, 105), (703, 107), (747, 131),
            (789, 144), (825, 156), (862, 169), (899, 194)
        ]
        let fold: [OrbitXY] = [
            (828, 80), (784, 99), (745, 144), (726, 208), (713, 219), (680, 214),
            (666, 211), (686, 250), (680, 300), (654, 314), (609, 323), (565, 324),
            (539, 344), (517, 386), (522, 421), (510, 459), (480, 495)
        ]
        // Two curtains travel in opposite directions. Each shaft leans along
        // the local field, with its lower end anchored to the rolling hem.
        for layer in 0...1 {
            let line = layer == 0 ? crest : fold
            let count = layer == 0 ? 23 : 13
            let delay = layer == 0 ? 0.0 : 1.34
            let color: UInt32 = layer == 0 ? 0x53F6FF : 0x47FFAB
            // The low end of the cyan hem runs behind the price label.
            for i in (layer == 0 ? 1 : 0)..<count {
                let f = (Double(i) + 0.5) / Double(count)
                let (x, _) = along(line, f)
                let angle = atan2(1, (957 - x) / 445)
                let length = (layer == 0 ? 244.0 : 165.0) + 32 * cos(39 * f)
                let alpha = 0.54 + 0.18 * sin(f * 24 + 1)
                add(.ray, color, length, alpha, delay + f * 1.42, 1.85,
                    aspect: 0.16 + 0.065 * cos(51 * f), angle: angle, samples: 16) { t in
                    let wave = sin(t * 6.2 - f * 7)
                    let (x, y) = along(line, f + 0.087 * (t - 0.5) + 0.035 * wave)
                    let lift = min(length * (0.22 + 0.09 * wave), min(x - 383, y - 9))
                    return (x - lift * cos(angle), y - lift * sin(angle))
                }
            }
            add(.glow, color, 235, 0.68, delay, 2.85) { along(line, $0) }
            add(.glow, layer == 0 ? 0x546AFF : 0x55F986, 177, 0.75, delay + 0.35, 2.85) { t in
                let (x, y) = along(line, t)
                return (max(388, x - 51), max(10, y - 83))
            }
            add(.trail, color, 2.4, 0.67, delay, 3.0, tail: 0.19, samples: line.count - 1) {
                along(line, $0)
            }
        }
        add(.trail, 0xC0F9FF, 2, 0.87, 0.3, 3.95, tail: 0.24) { t in
            orbitPoint(919, 593, 484, -2.97 + 1.28 * t)
        }
    }

    mutating func ocean() {
        // The hard glint stays at the light source. Its atmospheric bloom
        // sweeps towards the pole and the wind spirals into the printed eye.
        add(.star, 0xBAFFFF, 121, 0.98, 0.0, 1.66, samples: 1) { _ in (498, 202) }
        add(.ray, 0xE9FFFF, 292, 0.86, 0.03, 1.9, aspect: 0.024, samples: 1) { _ in (498, 202) }
        add(.glow, 0x4AC8FF, 220, 0.64, 0.1, 3.44) { t in
            orbitPoint(762, 343, 302, -2.65 + 1.27 * t)
        }
        add(.trail, 0xD5FFFF, 3.4, 0.95, 0.07, 3.7, tail: 0.31) { t in
            orbitPoint(762, 343, 299, -2.7 + 1.33 * t)
        }
        add(.trail, 0x84E9FF, 2.4, 0.81, 0.25, 2.56, tail: 0.29) { t in
            orbitPoint(762, 343, 300, -2.65 - 1.12 * t)
        }
        for i in 0..<5 {
            let phase = 2 * Double.pi * Double(i) / 5
            add(.trail, 0xE3FAFF, i % 2 == 0 ? 3.2 : 1.8, 0.59, 0.4 + 0.21 * Double(i),
                2.48, tail: 0.24, samples: 32) { t in
                let angle = phase - 5.6 * t
                let r = 9 + (91 + 15 * cos(phase)) * (1 - t)
                return (575 + r * (0.72 * cos(angle) - 0.33 * sin(angle)), 221 + r * sin(angle))
            }
        }
        // Warm clusters emerge on the unlit hemisphere in a diagonal wave.
        let ports: [OrbitXY] = [
            (780, 152), (766, 182), (782, 212), (723, 229), (698, 268), (697, 293),
            (644, 362), (705, 347), (724, 363), (750, 357), (806, 324), (830, 302),
            (853, 252), (871, 342), (841, 331), (790, 407), (826, 443), (864, 409)
        ]
        for (i, point) in ports.enumerated() {
            let delay = 1.04 + 0.142 * Double(i)
            add(.dust, 0xFFE8A2, 10 + Double(i % 3) * 4, 0.94, delay, 1.21, samples: 1) { _ in point }
            if i.isMultiple(of: 2) {
                add(.glow, 0xFFC16B, 64, 0.54, delay, 1.46, samples: 1) { _ in point }
            }
        }
        add(.star, 0xE4F6FF, 39, 0.76, 3.15, 1.53, samples: 1) { _ in (745, 355) }
    }

    mutating func ice() {
        // A fissure reaches a junction before its tributaries light up.
        // Thin persistent cores stay behind the moving front until it cools.
        let faults: [(Double, [OrbitXY])] = [
            (0, [(523, 184), (547, 184), (565, 168), (583, 177), (598, 182), (614, 189),
                 (635, 177), (654, 176), (672, 188), (685, 208), (701, 211), (719, 202),
                 (734, 193), (754, 193), (771, 183), (799, 167), (809, 143)]),
            (0.45, [(598, 182), (600, 205), (587, 226), (566, 240), (545, 241), (536, 253),
                    (521, 265), (508, 289)]),
            (0.68, [(635, 177), (623, 156), (635, 136), (647, 124), (664, 103), (655, 88), (657, 76)]),
            (1.01, [(685, 208), (681, 230), (657, 254), (667, 268), (684, 279), (709, 284),
                    (722, 296), (713, 321), (720, 337), (703, 351), (689, 364), (663, 373),
                    (652, 391), (635, 411), (611, 425)]),
            (1.26, [(657, 254), (631, 249), (608, 253), (600, 277), (595, 301), (601, 321),
                    (619, 335), (637, 340)]),
            (1.53, [(754, 193), (771, 218), (786, 239), (817, 246), (833, 261), (860, 249)]),
            (1.68, [(709, 284), (737, 285), (765, 272), (782, 278), (799, 300), (819, 306)]),
            (2.11, [(689, 364), (707, 388), (730, 401), (728, 423), (746, 446), (764, 467)])
        ]
        for (start, points) in faults {
            let n = points.count - 1
            let run = Double(n) * 0.112
            add(.trail, 0xCAFFFF, 3.3, 0.96, start, run * 1.48, tail: 0.48, samples: n) {
                along(points, $0)
            }
            add(.glow, 0x36E7FF, 94, 0.66, start, run, samples: n) { along(points, $0) }
            add(.beam, 0x60DAFF, 1.9, 0.78, start + run, 1.25, samples: n) { along(points, $0) }
        }
        let glints: [OrbitXY] = [(598, 182), (635, 177), (685, 208), (754, 193),
                                      (709, 284), (689, 364), (647, 396), (765, 465), (835, 467)]
        let times = [0.35, 0.58, 0.93, 1.36, 1.55, 2.08, 2.32, 2.75, 3.35]
        for (i, point) in glints.enumerated() {
            add(.star, 0xADFAFF, i % 2 == 0 ? 62 : 38, 0.98, times[i], 1.16,
                angle: 0.3 + 0.8 * Double(i), samples: 1) { _ in point }
        }
        add(.trail, 0xA6FBFF, 3.4, 0.93, 2.16, 2.52, tail: 0.28) { t in
            orbitPoint(706, 275, 207, 2.25 - 1.46 * t)
        }
    }

    mutating func ember() {
        // A river of fire propagates through the bright central vents.
        let flows: [(Double, [OrbitXY])] = [
            (0.0, [(802, 88), (774, 114), (739, 125), (707, 119), (677, 125), (641, 141),
                   (640, 163), (649, 193), (614, 210), (579, 244), (574, 281), (535, 301), (492, 296)]),
            (0.76, [(649, 193), (675, 239), (660, 266), (636, 300), (657, 324), (663, 360),
                    (639, 404), (589, 401), (555, 376), (524, 357), (489, 344)]),
            (1.12, [(574, 281), (607, 281), (628, 280), (654, 262), (677, 283), (703, 263),
                    (714, 289)]),
            (1.65, [(663, 360), (655, 390), (637, 405), (664, 431), (699, 451), (714, 464),
                    (752, 456), (780, 438), (813, 453), (852, 424)]),
            (2.0, [(895, 267), (861, 258), (833, 270), (808, 301), (808, 327), (796, 359)]),
            (2.39, [(714, 464), (702, 489), (719, 503), (683, 511), (653, 502), (612, 481),
                    (575, 458), (547, 441)])
        ]
        for (start, points) in flows {
            let n = points.count - 1
            let run = Double(n) * 0.119
            add(.trail, 0xFFF39B, 4.3, 0.91, start, run * 1.4, tail: 0.4, samples: n) { along(points, $0) }
            add(.glow, 0xFF531B, 164, 0.91, start, run, samples: n) { along(points, $0) }
        }
        // Two jets arc back onto the limb, with a distinct core and a wider,
        // cooler plume following the return path.
        for plume in 0...1 {
            let onset = plume == 0 ? 0.0 : 2.1
            let base = plume == 0 ? 3.37 : 2.42
            for lane in 0...3 {
                let f = Double(lane)
                let launch = onset + 0.08 * f
                let rise = (plume == 0 ? 89.0 : 60.0) - 7 * f
                let arc: (Double) -> OrbitXY = { t in
                    let d = 241 + 4 * t * (1 - t) * (rise + 4 * sin(14 * t + f))
                    return orbitPoint(719, 288, d, base + (0.52 - f * 0.035) * t)
                }
                add(.trail, lane == 1 ? 0xFFF2A7 : 0xFF732C, lane == 1 ? 3 : 1.8,
                    0.94, launch, 2.28, tail: 0.62, path: arc)
                if lane < 2 {
                    add(.glow, 0xFF4F12, 141, 0.90, launch, 1.53, path: arc)
                    add(.dust, 0xFFBF48, 16, 0.95, launch, 1.43, path: arc)
                }
            }
        }
        // Hot fragments leave the surface on ballistic arcs. Their velocity
        // is tangential with gravity directed back towards the planet.
        for i in 0..<26 {
            let j = Double(i)
            let angle = 2.57 + (j * 0.741).truncatingRemainder(dividingBy: 1.76)
            let lift = (52 + 30 * sin(j * 4.33)) * min(1, 0.56 + 0.58 * (4.33 - angle))
            let drift = 61 * cos(j * 1.32)
            let delay = 0.4 + j * 0.105
            let life = 1.12 + 0.24 * sin(j * 3.84)
            let flight: (Double) -> OrbitXY = { t in
                let radius = 241 + 4 * lift * t * (1 - t)
                let x = 719 + radius * cos(angle) - drift * t * sin(angle)
                let y = 288 + radius * sin(angle) + drift * t * cos(angle)
                return (x, y)
            }
            add(.dust, 0xFFC05D, 9 + 5 * sin(j * 1.47), 0.98, delay, life, samples: 12, path: flight)
            if i.isMultiple(of: 3) {
                add(.trail, 0xFF8637, 1.9, 0.72, delay, life * 1.17, tail: 0.17, samples: 12, path: flight)
            }
        }
        add(.glow, 0xFFA433, 178, 0.76, 1.16, 1.8, samples: 1) { _ in (494, 295) }
        add(.glow, 0xFF5421, 226, 0.72, 2.35, 2.4, samples: 1) { _ in (606, 484) }
    }
}
