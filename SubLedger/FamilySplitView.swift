import SwiftUI

private enum FamilyLabels {
    static var title: String { featureText("Family split", "家庭分摊") }
    static var mine: String { featureText("My share", "我应承担") }
    static var members: String { featureText("Members and shares", "成员与份额") }
    static var received: String { featureText("Received so far", "累计已收") }
    static var owed: String { featureText("Still owed to me", "待收回") }
    static var check: String { featureText("Check the family members, shares and payments.", "请核对家庭成员、份额和付款金额。") }
    static var changes: String { featureText("Saved bills keep their members, price and payments.", "已保存的账单会保留当期成员、价格和付款记录。") }
    static var off: String { featureText("Stop splitting new bills", "停止分摊新账单") }
    static var units: String { featureText("Share units", "分摊份数") }
}

struct FamilyDetailButton: View {
    let subscription: Subscription
    @EnvironmentObject private var store: LedgerStore
    @Environment(\.layoutDirection) private var direction
    @State private var showing = false

    private var subtitle: String? {
        guard let split = subscription.family else { return nil }
        guard let next = subscription.nextRenewal(),
              let bill = split.bill(on: BillingDay(next, calendar: LedgerCalendar.current),
                                    for: subscription, in: store.snapshot),
              let balance = bill.balance else { return nil }
        return FamilyLabels.mine + " · " + LedgerFormatting.amount(balance.mine, currencyCode: bill.currency)
            + " · " + LedgerLocalization.date(next)
    }

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.2.fill").foregroundColor(LedgerPalette.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(FamilyLabels.title).font(.subheadline.weight(.semibold))
                    if let subtitle = subtitle {
                        Text(subtitle).font(.footnote).foregroundColor(LedgerPalette.muted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: direction.ledgerForwardChevron)
                    .font(.footnote.weight(.semibold)).foregroundColor(LedgerPalette.accent).accessibilityHidden(true)
            }
            .foregroundColor(LedgerPalette.ink)
            .frame(minHeight: 44).padding(.horizontal, 16).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(LedgerPalette.panel))
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityIdentifier("family-split")
        .sheet(isPresented: $showing) {
            FamilySplitView(subscription: subscription).environmentObject(store)
        }
    }
}

struct FamilySplitView: View {
    private enum Editor: Identifiable {
        case profile, payment(FamilySplit.Bill, FamilySplit.Share)
        var id: String {
            switch self {
            case .profile: return "profile"
            case .payment(let bill, let share): return bill.day.isoString + share.id.uuidString
            }
        }
    }
    private enum Question: Identifiable {
        case stop, reset(BillingDay), error(String)
        var id: String {
            switch self {
            case .stop: return "stop"
            case .reset(let day): return day.isoString
            case .error(let text): return text
            }
        }
    }

    @EnvironmentObject private var store: LedgerStore
    @Environment(\.presentationMode) private var presentation
    @State private var plan: Subscription
    @State private var selected: BillingDay?
    @State private var editor: Editor?
    @State private var question: Question?

    init(subscription: Subscription) {
        _plan = State(initialValue: subscription)
        #if DEBUG
        if LedgerSimulatorSmoke.arguments.contains("--family-smoke") {
            _selected = State(initialValue: subscription.family?.bills.first?.day)
        }
        #endif
    }

    private var split: FamilySplit { plan.family ?? FamilySplit() }

    private var days: [BillingDay] {
        if split.profile == nil { return split.bills.map(\.day).sorted { $0.isoString < $1.isoString } }
        return FamilySplit.dates(for: plan, in: store.snapshot)
    }

    private func selection(in dates: [BillingDay]) -> BillingDay? {
        if let selected = selected, dates.contains(selected) { return selected }
        if let next = plan.nextRenewal() {
            let day = BillingDay(next, calendar: LedgerCalendar.current)
            if dates.contains(day) { return day }
        }
        return dates.last
    }

    private func title(_ day: BillingDay) -> String {
        guard let value = day.date(in: LedgerCalendar.current) else { return day.isoString }
        return LedgerLocalization.date(value)
    }

    var body: some View {
        let options = days
        return LedgerSheetNavigation {
            ScrollViewReader { scroll in
                Form {
                    if let day = selection(in: options) {
                        period(day, options: options)
                    }
                    management
                    if !split.bills.isEmpty {
                        history(scroll)
                    }
                }
                .padding(.bottom, 12)
            }
            .navigationTitle(FamilyLabels.title).ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { presentation.wrappedValue.dismiss() }
                }
            }
            .sheet(item: $editor) { current in
                switch current {
                case .profile:
                    FamilyProfileEditor(original: split.profile) { profile in
                        var copy = split
                        copy.profile = profile
                        try save(copy)
                    }
                case .payment(let bill, let member):
                    FamilyReceiptEditor(bill: bill, share: member) { value in
                        guard split.bill(on: bill.day, for: plan, in: store.snapshot) == bill else {
                            throw LedgerIssue("账单已变化，请重新核对。")
                        }
                        try storeBill(value)
                    }
                }
            }
            .alert(item: $question, content: prompt)
        }
    }

    @ViewBuilder private func period(_ day: BillingDay, options: [BillingDay]) -> some View {
        let bill = split.bill(on: day, for: plan, in: store.snapshot)
        let frozen = split.bills.contains { $0.day == day }
        Section(header: Text(plan.name)) {
            Picker("账单日期", selection: Binding(get: { day }, set: { selected = $0 })) {
                ForEach(options, id: \.self) { value in Text(title(value)).tag(value) }
            }
            .id("family-period")
            if let bill = bill, let balance = bill.balance {
                FamilyBalancePanel(bill: bill, balance: balance)
                    #if DEBUG
                    .ledgerSmokeVisibility(LedgerSimulatorSmoke.arguments.contains("--family-smoke")) {
                        if balance.members.count == 2, balance.collected == 10, balance.mine == 10, balance.burden == 20 {
                            LedgerSimulatorSmoke.mark("family")
                        }
                    }
                    #endif
            } else {
                Text("总额暂不可用").foregroundColor(.secondary)
            }
        }
        if let bill = bill, let balance = bill.balance {
            Section(header: Text(FamilyLabels.title), footer: Text(FamilyLabels.changes)) {
                ForEach(balance.members) { member in
                    Button { editor = .payment(bill, member) } label: {
                        FamilyMemberRow(share: member, currency: bill.currency)
                    }
                    .disabled(member.amount == 0)
                }
                if frozen {
                    Button(featureText("Reset this split", "重置本期分摊")) { question = .reset(day) }
                        .foregroundColor(.red)
                } else {
                    Button(featureText("Save this split", "保存本期分摊")) {
                        do { try storeBill(bill) } catch { question = .error(error.localizedDescription) }
                    }
                }
            }
        }
    }

    private var management: some View {
        Section(header: Text(plan.family == nil ? plan.name : LedgerLocalization.text("订阅信息")),
                footer: Text(featureText("You pay the provider. Record reimbursements here. No money is sent and the full charge stays in Overview.",
                                         "由你向服务商付款，在这里登记成员还款。不会发起转账，概览仍按整笔扣费统计。"))) {
            Button { editor = .profile } label: {
                Label(FamilyLabels.members, systemImage: "person.2.fill")
            }
            if split.profile != nil {
                Button(FamilyLabels.off) { question = .stop }.foregroundColor(.red)
            }
        }
    }

    private func history(_ scroll: ScrollViewProxy) -> some View {
        Section(header: Text("历史账单")) {
            ForEach(split.bills) { bill in
                if let balance = bill.balance {
                    Button {
                        selected = bill.day
                        scroll.scrollTo("family-period", anchor: .top)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title(bill.day)).font(.subheadline.weight(.semibold))
                            Text(FamilyLabels.owed + " · " + LedgerFormatting.amount(balance.outstanding, currencyCode: bill.currency))
                                .font(.footnote).foregroundColor(.secondary)
                        }
                        .multilineTextAlignment(.leading)
                    }
                    .accessibilityAddTraits(selected == bill.day ? .isSelected : [])
                }
            }
        }
    }

    private func save(_ proposed: FamilySplit) throws {
        guard store.loadError == nil, store.snapshot.subscriptions.first(where: { $0.id == plan.id }) == plan else {
            throw LedgerIssue(featureText("This plan changed. Reopen it before saving.", "订阅已有变化，请重新打开后保存。"))
        }
        var copy = plan
        copy.family = proposed.profile == nil && proposed.bills.isEmpty ? nil : proposed
        try store.save(copy)
        plan = copy
    }

    private func storeBill(_ bill: FamilySplit.Bill) throws {
        var copy = split
        copy.replace(bill)
        try save(copy)
        selected = bill.day
    }

    private func prompt(_ value: Question) -> Alert {
        switch value {
        case .error(let error):
            return Alert(title: Text("无法保存"), message: Text(error), dismissButton: .default(Text("关闭")))
        case .stop:
            return Alert(title: Text(FamilyLabels.off), message: Text(FamilyLabels.changes),
                         primaryButton: .destructive(Text(FamilyLabels.off)) {
                do { try save(FamilySplit(profile: nil, bills: split.bills)) }
                catch { question = .error(error.localizedDescription) }
            }, secondaryButton: .cancel(Text("取消")))
        case .reset(let day):
            return Alert(title: Text(title(day)),
                         message: Text(featureText("Delete the split and all reimbursements for this bill?", "删除本期分摊及其全部还款记录？")),
                         primaryButton: .destructive(Text("删除")) {
                var copy = split
                copy.bills.removeAll { $0.day == day }
                do { try save(copy) } catch { question = .error(error.localizedDescription) }
            }, secondaryButton: .cancel(Text("取消")))
        }
    }

    #if DEBUG
    static func demo(_ plan: Subscription) -> Subscription {
        var copy = plan
        let day = BillingDay(plan.nextRenewal() ?? Date(), calendar: LedgerCalendar.current)
        let member = FamilySplit.Member(name: "Ari")
        let profile = FamilySplit.Profile(members: [member, .init(name: "Lin")])
        let bill = FamilySplit.Bill(day: day, profile: profile, amount: 30, currency: "CNY",
                                    receipts: [.init(memberID: member.id, amount: 10)])
        copy.family = FamilySplit(profile: profile, bills: [bill])
        return copy
    }
    #endif
}

private struct FamilyBalancePanel: View {
    let bill: FamilySplit.Bill
    let balance: FamilySplit.Balance

    private func amount(_ value: Decimal) -> String {
        LedgerFormatting.amount(value, currencyCode: bill.currency)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(FamilyLabels.mine, systemImage: "person.fill")
                .font(.subheadline.weight(.semibold)).foregroundColor(LedgerPalette.accent)
            Text(amount(balance.mine)).font(.system(.largeTitle, design: .rounded).weight(.bold))
                .lineLimit(1).minimumScaleFactor(0.55)
            Text(featureText("Bill total", "本期总额") + " · " + amount(bill.amount) + " " + bill.currency)
                .font(.subheadline).foregroundColor(.secondary)
            Divider()
            Text(featureText("Total less reimbursements", "扣除已收款后承担") + " · " + amount(balance.burden))
                .font(.subheadline.weight(.semibold))
            if balance.outstanding + balance.collected > 0 {
                ProgressView(value: NSDecimalNumber(decimal: balance.collected).doubleValue,
                             total: NSDecimalNumber(decimal: balance.outstanding + balance.collected).doubleValue)
                    .accentColor(LedgerPalette.accent).accessibilityHidden(true)
            }
            Text(FamilyLabels.received + " " + amount(balance.collected) + "  ·  " + FamilyLabels.owed + " " + amount(balance.outstanding))
                .font(.footnote.monospacedDigit()).foregroundColor(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

private struct FamilyMemberRow: View {
    let share: FamilySplit.Share
    let currency: String
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let paid = share.balance == 0
        let status = paid ? LedgerLocalization.text("已支付") :
            (share.received == 0 ? FamilyLabels.owed : LedgerLocalization.text("部分支付"))
        return HStack(spacing: 12) {
            Image(systemName: paid ? "checkmark.circle.fill" : "clock")
                .font(.title3).foregroundColor(paid ? LedgerPalette.accent : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(share.member.name + " · " + LedgerFormatting.amount(share.amount, currencyCode: currency))
                    .font(.body.weight(.medium)).foregroundColor(.primary)
                Text(status + " · " + FamilyLabels.received + " " + LedgerFormatting.amount(share.received, currencyCode: currency))
                    .font(.footnote).foregroundColor(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: direction.ledgerForwardChevron).font(.caption.bold()).accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct FamilyProfileEditor: View {
    @Environment(\.presentationMode) private var presentation
    @State private var profile: FamilySplit.Profile
    @State private var issue: String?
    let commit: (FamilySplit.Profile) throws -> Void

    init(original: FamilySplit.Profile?, commit: @escaping (FamilySplit.Profile) throws -> Void) {
        _profile = State(initialValue: original ?? .init(members: [.init(name: "")]))
        self.commit = commit
    }

    private var proposed: FamilySplit.Profile {
        var copy = profile
        for index in copy.members.indices {
            copy.members[index].name = copy.members[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return copy
    }

    private func field<Value>(_ member: FamilySplit.Member,
                              _ key: WritableKeyPath<FamilySplit.Member, Value>) -> Binding<Value> {
        Binding(get: {
            (profile.members.first { $0.id == member.id } ?? member)[keyPath: key]
        }, set: { value in
            guard let index = profile.members.firstIndex(where: { $0.id == member.id }) else { return }
            profile.members[index][keyPath: key] = value
        })
    }

    var body: some View {
        LedgerSheetNavigation {
            Form {
                Section(footer: Text(featureText("Keep all units at 1 for equal shares. Use 2 for a double share.", "每人 1 份即为均摊，设为 2 份即承担双倍。"))) {
                    Stepper(value: $profile.myWeight, in: 1...100) {
                        Text(FamilyLabels.mine + " · " + String(profile.myWeight))
                    }
                }
                Section(footer: Text(FamilyLabels.changes)) {
                    ForEach(profile.members) { member in
                        VStack(spacing: 6) {
                            HStack {
                                TextField(featureText("Member name or nickname", "成员姓名或昵称"), text: field(member, \.name))
                                if profile.members.count > 1 {
                                    Button {
                                        profile.members.removeAll { $0.id == member.id }
                                    } label: {
                                        Image(systemName: "minus.circle.fill").foregroundColor(.red)
                                            .frame(width: 44, height: 44)
                                            .accessibilityLabel(Text(LedgerLocalization.text("删除") + " " + member.name))
                                    }.buttonStyle(BorderlessButtonStyle())
                                }
                            }.frame(minHeight: 44)
                            Stepper(value: field(member, \.weight), in: 1...100) {
                                Text(FamilyLabels.units + " · " + String(member.weight))
                            }
                            .accessibilityLabel(Text(member.name + " · " + FamilyLabels.units))
                            .accessibilityValue(Text(String(member.weight)))
                        }.padding(.vertical, 5)
                    }
                    if profile.members.count < FamilySplit.Profile.limit {
                        Button { profile.members.append(.init(name: "")) } label: {
                            Label(featureText("Add member", "添加成员"), systemImage: "person.badge.plus")
                        }
                    }
                    if !proposed.isValid && !proposed.members.contains(where: { $0.name.isEmpty }) {
                        Text(featureText("Use distinct names of up to 40 characters.", "请使用不同的名字，每个不超过 40 个字符。"))
                            .font(.footnote).foregroundColor(LedgerPalette.warning)
                    }
                }
                if let issue = issue { Text(issue).font(.footnote).foregroundColor(LedgerPalette.warning) }
            }
            .padding(.bottom, 12)
            .navigationTitle(FamilyLabels.members).ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { presentation.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do { try commit(proposed); presentation.wrappedValue.dismiss() }
                        catch { issue = error.localizedDescription }
                    }.disabled(!proposed.isValid)
                }
            }
        }
    }
}

private struct FamilyReceiptEditor: View {
    @Environment(\.presentationMode) private var presentation
    @State private var input: String
    @State private var issue: String?
    let bill: FamilySplit.Bill
    let share: FamilySplit.Share
    let commit: (FamilySplit.Bill) throws -> Void

    init(bill: FamilySplit.Bill, share: FamilySplit.Share, commit: @escaping (FamilySplit.Bill) throws -> Void) {
        self.bill = bill
        self.share = share
        self.commit = commit
        _input = State(initialValue: share.received == 0 ? "" : LedgerAmountInput.format(share.received))
    }

    private var proposed: FamilySplit.Bill? {
        guard let amount = LedgerValidation.parseAmount(input) else { return nil }
        return bill.settingReceived(amount, for: share.id)
    }

    var body: some View {
        LedgerSheetNavigation {
            Form {
                Section(header: Text(bill.day.isoString + " · " + bill.currency)) {
                    Text(share.member.name + " · " + LedgerFormatting.amount(share.amount, currencyCode: bill.currency))
                    TextField("输入金额", text: $input).keyboardType(.decimalPad)
                    Button(featureText("Paid in full", "已全额支付")) { input = LedgerAmountInput.format(share.amount) }
                    Button("重置") { input = "0" }
                    if !input.isEmpty && proposed == nil {
                        Text(FamilyLabels.check).font(.footnote).foregroundColor(LedgerPalette.warning)
                    }
                }
                if let issue = issue { Text(issue).font(.footnote).foregroundColor(LedgerPalette.warning) }
            }
            .padding(.bottom, 12)
            .navigationTitle(FamilyLabels.received).ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { presentation.wrappedValue.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        guard let draft = proposed else { return }
                        do { try commit(draft); presentation.wrappedValue.dismiss() }
                        catch { issue = error.localizedDescription }
                    }.disabled(proposed == nil)
                }
            }
        }
    }
}
