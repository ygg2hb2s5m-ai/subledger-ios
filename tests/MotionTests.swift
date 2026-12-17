import Foundation

struct MotionTests {
    static func run() throws {
        typealias Frame = MotionPhysics.Frame
        typealias Drag = MotionPhysics.Drag
        func drag(_ x: CGFloat, _ y: CGFloat, origin: Frame = Frame(),
                  edge: Bool = false, rtl: Bool = false, canPage: Bool = true) -> Drag {
            Drag(origin: origin, translation: CGSize(width: x, height: y), edge: edge,
                 pitch: 400, rtl: rtl, canPage: canPage)
        }
        func move(_ drag: inout Drag, _ x: CGFloat, _ y: CGFloat, tick: Int) -> Frame {
            drag.update(CGSize(width: x, height: y), at: TimeInterval(tick) / 120)
        }
        func close(_ x: CGFloat, _ y: CGFloat, precision: CGFloat = 0.00001) {
            precondition(abs(x - y) < precision, "Expected \(x) to be near \(y)")
        }
        for rtl in [false, true] {
            let sign: CGFloat = rtl ? -1 : 1
            var forward = drag(-6 * sign, 1, rtl: rtl)
            let first = move(&forward, -6 * sign, 1, tick: 1)
            precondition(first.page == -6 * sign && first.dismissal == .zero)
            let flick = move(&forward, -42 * sign, 4, tick: 4)
            let release = forward.release(flick, predicted: CGSize(width: -810 * sign, height: 32))
            precondition(release.pageStep == 1 && !release.dismiss)
            // Rebase the outgoing face by the same amount as the incoming
            // one. Both remain at exactly their pre-release coordinates.
            let rebased = Frame(page: flick.page + 400 * sign)
            let spring = MotionPhysics.Spring(initial: rebased, velocity: release.velocity, speedFactor: 1)
            close(spring.sample(at: 0).page - 400 * sign, flick.page)
            precondition(spring.sample(at: 1) == Frame())
            let caught = spring.sample(at: 0.08)
            // A second quick flick must not be swallowed by the first
            // spring, even when the newly selected face is still off-center.
            let unfinished = spring.sample(at: 0.02)
            var repeated = drag(-8 * sign, 0, origin: unfinished, rtl: rtl)
            _ = move(&repeated, -8 * sign, 0, tick: 2)
            let continued = move(&repeated, -68 * sign, 0, tick: 5)
            precondition(repeated.release(continued, predicted: CGSize(width: -800 * sign, height: 0)).pageStep == 1)
            let changed = Frame(page: continued.page + 400 * sign)
            let pair = changed.neighbors(pitch: 400)
            precondition(pair.near == (rtl ? 1 : -1) && pair.far == 2 * pair.near)
            close(changed.page + CGFloat(pair.near) * 400, continued.page)
            close(changed.page + CGFloat(pair.far) * 400, continued.page - 400 * sign)
            var nextContact = drag(-5 * sign, 0, origin: changed, rtl: rtl)
            close(move(&nextContact, -5 * sign, 0, tick: 6).page, changed.page - 5 * sign)
            var reverse = drag(6 * sign, 0, origin: caught, rtl: rtl)
            close(move(&reverse, 6 * sign, 1, tick: 10).page, caught.page + 6 * sign)
            let backward = move(&reverse, 85 * sign, 1, tick: 15)
            precondition(reverse.release(backward, predicted: CGSize(width: 800 * sign, height: 0)).pageStep == -1)
            // A catch by itself must not trigger a second page.
            var tiny = drag(6 * sign, 0, origin: caught, rtl: rtl)
            let minimal = move(&tiny, 6 * sign, 0, tick: 1)
            precondition(tiny.release(minimal, predicted: .zero).pageStep == 0)

            var edge = drag(7 * sign, 1, edge: true, rtl: rtl)
            let offset = move(&edge, 124 * sign, 20, tick: 2)
            precondition(offset.dismissal.width == 124 * sign && offset.page == 0)
            precondition(edge.release(offset, predicted: offset.dismissal).dismiss)
            precondition(move(&edge, -40 * sign, 0, tick: 4) == Frame())
        }
        var reversal = drag(-18, 1)
        _ = move(&reversal, -155, 10, tick: 1)
        let reversing = move(&reversal, -130, 20, tick: 3)
        precondition(reversal.release(reversing, predicted: CGSize(width: -720, height: 0)).pageStep == 0)
        let crossed = move(&reversal, 135, 280, tick: 15)
        precondition(crossed.dismissal == .zero && crossed.page == 135)
        precondition(reversal.release(crossed, predicted: CGSize(width: 140, height: 220)).pageStep == -1)

        var single = drag(10, 0, canPage: false)
        let edge = move(&single, 1500, 30, tick: 30)
        precondition(edge.page < 48 && single.release(edge, predicted: .zero).pageStep == 0)
        var vertical = drag(0, 6)
        let pulled = move(&vertical, 1, 340, tick: 10)
        precondition(pulled.pull > 144 && pulled.pull < 284)
        precondition(vertical.release(pulled, predicted: pulled.dismissal).dismiss)
        let returning = move(&vertical, 360, 140, tick: 12)
        precondition(returning.page == 0 && returning.pull == 140)
        precondition(!vertical.release(returning, predicted: CGSize(width: 0, height: 177)).dismiss)
        precondition(drag(7, -18).axis == .scroll)
        precondition(pulled.travel(in: CGSize(width: 150, height: 200)).height == 1)

        for rate in [30, 60, 120] {
            for factor in [0.8, 1, 1.14] {
                let spring = MotionPhysics.Spring(initial: Frame(page: 310), velocity: Frame(page: -900),
                                                  speedFactor: factor)
                let samples = (0...rate).map { spring.sample(at: Double($0) / Double(rate)) }
                close(samples[rate / 5].page, spring.sample(at: 0.20).page)
                precondition(samples.first == Frame(page: 310) && samples.last == Frame())
                precondition(samples.allSatisfy { $0.page >= -8 && $0.page <= 310 })
            }
        }
        precondition(MotionPhysics.railTarget(index: 4, count: 16, step: 100, y: 140, predicted: nil) == 5)
        precondition(MotionPhysics.railTarget(index: 4, count: 16, step: 100, y: 140, predicted: 1400) == 7)
        precondition(MotionPhysics.railTarget(index: 4, count: 16, step: 100, y: -999, predicted: nil) == 0)
        print("Deck motion passed interruption, RTL, gesture reversal, edge resistance and 30/60/120 Hz checks")
    }
}
