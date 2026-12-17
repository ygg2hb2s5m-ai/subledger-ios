import Foundation

#if !LEDGER_INTEGRATION
@main
#endif
enum CoverTests {
    static func main() throws { try run() }

    static func run() throws {
        var movements = Set<Set<[Double]>>()
        var velocities = Set<CGFloat>()
        for profile in OrbitDissolve.allCases {
            for cue in OrbitCue.allCases {
                let scene = OrbitScene(profile, cue: cue)
                precondition(scene == OrbitScene(profile, cue: cue))
                precondition(scene.duration == cue.duration)
                let paths = Set(scene.tracks.map { $0.points })
                precondition(!paths.isEmpty && movements.insert(paths).inserted,
                             "Motion should be individual even without the cover's palette")
                let maxTracks = cue == .select ? 80 : cue == .idle ? 2 : 3
                precondition(scene.tracks.count <= maxTracks)
                var moves = false
                for track in scene.tracks {
                    precondition(track.start >= 0 && track.duration > 0)
                    precondition(track.start + track.duration <= scene.duration + 1e-6)
                    precondition((0...1).contains(track.alpha) && track.width > 0 && track.aspect > 0)
                    if cue == .idle {
                        precondition(track.kind != .trail && track.kind != .beam)
                        precondition(track.start + track.duration <= scene.duration - 1.5)
                    }
                    let p = track.points
                    precondition(p.count >= 4 && p.count.isMultiple(of: 2) && p.allSatisfy(\.isFinite))
                    for index in stride(from: 2, to: p.count, by: 2) {
                        let x = p[index], y = p[index + 1]
                        if (0...900).contains(x), (0...540).contains(y),
                           abs(x - p[0]) + abs(y - p[1]) > 12 {
                            moves = true
                        }
                    }
                }
                precondition(moves, "Expected motion inside the print for \(profile) and \(cue)")
            }
            precondition(velocities.insert(profile.releaseBias).inserted)
            var previous: CGFloat = -1
            for frame in 0...366 {
                let age = CGFloat(frame) / 366
                let phase = age * (1 + profile.releaseBias * (1 - age))
                precondition(phase > previous && (0...1).contains(phase))
                previous = phase
            }
            precondition(previous == 1)
        }
        precondition(movements.count == 48 && velocities.count == 12)
        verifyTilt()
        print("48 distinct cover cues, 12 dissolution profiles and bounded tilt passed")
    }

    private static func verifyTilt() {
        let invalid = OrbitTilt(CGSize(width: CGFloat.infinity, height: CGFloat.nan))
        precondition(invalid.strength == 0 && invalid.cropScale == 1)
        for dx in -12...12 {
            for dy in -12...12 {
                let drag = CGSize(width: CGFloat(dx) / 8, height: CGFloat(dy) / 8)
                let tilt = OrbitTilt(drag)
                let reverse = OrbitTilt(CGSize(width: -drag.width, height: -drag.height))
                precondition(tilt.yaw == -reverse.yaw && tilt.pitch == -reverse.pitch)
                precondition((0...1).contains(tilt.strength) && (1...1.06).contains(tilt.cropScale))
                precondition(tilt.reflection.isFinite && (0.28...1.16).contains(tilt.reflection))
                let size = CGSize(width: 320, height: 192)
                let ltr = tilt.displacement(in: size, mirrored: false)
                let rtl = tilt.displacement(in: size, mirrored: true)
                precondition(ltr.width == -rtl.width && ltr.height == rtl.height)
                precondition(abs(ltr.width) <= (tilt.cropScale - 1) * size.width / 2)
                precondition(abs(ltr.height) <= (tilt.cropScale - 1) * size.height / 2)
            }
        }
    }
}
