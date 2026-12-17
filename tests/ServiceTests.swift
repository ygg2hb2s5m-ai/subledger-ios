import Foundation

#if !LEDGER_INTEGRATION
@main
#endif
enum ServiceTests {
    static func main() {
        let all = ServiceCatalog.all
        precondition(all.count >= 100 && Set(all.map(\.id)).count == all.count)
        for entry in all {
            precondition(ServiceCatalog.match(entry.name)?.id == entry.id, entry.name)
            precondition(!entry.symbol.isEmpty)
            for url in [entry.website, entry.managementURL] where !url.isEmpty {
                precondition(LedgerValidation.parseManagementURL(url)?.scheme == "https", entry.name)
            }
        }
        precondition(ServiceCatalog.match("uncalmed") == nil)
        precondition(ServiceCatalog.match("superNetflixing") == nil)
        precondition(ServiceCatalog.match("Amazon Prime Video")?.id == "Prime Video")
        precondition(ServiceCatalog.match("CHATGPT PRO")?.id == "ChatGPT Pro")
        precondition(ServiceCatalog.match("网易云音乐黑胶VIP")?.id == "网易云音乐")

        let us = Locale(identifier: "en_US")
        let zone = Calendar(identifier: .gregorian)
        func parse(_ text: String, _ locale: String = "en_US") -> [ServiceDraft] {
            ServiceReceipt.parse(text, locale: Locale(identifier: locale), calendar: zone)
        }
        func due(_ item: ServiceDraft) -> String? {
            item.firstCharge.map { BillingDay($0, calendar: zone).isoString }
        }
        let empty = ServiceDraft(service: ServiceCatalog.match("Spotify"))
        precondition(empty.price == nil && empty.cycle == nil && empty.firstCharge == nil)
        precondition(empty.subscription.category == .entertainment)
        precondition(empty.subscription.managementURL == "https://www.spotify.com/account/")
        let screenshot = parse("""
            Subscriptions
            Apple Music
            Monthly $10.99
            Renews February 29, 2028
            Netflix
            US$15.49 / month
            Next billing date
            2028-03-31
            GitHub Copilot
            USD 100.00 yearly
            Renews on Dec 12, 2028
            """)
        precondition(screenshot.count == 3)
        precondition(screenshot[0].name == "Apple Music" && screenshot[0].price == Decimal(1099) / 100 && screenshot[0].currency == "USD")
        precondition(screenshot[0].requiresCurrencyChoice && !screenshot[1].requiresCurrencyChoice)
        precondition(screenshot[0].cycle == .monthly && due(screenshot[0]) == "2028-02-29")
        precondition(screenshot[1].price == Decimal(1549) / 100 && screenshot[1].cycle == .monthly && due(screenshot[1]) == "2028-03-31")
        precondition(screenshot[2].price == 100 && screenshot[2].cycle == .yearly && due(screenshot[2]) == "2028-12-12")

        let chinese = parse("腾讯视频\n连续包月 ￥25.00\n下次扣费日：2027年3月1日", "zh_Hans_CN")[0]
        precondition(chinese.price == 25 && chinese.currency == "CNY" && chinese.cycle == .monthly)
        precondition(due(chinese) == "2027-03-01")
        let japanese = parse("Netflix\n月額 ¥1,490\n次回 2027年1月31日", "ja_JP")[0]
        precondition(japanese.price == 1490 && japanese.currency == "JPY" && due(japanese) == "2027-01-31")
        let euro = parse("Spotify Premium\n1.239,75 € jährlich\nVerlängerung 31.03.2027", "de_DE")[0]
        precondition(euro.price == 1239.75 && euro.currency == "EUR" && euro.cycle == .yearly && due(euro) == "2027-03-31")
        let taiwan = parse("iCloud+\n每月 NT$ 90\n下次續費 2028/02/29", "zh_Hant_TW")[0]
        precondition(taiwan.price == 90 && taiwan.currency == "TWD" && due(taiwan) == "2028-02-29")
        let arabic = parse("Netflix\nUSD ١٩٫٩٩ شهريًا\nتجديد ٢٠٢٧/٠١/١٥", "ar_SA")[0]
        precondition(arabic.price == Decimal(1999) / 100 && arabic.cycle == .monthly && due(arabic) == "2027-01-15")
        let generic = parse("Service: Local club\nQuarterly 15.25 GBP\nNext payment 05/29/2027")[0]
        precondition(generic.name == "Local club" && generic.cycle == .quarterly && generic.price == 15.25)
        precondition(generic.currency == "GBP" && due(generic) == "2027-05-29" && generic.subscription.managementURL.isEmpty)
        let purchase = parse("Canva\nSubtotal $21\nTax $2\nTotal $23\nPaid on March 12, 2027\nhttps://unknown.example")[0]
        precondition(purchase.price == 23 && purchase.firstCharge == nil && purchase.subscription.managementURL.isEmpty)
        let recurring = parse("Spotify\nJP¥ 980\nSpotify renews 2028-01-31\nSpotify Family\nRp 86.900")
        precondition(recurring.count == 2 && recurring[0].currency == "JPY" && recurring[1].currency == "IDR")
        precondition(recurring[1].price == 86900 && due(recurring[0]) == "2028-01-31")
        let screen = parse("Apple Music\nMonthly USD 10.99\nRenews 2027-02-28\nNetflix\n每月 NT$ 390\n下次扣费日 2027年3月1日")
        precondition(screen.count == 2 && screen[0].price == Decimal(1099) / 100 &&
                     screen.last?.currency == "TWD" && screen.last?.firstCharge != nil)
        let localTrial = parse("訂閱名稱：海岸學堂\n月付 HK$ 189.90\n將於2028年3月1日續訂", "zh_Hant_HK")[0]
        precondition(localTrial.name == "海岸學堂" && localTrial.currency == "HKD" && due(localTrial) == "2028-03-01")

        precondition(parse("Netflix\nRenews 2027-02-29").first?.firstCharge == nil)
        precondition(parse("Netflix\nReceipt number 123456789\n50 GB")[0].price == nil)
        precondition(parse("Netflix\n$4.99 then EUR 7.00")[0].price == nil)
        precondition(parse("Netflix\nRefund $4.99")[0].price == nil)
        precondition(parse("Netflix\nDiscount $3.00\nTotal $0.00")[0].price == 0)
        precondition(parse("Netflix\n$9999999999.99")[0].price == nil)
        precondition(parse("Netflix\n€1.020,12\n$2.99")[0].currency == nil)
        precondition(parse("Your order 1234\n123 Main St").isEmpty)
        precondition(ServiceReceipt.parse("", locale: us).isEmpty)
        precondition(parse("Merchant: me@example.com\n$2.99")[0].name.isEmpty)
        precondition(parse("Service: 4444 4444 4444 4444\n$2.99")[0].name.isEmpty)
        print("Service catalog and receipt parsing passed for \(all.count) entries")
    }
}
