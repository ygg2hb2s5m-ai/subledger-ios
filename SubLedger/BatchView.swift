import SwiftUI

struct BatchView: View {
    @ObservedObject var store: LedgerStore
    @Environment(\.presentationMode) private var presentation
    @State private var query = ""
    @State private var chosen: [UUID: Subscription] = [:]
    @State private var action = 0
    @State private var category = SubscriptionCategory.entertainment
    @State private var cover = CardBackgroundCatalog.presets.first?.id ?? ""
    @State private var days: Int? = 3
    @State private var stages: [ReminderStage]?
    @State private var confirming = false
    @State private var problem: String?

    private var operations: [String] {
        [LedgerLocalization.text("归档"), featureText("Unarchive", "移出归档"), LedgerLocalization.text("分类"),
         featureText("Change cover", "更换封面"), LedgerLocalization.text("到期提醒"),
         featureText("Pause tracking", "暂停追踪"), featureText("Resume tracking", "恢复追踪")]
    }

    private var edit: LedgerBatch {
        switch action {
        case 0, 1: return .archive(action == 0)
        case 2: return .category(category)
        case 3: return .cover(cover)
        case 4: return .reminders(days, stages)
        default: return .trackingPaused(action == 5)
        }
    }

    private var note: String {
        switch action {
        case 3: return featureText("Replaces the current cover, including any personal photo.", "会替换原封面，包括个人照片。")
        case 4: return featureText("Replaces each card’s reminder times.", "将替换每张卡片的原有提醒时间。")
        case 5, 6: return featureText("Only changes tracking and reminders. Charges and forecasts continue.", "只改变追踪和提醒，实际扣费与支出预测照常。")
        default: return featureText("Only your ledger changes. Provider subscriptions stay active.", "仅修改本地账本，不会更改商家订阅。")
        }
    }

    var body: some View {
        let visible = store.snapshot.subscriptions.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        let all = !visible.isEmpty && visible.allSatisfy { chosen[$0.id] != nil }
        return LedgerSheetNavigation {
            Form {
                Section(footer: Text(note)) {
                    Picker(featureText("Action", "操作"), selection: $action) {
                        ForEach(operations.indices, id: \.self) { index in Text(operations[index]).tag(index) }
                    }
                    if action == 2 {
                        Picker("分类", selection: $category) {
                            ForEach(SubscriptionCategory.allCases) { Text($0.title).tag($0) }
                        }
                    } else if action == 3 {
                        Picker(featureText("Cover", "封面"), selection: $cover) {
                            ForEach(CardBackgroundCatalog.presets) { Text($0.title).tag($0.id) }
                        }
                    } else if action == 4 {
                        ReminderStagesLink(days: $days, stages: $stages)
                    }
                }
                if let problem = problem {
                    Text(problem).font(.footnote).foregroundColor(LedgerPalette.warning)
                    Button(featureText("Clear selection", "清空选择")) { chosen.removeAll(); self.problem = nil }
                }
                Section {
                    TextField(featureText("Find a subscription", "查找订阅"), text: $query)
                    Button {
                        for card in visible { chosen[card.id] = all ? nil : card }
                    } label: {
                        HStack {
                            Text(all ? featureText("Deselect visible", "取消选择当前结果") : featureText("Select all visible", "全选当前结果"))
                            Spacer()
                            Text("\(chosen.count) / \(store.snapshot.subscriptions.count)").font(.body.monospacedDigit())
                        }
                    }.disabled(visible.isEmpty)
                    ForEach(visible) { card in
                        Button {
                            chosen[card.id] = chosen[card.id] == nil ? card : nil
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: chosen[card.id] != nil ? "checkmark.circle.fill" : "circle")
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(card.name).foregroundColor(.primary)
                                    Text(card.billingCycleTitle + " · " + (card.planName ?? card.category.title))
                                        .font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                if card.isArchived { Image(systemName: "archivebox") }
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.accessibilityAddTraits(chosen[card.id] != nil ? .isSelected : [])
                    }
                }
            }
            .navigationTitle(featureText("Edit multiple", "批量管理")).ledgerInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { presentation.wrappedValue.dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(featureText("Apply", "应用") + " (\(chosen.count))") { confirming = true }
                        .disabled(chosen.isEmpty || (action == 3 && cover.isEmpty))
                }
            }
            .alert(isPresented: $confirming) {
                Alert(title: Text(operations[action] + " · \(chosen.count)"), message: Text(note),
                      primaryButton: .default(Text(featureText("Apply", "应用")), action: commit),
                      secondaryButton: .cancel(Text("取消")))
            }
        }
    }

    private func commit() {
        do {
            try store.applyBatch(edit, selected: Array(chosen.values))
            presentation.wrappedValue.dismiss()
        } catch { problem = error.localizedDescription }
    }
}
