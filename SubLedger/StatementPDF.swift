import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// The share sheet receives only the finished PDF. No files, payment methods,
// search terms, billing links or internal identifiers are passed to other apps.
struct StatementPDF: Identifiable {
    let id = UUID()
    fileprivate let data: Data
    fileprivate let fileName: String

    static func make(statement: LedgerStatement, completion: @escaping (StatementPDF?) -> Void) {
        let localization = LedgerLocalization.current
        DispatchQueue.global(qos: .userInitiated).async {
            let document = autoreleasepool {
                StatementPrinter(statement: statement, localization: localization).render()
            }
            DispatchQueue.main.async { completion(document) }
        }
    }

    fileprivate var pdf: CGPDFDocument? {
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGPDFDocument(provider)
    }
}

struct StatementPDFShare: UIViewControllerRepresentable {
    let document: StatementPDF
    let onClose: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let item = NSItemProvider()
        item.suggestedName = document.fileName
        item.registerDataRepresentation(forTypeIdentifier: UTType.pdf.identifier, visibility: .all) {
            [data = document.data] completion in
            completion(data, nil)
            return nil
        }
        let configuration = UIActivityItemsConfiguration(itemProviders: [item])
        let activity = UIActivityViewController(activityItemsConfiguration: configuration)
        activity.completionWithItemsHandler = { [onClose] _, _, _, _ in
            DispatchQueue.main.async { onClose() }
        }
        return activity
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct StatementPrinter {
    let statement: LedgerStatement
    let localization: LedgerLocalization
    private var rtl: Bool { localization.language.isRightToLeft }

    // A4, in points. Subsequent pages have a shorter running head.
    static let sheet = CGRect(x: 0, y: 0, width: 595, height: 842)
    private let margin: CGFloat = 36
    private let bottom: CGFloat = 775
    private let nameWidth: CGFloat = 235
    private let ink = UIColor(red: 0.10, green: 0.12, blue: 0.21, alpha: 1)
    private let muted = UIColor(red: 0.31, green: 0.35, blue: 0.44, alpha: 1)
    private let lavender = UIColor(red: 0.79, green: 0.82, blue: 1, alpha: 1)
    private let teal = UIColor(red: 0.04, green: 0.39, blue: 0.35, alpha: 1)
    private var width: CGFloat { Self.sheet.width - margin * 2 }

    private func t(_ key: String) -> String {
        LedgerLocalization.text(key, language: localization.language)
    }

    private func dateFormatter(_ template: String) -> DateFormatter {
        let format = DateFormatter()
        format.locale = localization.locale
        format.calendar = localization.calendar
        format.timeZone = localization.calendar.timeZone
        format.setLocalizedDateFormatFromTemplate(template)
        return format
    }

    private var period: String {
        statement.month.map { dateFormatter("yMMMM").string(from: $0) } ?? t("全部时间")
    }

    private var title: String {
        (statement.month == nil ? t("支付与退款") : t("月度账单")) + " · " + period
    }

    private var note: String {
        var lines: [String] = []
        if statement.isPartial { lines.append(t("仅显示符合筛选条件的记录")) }
        if statement.converted {
            lines.append(statement.conversionCaption(includingComparison: false, localization: localization))
        }
        if let adjustment = statement.adjustmentText(localization: localization) {
            lines.append(adjustment)
        }
        if !statement.missing.isEmpty {
            let codes = statement.missing.joined(separator: ", ")
            lines.append(String(format: t("缺少汇率 · %@"), locale: localization.locale, codes))
        }
        return lines.joined(separator: "    ·    ")
    }

    private struct Row {
        let index: Int
        let frame: CGRect
    }

    private func pages(firstTop: CGFloat) -> [[Row]] {
        var pages: [[Row]] = []
        var rows: [Row] = []
        var y = firstTop
        for (index, entry) in statement.rows.enumerated() {
            // Measure a name in the exact font and width used for printing.
            // A transaction is never broken across pages.
            let height = autoreleasepool { max(45, heightOf(serviceName(entry), width: nameWidth) + 31) }
            if !rows.isEmpty && y + height > bottom {
                pages.append(rows)
                rows = []
                y = 109
            }
            rows.append(Row(index: index, frame: CGRect(x: margin, y: y, width: width, height: height)))
            y += height
        }
        if !rows.isEmpty { pages.append(rows) }
        return pages
    }

    func render() -> StatementPDF? {
        guard !statement.rows.isEmpty else { return nil }
        let info = attributed(note, size: 10, color: muted)
        let tableTop: CGFloat = note.isEmpty ? 270 : 280 + heightOf(info, width: width)
        let layout = pages(firstTop: tableTop + 36)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "Orbidue"]
        let renderer = UIGraphicsPDFRenderer(bounds: Self.sheet, format: format)
        let date = dateFormatter(statement.month == nil ? "yMMMd" : "MMMd")
        let formats: [NumberFormatter] = (0...4).map { places in
            let decimal = NumberFormatter()
            decimal.locale = localization.locale
            decimal.numberStyle = .decimal
            // Some ICU versions reset the maximum to three when setting
            // minimumFractionDigits. Keep local grouping and all four places.
            let integer = decimal.positiveFormat?.split(separator: ".").first.map(String.init) ?? "#,##0"
            decimal.positiveFormat = integer + "." + String(repeating: "0", count: places)
                + String(repeating: "#", count: 4 - places)
            return decimal
        }
        let data = renderer.pdfData { context in
            for (index, page) in layout.enumerated() {
                autoreleasepool {
                    context.beginPage()
                    let canvas = context.cgContext
                    if index == 0 {
                        heading(canvas)
                        info.draw(with: box(36, 261, width, tableTop - 261),
                                  options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                    } else {
                        line(t("订阅账本"), 36, 37, 130, 15, ink, weight: .bold)
                        line(title, 176, 37, 383, 12, muted, trailing: true)
                    }
                    tableHeader(canvas, top: index == 0 ? tableTop : 73)
                    for row in page {
                        let places = LedgerExchangeRates.minorUnits(statement.rows[row.index].currencyCode)
                        transaction(row, canvas: canvas, date: date, decimal: formats[places])
                    }
                    footer(canvas, page: index + 1, count: layout.count)
                }
            }
        }
        let suffix = statement.month.map { BillingDay($0, calendar: localization.calendar).isoString.prefix(7) } ?? "All"
        let document = StatementPDF(data: data, fileName: "Orbidue-\(suffix).pdf")
        guard document.pdf?.numberOfPages == layout.count else { return nil }
        return document
    }

    private func heading(_ canvas: CGContext) {
        sky(canvas)
        line("✦  " + t("订阅账本"), 36, 33, 290, 15, .white, weight: .semibold)
        line(title, 36, 72, 315, 17, .white, weight: .medium)
        line(t("净支出") + " · " + statement.currency, 36, 112, 310, 12, lavender, weight: .medium)
        line(total(statement.net), 36, 149, 333, 32, .white, weight: .semibold)
        for (index, item) in [("已支付", statement.paid), ("已退款", statement.refunded)].enumerated() {
            let x: CGFloat = index == 0 ? 36 : 319
            line(t(item.0), x, 211, 240, 11, muted)
            line(total(item.1), x, 235, 240, 18, ink, weight: .semibold)
        }
        canvas.setFillColor(muted.withAlphaComponent(0.25).cgColor)
        canvas.fill(CGRect(x: Self.sheet.midX, y: 206, width: 0.6, height: 38))
    }

    private func total(_ value: Decimal?) -> String {
        guard let value = value else { return "—" }
        let prefix = statement.usesEstimates ? "≈ " : ""
        return prefix + LedgerFormatting.amount(value, currencyCode: statement.currency, locale: localization.locale)
    }

    private func tableHeader(_ canvas: CGContext, top: CGFloat) {
        canvas.setFillColor(UIColor(red: 0.943, green: 0.951, blue: 0.98, alpha: 1).cgColor)
        canvas.fill(CGRect(x: 0, y: top, width: Self.sheet.width, height: 33))
        line(t("实际发生日期"), 36, top + 16, 98, 10, muted, weight: .semibold)
        line(t("订阅名称"), 145, top + 16, nameWidth, 10, muted, weight: .semibold)
        line(t("金额"), 387, top + 16, 172, 10, muted, weight: .semibold, trailing: true)
    }

    private func transaction(_ row: Row, canvas: CGContext, date: DateFormatter, decimal: NumberFormatter) {
        let entry = statement.rows[row.index]
        let y = row.frame.minY
        line(date.string(from: entry.date), 36, y + 17, 98, 11, muted)
        serviceName(entry).draw(with: box(145, y + 9, nameWidth, row.frame.height - 22),
                                options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        let color = entry.kind == .refund ? teal : muted
        line(t(entry.kind.titleKey), 145, row.frame.maxY - 12, nameWidth, 10, color)
        let number = NSDecimalNumber(decimal: entry.kind == .refund ? -entry.amount : entry.amount)
        let amount = decimal.string(from: number) ?? number.stringValue
        line(amount, 387, y + 17, 172, 13, entry.kind == .refund ? teal : ink, weight: .semibold, trailing: true)
        line(entry.currencyCode, 455, y + 33, 104, 9.5, muted, weight: .medium, trailing: true)
        rule(canvas, y: row.frame.maxY)
    }

    private func footer(_ canvas: CGContext, page: Int, count: Int) {
        rule(canvas, y: 782)
        let countLabel = String(format: t("共 %lld 笔"), locale: localization.locale, Int64(statement.rows.count))
        line(countLabel, 36, 797, 410, 10, ink, weight: .semibold)
        line(t("已按交易日期汇总，保留原始币种。"), 36, 814, 436, 9, muted)
        line("\(page) / \(count)", 479, 804, 80, 11, ink, weight: .medium, trailing: true)
    }

    private func rule(_ canvas: CGContext, y: CGFloat) {
        canvas.setFillColor(muted.withAlphaComponent(0.22).cgColor)
        canvas.fill(CGRect(x: margin, y: y, width: width, height: 0.6))
    }

    // Mirror column placement independently of text shaping. Fonts, digits,
    // currency symbols and mixed-script service names keep native direction.
    private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: rtl ? Self.sheet.width - x - w : x, y: y, width: w, height: h)
    }

    private func attributed(_ text: String, size: CGFloat, color: UIColor, weight: UIFont.Weight = .regular,
                            trailing: Bool = false) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = rtl != trailing ? .right : .left
        style.lineBreakMode = .byWordWrapping
        return NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style
        ])
    }

    private func serviceName(_ payment: LedgerPayment) -> NSAttributedString {
        let single = payment.subscriptionName.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return attributed(single, size: 12, color: ink, weight: .medium)
    }

    private func heightOf(_ value: NSAttributedString, width: CGFloat) -> CGFloat {
        ceil(value.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
    }

    private func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ size: CGFloat,
                      _ color: UIColor, weight: UIFont.Weight = .regular, trailing: Bool = false) {
        var label = attributed(text, size: size, color: color, weight: weight, trailing: trailing)
        let measured = label.size()
        if measured.width > w - 2 {
            label = attributed(text, size: size * (w - 2) / measured.width, color: color, weight: weight, trailing: trailing)
        }
        let h = ceil(label.size().height) + 2
        label.draw(in: box(x, y - h / 2, w, h))
    }

    private func sky(_ canvas: CGContext) {
        canvas.saveGState()
        defer { canvas.restoreGState() }
        let area = CGRect(x: 0, y: 0, width: Self.sheet.width, height: 184)
        canvas.clip(to: area)
        if rtl {
            canvas.translateBy(x: area.width, y: 0)
            canvas.scaleBy(x: -1, y: 1)
        }
        let night = UIColor(red: 0.064, green: 0.084, blue: 0.17, alpha: 1)
        let dawn = UIColor(red: 0.28, green: 0.31, blue: 0.57, alpha: 1)
        canvas.setFillColor(night.cgColor)
        canvas.fill(area)
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: [night.cgColor, dawn.cgColor] as CFArray, locations: nil) {
            canvas.drawLinearGradient(gradient, start: CGPoint(x: 170, y: 0), end: CGPoint(x: 548, y: 186),
                                      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        canvas.saveGState()
        canvas.translateBy(x: 482, y: 125)
        canvas.rotate(by: -0.47)
        for i in 0...6 {
            let radius = CGFloat(134 + 3 * i)
            let depth = CGFloat(31 + 2 * i)
            let oval = CGRect(x: -radius, y: -depth, width: radius * 2, height: depth * 2)
            canvas.setLineWidth(i == 5 ? 1.1 : 0.55)
            canvas.setStrokeColor(lavender.withAlphaComponent(i == 5 ? 0.9 : 0.35).cgColor)
            canvas.strokeEllipse(in: oval)
        }
        canvas.restoreGState()
        let planet = CGRect(x: 398, y: 41, width: 168, height: 168)
        canvas.saveGState()
        canvas.addEllipse(in: planet)
        canvas.clip()
        canvas.setFillColor(night.cgColor)
        canvas.fill(planet)
        if let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                 colors: [night.cgColor, dawn.cgColor, lavender.cgColor] as CFArray,
                                 locations: [0, 0.88, 1]) {
            canvas.drawRadialGradient(glow, startCenter: CGPoint(x: 509, y: 163), startRadius: 65,
                                      endCenter: CGPoint(x: 509, y: 163), endRadius: 130, options: [.drawsAfterEndLocation])
        }
        canvas.restoreGState()
        // Only the near side of the tilted ring crosses the lit planet.
        canvas.saveGState()
        canvas.addEllipse(in: planet)
        canvas.clip()
        canvas.translateBy(x: 482, y: 125)
        canvas.rotate(by: -0.47)
        canvas.clip(to: CGRect(x: -160, y: 0, width: 320, height: 53))
        canvas.setLineWidth(1.1)
        canvas.setStrokeColor(lavender.withAlphaComponent(0.88).cgColor)
        canvas.strokeEllipse(in: CGRect(x: -149, y: -41, width: 298, height: 82))
        canvas.restoreGState()
        for point in [CGPoint(x: 299, y: 23), CGPoint(x: 344, y: 84), CGPoint(x: 383, y: 42),
                      CGPoint(x: 453, y: 21), CGPoint(x: 581, y: 148)] {
            canvas.setFillColor(lavender.cgColor)
            canvas.fillEllipse(in: CGRect(x: point.x - 1.25, y: point.y - 1.25, width: 2.5, height: 2.5))
        }
    }
}

#if DEBUG
extension StatementPDF {
    // Read the PDF back through Core Graphics. This checks the rendered file,
    // including continuation pages, without invoking a system share action.
    static func verify(statement: LedgerStatement) -> Bool {
        let localization = LedgerLocalization.current
        guard let first = StatementPrinter(statement: statement, localization: localization).render()?.pdf,
              first.numberOfPages > 0, first.page(at: 1) != nil else { return false }

        let now = Date()
        let rows = (0..<36).map { index in
            LedgerPayment(subscriptionID: UUID(), subscriptionName: String(repeating: "星回 Orbit مدار ", count: 7),
                          date: now, amount: 987654321.125, currencyCode: "USD",
                          kind: index.isMultiple(of: 2) ? .paid : .refund)
        }
        let sample = LedgerStatement(payments: rows, month: now, today: now, calendar: localization.calendar,
                                     rates: LedgerExchangeRates(date: "2026-01-01", unitsPerUSD: ["USD": 1]), currency: "USD")
        guard let pdf = StatementPrinter(statement: sample, localization: localization).render()?.pdf,
              pdf.numberOfPages >= 3 else { return false }
        return (1...pdf.numberOfPages).allSatisfy { page in
            pdf.page(at: page)?.getBoxRect(.mediaBox).size == StatementPrinter.sheet.size
        }
    }

    static func preview(statement: LedgerStatement) -> UIImage? {
        let printer = StatementPrinter(statement: statement, localization: LedgerLocalization.current)
        guard let pdf = printer.render()?.pdf, let page = pdf.page(at: 1) else { return nil }
        let bounds = page.getBoxRect(.mediaBox)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: bounds.size, format: format).image { renderer in
            let context = renderer.cgContext
            context.setFillColor(UIColor.white.cgColor)
            context.fill(bounds)
            context.translateBy(x: 0, y: bounds.height)
            context.scaleBy(x: 1, y: -1)
            context.drawPDFPage(page)
        }
    }
}
#endif
