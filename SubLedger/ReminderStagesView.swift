import SwiftUI
import UserNotifications

private extension ReminderStage {
    var dayLabel: String {
        days == 0 ? LedgerLocalization.text("扣费当天") : LedgerLocalization.format("提前 %lld 天", days)
    }

    var timeLabel: String {
        let calendar = LedgerCalendar.current
        let date = clock(default: .preferred).date(for: Date(timeIntervalSinceReferenceDate: 0), lead: 0, calendar: calendar)
        return date.map { LedgerLocalization.date($0, dateStyle: .none, timeStyle: .short) } ?? ""
    }
}

/// Editing these bindings changes only the subscription editor's draft.
struct ReminderStagesLink: View {
    @Binding var days: Int?
    @Binding var stages: [ReminderStage]?
    @Environment(\.sizeCategory) private var size

    private var detail: String {
        let entries = ReminderStage.resolve(days, stages)
        guard let first = entries.first else { return LedgerLocalization.text("已关闭") }
        if entries.count == 1 { return first.dayLabel + " · " + first.timeLabel }
        return entries.map { $0.dayLabel }.joined(separator: " · ")
    }

    var body: some View {
        NavigationLink(destination: ReminderStagesEditor(days: $days, stages: $stages)) {
            if size.isAccessibilityCategory || (stages?.count ?? 0) > 1 {
                VStack(alignment: .leading, spacing: 5) {
                    Text("到期提醒")
                    Text(detail).font(.footnote).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack {
                    Text("到期提醒")
                    Spacer()
                    Text(detail).foregroundColor(.secondary).multilineTextAlignment(.trailing)
                }
            }
        }
    }
}

private struct ReminderStagesEditor: View {
    @Binding var days: Int?
    @Binding var stages: [ReminderStage]?
    @State private var previous: [ReminderStage] = []
    @State private var confirmingPreset = false

    private var entries: [ReminderStage] { ReminderStage.resolve(days, stages) }
    private let preset = [7, 3, 1, 0].map { ReminderStage(days: $0) }
    private var available: [Int] {
        let used = Set(entries.map(\.days))
        return (0...30).filter { !used.contains($0) }
    }

    private func update(_ values: [ReminderStage]) {
        let sorted = values.sorted { $0.days > $1.days }
        if sorted.isEmpty { previous = entries }
        days = sorted.first?.days
        // A single inherited clock is exactly the pre-v7 representation.
        stages = sorted.isEmpty || (sorted.count == 1 && sorted.first?.minutes == nil) ? nil : sorted
    }

    private func replace(_ days: Int, with replacement: ReminderStage?) {
        var list = entries
        guard let i = list.firstIndex(where: { $0.days == days }) else { return }
        if let replacement = replacement {
            guard replacement.days == days || available.contains(replacement.days) else { return }
            list[i] = replacement
        } else {
            list.remove(at: i)
        }
        update(list)
    }

    private var enabled: Binding<Bool> {
        Binding(get: { days != nil }, set: { value in
            update(value ? (previous.isEmpty ? [ReminderStage(days: 3)] : previous) : [])
        })
    }

    var body: some View {
        Form {
            Section(footer: Text(featureText("Choose up to four days per event. Times follow your local time zone. Changes apply when you save the subscription.",
                                             "每次可选最多 4 个提醒日，按当地时间发送。保存订阅后生效。"))) {
                Toggle("到期提醒", isOn: enabled)
                if entries != preset {
                    Button(featureText("7 days before, 3 days before, the day before and on the day", "提前 7 天、3 天、1 天和当天提醒")) {
                        if entries.isEmpty || entries.allSatisfy({ preset.contains($0) }) { update(preset) }
                        else { confirmingPreset = true }
                    }
                }
            }

            ForEach(entries, id: \.days) { item in
                Section {
                    HStack {
                        Menu {
                            ForEach(available, id: \.self) { day in
                                Button(ReminderStage(days: day).dayLabel) {
                                    replace(item.days, with: ReminderStage(days: day, minutes: item.minutes))
                                }
                            }
                        } label: {
                            Label(item.dayLabel, systemImage: "calendar")
                                .frame(minHeight: 44)
                        }
                        Spacer(minLength: 4)
                        Button {
                            replace(item.days, with: nil)
                        } label: {
                            Image(systemName: "minus.circle").foregroundColor(.red)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(BorderlessButtonStyle())
                        .accessibilityLabel(Text(featureText("Remove reminder", "移除提醒") + " · " + item.dayLabel))
                    }
                    Toggle(featureText("Use default time", "使用默认时间") + " · " + RenewalNotifications.timeLabel,
                           isOn: Binding(get: { item.minutes == nil }, set: { useDefault in
                        replace(item.days, with: ReminderStage(days: item.days,
                                                               minutes: useDefault ? nil : LedgerReminderClock.preferred.minutes))
                    }))
                    if item.minutes != nil { timePicker(item) }
                }
            }
            if days != nil, entries.count < ReminderStage.limit {
                Section {
                    Menu {
                        ForEach(available, id: \.self) { day in
                            Button(ReminderStage(days: day).dayLabel) {
                                guard entries.count < ReminderStage.limit, available.contains(day) else { return }
                                update(entries + [ReminderStage(days: day)])
                            }
                        }
                    } label: {
                        Label(featureText("Add reminder", "添加提醒"), systemImage: "plus.circle.fill")
                            .frame(minHeight: 44)
                    }
                }
            }
        }
        .navigationTitle("到期提醒")
        .ledgerInlineTitle()
        .alert(isPresented: $confirmingPreset) {
            Alert(title: Text(featureText("Replace your reminder times?", "替换已有提醒时间？")),
                  message: Text(featureText("The four reminders will use your default time.", "这 4 次提醒将使用默认时间。")),
                  primaryButton: .destructive(Text(featureText("Replace", "替换"))) { update(preset) },
                  secondaryButton: .cancel())
        }
    }

    private func timePicker(_ stage: ReminderStage) -> some View {
        // Use a fixed UTC day for the picker so all 1,440 wall minutes are
        // selectable even when the phone is currently in a spring DST gap.
        let zone = TimeZone(secondsFromGMT: 0)!
        let binding = Binding<Date>(get: {
            Date(timeIntervalSinceReferenceDate: Double(stage.minutes ?? LedgerReminderClock.preferred.minutes) * 60)
        }, set: { value in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let minutes = 60 * calendar.component(.hour, from: value) + calendar.component(.minute, from: value)
            replace(stage.days, with: ReminderStage(days: stage.days, minutes: minutes))
        })
        return DatePicker("提醒时间", selection: binding, displayedComponents: .hourAndMinute)
            .datePickerStyle(CompactDatePickerStyle())
            .environment(\.timeZone, zone)
            .accessibilityHint(Text(stage.dayLabel))
    }
}

/// Describe what iOS accepted. A queued request is not a delivery receipt.
@MainActor struct ReminderCoverageView: View {
    @ObservedObject var store: LedgerStore
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let status = store.authorizationStatus, RenewalNotifications.canDeliver(status),
               let plan = store.notificationPlan {
                settingsCard {
                    DisclosureGroup(isExpanded: $expanded) {
                        VStack(alignment: .leading, spacing: 10) {
                            if let last = plan.lastScheduled {
                                timeRow(featureText("Last scheduled alert", "最晚已安排的提醒"), time: last)
                            }
                            Text(featureText("iOS allows 64 pending notifications. Orbidue schedules the nearest 60 and reserves space for snoozes and tests. Open the app to refill the queue if background refresh is delayed.",
                                             "iOS 最多允许 64 条待发通知。星回优先安排最近 60 条，保留空间用于稍后提醒和测试。若后台刷新延迟，请打开 App 补充提醒。"))
                                .font(.footnote).foregroundColor(LedgerPalette.muted)
                            Button {
                                store.refreshNotifications()
                            } label: {
                                Label(featureText("Check schedule again", "重新检查排程"), systemImage: "arrow.clockwise")
                                    .frame(minHeight: 44)
                            }
                            .buttonStyle(BorderlessButtonStyle())
                        }
                        .padding(.vertical, 8)
                    } label: {
                        Label(featureText("Scheduled alerts", "已安排的提醒") + " · " + String(plan.scheduledCount),
                              systemImage: "bell.badge")
                            .foregroundColor(LedgerPalette.ink)
                            .frame(minHeight: 48)
                    }
                    .padding(.horizontal, 14)
                    if let waiting = plan.firstWaiting {
                        Divider().padding(.leading, 14)
                        VStack(alignment: .leading, spacing: 6) {
                            timeRow(featureText("First alert outside the queue", "首条尚未排入的提醒"), time: waiting)
                            Text(featureText("Open Orbidue again before then to schedule more alerts.",
                                             "请在此之前再次打开星回，以继续安排提醒。"))
                                .font(.footnote)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundColor(LedgerPalette.warning)
                    }
                }
                if status == .provisional || plan.quiet {
                    Text(featureText("Notifications may arrive quietly. Check your iPhone alert settings.",
                                     "提醒可能会静默送达，请检查 iPhone 的通知设置。"))
                        .font(.footnote).foregroundColor(LedgerPalette.warning)
                }
            }
            Text(featureText("Default local time", "默认当地时间") + " · " + RenewalNotifications.timeLabel +
                 " · " + featureText("Set individual days and times in each subscription.", "可在订阅中单独设置提醒日和时间。"))
                .font(.footnote).foregroundColor(LedgerPalette.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func timeRow(_ title: String, time: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote)
            Text(LedgerLocalization.date(time, dateStyle: .medium, timeStyle: .short)).font(.subheadline.weight(.semibold))
        }
        .accessibilityElement(children: .combine)
    }
}
