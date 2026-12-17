import Foundation

/// All links are local, curated HTTPS addresses. A receipt can never supply a URL.
/// Prices are intentionally absent. They vary by seller, country and account.
struct ServiceRecord: Identifiable {
    var id: String { name }
    let name: String
    let aliases: [String]
    let category: SubscriptionCategory
    let symbol: String
    let website: String
    let managementURL: String

    var displayName: String { LedgerLocalization.text(name) }
}

enum ServiceCatalog {
    static let all: [ServiceRecord] = {
        var records: [ServiceRecord] = []
        // Use iOS 14 system glyphs rather than downloading provider artwork.
        let glyphs = [
            "Netflix":"film", "Disney+":"star.fill", "Apple TV+":"tv.fill",
            "YouTube Premium":"play.circle.fill", "Prime Video":"play.fill", "Twitch":"bubble.left.fill",
            "Spotify":"waveform", "YouTube Music":"play.circle", "SoundCloud":"cloud.fill",
            "iCloud+":"icloud.fill", "Google One":"1.circle.fill", "Dropbox":"archivebox.fill",
            "ChatGPT Plus":"bubble.left.and.bubble.right.fill", "ChatGPT Pro":"bubble.left.and.bubble.right.fill",
            "Claude":"sun.max.fill", "GitHub Copilot":"chevron.left.slash.chevron.right",
            "Microsoft 365":"square.grid.2x2.fill", "Notion":"doc.text.fill", "Canva":"paintbrush.fill",
            "Adobe Photoshop":"photo.fill", "Adobe Lightroom":"camera.fill", "Todoist":"checkmark.circle.fill",
            "Duolingo":"text.bubble.fill", "Audible":"headphones", "Apple News+":"newspaper.fill",
            "Strava":"bicycle", "Apple Fitness+":"heart.circle.fill", "1Password":"key.fill",
            "Apple One":"square.stack.fill", "Amazon Prime":"shippingbox.fill", "Uber One":"car.fill"
        ]
        func group(_ category: SubscriptionCategory, _ symbol: String,
                   _ entries: [(String, String, String, String)]) {
            for (name, site, aliases, settings) in entries {
                records.append(ServiceRecord(name: name, aliases: aliases.split(separator: "|").map(String.init),
                                             category: category, symbol: glyphs[name] ?? symbol, website: "https://" + site,
                                             managementURL: settings.isEmpty ? "" : "https://" + settings))
            }
        }
        group(.entertainment, "play.rectangle.fill", [
            ("Netflix", "www.netflix.com", "奈飞|网飞|網飛|ネトフリ|넷플릭스", "www.netflix.com/account"),
            ("Disney+", "www.disneyplus.com", "Disney Plus|Disney +|迪士尼+|디즈니플러스", "www.disneyplus.com/account"),
            ("Apple TV+", "tv.apple.com", "Apple TV Plus|Apple TV +|Apple TV", "tv.apple.com/settings"),
            ("YouTube Premium", "www.youtube.com/premium", "YouTube Red|YouTubePremium|유튜브 프리미엄", "www.youtube.com/paid_memberships"),
            ("Prime Video", "www.primevideo.com", "Amazon Video|Amazon Prime Video", "www.primevideo.com/settings"),
            ("HBO Max", "www.hbomax.com", "HBOMax", ""),
            ("Hulu", "www.hulu.com", "", "secure.hulu.com/account"),
            ("Paramount+", "www.paramountplus.com", "Paramount Plus", "www.paramountplus.com/account/"),
            ("Peacock", "www.peacocktv.com", "", "www.peacocktv.com/account"),
            ("Crunchyroll", "www.crunchyroll.com", "", ""),
            ("Twitch", "www.twitch.tv", "", "www.twitch.tv/subscriptions"),
            ("MUBI", "mubi.com", "", ""),
            ("Viu", "www.viu.com", "", ""),
            ("腾讯视频", "v.qq.com", "Tencent Video|騰訊視頻", ""),
            ("WeTV", "wetv.vip", "", ""),
            ("爱奇艺", "www.iqiyi.com", "iQIYI|愛奇藝", ""),
            ("优酷", "www.youku.com", "Youku|優酷", ""),
            ("哔哩哔哩大会员", "www.bilibili.com", "bilibili|哔哩哔哩|嗶哩嗶哩|B站大会员", ""),
            ("芒果 TV", "www.mgtv.com", "Mango TV|芒果TV|MGTV", ""),
            ("U-NEXT", "video.unext.jp", "ユーネクスト", ""),
            ("ABEMA", "abema.tv", "", ""),
            ("WATCHA", "watcha.com", "왓챠", ""),
            ("JioHotstar", "www.hotstar.com", "Hotstar", "")
        ])
        group(.entertainment, "music.note", [
            ("Apple Music", "music.apple.com", "AppleMusic|苹果音乐|蘋果音樂|アップルミュージック", "music.apple.com/account/settings"),
            ("Spotify", "www.spotify.com", "스포티파이", "www.spotify.com/account/"),
            ("YouTube Music", "music.youtube.com", "", "www.youtube.com/paid_memberships"),
            ("Amazon Music", "music.amazon.com", "", "www.amazon.com/music/settings"),
            ("TIDAL", "tidal.com", "", "account.tidal.com"),
            ("Deezer", "www.deezer.com", "", ""),
            ("SoundCloud", "soundcloud.com", "Sound Cloud", "soundcloud.com/you/subscriptions"),
            ("Qobuz", "www.qobuz.com", "", ""),
            ("QQ 音乐", "y.qq.com", "QQ Music|QQ音乐|QQ音樂|绿钻豪华版", ""),
            ("网易云音乐", "music.163.com", "NetEase Cloud Music|網易雲音樂|黑胶VIP", ""),
            ("酷狗音乐", "www.kugou.com", "KuGou Music|酷狗音樂", ""),
            ("KKBOX", "www.kkbox.com", "", ""),
            ("LINE MUSIC", "music.line.me", "", "")
        ])
        group(.entertainment, "gamecontroller.fill", [
            ("Apple Arcade", "www.apple.com/apple-arcade/", "", "apps.apple.com/account/subscriptions"),
            ("Xbox Game Pass", "www.xbox.com/xbox-game-pass", "Game Pass Ultimate|PC Game Pass", "account.microsoft.com/services"),
            ("PlayStation Plus", "www.playstation.com/ps-plus/", "PS Plus", ""),
            ("Nintendo Switch Online", "www.nintendo.com", "", "accounts.nintendo.com"),
            ("EA Play", "www.ea.com/ea-play", "", ""),
            ("Discord Nitro", "discord.com/nitro", "Discord", "")
        ])
        group(.storage, "icloud.fill", [
            ("iCloud+", "www.apple.com/icloud/", "iCloud Plus|iCloud|iCloud 云盘|iCloud 雲碟", ""),
            ("Google One", "one.google.com", "GoogleOne|Google Drive", "one.google.com/settings"),
            ("OneDrive", "onedrive.live.com", "One Drive", "account.microsoft.com/services"),
            ("Dropbox", "www.dropbox.com", "Drop Box", "www.dropbox.com/account/plan"),
            ("pCloud", "www.pcloud.com", "", ""),
            ("Proton Drive", "proton.me/drive", "", "account.proton.me"),
            ("百度网盘", "pan.baidu.com", "Baidu Netdisk|百度網盤|百度云盘", ""),
            ("夸克网盘", "pan.quark.cn", "Quark Drive|夸克網盤", ""),
            ("阿里云盘", "www.alipan.com", "Aliyun Drive|阿里雲盤|阿里云盘会员", "")
        ])
        group(.productivity, "sparkles", [
            ("ChatGPT Plus", "chatgpt.com", "ChatGPT|Chat GPT|ChatGPTPlus|Chat GPT Plus", ""),
            ("ChatGPT Pro", "chatgpt.com", "Chat GPT Pro", ""),
            ("Claude", "claude.ai", "Claude Pro|Claude Max|Anthropic Claude", "claude.ai/settings/billing"),
            ("Gemini", "gemini.google.com", "Gemini Advanced|Google AI Pro|Google AI Ultra", "one.google.com/settings"),
            ("GitHub Copilot", "github.com/features/copilot", "GithubCopilot", "github.com/settings/billing"),
            ("Perplexity", "www.perplexity.ai", "", ""),
            ("Midjourney", "www.midjourney.com", "", "www.midjourney.com/account"),
            ("Cursor Pro", "cursor.com", "Cursor AI", "cursor.com/dashboard"),
            ("Grok", "grok.com", "SuperGrok", ""),
            ("Microsoft Copilot", "copilot.microsoft.com", "", "account.microsoft.com/services")
        ])
        group(.productivity, "briefcase.fill", [
            ("Microsoft 365", "www.microsoft.com/microsoft-365", "Microsoft365|Office 365|微软 365|微軟 365", "account.microsoft.com/services"),
            ("Google Workspace", "workspace.google.com", "G Suite", "admin.google.com"),
            ("Notion", "www.notion.com", "", ""),
            ("Canva", "www.canva.com", "可画", ""),
            ("Adobe Creative Cloud", "www.adobe.com/creativecloud.html", "Adobe CC|Creative Cloud", "account.adobe.com/plans"),
            ("Adobe Photoshop", "www.adobe.com/products/photoshop.html", "Photoshop", "account.adobe.com/plans"),
            ("Adobe Lightroom", "www.adobe.com/products/photoshop-lightroom.html", "Lightroom", "account.adobe.com/plans"),
            ("Figma", "www.figma.com", "", ""),
            ("Evernote", "evernote.com", "", ""),
            ("Todoist", "todoist.com", "", ""),
            ("Slack", "slack.com", "", ""),
            ("Trello", "trello.com", "", ""),
            ("Zoom Workplace", "www.zoom.com", "Zoom Pro", ""),
            ("Obsidian Sync", "obsidian.md/sync", "", ""),
            ("CapCut", "www.capcut.com", "", ""),
            ("剪映", "www.jianying.com", "", ""),
            ("WPS Office", "www.wps.com", "WPS会员|WPS 会员", "")
        ])
        group(.education, "book.fill", [
            ("Duolingo", "www.duolingo.com", "多邻国|多鄰國|デュオリンゴ", ""),
            ("Coursera", "www.coursera.org", "", "www.coursera.org/my-purchases"),
            ("MasterClass", "www.masterclass.com", "", ""),
            ("Skillshare", "www.skillshare.com", "", ""),
            ("Babbel", "www.babbel.com", "", ""),
            ("Audible", "www.audible.com", "", "www.audible.com/account/overview"),
            ("Kindle Unlimited", "www.amazon.com/kindle-dbs/hz/subscribe/ku", "", ""),
            ("Apple News+", "www.apple.com/apple-news/", "Apple News Plus", "apps.apple.com/account/subscriptions"),
            ("The New York Times", "www.nytimes.com", "NYTimes|New York Times|纽约时报|紐約時報", "myaccount.nytimes.com"),
            ("The Economist", "www.economist.com", "经济学人|經濟學人", ""),
            ("微信读书", "weread.qq.com", "微信讀書|WeRead", ""),
            ("得到", "www.dedao.cn", "得到听书|得到会员", ""),
            ("喜马拉雅", "www.ximalaya.com", "喜馬拉雅|Ximalaya", "")
        ])
        group(.health, "heart.fill", [
            ("Apple Fitness+", "www.apple.com/apple-fitness-plus/", "Apple Fitness Plus", "apps.apple.com/account/subscriptions"),
            ("Strava", "www.strava.com", "", "www.strava.com/settings/subscription"),
            ("Headspace", "www.headspace.com", "", ""),
            ("Calm", "www.calm.com", "", ""),
            ("Fitbit Premium", "www.fitbit.com", "", ""),
            ("Keep 会员", "www.gotokeep.com", "Keep会员|Keep Premium", ""),
            ("Peloton", "www.onepeloton.com", "", ""),
            ("MyFitnessPal", "www.myfitnesspal.com", "", "")
        ])
        group(.utilities, "lock.shield.fill", [
            ("1Password", "1password.com", "1 Password", "my.1password.com"),
            ("Bitwarden", "bitwarden.com", "", "vault.bitwarden.com"),
            ("NordVPN", "nordvpn.com", "Nord VPN", "my.nordaccount.com"),
            ("ExpressVPN", "www.expressvpn.com", "Express VPN", ""),
            ("Proton VPN", "protonvpn.com", "ProtonVPN", "account.proton.me"),
            ("Surfshark", "surfshark.com", "", "")
        ])
        group(.utilities, "bolt.fill", [
            ("Apple One", "www.apple.com/apple-one/", "", "apps.apple.com/account/subscriptions"),
            ("Amazon Prime", "www.amazon.com/prime", "亚马逊 Prime|亞馬遜 Prime", "www.amazon.com/primecentral"),
            ("Uber One", "www.uber.com", "", ""),
            ("DashPass", "www.doordash.com", "", ""),
            ("Walmart+", "www.walmart.com/plus", "Walmart Plus", ""),
            ("Instacart+", "www.instacart.com", "Instacart Plus", ""),
            ("京东 PLUS", "plus.jd.com", "京东PLUS|京東PLUS|JD Plus", ""),
            ("淘宝 88VIP", "www.taobao.com", "88VIP|淘寶88VIP", ""),
            ("LinkedIn Premium", "www.linkedin.com", "", ""),
            ("Telegram Premium", "telegram.org", "", ""),
            ("X Premium", "x.com", "Twitter Blue", ""),
            ("Reddit Premium", "www.reddit.com/premium", "", "www.reddit.com/settings")
        ])
        return records
    }()

    fileprivate static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static let lookup: [(String, ServiceRecord)] = {
        all.flatMap { service in
            ([service.name] + service.aliases).map { (normalize($0), service) }
        }.sorted { $0.0.count > $1.0.count }
    }()

    /// Prefer the most specific product. A Latin alias must not occur inside a
    /// longer word (e.g. “uncalmed”), but can sit alongside Chinese plan text.
    static func match(_ text: String) -> ServiceRecord? {
        let value = normalize(text)
        func isWord(_ char: Character) -> Bool {
            char.isASCII && (char.isLetter || char.isNumber)
        }
        for (alias, service) in lookup {
            guard let range = value.range(of: alias) else { continue }
            if range.lowerBound > value.startIndex, alias.first.map(isWord) == true,
               isWord(value[value.index(before: range.lowerBound)]) { continue }
            if range.upperBound < value.endIndex, alias.last.map(isWord) == true, isWord(value[range.upperBound]) { continue }
            return service
        }
        return nil
    }
}

/// An unconfirmed guess. Missing fields remain visible in review. Only the
/// normal subscription editor is allowed to turn a draft into a saved record.
struct ServiceDraft: Identifiable {
    let id = UUID()
    let service: ServiceRecord?
    let name: String
    let price: Decimal?
    var currency: String?
    let requiresCurrencyChoice: Bool
    let firstCharge: Date?
    let cycle: BillingCycle?

    init(service: ServiceRecord?, name: String = "", price: Decimal? = nil, currency: String? = nil,
         firstCharge: Date? = nil, cycle: BillingCycle? = nil, requiresCurrencyChoice: Bool = false) {
        self.service = service
        self.name = service?.displayName ?? name
        self.price = price
        self.currency = currency
        self.requiresCurrencyChoice = requiresCurrencyChoice
        self.firstCharge = firstCharge
        self.cycle = cycle
    }

    var subscription: Subscription {
        let fallback = Locale.current.currencyCode.flatMap { LedgerValidation.currencyCodes.contains($0) ? $0 : nil }
        return Subscription(name: name, amount: price ?? 0, currencyCode: currency ?? fallback ?? "USD",
                            category: service?.category ?? .other, cycle: cycle ?? .monthly,
                            renewalDate: firstCharge ?? Date(), managementURL: service?.managementURL ?? "")
    }
}

/// Converts recognized lines into suggestions, without storing the source
/// text, payment credentials or any hyperlinks printed on the document.
enum ServiceReceipt {
    private struct Quote: Equatable {
        let value: Decimal
        let code: String
        let ambiguous: Bool
    }

    private static let money = try! NSRegularExpression(pattern:
        #"(?ix)(?<![a-z0-9-])(us\$|hk\$|nt\$|nz\$|ca\$|au\$|s\$|r\$|a\$|c\$|cn¥|jp¥|rp|[a-z]{3}|[$₹₩¥€£₽₺₫฿₱₴₪])\s*([0-9]+(?:[.,][0-9]+)*)(?![0-9])|(?<![-0-9.,])([0-9]+(?:[.,][0-9]+)*)\s*(元|圆|円|원|[a-z]{3}|[$₹₩¥€£₽₺₫฿₱₴₪])(?![a-z])"#)
    private static let dates = try! NSRegularExpression(pattern:
        #"(?<!\d)(\d{4}|\d{1,2})\s*[./年년-]\s*(\d{1,2})\s*[./月월-]\s*(\d{4}|\d{1,2})(?!\d)"#)
    private static let namedDates = try! NSRegularExpression(pattern:
        #"(?i)(?<!\d)(?:(\d{1,2})\s+(?:de\s+)?(\p{L}{3,15})\.?|(\p{L}{3,15})\.?\s+(\d{1,2})),?\s+(?:de\s+)?(\d{4})(?!\d)"#)
    private static let whitespaceGroups = try! NSRegularExpression(pattern: #"(?<=\d) (?=\d{3}(?:$|[., ]))"#)
    private static let cyclePatterns: [(BillingCycle, NSRegularExpression)] = [
        (.biweekly, #"biweekly|fortnightly|every 2 weeks?|每两周|每兩週|每2周|每 2 周"#),
        (.semiannual, #"semi.?annual|every (?:6|six) months?|halbjahr|semestral|每半年|半年付|每6个月|每6個月|6か月|6개월"#),
        (.quarterly, #"quarter|every (?:3|three) months?|trimestr|vierteljahr|季度|每季|季付|每3个月|每3個月|3か月|3개월"#),
        (.yearly, #"\byears?\b|yearly|annual|anual|jahr|annuel|an(?:o|nee)\b|/yr\b|per tahun|سنو|سنة|वार्षिक|ежегод|в год|每年|包年|年付|年間|年額|연간|매년|/年"#),
        (.monthly, #"\bmonths?\b|monthly|mensual|mensuel|mensal|monat|/mo\b|bulan|شهر|मासिक|месяц|每月|包月|月付|月間|月額|월간|매월|/月"#),
        (.weekly, #"\bweeks?\b|weekly|seman|semaine|woche|/wk\b|minggu|أسبوع|साप्ताहिक|недел|每周|每週|周付|週付|毎週|매주|/周|/週"#),
        (.once, #"one[- ]time|one[- ]off|lifetime|一次性|终身|終身"#)
    ].map { (cycle, pattern) in (cycle, try! NSRegularExpression(pattern: pattern)) }

    private static let symbols = [
        "US$":"USD", "HK$":"HKD", "NT$":"TWD", "NZ$":"NZD", "CA$":"CAD", "C$":"CAD",
        "AU$":"AUD", "A$":"AUD", "S$":"SGD", "R$":"BRL", "CN¥":"CNY", "RMB":"CNY",
        "JP¥":"JPY", "RP":"IDR", "NTD":"TWD",
        "₹":"INR", "₩":"KRW", "元":"CNY", "圆":"CNY", "円":"JPY", "원":"KRW", "€":"EUR",
        "£":"GBP", "₽":"RUB", "₺":"TRY", "₫":"VND", "฿":"THB", "₱":"PHP", "₴":"UAH", "₪":"ILS"
    ]
    private static let renewalWords = [
        "renew", "next billing", "next charge", "next payment", "due date", "续费", "續費", "续订", "續訂", "下次", "扣费日",
        "扣款日", "更新日", "次回", "갱신", "다음 결제", "renueva", "renouvel", "verlanger", "renova", "perpanjang",
        "تجديد", "продлен", "नवीनीकरण"
    ]

    private static func recognizedAmount(_ raw: String, code: String) -> Decimal? {
        let parts = raw.split(whereSeparator: { $0 == "," || $0 == "." })
        guard let major = parts.first, let minor = parts.last, raw.count < 22 else { return nil }
        let digits: String
        if parts.count == 1 {
            digits = raw
        } else {
            let marks = raw.filter { $0 == "." || $0 == "," }
            // A single group of three is a thousands group except in currencies
            // that use three decimal places.
            let thousand = minor.count == 3 && !["BHD","KWD","OMR","JOD","TND","IQD","LYD"].contains(code)
            if thousand {
                guard major.count <= 3, parts.dropFirst().allSatisfy({ $0.count == 3 }),
                      Set(marks).count == 1 else { return nil }
                digits = parts.joined()
            } else {
                guard minor.count <= 4 else { return nil }
                if parts.count > 2 {
                    guard major.count <= 3, marks.first != marks.last, Set(marks.dropLast()).count == 1,
                          parts.dropFirst().dropLast().allSatisfy({ $0.count == 3 }) else { return nil }
                }
                digits = parts.dropLast().joined() + "." + minor
            }
        }
        return LedgerValidation.parseAmount(digits, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func quote(in rows: [String], locale: Locale) -> Quote? {
        var best: Quote?
        var priority = -1
        let dollars = ["AUD","CAD","HKD","NZD","SGD","TWD","USD","MXN"]
        let local = locale.currencyCode ?? ""
        for row in rows {
            let value = whitespaceGroups.stringByReplacingMatches(in: row, range: NSRange(row.startIndex..., in: row), withTemplate: "")
            if ["discount", "tax", "subtotal", "refund", "credit", "折扣", "优惠", "退款", "稅", "税费"].contains(where: value.contains) { continue }
            let rank = renewalWords.contains(where: value.contains) ? 3 :
                (["total", "合计", "实付", "實付", "应付"].contains(where: value.contains) ? 2 : 1)
            guard rank >= priority else { continue }
            for match in money.matches(in: value, range: NSRange(value.startIndex..., in: value)) {
                let prefix = match.range(at: 1).location != NSNotFound
                let string = value as NSString
                let sign = string.substring(with: match.range(at: prefix ? 1 : 4)).uppercased()
                let raw = string.substring(with: match.range(at: prefix ? 2 : 3))
                let code: String
                switch sign {
                case "$": code = dollars.contains(local) ? local : "USD"
                case "¥": code = local == "JPY" ? "JPY" : "CNY"
                case "元": code = local == "TWD" ? "TWD" : "CNY"
                default: code = symbols[sign] ?? sign
                }
                guard LedgerValidation.currencyCodes.contains(code),
                      let value = recognizedAmount(raw, code: code) else { continue }
                let quote = Quote(value: value, code: code, ambiguous: ["$", "¥", "元"].contains(sign))
                if rank > priority {
                    priority = rank
                    best = quote
                } else if quote != best {
                    // Conflicting equally probable amounts require manual entry.
                    best = nil
                }
            }
        }
        return best
    }

    private static func date(in rows: [String], locale: Locale, calendar: Calendar) -> Date? {
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date? {
            guard (1900...9999).contains(y),
                  let noon = calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12)) else { return nil }
            let fields = calendar.dateComponents([.year, .month, .day], from: noon)
            guard fields.year == y && fields.month == m && fields.day == d else { return nil }
            return calendar.startOfDay(for: noon)
        }
        let monthFirst = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: locale)?.first == "M"
        var result: Date?
        for (index, row) in rows.enumerated() {
            let previous = index > 0 ? rows[index - 1] : ""
            guard renewalWords.contains(where: row.contains) ||
                  (renewalWords.contains(where: previous.contains) && !previous.contains(where: \.isNumber)) else { continue }
            let range = NSRange(row.startIndex..., in: row)
            let string = row as NSString
            var candidate: Date?
            if let hit = dates.firstMatch(in: row, range: range) {
                let fields = (1...3).map { Int(string.substring(with: hit.range(at: $0))) ?? 0 }
                let a = fields[0], b = fields[1], c = fields[2]
                if a >= 1900 {
                    candidate = day(a,b,c)
                } else if a > 12 || (b <= 12 && !monthFirst) {
                    candidate = day(c,b,a)
                } else {
                    candidate = day(c,a,b)
                }
            } else if let hit = namedDates.firstMatch(in: row, range: range) {
                let leadingDay = hit.range(at: 1).location != NSNotFound
                let name = string.substring(with: hit.range(at: leadingDay ? 2 : 3))
                let number = Int(string.substring(with: hit.range(at: leadingDay ? 1 : 4))) ?? 0
                let year = Int(string.substring(with: hit.range(at: 5))) ?? 0
                for source in [locale, Locale(identifier: "en_US_POSIX")] {
                    let formatter = DateFormatter()
                    formatter.locale = source
                    formatter.calendar = Calendar(identifier: .gregorian)
                    let months: [String] = formatter.monthSymbols + formatter.shortMonthSymbols
                    if let i = months.firstIndex(where: { ServiceCatalog.normalize($0).trimmingCharacters(in: .punctuationCharacters) == name }) {
                        candidate = day(year, i % 12 + 1, number)
                        break
                    }
                }
            }
            if let candidate = candidate {
                if result != nil && result != candidate { return nil }
                result = candidate
            }
        }
        return result
    }

    private static func cycle(in text: String) -> BillingCycle? {
        let range = NSRange(text.startIndex..., in: text)
        return cyclePatterns.first { $0.1.firstMatch(in: text, range: range) != nil }?.0
    }

    private static func suggestedName(_ rows: [String]) -> String {
        for line in rows {
            let label = line.split(whereSeparator: { $0 == ":" || $0 == "：" })
            if label.count == 2,
               ["service","subscription","merchant","app","服务","服務","应用","應用","商户","商戶","订阅","訂閱","订阅名称","訂閱名稱"]
                .contains(ServiceCatalog.normalize(String(label[0]))) {
                let value = label[1].trimmingCharacters(in: .whitespaces)
                guard !value.isEmpty, value.count <= 60, !value.contains("@"), !value.contains("://"),
                      value.filter(\.isNumber).count <= 5 else { return "" }
                return value
            }
        }
        return ""
    }

    static func parse(_ text: String, locale: Locale = .current,
                      calendar: Calendar = LedgerCalendar.current) -> [ServiceDraft] {
        let source = text.prefix(32_768).split(whereSeparator: \.isNewline)
            .prefix(300).map { String($0.prefix(250)) }
        var sections: [(service: ServiceRecord?, lines: [String])] = []
        var section: (service: ServiceRecord?, lines: [String]) = (nil, [])
        for row in source {
            if let service = ServiceCatalog.match(row) {
                let separatePlan = section.service?.id == service.id &&
                    !renewalWords.contains(where: ServiceCatalog.normalize(row).contains) &&
                    section.lines.contains { money.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
                if section.service != nil && (section.service?.id != service.id || separatePlan) {
                    sections.append(section)
                    section = (nil, [])
                }
                section.service = service
            }
            section.lines.append(row)
        }
        sections.append(section)
        return sections.compactMap { item in
            let rows = item.lines.map { row -> String in
                var value = ""
                for c in ServiceCatalog.normalize(row) {
                    if let number = c.wholeNumberValue, c.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains) {
                        value += String(number)
                    } else if c == "٫" { value += "." }
                    else if c == "٬" { value += "," }
                    else if !["\u{200E}", "\u{200F}", "\u{061C}"].contains(c) { value.append(c) }
                }
                return value
            }
            let price = quote(in: rows, locale: locale)
            let name = suggestedName(item.lines)
            guard item.service != nil || price != nil || !name.isEmpty else { return nil }
            return ServiceDraft(service: item.service, name: name, price: price?.value, currency: price?.code,
                                firstCharge: date(in: rows, locale: locale, calendar: calendar),
                                cycle: cycle(in: rows.joined(separator: "\n")),
                                requiresCurrencyChoice: price?.ambiguous ?? true)
        }
    }
}
