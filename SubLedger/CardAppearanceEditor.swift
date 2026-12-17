import Combine
import Foundation
import CoreGraphics
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct CardAppearanceEditor: View {
    let subscription: Subscription
    let onSave: (CardAppearance?) throws -> Void
    private let snapshot: LedgerSnapshot?

    @Environment(\.presentationMode) private var presentationMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.displayScale) private var displayScale
    @EnvironmentObject private var rateBook: LedgerRateBook
    @Environment(\.overviewCurrency) private var overviewCurrency
    @AppStorage(LedgerCurrencyPreferences.cardConversionKey) private var showConversion = true
    @AppStorage("cardDefaultPreset") private var defaultPreset = ""
    @AppStorage("cardReduceOnLowPower") private var reduceOnLowPower = true
    @AppStorage("cardDynamicBackgrounds") private var dynamicBackgrounds = true
    @AppStorage("cardSounds") private var sounds = false
    @AppStorage("cardAnimationSpeed") private var animationSpeed = "standard"
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var playback: CardDissolvePreview?
    @State private var previewReplay = 0
    @State private var draft: CardAppearance
    @State private var group: CardBackgroundGroup?
    @State private var showsFiles = false
    @State private var importing = false
    @State private var importIssue: String?
    @State private var saveIssue: CardAppearanceSaveIssue?
    @State private var previewGeometry = CardPreviewGeometry()
    @State private var cardPresentation: SubscriptionPresentation?
    @State private var reusableCovers: [SavedCardCover] = []
    @GestureState private var pan: CGSize = .zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var turn: Angle = .zero
    @State private var showsPhotos = false

    init(subscription: Subscription, snapshot: LedgerSnapshot? = nil, onSave: @escaping (CardAppearance?) throws -> Void) {
        self.subscription = subscription
        self.onSave = onSave
        self.snapshot = snapshot
        _draft = State(initialValue: subscription.appearance ?? CardAppearance())
        let presetID = subscription.appearance?.preset ?? UserDefaults.standard.string(forKey: "cardDefaultPreset") ?? ""
        _group = State(initialValue: CardBackgroundCatalog.preset(withID: presetID)?.group ?? .category)
    }

    private var appearance: CardAppearance? { draft == CardAppearance() ? nil : draft }

    private var allowsPlayback: Bool {
        scenePhase == .active && !reduceMotion && !(reduceOnLowPower && lowPower)
    }

    private var allowsCoverMotion: Bool {
        dynamicBackgrounds && allowsPlayback && draft.imageData == nil && playback == nil
            && !importing && !showsPhotos && !showsFiles
    }

    private var previewProfile: OrbitDissolve? {
        guard draft.imageData == nil else { return nil }
        let preset = CardBackgroundCatalog.resolved(appearance: appearance, defaultID: defaultPreset,
                                                     category: subscription.cardTheme ?? subscription.category)
        return preset.orbitAssetName == nil ? nil : preset.dissolveProfile
    }

    private var stacksPreviewText: Bool {
        switch sizeCategory {
        case .extraLarge, .extraExtraLarge, .extraExtraExtraLarge: return true
        default: return sizeCategory.isAccessibilityCategory
        }
    }

    private var previewCard: Subscription {
        var card = subscription
        var preview = draft
        if preview.imageData != nil {
            preview.zoom = CardAppearanceAdjustment.zoom.clamp((preview.zoom ?? 1) * Double(pinch))
            preview.rotation = normalizedRotation((preview.rotation ?? 0) + turn.degrees)
            let change = panDelta(pan, zoom: preview.zoom ?? 1, rotation: preview.rotation ?? 0)
            preview.panX = CardAppearanceAdjustment.pan.clamp((preview.panX ?? 0) + Double(change.width))
            preview.panY = CardAppearanceAdjustment.pan.clamp((preview.panY ?? 0) + Double(change.height))
        }
        card.appearance = preview == CardAppearance() ? nil : preview
        return card
    }

    var body: some View {
        attachPhotoPicker(to: editor)
            .navigationTitle("卡片外观")
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if playback != nil {
                        Button("关闭") { playback = nil }
                    } else {
                        Button("取消") { presentationMode.wrappedValue.dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", action: save)
                        .disabled(playback != nil || importing || appearance == subscription.appearance)
                }
            }
            .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.image], onCompletion: importFile)
            .alert(item: $saveIssue) { issue in
                Alert(title: Text("无法保存外观"), message: Text(issue.message), dismissButton: .default(Text("知道了")))
            }
            .ledgerProtectedEditor(appearance != subscription.appearance, onClose: { presentationMode.wrappedValue.dismiss() })
            .onAppear(perform: preparePreview)
    }

    private var editor: some View {
        ScrollViewReader { proxy in
            // A second tap on the same tile replays the full-size print too.
            form.onChange(of: previewReplay) { _ in
                withAnimation(allowsPlayback ? .easeInOut(duration: 0.27) : nil) {
                    proxy.scrollTo("orbit-preview", anchor: .top)
                }
            }
        }
            .allowsHitTesting(playback == nil)
            .accessibilityHidden(playback != nil)
            .overlay(dissolveOverlay)
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active { lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
            }
            .onChange(of: allowsPlayback) { allowed in
                if !allowed { playback = nil }
            }
            .onDisappear { playback = nil }
    }

    private var form: some View {
        Form {
            previewSection
            gallerySection
            importSection
            if draft.imageData != nil { cropSection }
            adjustmentSection
            overlaySection
        }
    }

    private var previewSection: some View {
        Section(header: Text("实时预览")) {
            Group {
                if draft.imageData != nil {
                    previewFace
                        .contentShape(Rectangle())
                        .gesture(panGesture)
                        .simultaneousGesture(zoomGesture)
                        .simultaneousGesture(rotationGesture)
                } else {
                    previewFace
                        .modifier(CoverReplayTarget(enabled: allowsCoverMotion, replay: $previewReplay))
                }
            }
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .id("orbit-preview")
            if let profile = previewProfile {
                dissolveControl(profile)
            }
        }
    }

    private var previewPresentation: SubscriptionPresentation {
        let today = Date()
        let display = cardPresentation ?? SubscriptionPresentation(state: subscription.lifecycleState(on: today), today: today)
        return display.priced(for: subscription, in: showConversion ? overviewCurrency : nil, rates: rateBook.rates)
    }

    private var previewFace: some View {
        let face = SubscriptionCardFace(subscription: previewCard, presentation: previewPresentation,
                                        allowsMotion: allowsCoverMotion, motionReplay: previewReplay)
        return Group {
            if stacksPreviewText {
                face.fixedSize(horizontal: false, vertical: true)
            } else {
                face.aspectRatio(SubscriptionCardFace.aspectRatio, contentMode: .fit)
            }
        }
        .background(GeometryReader { geometry in
            Color.clear.preference(key: CardPreviewFrameKey.self, value: geometry.frame(in: .global))
        })
        .onPreferenceChange(CardPreviewFrameKey.self) { frame in
            if !frame.isEmpty { previewGeometry.frame = frame }
        }
    }

    private func dissolveControl(_ profile: OrbitDissolve) -> some View {
        let description = VStack(alignment: .leading, spacing: 2) {
            Text("消散效果").font(.caption).foregroundColor(.secondary)
            Text(profile.title).font(.subheadline.weight(.medium))
        }
        .accessibilityElement(children: .combine)
        let play = Button { playDissolve(profile) } label: {
            Label("试播消散", systemImage: "sparkles")
                .font(.subheadline.weight(.medium))
                .foregroundColor(.accentColor)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(importing || playback != nil)
        .accessibilityValue(Text(profile.title))
        let inline = HStack {
            description
            Spacer(minLength: 6)
            play
        }
        let stacked = VStack(alignment: .leading, spacing: 4) {
            description
            play
        }
        return Group {
            if !allowsPlayback {
                description
            } else if stacksPreviewText {
                stacked
            } else if #available(iOS 16, *) {
                ViewThatFits(in: .horizontal) {
                    inline
                    stacked
                }
            } else {
                inline
            }
        }
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @MainActor private func playDissolve(_ profile: OrbitDissolve) {
        guard allowsPlayback, playback == nil, !importing else { return }
        let frame = previewGeometry.frame
        let face = SubscriptionCardFace(subscription: previewCard, presentation: previewPresentation)
            .environment(\.colorScheme, colorScheme)
            .environment(\.layoutDirection, layoutDirection)
            .environment(\.sizeCategory, sizeCategory)
        guard let image = LedgerCardShredSnapshot.capture(face, size: frame.size, scale: min(2, displayScale)) else { return }
        playback = CardDissolvePreview(image: image, profile: profile, frame: frame)
    }

    @ViewBuilder private var dissolveOverlay: some View {
        if let preview = playback {
            GeometryReader { geometry in
                let bounds = geometry.frame(in: .global)
                let frame = preview.frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
                LedgerCardShredView(snapshot: preview.image, cardFrame: frame, style: .shred, profile: preview.profile,
                                    duration: OrbitDissolve.duration(for: animationSpeed), sound: sounds, onCut: {}) {
                    if playback?.id == preview.id { playback = nil }
                }
                .id(preview.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(Button { playback = nil } label: {
                    Color.clear.contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityLabel(Text("关闭"))
                .accessibilityAction(.escape) { playback = nil })
                .onChange(of: geometry.size) { _ in playback = nil }
            }
        }
    }

    private func preparePreview() {
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        guard cardPresentation == nil else { return }
        let today = Date()
        let state = snapshot.map { LedgerAnalytics.lifecycleState(for: subscription, in: $0, on: today) }
            ?? subscription.lifecycleState(on: today)
        cardPresentation = SubscriptionPresentation(state: state, today: today)

        let records = snapshot?.subscriptions ?? []
        DispatchQueue.global(qos: .utility).async {
            var imported = Set<Data>()
            let covers: [SavedCardCover] = records.compactMap { record in
                guard let data = record.appearance?.imageData, imported.insert(data).inserted else { return nil }
                return SavedCardCover(id: record.id, name: record.name, data: data)
            }
            DispatchQueue.main.async { reusableCovers = covers }
        }
    }

    private var gallerySection: some View {
        Section(header: Text("内置背景")) {
            Picker("图库分类", selection: $group) {
                Text("全部").tag(nil as CardBackgroundGroup?)
                ForEach(CardBackgroundGroup.allCases) { item in
                    Text(item.title).tag(Optional(item))
                }
            }
            .pickerStyle(MenuPickerStyle())

            Button { updateTheme(to: nil) } label: {
                HStack {
                    Text("跟随默认外观")
                    Spacer(minLength: 0)
                    if draft.preset == nil && draft.imageData == nil {
                        Image(systemName: "checkmark")
                    }
                }
            }
            .accessibilityAddTraits(draft.preset == nil && draft.imageData == nil ? .isSelected : [])

            LazyVGrid(columns: [GridItem(.adaptive(minimum: sizeCategory.isAccessibilityCategory ? 168 : 116), spacing: 12)], spacing: 14) {
                ForEach(CardBackgroundCatalog.presets.filter { group == nil || $0.group == group }) { preset in
                    galleryItem(preset)
                }
            }
            .padding(.vertical, 8)
        }
        .disabled(importing)
    }

    private func galleryItem(_ preset: CardBackgroundPreset) -> some View {
        let selected = draft.preset.map(CardBackgroundCatalog.canonicalID) == preset.id && draft.imageData == nil
        let outline = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return Button { updateTheme(to: preset.id) } label: {
            VStack(spacing: 6) {
                CardBackgroundView(preset: preset)
                    .aspectRatio(SubscriptionCardFace.aspectRatio, contentMode: .fit)
                    .clipShape(outline)
                    .overlay(outline.strokeBorder(selected ? LedgerPalette.accent : LedgerPalette.divider, lineWidth: selected ? 2 : 1))
                    .overlay(selectionBadge(selected), alignment: .topTrailing)
                    .accessibilityHidden(true)
                Text(preset.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(LedgerPalette.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 2)
            }
            .frame(maxWidth: .infinity)
            .scaleEffect(selected && !reduceMotion ? 1.03 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(Text(dynamicBackgrounds && allowsPlayback ? LedgerLocalization.text("动态背景") : LedgerLocalization.text("静态背景")))
    }

    @ViewBuilder private func selectionBadge(_ selected: Bool) -> some View {
        if selected {
            Image(systemName: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.6), radius: 2)
                .padding(5)
        }
    }

    private var importSection: some View {
        Section(header: Text("自定义图片"), footer: Text("JPEG、PNG 和 HEIC 可导入。图片会生成小尺寸副本并随账本保存。")) {
            Button { showsPhotos = true } label: {
                Label("从照片选取", systemImage: "photo")
            }
            .disabled(importing)
            Button { showsFiles = true } label: {
                Label("从文件选取", systemImage: "folder")
            }
            .disabled(importing)

            if !reusableCovers.isEmpty {
                DisclosureGroup("使用已有图片") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: sizeCategory.isAccessibilityCategory ? 168 : 94), spacing: 12)], spacing: 12) {
                        ForEach(reusableCovers) { cover in reusableCover(cover) }
                    }
                    .padding(.vertical, 8)
                }
                .disabled(importing)
            }

            if importing {
                ProgressView("正在处理图片…")
            } else if let data = draft.imageData {
                Text(LedgerLocalization.format("已导入 · %@", ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)))
                    .foregroundColor(.secondary)
                Button("移除自定义图片") { updateTheme(to: nil) }
            }
            if let issue = importIssue {
                Text(issue).foregroundColor(LedgerPalette.warning)
            }
        }
    }

    private func reusableCover(_ cover: SavedCardCover) -> some View {
        let selected = draft.imageData == cover.data
        let outline = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { applyImage(.success(cover.data)) } label: {
            VStack(alignment: .leading, spacing: 5) {
                Color.secondary.opacity(0.12)
                    .aspectRatio(SubscriptionCardFace.aspectRatio, contentMode: .fit)
                    .overlay(
                        GeometryReader { geometry in
                            if let image = CardPhotoImport.thumbnail(for: cover.data) {
                                Image(decorative: image, scale: 1, orientation: .up)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: geometry.size.width, height: geometry.size.height)
                            }
                        }
                    )
                    .clipShape(outline)
                    .overlay(outline.strokeBorder(selected ? LedgerPalette.accent : LedgerPalette.divider, lineWidth: selected ? 2 : 1))
                    .overlay(selectionBadge(selected), alignment: .topTrailing)
                    .accessibilityHidden(true)
                Text(cover.name)
                    .font(.caption)
                    .foregroundColor(LedgerPalette.ink)
                    .lineLimit(sizeCategory.isAccessibilityCategory ? nil : 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var cropSection: some View {
        Section(header: Text("裁剪"), footer: Text("也可拖动、捏合或旋转预览。缩放 1–3 倍，位置 −100%–100%，旋转 −180°–180°。")) {
            slider("缩放", field: \.zoom, adjustment: .zoom)
            slider("水平位置", field: \.panX, adjustment: .pan)
            slider("垂直位置", field: \.panY, adjustment: .pan)
            slider("旋转", field: \.rotation, adjustment: .rotation)
            Button("重置裁剪", action: resetCrop)
        }
    }

    private var adjustmentSection: some View {
        Section(header: Text("背景调整"), footer: Text("亮度 −0.35–0.35，对比度 0.7–1.4，饱和度 0–1.6，模糊 0–12。")) {
            slider("亮度", field: \.brightness, adjustment: .brightness)
            slider("对比度", field: \.contrast, adjustment: .contrast)
            slider("饱和度", field: \.saturation, adjustment: .saturation)
            slider("模糊", field: \.blur, adjustment: .blur)
            Button("重置背景调整") {
                draft.brightness = nil
                draft.contrast = nil
                draft.saturation = nil
                draft.blur = nil
            }
        }
    }

    private var overlaySection: some View {
        Section(header: Text("遮罩与文字"), footer: Text("遮罩透明度 0%–80%。使用自动文字颜色可按背景调整可读性。")) {
            Picker("遮罩颜色", selection: Binding(get: { draft.overlay ?? "dark" }, set: { draft.overlay = $0 == "dark" ? nil : $0 })) {
                Text("黑色").tag("dark")
                Text("白色").tag("light")
            }
            slider("遮罩透明度", field: \.overlayOpacity, adjustment: .opacity)
            Picker("文字颜色", selection: Binding(get: { draft.textTone ?? "auto" }, set: { draft.textTone = $0 == "auto" ? nil : $0 })) {
                Text("自动").tag("auto")
                Text("浅色").tag("light")
                Text("深色").tag("dark")
            }
            Button("重置全部外观") {
                withAnimation(allowsPlayback ? .easeInOut(duration: 0.28) : nil) {
                    draft = CardAppearance()
                    previewReplay &+= 1
                }
            }
        }
    }

    private func slider(_ label: String, field: WritableKeyPath<CardAppearance, Double?>, adjustment: CardAppearanceAdjustment) -> some View {
        let selection = Binding(
            get: { draft[keyPath: field] ?? adjustment.initial },
            set: { draft[keyPath: field] = adjustment.storedValue($0) }
        )
        let readout = adjustment.label(for: selection.wrappedValue)
        let translatedLabel = LedgerLocalization.text(label)
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(translatedLabel)
                Spacer(minLength: 8)
                Text(readout).font(.subheadline.monospacedDigit()).foregroundColor(.secondary)
            }
            .accessibilityHidden(true)
            Slider(value: selection, in: adjustment.range, step: adjustment.step)
                .accessibilityLabel(Text(translatedLabel))
                .accessibilityValue(Text(readout))
        }
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .updating($pan) { value, current, _ in current = value.translation }
            .onEnded { value in
                let zoom = CardAppearanceAdjustment.zoom.clamp((draft.zoom ?? 1) * Double(pinch))
                let rotation = normalizedRotation((draft.rotation ?? 0) + turn.degrees)
                let change = panDelta(value.translation, zoom: zoom, rotation: rotation)
                let x = (draft.panX ?? 0) + Double(change.width)
                let y = (draft.panY ?? 0) + Double(change.height)
                draft.panX = CardAppearanceAdjustment.pan.storedValue(x)
                draft.panY = CardAppearanceAdjustment.pan.storedValue(y)
            }
    }

    private var zoomGesture: some Gesture {
        MagnificationGesture()
            .updating($pinch) { value, current, _ in current = value }
            .onEnded { value in
                draft.zoom = CardAppearanceAdjustment.zoom.storedValue((draft.zoom ?? 1) * Double(value))
            }
    }

    private var rotationGesture: some Gesture {
        RotationGesture()
            .updating($turn) { value, current, _ in current = value }
            .onEnded { value in
                draft.rotation = CardAppearanceAdjustment.rotation.storedValue(normalizedRotation((draft.rotation ?? 0) + value.degrees))
            }
    }

    private func normalizedRotation(_ value: Double) -> Double {
        let angle = value.truncatingRemainder(dividingBy: 360)
        if angle > 180 { return angle - 360 }
        if angle < -180 { return angle + 360 }
        return angle
    }

    private func panDelta(_ translation: CGSize, zoom: Double, rotation: Double) -> CGSize {
        guard translation != .zero, let data = draft.imageData,
              let image = CardPhotoImport.thumbnail(for: data) else { return .zero }
        let available = CardCoverCrop(
            image: CGSize(width: image.width, height: image.height), viewport: previewGeometry.frame.size,
            zoom: zoom, rotation: rotation, pan: CGSize(width: 1, height: 1)
        ).offset
        let radians = rotation * .pi / 180
        let cosine = CGFloat(cos(radians))
        let sine = CGFloat(sin(radians))
        let x = translation.width * cosine + translation.height * sine
        let y = -translation.width * sine + translation.height * cosine
        return CGSize(width: available.width > 1 ? x / available.width : 0,
                      height: available.height > 1 ? y / available.height : 0)
    }

    private func updateTheme(to preset: String?) {
        withAnimation(allowsPlayback ? .easeInOut(duration: 0.28) : nil) {
            draft.preset = preset
            draft.imageData = nil
            resetCrop()
            previewReplay &+= 1
        }
        LedgerPlatform.selectionFeedback()
    }

    private func resetCrop() {
        draft.zoom = nil
        draft.panX = nil
        draft.panY = nil
        draft.rotation = nil
    }

    private func importFile(_ selection: Result<URL, Error>) {
        switch selection {
        case .failure(let error): showImportError(error)
        case .success(let url):
            importing = true
            importIssue = nil
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try CardPhotoImport.coordinatedJPEG(from: url) }
                DispatchQueue.main.async { applyImage(result) }
            }
        }
    }

    private func applyImage(_ result: Result<Data, Error>) {
        importing = false
        switch result {
        case .success(let image):
            importIssue = nil
            guard draft.imageData != image else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) {
                draft.preset = nil
                draft.imageData = image
                resetCrop()
            }
            LedgerPlatform.selectionFeedback()
        case .failure(let error): showImportError(error)
        }
    }

    private func showImportError(_ error: Error) {
        let cocoa = error as NSError
        if cocoa.domain == NSCocoaErrorDomain && cocoa.code == CocoaError.userCancelled.rawValue { return }
        importIssue = error.localizedDescription
    }

    private func save() {
        do {
            try onSave(appearance)
            presentationMode.wrappedValue.dismiss()
        } catch {
            saveIssue = CardAppearanceSaveIssue(message: error.localizedDescription)
        }
    }

    @ViewBuilder private func attachPhotoPicker<Content: View>(to content: Content) -> some View {
        content.sheet(isPresented: $showsPhotos) {
            CardPhotoPicker(didChoose: {
                importing = true
                importIssue = nil
                showsPhotos = false
            }, cancelled: { showsPhotos = false }, completion: applyImage)
        }
    }
}

// Keep the last measured position without invalidating the gallery on every scroll tick.
private final class CardPreviewGeometry {
    var frame: CGRect = .zero
}

private struct CardPreviewFrameKey: PreferenceKey {
    static let defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

private struct CardDissolvePreview: Identifiable {
    let id = UUID()
    let image: LedgerCardShredSnapshot
    let profile: OrbitDissolve
    let frame: CGRect
}

private struct SavedCardCover: Identifiable {
    let id: UUID
    let name: String
    let data: Data
}

private struct CardAppearanceSaveIssue: Identifiable {
    let id = UUID()
    let message: String
}

private enum CardAppearanceAdjustment {
    case zoom, pan, rotation, brightness, contrast, saturation, blur, opacity

    var range: ClosedRange<Double> {
        switch self {
        case .zoom: return 1...3
        case .pan: return -1...1
        case .rotation: return -180...180
        case .brightness: return -0.35...0.35
        case .contrast: return 0.7...1.4
        case .saturation: return 0...1.6
        case .blur: return 0...12
        case .opacity: return 0...0.8
        }
    }

    var initial: Double {
        switch self {
        case .zoom, .contrast, .saturation: return 1
        default: return 0
        }
    }

    var step: Double {
        switch self {
        case .rotation: return 1
        case .blur: return 0.25
        default: return 0.01
        }
    }

    func clamp(_ value: Double) -> Double { min(range.upperBound, max(range.lowerBound, value)) }

    func storedValue(_ value: Double) -> Double? {
        let value = clamp(value)
        return abs(value - initial) < 0.000_001 ? nil : value
    }

    func label(for value: Double) -> String {
        switch self {
        case .pan, .opacity: return LedgerLocalization.format("%lld%%", Int((value * 100).rounded()))
        case .rotation: return LedgerLocalization.format("%lld°", Int(value.rounded()))
        case .zoom: return LedgerLocalization.format("%.2f×", value)
        default: return LedgerLocalization.format("%.2f", value)
        }
    }
}

enum CardPhotoImport {
    static let maximumBytes = CardAppearance.maximumImageBytes
    static let maximumDimension = CardAppearance.maximumImageDimension
    private static let maximumSourceBytes = 80 * 1_024 * 1_024
    private final class Thumbnail: NSObject {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private static let thumbnails: NSCache<NSData, Thumbnail> = {
        let cache = NSCache<NSData, Thumbnail>()
        cache.totalCostLimit = 4 * 1_024 * 1_024
        return cache
    }()

    static func thumbnail(for data: Data) -> CGImage? {
        let key = data as NSData
        if let cached = thumbnails.object(forKey: key) { return cached.image }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 256,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        thumbnails.setObject(Thumbnail(thumbnail), forKey: key, cost: thumbnail.bytesPerRow * thumbnail.height + data.count)
        return thumbnail
    }

    static func coordinatedJPEG(from location: URL) throws -> Data {
        let scoped = location.startAccessingSecurityScopedResource()
        defer { if scoped { location.stopAccessingSecurityScopedResource() } }
        var issue: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: location, options: [], error: &issue) { file in
            result = Result { try jpeg(from: file) }
        }
        if let result = result { return try result.get() }
        if let issue = issue { throw issue }
        throw CardPhotoImportIssue.unreadable
    }

    static func jpeg(from location: URL) throws -> Data {
        let info = try location.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile != false else { throw CardPhotoImportIssue.unreadable }
        guard (info.fileSize ?? 0) <= maximumSourceBytes else { throw CardPhotoImportIssue.sourceTooLarge }
        guard let source = CGImageSourceCreateWithURL(location as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String),
              type.conforms(to: .jpeg) || type.conforms(to: .png) || type.conforms(to: .heic) || type.conforms(to: .heif) else {
            throw CardPhotoImportIssue.unsupported
        }
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumDimension,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else { throw CardPhotoImportIssue.unreadable }

        image = try opaqueImage(image, maximumSide: maximumDimension)
        for size in [maximumDimension, 1_024, 832, 672, 512, 384] {
            if max(image.width, image.height) > size { image = try opaqueImage(image, maximumSide: size) }
            for quality in [0.86, 0.76, 0.65, 0.53] {
                let data = try encode(image, quality: quality)
                if data.count <= maximumBytes { return data }
            }
        }
        throw CardPhotoImportIssue.processingFailed
    }

    private static func opaqueImage(_ original: CGImage, maximumSide: Int) throws -> CGImage {
        let ratio = min(1, Double(maximumSide) / Double(max(original.width, original.height)))
        let width = max(1, Int((Double(original.width) * ratio).rounded()))
        let height = max(1, Int((Double(original.height) * ratio).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw CardPhotoImportIssue.processingFailed
        }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(red: 0.11, green: 0.13, blue: 0.16, alpha: 1)
        context.fill(bounds)
        context.interpolationQuality = .high
        context.draw(original, in: bounds)
        guard let image = context.makeImage() else { throw CardPhotoImportIssue.processingFailed }
        return image
    }

    private static func encode(_ image: CGImage, quality: Double) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CardPhotoImportIssue.processingFailed
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CardPhotoImportIssue.processingFailed }
        return data as Data
    }
}

private enum CardPhotoImportIssue: LocalizedError {
    case unreadable, unsupported, sourceTooLarge, processingFailed

    var errorDescription: String? {
        switch self {
        case .unreadable: return LedgerLocalization.text("无法读取所选图片。")
        case .unsupported: return LedgerLocalization.text("请选择 JPEG、PNG 或 HEIC 图片。")
        case .sourceTooLarge: return LedgerLocalization.text("原图片大于 80 MB。请选择较小的图片。")
        case .processingFailed: return LedgerLocalization.text("无法生成卡片图片。请选择另一张图片。")
        }
    }
}

private struct CardPhotoPicker: UIViewControllerRepresentable {
    let didChoose: () -> Void
    let cancelled: () -> Void
    let completion: (Result<Data, Error>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .compatible
        let controller = PHPickerViewController(configuration: config)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: CardPhotoPicker

        init(parent: CardPhotoPicker) { self.parent = parent }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let provider = results.first?.itemProvider else { parent.cancelled(); return }
            parent.didChoose()
            let completion = parent.completion
            let identifier = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }
                ?? UTType.image.identifier
            provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, issue in
                let result = Result {
                    if let issue = issue { throw issue }
                    guard let url = url else { throw CardPhotoImportIssue.unreadable }
                    return try CardPhotoImport.jpeg(from: url)
                }
                DispatchQueue.main.async { completion(result) }
            }
        }
    }
}

// The welcome screen and the gallery use the same prints, sizing and motion
// as saved passes. Merely browsing never modifies the ledger or default cover.
struct OrbitCoverGallery: View {
    let onAdd: (String) -> Void
    var onRestore: (() -> Void)? = nil
    var onServices: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction
    @Environment(\.sizeCategory) private var sizeCategory
    @AppStorage("cardHaptics") private var haptics = true
    @State private var selected = 0
    @State private var replay = 0
    @State private var hasSwitched = false
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.36, dampingFraction: 0.86)))
    private var translation: CGFloat = 0

    private static let covers = CardBackgroundCatalog.presets.filter { $0.orbitAssetName != nil }
    private var cover: CardBackgroundPreset { Self.covers[selected] }
    private var sign: CGFloat { direction == .rightToLeft ? -1 : 1 }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.41, dampingFraction: 0.84) }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                fan(width: geometry.size.width)
            }
            .aspectRatio(1.68, contentMode: .fit)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("封面画廊"))
            .accessibilityValue(Text(cover.title))
            .accessibilityHint(Text("左右轻扫选择封面"))
            .accessibilityAdjustableAction { step in
                switch step {
                case .increment: select(selected + 1)
                case .decrement: select(selected - 1)
                @unknown default: break
                }
            }
            .accessibilityAction(named: Text("重播封面动画")) { replay &+= 1 }
            chooser
                .padding(.top, 6)

            if onRestore != nil {
                Text("第一张订阅卡")
                    .font(.title2.bold())
                    .foregroundColor(LedgerPalette.ink)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 24)
                Text(featureText("Scan a receipt or enter a name and price.", "识别账单截图，或直接填写名称和金额。"))
                    .font(.subheadline)
                    .foregroundColor(LedgerPalette.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 305)
                    .padding(.top, 7)
            }
            if let scan = onServices {
                Button(action: scan) {
                    Label(featureText("Scan a screenshot", "识别账单截图"), systemImage: "doc.text.viewfinder")
                        .font(.headline).multilineTextAlignment(.center)
                        .padding(.horizontal, 20).padding(.vertical, 12)
                        .frame(maxWidth: 328, minHeight: 51)
                        .foregroundColor(LedgerPalette.canvas)
                        .background(Capsule().fill(LedgerPalette.ink))
                        .contentShape(Capsule())
                }
                .buttonStyle(LedgerCapsulePressStyle())
                .padding(.top, 20)
            }
            Button { onAdd(cover.id) } label: {
                Label(onServices == nil ? LedgerLocalization.text("用此封面添加") : featureText("Quick add", "快速添加"), systemImage: "plus")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 21)
                    .padding(.vertical, 13)
                    .frame(maxWidth: 328, minHeight: 50)
                    .foregroundColor(onServices == nil ? LedgerPalette.canvas : LedgerPalette.ink)
                    .background(Capsule().fill(onServices == nil ? LedgerPalette.ink : LedgerPalette.panel))
                    .contentShape(Capsule())
            }
            .buttonStyle(LedgerCapsulePressStyle())
            .accessibilityValue(Text(cover.title))
            .padding(.top, onServices == nil ? 24 : 10)
            if let restore = onRestore {
                Button(action: restore) {
                    Label("从备份恢复", systemImage: "arrow.counterclockwise")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(LedgerPalette.accent)
                        .frame(minHeight: 44)
                }
                .buttonStyle(LedgerCapsulePressStyle())
                .padding(.top, 6)
            }
        }
        .padding(.top, 8)
        .frame(maxWidth: 510)
        .frame(maxWidth: .infinity)
        #if DEBUG
        .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--first-card-smoke")) {
            if Self.covers.count == 12 && onRestore != nil { LedgerSimulatorSmoke.mark("first-card") }
        }
        #endif
    }

    private func select(_ slot: Int) {
        let count = Self.covers.count
        let next = (slot % count + count) % count
        guard next != selected else { replay &+= 1; return }
        if haptics { UISelectionFeedbackGenerator().selectionChanged() }
        hasSwitched = true
        withAnimation(spring) { selected = next }
    }

    private func position(of slot: Int) -> Int {
        let delta = slot - selected
        let count = Self.covers.count
        if delta > count / 2 { return delta - count }
        if delta < -count / 2 { return delta + count }
        return delta
    }

    private func fan(width: CGFloat) -> some View {
        let slots = Self.covers.indices.filter { abs(position(of: $0)) <= 2 }
        let shift = reduceMotion ? 0 : min(0.86, max(-0.86, translation * sign / max(1, width * 0.38)))
        return ZStack {
            ForEach(slots, id: \.self) { slot in
                pass(slot, width: width, offset: CGFloat(position(of: slot)) + shift)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .simultaneousGesture(flick(width: width))
    }

    private func flick(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($translation) { value, displacement, transaction in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.25 else { return }
                transaction.disablesAnimations = true
                displacement = value.translation.width
            }
            .onEnded { value in
                let dx = value.translation.width * sign
                let projected = value.predictedEndTranslation.width * sign
                guard abs(dx) > abs(value.translation.height) * 1.25,
                      abs(dx) > width * 0.16 || (abs(dx) > 18 && abs(projected) > width * 0.31 && projected * dx > 0)
                else { return }
                select(selected + (dx < 0 ? 1 : -1))
            }
    }

    private func pass(_ slot: Int, width: CGFloat, offset: CGFloat) -> some View {
        let preset = Self.covers[slot]
        let active = selected == slot
        let depth = min(1, abs(offset))
        let cardWidth = width * 0.785
        let shape = RoundedRectangle(cornerRadius: min(24, cardWidth * 0.075), style: .continuous)
        return Button { select(slot) } label: {
            ZStack(alignment: .bottomLeading) {
                CardBackgroundView(preset: preset, allowsMotion: active, identitySeed: preset.id,
                                   protectsText: true, motionReplay: replay,
                                   touchTravel: active ? CGSize(width: translation / max(1, width * 0.38), height: 0) : .zero,
                                   coverCue: hasSwitched ? .transfer : .arrive)
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundColor(preset.orbitAccent)
                    Spacer()
                    Text(String(format: "%02d / %02d", slot + 1, Self.covers.count))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(preset.orbitAccent)
                    Text(preset.title)
                        .font(.system(size: sizeCategory.isAccessibilityCategory ? 31 : 26, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundColor(.white)
                }
                .padding(max(14, cardWidth * 0.065))
                .opacity(Double(max(0, 1 - depth * 2)))
            }
            .frame(width: cardWidth, height: cardWidth / SubscriptionCardFace.aspectRatio)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.19), lineWidth: 0.7))
            .contentShape(shape)
        }
        .buttonStyle(PlainButtonStyle())
        .shadow(color: Color.black.opacity(active ? 0.20 : 0.12), radius: active ? 10 : 6, x: 0, y: 6)
        .scaleEffect(1 - depth * 0.09)
        .rotationEffect(.degrees(Double(sign * offset) * 8))
        .offset(x: sign * offset * width * 0.136, y: width * (0.026 * depth - 0.012))
        .opacity(Double(max(0, min(1, 2 - abs(offset)))))
        .zIndex(active ? 3 : Double(2 - abs(offset)))
        .allowsHitTesting(abs(position(of: slot)) <= 1)
        .transition(.identity)
    }

    private var chooser: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(Self.covers.indices, id: \.self) { slot in
                        thumbnail(slot).id(slot)
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 5)
            }
            .onChange(of: selected) { slot in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { scroll.scrollTo(slot, anchor: .center) }
            }
        }
    }

    private func thumbnail(_ slot: Int) -> some View {
        let preset = Self.covers[slot]
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return Button { select(slot) } label: {
            Image(preset.orbitAssetName ?? "")
                .resizable()
                .scaledToFill()
                .frame(width: 56, height: 37)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(3)
                .overlay(shape.strokeBorder(LedgerPalette.ink.opacity(slot == selected ? 1 : 0), lineWidth: 2))
                .frame(minHeight: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(LedgerCapsulePressStyle())
        .accessibilityLabel(Text(preset.title))
        .accessibilityAddTraits(slot == selected ? .isSelected : [])
    }
}
