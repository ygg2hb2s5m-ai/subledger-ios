import SwiftUI

private extension SubscriptionAdvisor.Focus {
    var title: String {
        switch self {
        case .review: return featureText("To review", "值得关注")
        case .trials: return featureText("Trials", "试用")
        case .overlaps: return featureText("Overlap", "服务重叠")
        case .prices: return featureText("Price alerts", "调价提醒")
        case .followUps: return featureText("Follow-ups", "取消跟进")
        case .all: return featureText("All plans", "全部订阅")
        }
    }
}

private extension SubscriptionAdvisor.Match {
    var title: String {
        switch self {
        case .family: return featureText("Check family coverage", "核对家庭套餐覆盖范围")
        case .sameService: return featureText("Same service", "同一服务")
        case .bundle: return featureText("Possibly included in a bundle", "可能已包含在组合套餐中")
        case .similar: return featureText("Similar features", "功能相近")
        }
    }
}

private extension SubscriptionAdvice.Usage {
    var title: String {
        switch self {
        case .often: return featureText("Often", "经常使用")
        case .occasionally: return featureText("Sometimes", "偶尔使用")
        case .rarely: return featureText("Rarely", "很少使用")
        case .unused: return featureText("Never", "没有使用")
        }
    }
}

private func advisorAmount(_ amount: Decimal, _ code: String) -> String {
    LedgerFormatting.amount(amount, currencyCode: code)
}

private func advisorDate(_ date: Date) -> String { LedgerLocalization.date(date) }

private func trialLabel(_ trial: SubscriptionAdvisor.Trial) -> String {
    if trial.daysLeft == 0 { return featureText("Trial ends today", "试用今天结束") }
    return LedgerLocalization.format("%@ · 剩余 %lld 天", LedgerLocalization.text("免费试用"), trial.daysLeft)
}

private extension SubscriptionAdvisor.Item {
    func caption(for focus: SubscriptionAdvisor.Focus) -> String {
        if focus == .prices, let rise = rise { return increaseLabel(rise) }
        if focus == .trials, let trial = trial { return trialLabel(trial) }
        if focus == .overlaps, let related = overlap.first { return related.kind.title + " · " + related.name }
        if pending {
            return featureText("Verify cancellation", "核实停订") + (followUp.map { " · " + advisorDate($0) } ?? "")
        }
        if let trial = trial { return trialLabel(trial) }
        if let rise = rise { return increaseLabel(rise) }
        if underused { return featureText("Low recent use", "近期很少使用") }
        if let related = overlap.first { return related.kind.title + " · " + related.name }
        return plan.planName ?? plan.billingCycleTitle
    }

    private func increaseLabel(_ value: SubscriptionAdvisor.Rise) -> String {
        featureText("Possible increase", "疑似涨价") + " · +" + advisorAmount(value.to - value.from, plan.currencyCode)
    }
}

private final class AdvisorResults: ObservableObject {
    @Published var rows: [SubscriptionAdvisor.Item]?
    private let queue = DispatchQueue(label: "app.orbidue.advisor", qos: .userInitiated)
    private var revision = 0

    func reload(_ snapshot: LedgerSnapshot) {
        revision &+= 1
        let expected = revision
        queue.async { [weak self] in
            let results = SubscriptionAdvisor.review(snapshot)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.revision == expected else { return }
                self.rows = results
            }
        }
    }
}

struct AdvisorView: View {
    @ObservedObject var store: LedgerStore
    @StateObject private var results = AdvisorResults()
    @State private var filter: SubscriptionAdvisor.Focus
    @Environment(\.presentationMode) private var presentation
    @Environment(\.sizeCategory) private var size

    init(store: LedgerStore, filter: SubscriptionAdvisor.Focus = .review) {
        self.store = store
        _filter = State(initialValue: filter)
    }

    var body: some View {
        LedgerSheetNavigation {
            Group {
                if let rows = results.rows {
                    list(rows)
                        #if DEBUG
                        .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--advisor-smoke")) {
                            guard !rows.isEmpty else { return }
                            LedgerSimulatorSmoke.mark("advisor")
                        }
                        #endif
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(LedgerPalette.canvas.ignoresSafeArea())
            .navigationTitle(featureText("Subscription checkup", "订阅体检"))
            .ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { presentation.wrappedValue.dismiss() }
                }
            }
        }
        .accentColor(LedgerPalette.accent)
        .onReceive(store.$snapshot) { snapshot in results.reload(snapshot) }
        .onReceive(LedgerPlatform.dateChanges) { _ in results.reload(store.snapshot) }
    }

    private func list(_ rows: [SubscriptionAdvisor.Item]) -> some View {
        let shown = rows.filter { $0.belongs(to: filter) }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                summary(rows)
                filters(rows).padding(.vertical, 3)
                if shown.isEmpty {
                    empty(rows)
                }
                ForEach(shown) { item in
                    NavigationLink(destination: AdvisorDetail(store: store, item: item)) {
                        row(item)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                if !shown.isEmpty {
                    Text(featureText("Select a plan to review usage or check how to cancel. Estimates exclude payments already linked to bills.",
                                     "点开订阅可记录使用频率或查看取消方式。估算会扣除已关联到账单的付款。"))
                        .font(.footnote).foregroundColor(LedgerPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16).frame(maxWidth: 556).frame(maxWidth: .infinity)
        }
    }

    private func summary(_ rows: [SubscriptionAdvisor.Item]) -> some View {
        let priority = rows.first(where: \.needsReview)
        return VStack(alignment: .leading, spacing: 10) {
            Label(featureText("Next decision", "接下来值得留意"), systemImage: "sparkles")
                .font(.subheadline.weight(.medium)).foregroundColor(LedgerPalette.rgb(0xFFE1A9))
            if let item = priority {
                NavigationLink(destination: AdvisorDetail(store: store, item: item)) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.plan.name).font(.title2.weight(.bold))
                        Text(item.caption(for: .review)).font(.subheadline)
                        if let first = item.savings.first {
                            Text(featureText("Next unpaid charge", "下笔待付") + " · " + advisorDate(first.firstChargeDate))
                                .font(.footnote).foregroundColor(.white.opacity(0.8))
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
            } else {
                Text(featureText("Nothing urgent", "暂无紧急事项")).font(.title2.weight(.bold))
                Text(featureText("Record how often you use each plan to find possible savings.",
                                 "记录每项订阅的使用频率，发现可以节省的支出。"))
                    .font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .foregroundColor(.white)
        .background(
            ZStack(alignment: .topTrailing) {
                LinearGradient(gradient: Gradient(colors: [LedgerPalette.rgb(0x283764), LedgerPalette.rgb(0x13162B)]),
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                ZStack {
                    ForEach(0..<4, id: \.self) { index in
                        Circle().stroke(Color.white.opacity(0.13), lineWidth: 0.8)
                            .frame(width: CGFloat(60 + index * 36), height: CGFloat(60 + index * 36))
                    }
                    Circle().fill(LedgerPalette.rgb(0xFFE1A9)).frame(width: 6, height: 6)
                        .shadow(color: .orange, radius: 8).offset(x: -37, y: 31)
                }
                .frame(width: 30, height: 30)
            }.accessibilityHidden(true)
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func filters(_ rows: [SubscriptionAdvisor.Item]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(SubscriptionAdvisor.Focus.allCases) { choice in
                    let selected = choice == filter
                    let count = rows.filter { $0.belongs(to: choice) }.count
                    Button {
                        filter = choice
                    } label: {
                        Text(choice.title + "  " + String(count))
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(selected ? LedgerPalette.heroForeground : LedgerPalette.ink)
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .frame(minHeight: 44)
                            .background(Capsule().fill(selected ? LedgerPalette.heroBackground : LedgerPalette.panel))
                    }
                    .buttonStyle(PlainButtonStyle())
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func row(_ item: SubscriptionAdvisor.Item) -> some View {
        HStack(spacing: 12) {
            if !size.isAccessibilityCategory {
                Image(systemName: item.service?.symbol ?? item.plan.category.symbol)
                    .font(.headline).foregroundColor(LedgerPalette.accent)
                    .frame(width: 38, height: 38).background(Circle().fill(LedgerPalette.accentFill))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(item.plan.name).font(.headline).foregroundColor(LedgerPalette.ink)
                Text(item.caption(for: filter)).font(.subheadline)
                    .foregroundColor(item.underused || item.pending || item.rise != nil ? LedgerPalette.warning : LedgerPalette.muted)
                if let first = item.savings.first, item.underused || filter == .all || filter == .overlaps {
                    Text(featureText("12 months", "未来 12 个月") + " · " + advisorAmount(first.nextTwelveMonths, first.currencyCode)
                         + (item.savings.count > 1 ? " +" : ""))
                        .font(.footnote.weight(.medium)).foregroundColor(LedgerPalette.accent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundColor(LedgerPalette.muted)
                .accessibilityHidden(true)
        }
        .padding(16)
        .background(LedgerPalette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func empty(_ rows: [SubscriptionAdvisor.Item]) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle").font(.title2)
            Text(rows.isEmpty ? featureText("Add a recurring subscription to get started.", "先添加一项自动续费订阅。")
                 : featureText("No matching plans right now.", "目前没有符合条件的订阅。"))
                .font(.subheadline).multilineTextAlignment(.center)
            if !rows.isEmpty && filter != .all {
                Button(featureText("Review all plans", "查看全部订阅")) { filter = .all }
                    .frame(minHeight: 44)
            }
        }
        .foregroundColor(LedgerPalette.muted)
        .padding(.vertical, 20).frame(maxWidth: .infinity)
    }
}

private struct AdvisorDetail: View {
    @ObservedObject var store: LedgerStore
    let item: SubscriptionAdvisor.Item
    @Environment(\.presentationMode) private var presentation
    @Environment(\.sizeCategory) private var size
    @State private var usage: SubscriptionAdvice.Usage?
    @State private var followUp: Date
    @State private var ends: Date
    @State private var scheduling = false
    @State private var alert: Prompt?

    private enum Prompt: Identifiable {
        case confirmEnd, problem(String)
        var id: Int {
            switch self {
            case .confirmEnd: return 1
            case .problem: return 2
            }
        }
    }

    init(store: LedgerStore, item: SubscriptionAdvisor.Item) {
        self.store = store
        self.item = item
        let cal = LedgerCalendar.current
        let today = cal.startOfDay(for: Date())
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today) ?? today
        let next = item.plan.nextRenewal(on: today, calendar: cal)
        let review = item.trial?.decideBy ?? min(tomorrow, next ?? tomorrow)
        _usage = State(initialValue: item.plan.advisory?.usage)
        _followUp = State(initialValue: max(today, item.followUp ?? review))
        _ends = State(initialValue: item.plan.lifecycle?.endsOn ?? next ?? today)
    }

    var body: some View {
        Form {
            if let trial = item.trial { trialSection(trial) }
            if let rise = item.rise { priceSection(rise) }
            if !item.overlap.isEmpty { overlapSection }
            savingsSection
            usageSection
            if !item.plan.renewalMode.stopsRepeating {
                providerSection
                followUpSection
                if item.pending { verificationSection }
            }
        }
        .navigationTitle(item.plan.name)
        .ledgerInlineTitle()
        .alert(item: $alert, content: prompt)
        .sheet(isPresented: $scheduling, onDismiss: {
            if store.snapshot.subscriptions.first(where: { $0.id == item.id })?.priceChanges != item.plan.priceChanges {
                presentation.wrappedValue.dismiss()
            }
        }) {
            if let rise = item.rise, let changes = rise.proposal(for: item.plan) {
                AdvisorPriceEditor(store: store, plan: item.plan, rise: rise, changes: changes)
            }
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        Group {
            if size.isAccessibilityCategory {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline).foregroundColor(.secondary)
                    Text(value).font(.body.weight(.medium))
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(title).font(.subheadline).foregroundColor(.secondary)
                    Spacer(minLength: 0)
                    Text(value).font(.body.weight(.medium)).multilineTextAlignment(.trailing)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func trialSection(_ trial: SubscriptionAdvisor.Trial) -> some View {
        Section(header: Text(trialLabel(trial)), footer: Text(featureText(
            "Review two days early when possible. The provider sets the cancellation deadline.",
            "建议尽量提前两天核对。实际取消期限以服务商规定为准。"))) {
            fact(LedgerLocalization.text("试用结束日期"), advisorDate(trial.end))
            fact(featureText("Review by", "建议核对日"), advisorDate(trial.decideBy))
            if let balance = trial.balance {
                fact(featureText("Next balance after trial", "试用后下笔待付"), advisorAmount(balance.amount, balance.currencyCode))
                fact(LedgerLocalization.text("扣费日期"), advisorDate(balance.date))
            } else {
                fact(LedgerLocalization.text("续费方式"), item.plan.renewalMode.title)
            }
        }
    }

    private func priceSection(_ rise: SubscriptionAdvisor.Rise) -> some View {
        let unit = item.plan.currencyCode
        let percent = NumberFormatter()
        percent.locale = LedgerLocalization.locale
        percent.numberStyle = .percent
        percent.maximumFractionDigits = 1
        let rate = percent.string(from: NSDecimalNumber(decimal: (rise.to - rise.from) / rise.from))
        let difference = "+" + advisorAmount(rise.to - rise.from, unit) + (rate.map { "  ·  +" + $0 } ?? "")
        return Section(header: Text(featureText("Possible increase", "疑似涨价")), footer: Text(featureText(
            "Taxes and one-time fees can change a bill. Check the provider’s price before adjusting future renewals.",
            "税费和一次性费用也可能导致金额变化。请先核对商家价格，再调整后续账单。"))) {
            fact(LedgerLocalization.text("账单日期"), advisorDate(rise.bill))
            fact(featureText("Plan price", "计划价格"), advisorAmount(rise.from, unit))
            fact(rise.isQuote ? featureText("Bill quote", "账单报价") : featureText("Payment", "实际付款"), advisorAmount(rise.to, unit))
            fact(featureText("Difference", "差额"), difference)
            if let effective = rise.nextChange.effectiveOn.date(in: LedgerCalendar.current) {
                fact(featureText("Proposed start", "建议生效日"), advisorDate(effective))
            }
            fact(featureText("Added cost over 12 months from then", "自生效日起 12 个月多支出"),
                 "+" + advisorAmount(rise.addedCost, unit))
            Button { scheduling = true } label: {
                Label(featureText("Review price change", "预览调价计划"), systemImage: "calendar.badge.plus")
            }
        }
    }

    private var overlapSection: some View {
        Section(header: Text(featureText("Possible overlap", "可能重叠的订阅")), footer: Text(featureText(
            "Compare accounts and included features. Separate subscriptions may still be useful.",
            "请核对账号和套餐权益。功能相近的服务也可能各有用途。"))) {
            ForEach(item.overlap) { related in
                let name = related.name + (related.planName.map { " · " + $0 } ?? "")
                fact(related.kind.title, name)
            }
        }
    }

    private var savingsSection: some View {
        Section(header: Text(featureText("If you stop renewing", "如果不再续订")), footer: Text(featureText(
            "Unpaid amounts in the next 12 months, before cancellation fees. Actual savings depend on the provider.",
            "按未来 12 个月的待付金额估算，未扣除可能的解约费用。实际节省以商家条款为准。"))) {
            if item.underused {
                Label(featureText("Rarely used. Consider pausing or switching plans.", "近期使用较少，可以考虑暂停或降级。"),
                      systemImage: "lightbulb").foregroundColor(LedgerPalette.warning)
            }
            if item.savings.isEmpty {
                Text(featureText("No unpaid renewals in this period.", "此期间没有待付续费。"))
                    .foregroundColor(.secondary)
            }
            ForEach(item.savings) { option in
                fact(featureText("Potential savings", "预计节省") + " · " + option.currencyCode,
                     advisorAmount(option.nextTwelveMonths, option.currencyCode))
                fact(featureText("Next unpaid charge", "下笔待付"), advisorDate(option.firstChargeDate))
            }
        }
    }

    private var usageSection: some View {
        Section(header: Text(featureText("Your usage", "使用情况")), footer: Text(featureText(
            "Only your answer is used. After 90 days, refresh it to keep getting low-use suggestions.",
            "仅使用你填写的频率，不读取系统使用记录。90 天后重新填写才会继续提示低频使用。"))) {
            Picker(featureText("How often?", "使用频率"), selection: $usage) {
                Text(featureText("Not specified", "未填写")).tag(Optional<SubscriptionAdvice.Usage>.none)
                ForEach(SubscriptionAdvice.Usage.allCases) { value in
                    Text(value.title).tag(Optional(value))
                }
            }
            if let last = item.plan.advisory?.usageRecorded?.date(in: LedgerCalendar.current) {
                fact(featureText("Recorded", "上次记录"), advisorDate(last))
            }
            Button(featureText("Save usage", "保存使用情况")) {
                save(SubscriptionAdvisor.recording(usage, for: item.plan, on: Date()))
            }
            .disabled(usage == nil && item.plan.advisory?.usage == nil)
        }
    }

    private var providerSection: some View {
        Section(header: Text(featureText("How to cancel", "如何取消")), footer: Text(featureText(
            "Orbidue cannot cancel a subscription. Save the provider’s confirmation and check the next statement.",
            "星回无法代为取消订阅。请保留商家确认信息，并核实下次账单。"))) {
            Text(featureText("Billed by Apple? Open Subscriptions, choose the plan and follow the cancellation steps.",
                             "若由 Apple 扣费，打开系统订阅页面，选择对应套餐并按指引取消。"))
                .font(.subheadline)
            if let apple = URL(string: "https://apps.apple.com/account/subscriptions") {
                Link(destination: apple) {
                    Label(featureText("Manage Apple subscriptions", "管理 Apple 订阅"), systemImage: "arrow.up.right.square")
                }
            }
            Text(featureText("Billed directly? Sign in to the provider’s account and look for billing or auto-renewal.",
                             "若由商家直接扣费，请登录商家账号，在账单或订阅设置中查找自动续费。"))
                .font(.subheadline)
            if let service = item.service {
                let url = service.managementURL.isEmpty ? service.website : service.managementURL
                if let official = LedgerValidation.parseManagementURL(url), official.host != "apps.apple.com" {
                    providerLink(official, title: service.name)
                }
            }
            if let url = LedgerValidation.parseManagementURL(item.plan.managementURL),
               url.absoluteString != item.service?.managementURL && url.absoluteString != item.service?.website {
                providerLink(url, title: featureText("Saved management link", "已保存的管理网址"))
            }
        }
    }

    private func providerLink(_ url: URL, title: String) -> some View {
        Link(destination: url) {
            Label(title + " · " + (url.host ?? ""), systemImage: "arrow.up.right.square")
                .multilineTextAlignment(.leading)
        }
    }

    private var followUpSection: some View {
        Section(header: Text(featureText("Verify cancellation", "核实停订")), footer: Text(featureText(
            "This leaves renewals in the forecast. Alerts require reminders on this plan and notification permission. Check here even if no alert arrives.",
            "登记跟进后仍保留续费预测。要收到提醒，需为本订阅开启提醒并允许系统通知。若未收到通知，请回到此处核实。"))) {
            if let follow = item.followUp {
                fact(featureText("Scheduled check", "已登记核对日"), advisorDate(follow))
            }
            DatePicker(featureText("Check on", "核对日期"), selection: $followUp,
                       in: LedgerCalendar.current.startOfDay(for: Date())..., displayedComponents: .date)
            Button(item.pending ? featureText("Update follow-up", "更新跟进日期") : featureText("Track cancellation", "登记待核实停订")) {
                save(SubscriptionAdvisor.recording(.followUp(followUp), for: item.plan))
            }
        }
    }

    private var verificationSection: some View {
        Section(header: Text(featureText("After checking with the provider", "与商家核实后")), footer: Text(featureText(
            "Enter the access end date from your provider. Existing payments and refunds will stay in the ledger.",
            "请填写服务商确认的权益结束日。已记录的付款与退款都会保留。"))) {
            DatePicker("权益结束日", selection: $ends, displayedComponents: .date)
            Button(featureText("Provider confirmed nonrenewal", "商家已确认不再续订")) { alert = .confirmEnd }
            Button(featureText("Keep this plan", "决定继续订阅")) {
                save(SubscriptionAdvisor.recording(.keep, for: item.plan))
            }
        }
    }

    private func save(_ plan: Subscription) {
        guard store.snapshot.subscriptions.first(where: { $0.id == plan.id }) == item.plan else {
            alert = .problem(featureText("This plan changed. Reopen it before saving.", "订阅已有变化，请重新打开后保存。"))
            return
        }
        do {
            try store.saveLifecycle(plan, nil)
            presentation.wrappedValue.dismiss()
        } catch { alert = .problem(error.localizedDescription) }
    }

    private func prompt(_ value: Prompt) -> Alert {
        switch value {
        case .confirmEnd:
            return Alert(title: Text("登记关闭自动续费？"),
                         message: Text(featureText("End date in this ledger", "账本中的权益结束日") + " · " + advisorDate(ends)),
                         primaryButton: .default(Text("确认登记")) {
                            save(SubscriptionAdvisor.recording(.confirmedEnd(ends), for: item.plan))
                         }, secondaryButton: .cancel(Text("返回编辑")))
        case .problem(let message):
            return Alert(title: Text("无法保存"), message: Text(message), dismissButton: .default(Text("知道了")))
        }
    }
}

private struct AdvisorPriceEditor: View {
    @ObservedObject var store: LedgerStore
    let plan: Subscription
    let rise: SubscriptionAdvisor.Rise
    @State private var changes: [LedgerPriceChange]
    private enum Prompt: Identifiable {
        case discard, failure(String)
        var id: Int {
            switch self {
            case .discard: return 0
            case .failure: return 1
            }
        }
    }
    private let initial: [LedgerPriceChange]
    @State private var prompt: Prompt?
    @Environment(\.presentationMode) private var presentation

    init(store: LedgerStore, plan: Subscription, rise: SubscriptionAdvisor.Rise, changes: [LedgerPriceChange]) {
        self.store = store
        self.plan = plan
        self.rise = rise
        initial = changes
        _changes = State(initialValue: changes)
    }

    var body: some View {
        LedgerSheetNavigation {
            PriceScheduleView(plan: plan, name: plan.name, changes: $changes)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") {
                            if changes != initial { prompt = .discard }
                            else { presentation.wrappedValue.dismiss() }
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存", action: save).disabled(changes == (plan.priceChanges ?? []))
                    }
                }
                .alert(item: $prompt) { issue in
                    switch issue {
                    case .discard:
                        return Alert(title: Text("放弃未保存的修改？"),
                                     primaryButton: .destructive(Text("放弃修改")) { presentation.wrappedValue.dismiss() },
                                     secondaryButton: .cancel(Text("继续编辑")))
                    case .failure(let message):
                        return Alert(title: Text("无法保存"), message: Text(message), dismissButton: .default(Text("知道了")))
                    }
                }
        }
        .ledgerProtectedEditor(changes != initial, onClose: { prompt = .discard })
    }

    private func save() {
        let latest = store.snapshot
        let bills = LedgerSnapshot(subscriptions: [plan],
                                   payments: latest.payments.filter { $0.subscriptionID == plan.id },
                                   billingReviews: latest.billingReviews.filter { $0.subscriptionID == plan.id })
        guard latest.subscriptions.first(where: { $0.id == plan.id }) == plan,
              SubscriptionAdvisor.review(bills).first?.rise == rise else {
            prompt = .failure(featureText("This bill or plan changed. Reopen it before saving.", "订阅或账单已有变化，请重新打开后保存。"))
            return
        }
        var draft = plan
        draft.priceChanges = changes.isEmpty ? nil : changes
        do {
            try store.save(draft)
            presentation.wrappedValue.dismiss()
        } catch { prompt = .failure(error.localizedDescription) }
    }
}
