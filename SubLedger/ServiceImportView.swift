import Foundation
import SwiftUI
import UserNotifications
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import ImageIO
import Vision

/// Both entry points use the regular editor so that duplicate warnings,
/// schedule validation and consent to save are identical to a manual entry.
struct ServiceImportView: View {
    @ObservedObject private var store: LedgerStore
    private let save: (Subscription) throws -> Void
    @Environment(\.presentationMode) private var presentation
    @State private var route: Route?
    @State private var query = ""
    @State private var selectedCategory: SubscriptionCategory?
    @State private var suggestions: [ServiceDraft] = []
    @State private var busy = false
    @State private var issue: String?
    @State private var closeAfterSave = false
    @State private var currencyConfirmed: ServiceDraft?
    #if DEBUG
    @State private var visionProbeStarted = false
    #endif

    init(store: LedgerStore, onSave: ((Subscription) throws -> Void)? = nil) {
        self.store = store
        self.save = onSave ?? store.save
        #if DEBUG
        let args = LedgerSimulatorSmoke.arguments
        if args.contains("--verify-smoke"), args.contains("--service-results-smoke") {
            _suggestions = State(initialValue: ServiceReceipt.parse("""
                Apple Music
                Monthly USD 10.99
                Renews 2027-02-28
                Netflix
                每月 NT$ 390
                下次扣费日 2027年3月1日
                """))
        }
        #endif
    }

    private enum Route: Identifiable {
        case photo, file, editor(ServiceDraft), currency(ServiceDraft)
        var id: String {
            switch self {
            case .photo: return "photo"
            case .file: return "file"
            case .editor(let draft): return draft.id.uuidString
            case .currency(let draft): return "currency." + draft.id.uuidString
            }
        }
    }

    var body: some View {
        LedgerSheetNavigation {
            List {
                sources
                if !suggestions.isEmpty { review }
                catalog
            }
            .listStyle(InsetGroupedListStyle())
            .navigationTitle(featureText("Add a service", "添加服务"))
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { presentation.wrappedValue.dismiss() }
                }
            }
            .sheet(item: $route, onDismiss: finish) { destination in
                switch destination {
                case .photo:
                    ServicePhotoPicker { provider in
                        route = nil
                        if let provider = provider {
                            begin()
                            ReceiptScanner.scanPhoto(provider, completion: receive)
                        }
                    }
                case .file:
                    ServiceFilePicker { url in
                        route = nil
                        if let url = url {
                            begin()
                            ReceiptScanner.scanFile(url, completion: receive)
                        }
                    }
                case .currency(let draft):
                    LedgerSheetNavigation {
                        SubscriptionCurrencyPicker(selection: Binding(
                            get: { "" },
                            set: { code in
                                var confirmed = draft
                                confirmed.currency = code
                                currencyConfirmed = confirmed
                            }
                        ))
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("取消") { route = nil }
                            }
                        }
                    }
                case .editor(let draft):
                    SubscriptionEditorView(
                        existingSubscriptions: store.snapshot.subscriptions,
                        notificationsDisabled: store.authorizationStatus == .denied,
                        onSave: { value in
                            try save(value)
                            suggestions.removeAll { $0.id == draft.id }
                            closeAfterSave = suggestions.isEmpty
                        },
                        serviceDraft: draft
                    )
                }
            }
        }
        #if DEBUG
        .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--service-smoke")
                                || LedgerSimulatorSmoke.arguments.contains("--service-results-smoke")) {
            let screen: String
            if LedgerSimulatorSmoke.arguments.contains("--service-results-smoke") {
                guard suggestions.count == 2, suggestions.first?.price == Decimal(1099) / 100,
                      suggestions.last?.currency == "TWD", suggestions.last?.firstCharge != nil else { return }
                screen = "review"
            } else {
                guard ServiceCatalog.all.count >= 100 else { return }
                screen = "directory"
            }
            let markScreen = { LedgerSimulatorSmoke.mark("service-import", presentation: screen) }
            if LedgerSimulatorSmoke.arguments.contains("--verify-smoke"),
               LedgerSimulatorSmoke.arguments.contains("--service-vision-smoke") {
                guard !visionProbeStarted else { return }
                visionProbeStarted = true
                ReceiptScanner.probeVision(then: markScreen)
            } else {
                markScreen()
            }
        }
        #endif
    }

    private var sources: some View {
        Section(footer: Text(featureText(
            "Select a subscription screenshot, bill or receipt. Recognition runs on your iPhone. The image and full text are not stored in the ledger.",
            "选择订阅截图、账单或收据。在 iPhone 本机识别，账本不保存图片或原文。"))) {
            if busy {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(featureText("Reading on this iPhone…", "正在本机识别…"))
                }
                .padding(.vertical, 12)
            } else {
                Button { route = .photo } label: {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle().fill(LedgerPalette.heroBackground).frame(width: 46, height: 46)
                            Image(systemName: "viewfinder").font(.title2)
                                .foregroundColor(LedgerPalette.heroForeground)
                            Image(systemName: "sparkle").font(.footnote)
                                .foregroundColor(LedgerPalette.rgb(0xFFD693))
                        }
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(featureText("Scan a screenshot", "识别订阅截图"))
                                .font(.headline).foregroundColor(LedgerPalette.ink)
                            Text(featureText("Choose one image from Photos", "从相册中选取一张图片"))
                                .font(.footnote).foregroundColor(LedgerPalette.muted)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.forward").font(.caption.weight(.bold))
                            .foregroundColor(LedgerPalette.muted).accessibilityHidden(true)
                    }
                    .padding(.vertical, 8)
                }
                Button { route = .file } label: {
                    Label(featureText("Open an image or PDF", "从文件选取图片或 PDF"), systemImage: "folder")
                        .frame(minHeight: 34)
                }
            }
            if let issue = issue {
                Text(issue).font(.footnote).foregroundColor(LedgerPalette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var review: some View {
        Section(header: Text(featureText("Review each result", "逐条核对识别结果")),
                footer: Text(featureText(
                    "Check the price, currency, cycle and renewal date before saving. Missing cycles and dates start as monthly and today.",
                    "保存前请核对价格、币种、周期和扣费日。未识别到周期或日期时，编辑器默认显示每月和今天。"))) {
            ForEach(suggestions) { item in
                Button { route = item.requiresCurrencyChoice ? .currency(item) : .editor(item) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.name.isEmpty ? featureText("Enter service name", "请填写服务名称") : item.name)
                            .font(.headline).foregroundColor(LedgerPalette.ink)
                        if let price = item.price, item.requiresCurrencyChoice {
                            Text(LedgerAmountInput.format(price) + " · " + LedgerLocalization.text("选择货币"))
                                .font(.subheadline.weight(.medium)).foregroundColor(LedgerPalette.warning)
                        } else if let price = item.price, let currency = item.currency {
                            let value = LedgerFormatting.amount(price, currencyCode: currency)
                            Text(value + " · " + currency).font(.body.weight(.semibold).monospacedDigit())
                                .foregroundColor(LedgerPalette.accent)
                        } else {
                            Text(featureText("Enter the charge amount", "请填写扣费金额"))
                                .font(.subheadline).foregroundColor(LedgerPalette.warning)
                        }
                        Text((item.cycle?.title ?? featureText("Check cycle", "待确认周期")) + " · " +
                             (item.firstCharge.map { LedgerLocalization.date($0) } ?? featureText("Check renewal date", "待确认扣费日")))
                            .font(.footnote).foregroundColor(LedgerPalette.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                    .multilineTextAlignment(.leading).accessibilityElement(children: .combine)
                }
            }
            Button(featureText("Clear results", "清除识别结果")) { suggestions.removeAll() }
        }
        .disabled(busy)
    }

    private var results: [ServiceRecord] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return ServiceCatalog.all.filter { item in
            if let category = selectedCategory, item.category != category { return false }
            guard !words.isEmpty else { return true }
            let terms = [item.name, item.displayName, item.category.title] + item.aliases
            return words.allSatisfy { word in terms.contains { $0.localizedStandardContains(word) } }
        }
    }

    private var catalog: some View {
        let entries = results
        return Section(header: Text(featureText("Service directory", "服务资料库")),
                       footer: Text(featureText("Enter the price on your bill. Plans and providers vary by region.",
                                                "不同地区和付款渠道的价格可能不同，请按账单填写。"))) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundColor(LedgerPalette.muted).accessibilityHidden(true)
                TextField("搜索服务或分类", text: $query)
                    .ledgerNoCapitalization().disableAutocorrection(true)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(LedgerPalette.muted)
                            .frame(minWidth: 36, minHeight: 42)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .accessibilityLabel(Text(featureText("Clear search", "清除搜索")))
                }
            }
            Picker("分类", selection: $selectedCategory) {
                Text("全部").tag(Optional<SubscriptionCategory>.none)
                ForEach(SubscriptionCategory.allCases) { category in
                    Text(category.title).tag(Optional(category))
                }
            }
            if entries.isEmpty {
                Text("未找到匹配的服务").foregroundColor(LedgerPalette.muted)
            }
            ForEach(entries) { service in
                Button { route = .editor(ServiceDraft(service: service)) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: service.symbol).font(.body.weight(.medium))
                            .frame(width: 36, height: 36).foregroundColor(LedgerPalette.accent)
                            .background(Circle().fill(LedgerPalette.accentFill))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(service.displayName).font(.body.weight(.medium)).foregroundColor(LedgerPalette.ink)
                            Text(service.category.title).font(.footnote).foregroundColor(LedgerPalette.muted)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 5)
                        Image(systemName: "plus").foregroundColor(LedgerPalette.accent).accessibilityHidden(true)
                    }
                    .padding(.vertical, 3)
                    .accessibilityElement(children: .combine)
                }
                .contextMenu {
                    if let site = URL(string: service.website) {
                        Link(destination: site) {
                            Label("打开服务商的网站", systemImage: "safari")
                        }
                    }
                    if !service.managementURL.isEmpty, let settings = URL(string: service.managementURL) {
                        Link(destination: settings) {
                            Label("打开商家管理页面", systemImage: "arrow.up.right.square")
                        }
                    }
                }
            }
        }
        .disabled(busy)
    }

    private func begin() {
        busy = true
        issue = nil
    }

    private func receive(_ result: Result<[ServiceDraft], Error>) {
        busy = false
        switch result {
        case .success(let items):
            suggestions = items
        case .failure(let error):
            issue = (error as? ReceiptScanner.Issue)?.errorDescription ?? ReceiptScanner.Issue.unreadable.errorDescription
        }
    }

    private func finish() {
        if let draft = currencyConfirmed {
            currencyConfirmed = nil
            route = .editor(draft)
        } else if closeAfterSave {
            presentation.wrappedValue.dismiss()
        }
    }
}

private struct ServicePhotoPicker: UIViewControllerRepresentable {
    let complete: (NSItemProvider?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(complete: complete) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.selectionLimit = 1
        configuration.filter = .images
        configuration.preferredAssetRepresentationMode = .compatible
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let complete: (NSItemProvider?) -> Void
        init(complete: @escaping (NSItemProvider?) -> Void) { self.complete = complete }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            complete(results.first?.itemProvider)
        }
    }
}

private struct ServiceFilePicker: UIViewControllerRepresentable {
    let complete: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(complete: complete) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image, .pdf], asCopy: false)
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let complete: (URL?) -> Void
        init(complete: @escaping (URL?) -> Void) { self.complete = complete }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            complete(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            complete(nil)
        }
    }
}

/// Do not request photo-library access, copy a receipt into Documents, or
/// transmit its contents. Bound each input and decode one page at a time.
private enum ReceiptScanner {
    enum Issue: LocalizedError {
        case unreadable, tooLarge, tooManyPages, empty, locked

        var errorDescription: String? {
            switch self {
            case .unreadable:
                return featureText("Unable to read this file. Select a clear image or PDF.",
                                   "无法读取文件，请选取清晰的图片或 PDF。")
            case .tooLarge:
                return featureText("Select a file no larger than 20 MB.", "请选择不超过 20 MB 的文件。")
            case .tooManyPages:
                return featureText("Select a PDF with up to 8 pages or take a screenshot of the relevant page.",
                                   "请选择不超过 8 页的 PDF，或截取账单相关页面。")
            case .empty:
                return featureText("No service or charge found. Crop the screenshot around a subscription or use the directory below.",
                                   "未找到服务或金额。请裁剪至订阅区域后重试，或从下方资料库选择服务。")
            case .locked:
                return featureText("This PDF is locked. Select a screenshot instead.", "PDF 已加密，请改用截图。")
            }
        }
    }

    private static let queue = DispatchQueue(label: "Orbidue.ReceiptScanner", qos: .userInitiated)
    private static let maximumBytes = 20 * 1_024 * 1_024
    private static let maximumDimension = 2_400
    typealias Completion = (Result<[ServiceDraft], Error>) -> Void

    #if DEBUG
    /// Run the production image decoder, Vision request and parser independently
    /// from the deterministic review screen. Only the sidecar reports OCR status.
    @MainActor static func probeVision(then finish: @escaping () -> Void) {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let frame = CGRect(x: 0, y: 0, width: 1220, height: 510)
        let png = UIGraphicsImageRenderer(bounds: frame, format: format).pngData { renderer in
            renderer.cgContext.setFillColor(UIColor.white.cgColor)
            renderer.cgContext.fill(frame)
            let lines = ["Spotify", "Monthly USD 12.50", "Renews 2028-03-15"]
            for (index, line) in lines.enumerated() {
                let point = CGPoint(x: 75, y: 55 + CGFloat(index) * 150)
                (line as NSString).draw(at: point, withAttributes: [
                    .font: UIFont.systemFont(ofSize: 72, weight: .medium),
                    .foregroundColor: UIColor.black
                ])
            }
        }

        // Both callbacks run on the main queue. A slow Vision result must not
        // overwrite a timeout, or a following launch's marker.
        var reported = false
        func report(_ status: String, _ detail: String) {
            guard !reported else { return }
            reported = true
            let process = ProcessInfo.processInfo
            let record = ["pid": String(process.processIdentifier), "status": status, "detail": detail]
            if let path = process.environment["SUBLEDGER_SMOKE_MARKER"], path.first == "/" {
                let url = URL(fileURLWithPath: path + ".vision.json")
                do {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try JSONEncoder().encode(record).write(to: url, options: .atomic)
                } catch {
                    NSLog("Orbidue Vision smoke could not write diagnostic")
                }
            }
            NSLog("Orbidue Vision smoke %@ (%@)", status, detail)
            finish()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
            report("timeout", "Vision did not finish within 15 seconds")
        }
        enqueue({ result in
            switch result {
            case .success(let items):
                guard items.count == 1, let item = items.first, item.service?.id == "Spotify",
                      item.price == Decimal(1250) / 100, item.currency == "USD",
                      item.cycle == .monthly, !item.requiresCurrencyChoice,
                      let due = item.firstCharge,
                      BillingDay(due, calendar: LedgerCalendar.current).isoString == "2028-03-15" else {
                    report("mismatch", "Synthetic receipt did not match all expected fields")
                    return
                }
                report("verified", "Synthetic PNG matched service, amount, currency, cycle and date")
            case .failure(let error):
                if let issue = error as? Issue, case .empty = issue {
                    report("mismatch", "No subscription detected in synthetic PNG")
                } else {
                    report("unavailable", "Image recognition failed with code \((error as NSError).code)")
                }
            }
        }, read: { png })
    }
    #endif

    static func scanPhoto(_ provider: NSItemProvider, completion: @escaping Completion) {
        let kind = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }
            ?? UTType.image.identifier
        provider.loadFileRepresentation(forTypeIdentifier: kind) { url, _ in
            // Item providers delete their temporary file when this block returns.
            let bytes = Result { () throws -> Data in
                guard let url = url else { throw Issue.unreadable }
                return try read(url)
            }
            enqueue(completion) { try bytes.get() }
        }
    }

    static func scanFile(_ url: URL, completion: @escaping Completion) {
        enqueue(completion) {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            return try read(url)
        }
    }

    private static func read(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: maximumBytes + 1), !data.isEmpty else { throw Issue.unreadable }
        guard data.count <= maximumBytes else { throw Issue.tooLarge }
        return data
    }

    private static func enqueue(_ completion: @escaping Completion, read: @escaping () throws -> Data) {
        queue.async {
            let result = Result { () throws -> [ServiceDraft] in
                let data = try read()
                var suggestions: [ServiceDraft] = []
                if data.prefix(1_024).range(of: Data("%PDF-".utf8)) != nil,
                   let provider = CGDataProvider(data: data as CFData),
                   let pdf = CGPDFDocument(provider) {
                    guard pdf.isUnlocked else { throw Issue.locked }
                    guard pdf.numberOfPages > 0 else { throw Issue.unreadable }
                    guard pdf.numberOfPages <= 8 else { throw Issue.tooManyPages }
                    for number in 1...pdf.numberOfPages {
                        try autoreleasepool {
                            guard let page = pdf.page(at: number) else { throw Issue.unreadable }
                            suggestions += try recognize(render(page))
                        }
                    }
                } else {
                    suggestions = try recognize(thumbnail(data))
                }
                guard !suggestions.isEmpty else { throw Issue.empty }
                return suggestions
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private static func thumbnail(_ data: Data) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumDimension,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw Issue.unreadable }
        return image
    }

    /// Render the visible page. Hidden text, annotations and embedded links
    /// are never treated as actions or payment instructions.
    private static func render(_ page: CGPDFPage) throws -> CGImage {
        let box = page.getBoxRect(.cropBox)
        guard box.width.isFinite, box.height.isFinite, box.width >= 1, box.height >= 1 else { throw Issue.unreadable }
        let scale = CGFloat(maximumDimension) / max(box.width, box.height)
        let rotated = page.rotationAngle % 180 != 0
        let width = max(1, Int((rotated ? box.height : box.width) * scale))
        let height = max(1, Int((rotated ? box.width : box.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Issue.unreadable }
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(frame)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: frame, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { throw Issue.unreadable }
        return image
    }

    private static func recognize(_ image: CGImage) throws -> [ServiceDraft] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let languages: [String]
        if #available(iOS 15.0, *) {
            languages = try request.supportedRecognitionLanguages()
        } else {
            languages = try VNRecognizeTextRequest.supportedRecognitionLanguages(for: .accurate,
                                                                                  revision: request.revision)
        }
        // Only supply languages supported by the Vision revision on this iPhone.
        let language = LedgerLocalization.current.language.rawValue
        let preferred = [language] + Locale.preferredLanguages.prefix(2) + ["en-US"]
        var selected: [String] = []
        for value in preferred {
            let prefix = value.split(separator: "-").first.map(String.init) ?? value
            if let match = languages.first(where: { $0 == value || $0.hasPrefix(value + "-") })
                ?? languages.first(where: { $0.hasPrefix(prefix + "-") }),
               !selected.contains(match) { selected.append(match) }
        }
        if !selected.isEmpty { request.recognitionLanguages = selected }
        if #available(iOS 16.0, *) { request.automaticallyDetectsLanguage = true }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let observations = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        var lines: [[VNRecognizedTextObservation]] = []
        for item in observations {
            if let first = lines.last?.first,
               abs(first.boundingBox.midY - item.boundingBox.midY) < min(first.boundingBox.height, item.boundingBox.height) * 0.5 {
                lines[lines.count - 1].append(item)
            } else {
                lines.append([item])
            }
        }
        let rtl = LedgerLocalization.current.language.isRightToLeft
        let text = lines.map { line in
            line.sorted { lhs, rhs in
                rtl ? lhs.boundingBox.midX > rhs.boundingBox.midX : lhs.boundingBox.midX < rhs.boundingBox.midX
            }.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        }.joined(separator: "\n")
        return ServiceReceipt.parse(text)
    }
}
