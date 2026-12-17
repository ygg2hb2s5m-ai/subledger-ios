import SwiftUI

extension SubscriptionCategory {
    var orbitInk: Color {
        switch self {
        case .entertainment: return LedgerPalette.rgb(0xF8BB78)
        case .productivity: return LedgerPalette.rgb(0xB79AFF)
        case .storage: return LedgerPalette.rgb(0x72C9FF)
        case .education: return LedgerPalette.rgb(0xFF8B83)
        case .health: return LedgerPalette.rgb(0x75DEBC)
        case .utilities: return LedgerPalette.rgb(0xEBA3E3)
        case .other: return LedgerPalette.rgb(0xAAB8D6)
        }
    }
}

// The dial reads clockwise in every locale. Its labels keep the surrounding
// reading direction. Only the annulus captures drags, leaving room to scroll.
struct SpendOrbitDial<Readout: View>: View {
    let sectors: [LedgerSpendMix.Sector]
    let selection: SubscriptionCategory?
    let position: Double
    let readout: Readout
    let choose: (SubscriptionCategory?) -> Void

    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorSchemeContrast) private var contrast

    private var tint: Color { selection?.orbitInk ?? LedgerPalette.rgb(0xC4D7FC) }
    private var simple: Bool { reduceTransparency || differentiate || contrast == .increased }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                sky(side)
                ZStack {
                    scale(side)
                    ForEach(sectors) { sector in
                        band(sector, side: side)
                    }
                    if !sectors.isEmpty {
                        if differentiate {
                            // Match the legend's symbols. A selected sliver
                            // keeps its marker even if it has no room at rest.
                            ForEach(sectors) { sector in
                                if sector.id == selection || CGFloat(sector.end - sector.start) * 0.8 * .pi * side >= 44 {
                                    marker(sector, side: side)
                                }
                            }
                        } else {
                            beacon(side)
                        }
                        track(side)
                    }
                    Button { choose(nil) } label: {
                        readout
                            .frame(width: side * 0.60, height: side * 0.46)
                            .contentShape(Circle())
                            .environment(\.layoutDirection, direction)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                .frame(width: side, height: side)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .environment(\.layoutDirection, .leftToRight)
        }
        .aspectRatio(1.20, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func sky(_ side: CGFloat) -> some View {
        ZStack {
            LedgerPalette.rgb(0x0A0E1D)
            if !simple {
                RadialGradient(gradient: Gradient(colors: [
                    tint.opacity(0), tint.opacity(0.04), tint.opacity(0.21), tint.opacity(0.02)
                ]), center: .center, startRadius: side * 0.11, endRadius: side * 0.57)
                OrbitDust()
                    .fill(Color.white.opacity(0.72))
                // Two grazing orbits intersect beyond the readout.
                ForEach(0..<2, id: \.self) { index in
                    Ellipse()
                        .stroke(tint.opacity(0.25), lineWidth: 0.65)
                        .frame(width: side * 1.48, height: side * (index == 0 ? 0.60 : 0.63))
                        .rotationEffect(.degrees(index == 0 ? -26 : -29))
                }
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func scale(_ side: CGFloat) -> some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.13), lineWidth: 0.8)
                .frame(width: side * 0.69, height: side * 0.69)
            Circle()
                .stroke(Color.white.opacity(0.12), lineWidth: side * 0.025)
                .frame(width: side * 0.80, height: side * 0.80)
            Path { path in
                for index in 0..<100 {
                    let angle = Double(index) * .pi / 50
                    func point(_ radius: CGFloat) -> CGPoint {
                        CGPoint(x: side * (0.5 + CGFloat(sin(angle)) * radius),
                                y: side * (0.5 - CGFloat(cos(angle)) * radius))
                    }
                    path.move(to: point(0.451))
                    path.addLine(to: point(index % 5 == 0 ? 0.472 : 0.46))
                }
            }.stroke(Color.white.opacity(simple ? 0.8 : 0.46), lineWidth: 0.9)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func band(_ sector: LedgerSpendMix.Sector, side: CGFloat) -> some View {
        let lit = selection == sector.id
        let ink = sector.id.orbitInk
        let gap = sectors.count > 1 ? min(0.003, (sector.end - sector.start) * 0.09) : 0
        let arc = Circle().trim(from: CGFloat(sector.start + gap), to: CGFloat(sector.end - gap))
        return ZStack {
            arc.stroke(ink, lineWidth: side * (lit ? 0.054 : 0.034))
                .shadow(color: ink.opacity(simple ? 0 : 0.46), radius: lit ? 9 : 5)
            arc.stroke(Color.white.opacity(0.52), lineWidth: 1)
                .scaleEffect(lit ? 0.945 : 0.966)
        }
        .frame(width: side * 0.80, height: side * 0.80)
        .rotationEffect(.degrees(-90))
        .opacity(lit || selection == nil ? 1 : (simple ? 0.60 : 0.29))
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func beacon(_ side: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color.white).frame(width: 7, height: 7)
            Image(systemName: "sparkle")
                .font(.system(size: 24))
                .foregroundColor(.white)
                .shadow(color: .white.opacity(0.8), radius: 4)
                .shadow(color: tint, radius: 9)
        }
        .modifier(SpendStarPosition(turn: position, radius: side * 0.4))
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func marker(_ sector: LedgerSpendMix.Sector, side: CGFloat) -> some View {
        let selected = sector.id == selection
        return Image(systemName: sector.id.symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(selected ? .black : .white)
            .frame(width: 21, height: 21)
            .background(Circle().fill(selected ? Color.white : Color.black))
            .overlay(Circle().stroke(Color.white, lineWidth: 1))
            .modifier(SpendStarPosition(turn: sector.midpoint, radius: side * 0.4))
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    private func track(_ side: CGFloat) -> some View {
        SpendOrbitTrack()
            .fill(Color.white.opacity(0.001), style: FillStyle(eoFill: true))
            .contentShape(SpendOrbitTrack(), eoFill: true)
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let x = value.location.x - side / 2
                let y = value.location.y - side / 2
                guard hypot(x, y) >= side * 0.29 else { return }
                let turn = atan2(Double(x), -Double(y)) / (2 * .pi)
                if let category = LedgerSpendMix.category(at: turn, in: sectors), category != selection {
                    choose(category)
                }
            })
    }
}

// Interpolate the angle, not the Cartesian endpoints. The star follows the
// circumference without cutting through the price or relying on a second
// state update inside GeometryReader.
private struct SpendStarPosition: AnimatableModifier {
    var turn: Double
    let radius: CGFloat

    var animatableData: Double {
        get { turn }
        set { turn = newValue }
    }

    func body(content: Content) -> some View {
        let angle = turn * 2 * Double.pi
        return content.offset(x: radius * CGFloat(sin(angle)), y: -radius * CGFloat(cos(angle)))
    }
}

private struct SpendOrbitTrack: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addEllipse(in: rect)
        path.addEllipse(in: rect.insetBy(dx: rect.width * 0.19, dy: rect.height * 0.19))
        return path
    }
}

// Fixed star positions keep the background perfectly still during a scrub.
private struct OrbitDust: Shape {
    func path(in rect: CGRect) -> Path {
        var seed: UInt64 = 71
        func sample() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1
            return CGFloat(seed >> 48) / 65536
        }
        var path = Path()
        for _ in 0..<235 {
            let x = sample() * rect.width
            let y = sample() * rect.height
            guard hypot(x - rect.midX, y - rect.midY) > rect.height * 0.32 else { continue }
            let d = 0.4 + sample() * sample() * 1.7
            path.addEllipse(in: CGRect(x: x, y: y, width: d, height: d))
        }
        return path
    }
}
