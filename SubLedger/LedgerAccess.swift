import LocalAuthentication
import SwiftUI
import UIKit

/// The gate sits above presented sheets. Relocking never discards an editor draft.
@MainActor final class LedgerAccess: ObservableObject {
    static let enabledKey = "ledgerLocalAuthentication"
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: LedgerAccess.enabledKey)
    @Published private(set) var locked = UserDefaults.standard.bool(forKey: LedgerAccess.enabledKey)
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    private var challenge: LAContext?
    private var curtain: UIWindow?
    private var awaySince: TimeInterval?
    private var attempted = false
    private weak var primary: UIWindow?

    func change(_ desired: Bool) {
        guard !locked, !busy, desired != enabled else { return }
        verify { [weak self] in
            guard let self = self, !self.locked else { return }
            UserDefaults.standard.set(desired, forKey: Self.enabledKey)
            self.enabled = desired
            if desired {
                UserDefaults.standard.set(false, forKey: WidgetBridge.optIn)
                WidgetBridge.erase()
            }
        }
    }

    func background() {
        guard awaySince == nil else { return }
        awaySince = ProcessInfo.processInfo.systemUptime
        challenge?.invalidate()
        challenge = nil
        busy = false
        attempted = false
        if enabled && UserDefaults.standard.integer(forKey: "ledgerGracePeriod") == 0 {
            lock()
        }
    }

    func activate() {
        defer { awaySince = nil }
        guard enabled else { return }
        if let away = awaySince,
           ProcessInfo.processInfo.systemUptime - away >= Double(UserDefaults.standard.integer(forKey: "ledgerGracePeriod")) {
            lock()
        }
        guard locked else { return }
        showCurtain()
        if !attempted { unlock() }
    }

    func lock() {
        guard enabled else { return }
        message = nil
        locked = true
        showCurtain()
    }

    func unlock() {
        guard !busy, locked else { return }
        attempted = true
        verify { [weak self] in
            guard let self = self else { return }
            self.locked = false
            self.curtain?.isHidden = true
            self.curtain?.rootViewController = nil
            self.curtain = nil
            self.primary?.makeKey()
            self.primary = nil
        }
    }

    private func verify(_ success: @escaping () -> Void) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            message = error?.localizedDescription ?? featureText("Set up an iPhone passcode to continue.", "请先设置 iPhone 锁屏密码。")
            return
        }
        message = nil
        challenge = context
        busy = true
        let reason = locked ? featureText("Unlock your subscription ledger.", "解锁你的订阅账本。")
                            : featureText("Confirm changes to your app lock.", "确认更改应用锁设置。")
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] ok, error in
            DispatchQueue.main.async {
                guard let self = self, self.challenge === context else { return }
                self.challenge = nil
                self.busy = false
                if ok { success() } else { self.message = error?.localizedDescription }
            }
        }
    }

    private func showCurtain() {
        guard curtain == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }) else { return }
        primary = scene.windows.first(where: { $0.isKeyWindow })
        primary?.endEditing(true)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        let host = UIHostingController(rootView: UnlockLedger(access: self))
        host.view.accessibilityViewIsModal = true
        window.rootViewController = host
        curtain = window
        window.makeKeyAndVisible()
    }
}

struct UnlockLedger: View {
    @ObservedObject var access: LedgerAccess

    var body: some View {
        ZStack {
            LedgerPalette.canvas.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 20) {
                    Image("LaunchMark").resizable().scaledToFit().frame(width: 124, height: 124)
                        .accessibilityHidden(true)
                    Text(featureText("Orbidue is locked", "星回已上锁")).font(.title2.bold())
                    Button(action: access.unlock) {
                        Label(featureText("Unlock", "解锁"), systemImage: "lock.open.fill")
                            .font(.headline).foregroundColor(LedgerPalette.canvas)
                            .padding(.horizontal, 32).frame(minHeight: 50)
                            .background(Capsule().fill(LedgerPalette.ink))
                    }.disabled(access.busy)
                    if let message = access.message {
                        Text(message).font(.footnote).multilineTextAlignment(.center)
                            .foregroundColor(LedgerPalette.muted)
                    }
                }.padding(.top, 60).padding(32).frame(maxWidth: .infinity)
            }
        }.foregroundColor(LedgerPalette.ink)
    }
}

struct AccessSettings: View {
    @EnvironmentObject var access: LedgerAccess
    @AppStorage("ledgerGracePeriod") private var grace = 0
    @AppStorage(WidgetBridge.optIn) private var widget = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(featureText("Privacy & widgets", "隐私与小组件")).font(.headline)
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: Binding(get: { access.enabled }, set: access.change)) {
                    Label(featureText("App lock", "应用锁"), systemImage: "lock.shield")
                }.disabled(access.busy)
                if access.enabled {
                    Picker(featureText("Lock after leaving", "离开后锁定"), selection: $grace) {
                        Text(featureText("Immediately", "立即")).tag(0)
                        Text(featureText("1 min", "1 分钟")).tag(60)
                        Text(featureText("5 min", "5 分钟")).tag(300)
                        Text(featureText("15 min", "15 分钟")).tag(900)
                    }.pickerStyle(SegmentedPickerStyle())
                    Button(action: access.lock) {
                        Label(featureText("Lock now", "立即上锁"), systemImage: "lock.fill").frame(minHeight: 44)
                    }
                }
                Divider()
                Toggle(isOn: $widget) {
                    Label(featureText("Show amounts on widgets", "在小组件显示金额"), systemImage: "square.grid.2x2")
                }.disabled(access.enabled || !WidgetBridge.available)
                Text(WidgetBridge.available
                    ? featureText("App lock uses Face ID, Touch ID or your passcode. It disables widget sharing. Configure alert privacy separately.",
                                  "应用锁可用面容、指纹或锁屏密码解锁。开启后会关闭小组件共享，通知隐私需另行设置。")
                    : featureText("Widget sharing requires an App Group on this build.", "此构建需要配置 App Group 才能共享小组件数据。"))
                    .font(.footnote).foregroundColor(LedgerPalette.muted)
                if let message = access.message { Text(message).font(.footnote).foregroundColor(LedgerPalette.warning) }
            }.padding(16).background(LedgerPalette.panel)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .foregroundColor(LedgerPalette.ink)
    }
}
