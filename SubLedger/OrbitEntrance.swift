import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The mark and the card share eight paired cubic segments. The first
/// point is the tip of the printed star. All coordinates are in window points.
struct OrbitEntrance {
    static let duration: TimeInterval = 1.16
    let center: CGPoint
    let card: CGRect
    let pin: CGPoint?
    let revealsCard: Bool
    let radius: CGFloat
    private let ellipse: [CGPoint]
    private let outline: [CGPoint]

    init(bounds: CGRect, card measured: CGRect?, pin: CGPoint?, radius: CGFloat) {
        let origin = CGPoint(x: bounds.midX, y: bounds.midY)
        center = origin
        let width = min(300, bounds.width * 0.72, bounds.height * 1.05)
        let fallback = CGRect(x: origin.x - width / 2, y: origin.y - width / 3.3,
                              width: width, height: width / 1.65)
        let valid = measured.flatMap { rect -> CGRect? in
            guard rect.width > 80, rect.height > 64, bounds.insetBy(dx: -1, dy: -1).contains(rect) else { return nil }
            return rect
        }
        revealsCard = valid != nil
        let box = valid ?? fallback
        self.card = box
        self.radius = min(radius, min(box.width, box.height) / 2)
        self.pin = pin.flatMap { p in
            guard valid != nil, bounds.contains(p), p.y >= box.minY, p.y <= box.maxY,
                  p.x < box.minX || p.x > box.maxX else { return nil }
            return p
        }
        ellipse = Self.orbit(around: origin)
        outline = Self.rectangle(box, radius: self.radius)
    }

    static func ease(_ t: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
        let p = min(1, max(0, (t - a) / (b - a)))
        return p * p * (3 - 2 * p)
    }

    private static func orbit(around point: CGPoint) -> [CGPoint] {
        let u = CGPoint(x: 51.4, y: -41.4)
        let v = CGPoint(x: 27, y: 33.5)
        let k = 4 * tan(CGFloat.pi / 16) / 3
        func knot(_ i: Int, _ control: CGFloat) -> CGPoint {
            let angle = -CGFloat(i % 8) * .pi / 4
            let a = cos(angle) + control * sin(angle)
            let b = sin(angle) - control * cos(angle)
            return CGPoint(x: point.x + u.x * a + v.x * b, y: point.y + u.y * a + v.y * b)
        }
        var points = [knot(0, 0)]
        for i in 0..<8 {
            points.append(contentsOf: [knot(i, k), knot(i + 1, -k), knot(i + 1, 0)])
        }
        return points
    }

    private static func rectangle(_ rect: CGRect, radius r: CGFloat) -> [CGPoint] {
        let x = rect.minX, y = rect.minY, w = rect.maxX, h = rect.maxY
        let k = r * 0.55228475
        let dx = (rect.width - 2 * r) / 3, dy = (rect.height - 2 * r) / 3
        func p(_ a: CGFloat, _ b: CGFloat) -> CGPoint { CGPoint(x: a, y: b) }
        return [
            p(w-r,y),
            p(w-r-dx,y), p(x+r+dx,y), p(x+r,y),
            p(x+r-k,y), p(x,y+r-k), p(x,y+r),
            p(x,y+r+dy), p(x,h-r-dy), p(x,h-r),
            p(x,h-r+k), p(x+r-k,h), p(x+r,h),
            p(x+r+dx,h), p(w-r-dx,h), p(w-r,h),
            p(w-r+k,h), p(w,h-r+k), p(w,h-r),
            p(w,h-r-dy), p(w,y+r+dy), p(w,y+r),
            p(w,y+r-k), p(w-r+k,y), p(w-r,y)
        ]
    }

    // The trailing ribbons separate only in transit and settle onto one edge.
    func contour(at t: CGFloat, lane: CGFloat = 0) -> [CGPoint] {
        let progress = Self.ease(t - abs(lane) * 0.043, 0.215, 0.735)
        let shift = lane * sin(progress * .pi)
        return zip(ellipse, outline).map { a, b in
            let x = a.x + (b.x - a.x) * progress + shift * 6
            let y = a.y + (b.y - a.y) * progress - shift * 15
            return CGPoint(x: x, y: y)
        }
    }

    /// Travels along the moving edge, then bridges the small gap to the actual
    /// date light. A right-side date column takes the opposite corner.
    func star(at t: CGFloat) -> CGPoint {
        let right = (pin?.x ?? card.minX) > card.maxX
        let points = contour(at: t)
        let run = Self.ease(t, 0.14, 0.60)
        let turn = Self.ease(t, 0.57, 0.71)
        let reach = Self.ease(t, 0.70, 0.91)
        let index = right ? 7 : min(1, Int(run + turn))
        let progress = right ? 1 - Self.ease(t, 0.17, 0.71) : run + turn - CGFloat(index)
        let i = index * 3
        let q = 1 - progress
        let weights = [q*q*q, 3*q*q*progress, 3*q*progress*progress, progress*progress*progress]
        var star = CGPoint.zero
        for offset in 0..<4 {
            star.x += weights[offset] * points[i + offset].x
            star.y += weights[offset] * points[i + offset].y
        }
        if let pin = pin {
            star.x += (pin.x - star.x) * reach * reach
            star.y += (pin.y - star.y) * reach
        }
        return star
    }
}
