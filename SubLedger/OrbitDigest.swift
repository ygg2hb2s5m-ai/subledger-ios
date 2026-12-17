import Foundation

/// Only presentation data is shared with the extension. Never copy ledger IDs,
/// full backups, notes, payment details or artwork to the App Group.
struct OrbitDigest: Codable, Equatable {
    struct Bill: Codable, Equatable {
        let name: String
        let amount: String
        let when: String
    }
    struct Page: Codable, Equatable {
        let day: Date
        let month: String
        let forecast: String
        let available: String?
        let bills: [Bill]
    }

    let zone: String
    let expires: Date
    let pages: [Page]
    let next: String
    let balance: String
    let empty: String
    let rtl: Bool

    func page(on date: Date, zone: TimeZone) -> Page? {
        guard self.zone == zone.identifier, date < expires else { return nil }
        return pages.last { $0.day <= date }
    }

    static var url: URL? {
        #if os(iOS)
        guard let group = Bundle.main.object(forInfoDictionaryKey: "OrbitGroup") as? String else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("orbit-digest-v1.json")
        #else
        return nil
        #endif
    }
}

#if os(iOS)
import SwiftUI
import WidgetKit

/// Each timeline entry contains just the visible day's data.
struct OrbitWidgetPage {
    let page: OrbitDigest.Page
    let next: String
    let balance: String
    let empty: String
    let rtl: Bool
    init?(digest: OrbitDigest, at date: Date) {
        guard let current = digest.page(on: date, zone: .current) else { return nil }
        page = current
        next = digest.next
        balance = digest.balance
        empty = digest.empty
        rtl = digest.rtl
    }
}

struct OrbitWidgetCopy {
    let title: String
    let hint: String
    let description: String
    static var current: Self {
        let locale = Locale.preferredLanguages.first ?? "en"
        let chinese = locale.hasPrefix("zh")
        let traditional = ["Hant", "-TW", "-HK", "-MO"].contains(where: { locale.contains($0) })
        let code = chinese ? (traditional ? "zh-Hant" : "zh-Hans") : String(locale.prefix(2))
        switch code {
        case "zh-Hans": return Self(title: "星回 · 近期扣费", hint: "打开星回，在设置中启用或刷新小组件。", description: "本月计划支出、预算余额与近期扣费。")
        case "zh-Hant": return Self(title: "星回 · 近期扣款", hint: "打開星回，在設定中啟用或更新小工具。", description: "本月預計支出、預算餘額與近期扣款。")
        case "ja": return Self(title: "Orbidue · 次の請求", hint: "Orbidue の設定でウィジェットを有効化または更新してください。", description: "今月の支出予定、残りの予算、直近の請求。")
        case "ko": return Self(title: "Orbidue · 예정된 결제", hint: "Orbidue 설정에서 위젯을 켜거나 새로고침하세요.", description: "이번 달 예상 지출과 남은 예산, 예정된 결제.")
        case "de": return Self(title: "Orbidue · Abbuchungen", hint: "Widget in den Orbidue-Einstellungen aktivieren oder aktualisieren.", description: "Monatsprognose, Restbudget und nächste Abbuchungen.")
        case "fr": return Self(title: "Orbidue · Échéances", hint: "Activez ou actualisez les widgets dans les réglages d’Orbidue.", description: "Prévisions du mois, budget restant et prochaines échéances.")
        case "es": return Self(title: "Orbidue · Próximos pagos", hint: "Activa o actualiza los widgets en los ajustes de Orbidue.", description: "Previsión mensual, presupuesto disponible y próximos pagos.")
        case "pt": return Self(title: "Orbidue · Cobranças", hint: "Ative ou atualize os widgets nos ajustes do Orbidue.", description: "Previsão mensal, saldo do orçamento e próximas cobranças.")
        case "ar": return Self(title: "Orbidue · الدفعات القادمة", hint: "افتح إعدادات Orbidue لتفعيل الأدوات أو تحديثها.", description: "تقديرات الشهر والميزانية المتبقية والدفعات القادمة.")
        case "hi": return Self(title: "Orbidue · आगामी भुगतान", hint: "Orbidue की सेटिंग में विजेट चालू या अपडेट करें।", description: "महीने का अनुमान, बचा हुआ बजट और आगामी भुगतान।")
        case "id": return Self(title: "Orbidue · Tagihan", hint: "Buka pengaturan Orbidue untuk mengaktifkan atau memperbarui widget.", description: "Proyeksi bulanan, sisa anggaran, dan tagihan mendatang.")
        case "ru": return Self(title: "Orbidue · Платежи", hint: "Включите или обновите виджеты в настройках Orbidue.", description: "Прогноз на месяц, остаток бюджета и ближайшие платежи.")
        default: return Self(title: "Orbidue · Renewals", hint: "Open Orbidue to enable or refresh widgets in Settings.", description: "Monthly forecast, budget left and upcoming bills.")
        }
    }
}

struct OrbitWidgetFace: View {
    let family: WidgetFamily
    let entry: OrbitWidgetPage?
    var background: some View {
        ZStack(alignment: .topTrailing) {
            LinearGradient(gradient: Gradient(colors: [Color(red: 0.19, green: 0.20, blue: 0.37),
                Color(red: 0.06, green: 0.06, blue: 0.13)]), startPoint: .topLeading, endPoint: .bottomTrailing)
            ZStack {
                Ellipse().stroke(Color.white.opacity(0.22), lineWidth: 0.8).frame(width: 112, height: 52)
                Ellipse().stroke(Color.white.opacity(0.12), lineWidth: 0.8).frame(width: 154, height: 76)
                Circle().fill(Color(red: 1, green: 0.84, blue: 0.6)).frame(width: 7, height: 7).offset(x: -34, y: 20)
            }.rotationEffect(.degrees(-34)).frame(width: 18, height: 20)
        }
    }

    @ViewBuilder private var content: some View {
        if let digest = entry {
            let page = digest.page
            VStack(alignment: .leading, spacing: family == .systemLarge ? 11 : 4) {
                Text(page.month).font(.caption.weight(.medium)).foregroundColor(.white.opacity(0.84))
                Text(page.forecast).font(.system(.title2, design: .rounded).weight(.bold).monospacedDigit())
                if let balance = page.available, family != .systemSmall {
                    Text(digest.balance + "  " + balance).font(.caption).foregroundColor(Color(red: 0.65, green: 0.90, blue: 0.88))
                }
                Spacer(minLength: 2)
                if page.bills.isEmpty {
                    Text(digest.empty).font(.caption).lineLimit(2)
                } else if family == .systemSmall, let bill = page.bills.first {
                    Text(bill.when + "  ·  " + digest.next).font(.caption2).opacity(0.8)
                    Text(bill.name).font(.caption.bold())
                    Text(bill.amount).font(.caption.monospacedDigit())
                } else {
                    if family == .systemLarge {
                        Text(digest.next).font(.headline)
                    }
                    ForEach(0..<min(page.bills.count, family == .systemLarge ? 5 : 2), id: \.self) { i in
                        let bill = page.bills[i]
                        HStack {
                            Text(bill.when).font(.caption2).opacity(0.78)
                            Text(bill.name).font(.caption.weight(.medium))
                            Spacer(minLength: 2)
                            Text(bill.amount).font(.caption.weight(.semibold).monospacedDigit()).layoutPriority(1)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
            .environment(\.layoutDirection, digest.rtl ? .rightToLeft : .leftToRight)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "sparkles").font(.title2)
                Text(OrbitWidgetCopy.current.title).font(.headline)
                Text(OrbitWidgetCopy.current.hint)
                    .font(.caption).lineLimit(4)
            }
        }
    }

    var body: some View {
        content.foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.65)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

}
#endif
