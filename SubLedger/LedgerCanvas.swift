import CoreGraphics
import Foundation
import SwiftUI

struct LedgerCanvas: View {
    enum Surface {
        case workspace, deck, inspector

        func finish(dark: Bool) -> Finish {
            switch (self, dark) {
            case (.workspace, false), (.deck, false): return Finish(top: 0xF7F7FA, middle: 0xEEEFF3, bottom: 0xF3F4F7)
            case (.workspace, true), (.deck, true): return Finish(top: 0x12131A, middle: 0x07080B, bottom: 0x0C0D12)
            case (.inspector, false): return Finish(top: 0xF4F5F8, middle: 0xEEEFF3, bottom: 0xE9EBF1)
            case (.inspector, true): return Finish(top: 0x1C1D23, middle: 0x14151D, bottom: 0x101115)
            }
        }
    }

    struct Finish {
        let top: UInt32
        let middle: UInt32
        let bottom: UInt32
    }

    var surface: Surface = .workspace
    var glow: Color = LedgerPalette.rgb(0xFFD197)

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let dark = colorScheme == .dark
        let finish = surface.finish(dark: dark)
        return ZStack {
            if contrast == .increased || reduceTransparency {
                LedgerPalette.canvas
            } else {
                LinearGradient(
                    gradient: Gradient(stops: [
                        .init(color: LedgerPalette.rgb(finish.top), location: 0),
                        .init(color: LedgerPalette.rgb(finish.middle), location: 0.55),
                        .init(color: LedgerPalette.rgb(finish.bottom), location: 1)
                    ]),
                    startPoint: .top,
                    endPoint: .bottom
                )
                if surface == .deck {
                    deckLight(dark: dark)
                    if let grain = Self.grain {
                        Image(decorative: grain, scale: 2)
                            .resizable(resizingMode: .tile)
                            .interpolation(.none)
                            .blendMode(.softLight)
                            .opacity(0.04)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func deckLight(dark: Bool) -> some View {
        GeometryReader { bounds in
            // Keep the ambient light over the date rail in either orientation.
            let radius = max(1, bounds.size.width * 0.71)
            RadialGradient(
                gradient: Gradient(colors: [glow.opacity(dark ? 0.086 : 0.075), glow.opacity(0)]),
                center: .topLeading,
                startRadius: 0,
                endRadius: radius
            )
            .scaleEffect(x: 1, y: bounds.size.height * 0.56 / radius, anchor: .topLeading)
        }
        .clipped()
    }

    // The tiled grain is static so resizing and card transitions never regenerate it.
    private static let grain: CGImage? = {
        let side = 128
        var seed: UInt32 = 0x57A4E2C1
        let samples: [UInt8] = (0..<(side * side)).map { _ in
            seed = 1_664_525 &* seed &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: seed >> 24)
        }
        guard let provider = CGDataProvider(data: Data(samples) as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()
}
