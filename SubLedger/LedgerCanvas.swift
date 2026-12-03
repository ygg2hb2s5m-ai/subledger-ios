import CoreGraphics
import Foundation
import SwiftUI

struct LedgerCanvas: View {
    enum Surface {
        case workspace, deck, inspector

        func finish(dark: Bool) -> Finish {
            switch (self, dark) {
            case (.workspace, false): return Finish(top: 0xF9F7F2, middle: 0xF1EFE9, bottom: 0xEAE8E1)
            case (.workspace, true): return Finish(top: 0x212524, middle: 0x181B1A, bottom: 0x141716)
            case (.deck, false): return Finish(top: 0xF8F5EF, middle: 0xECEBE4, bottom: 0xE4E7E1)
            case (.deck, true): return Finish(top: 0x222826, middle: 0x191E1C, bottom: 0x141817)
            case (.inspector, false): return Finish(top: 0xF1F0EA, middle: 0xEAECE6, bottom: 0xE5E8E2)
            case (.inspector, true): return Finish(top: 0x252B29, middle: 0x202523, bottom: 0x1B201E)
            }
        }
    }

    struct Finish {
        let top: UInt32
        let middle: UInt32
        let bottom: UInt32
    }

    var surface: Surface = .workspace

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
                        .init(color: LedgerPalette.rgb(finish.middle), location: 0.52),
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
                            .opacity(dark ? 0.11 : 0.15)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func deckLight(dark: Bool) -> some View {
        GeometryReader { bounds in
            let spread = min(max(bounds.size.width * 0.85, 300), 680)
            RadialGradient(
                gradient: Gradient(colors: [
                    LedgerPalette.rgb(dark ? 0x59635C : 0xFFFDF7).opacity(dark ? 0.30 : 0.78),
                    Color.clear
                ]),
                center: UnitPoint(x: 0.5, y: 0.04),
                startRadius: 0,
                endRadius: spread
            )
        }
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
