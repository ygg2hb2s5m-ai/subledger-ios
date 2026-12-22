import UIKit
import WebKit

/// WKUserContentController retains its handler. Keep the reference back to the screen weak.
@MainActor final class OrbidueBridge: NSObject, WKScriptMessageHandler {
    weak var owner: OrbidueController?

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let owner, message.name == "orbidue", message.frameInfo.isMainFrame,
              owner.isPage(message.frameInfo.request.url),
              let body = message.body as? [String: Any], let action = body["action"] as? String else { return }
        switch action {
        case "appearance":
            owner.updateAppearance(light: body["light"] as? Bool == true, duo: body["duo"] as? Bool == true)
        case "selection":
            if !UIAccessibility.isReduceMotionEnabled { UISelectionFeedbackGenerator().selectionChanged() }
        case "exportCSV":
            guard let csv = body["csv"] as? String, let name = body["filename"] as? String,
                  name.hasSuffix(".csv"), name.utf8.count < 220,
                  !name.contains("/"), !name.contains("\\"), owner.presentedViewController == nil else { return }
            share(csv, as: name, from: owner)
        default: break
        }
    }

    private func share(_ csv: String, as filename: String, from screen: UIViewController) {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = directory.appendingPathComponent(filename)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(("\u{feff}" + csv).utf8).write(to: url, options: [.atomic, .completeFileProtection])
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            sheet.completionWithItemsHandler = { _, _, _, _ in try? manager.removeItem(at: directory) }
            if let popover = sheet.popoverPresentationController {
                popover.sourceView = screen.view
                popover.sourceRect = CGRect(x: screen.view.bounds.midX, y: screen.view.bounds.midY, width: 1, height: 1)
            }
            screen.present(sheet, animated: true)
        } catch {
            try? manager.removeItem(at: directory)
            let dialog = UIAlertController(title: "CSV", message: error.localizedDescription, preferredStyle: .alert)
            dialog.addAction(UIAlertAction(title: "OK", style: .default))
            screen.present(dialog, animated: true)
        }
    }
}
