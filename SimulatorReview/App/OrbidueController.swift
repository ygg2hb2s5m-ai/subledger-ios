import UIKit
import WebKit

/// Both shared schemes run this controller. The Duo scheme supplies one launch argument.
final class OrbidueController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private let webRoot = Bundle.main.resourceURL!.appendingPathComponent("Web", isDirectory: true)
    private let backdrop = UIColor(red: 13/255, green: 14/255, blue: 19/255, alpha: 1)
    private let daylight = UIColor(red: 246/255, green: 247/255, blue: 251/255, alpha: 1)
    private let spinner = UIActivityIndicatorView(style: .large)
    private var web: WKWebView!
    private var light = false
    private var currentURL: URL?
    private var processRetries = 0
    private let bridge = OrbidueBridge()

    override var preferredStatusBarStyle: UIStatusBarStyle { light ? .darkContent : .lightContent }
    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = backdrop
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        config.allowsInlineMediaPlayback = true
        // Initial layout only. The in-app switch stays in the same WebKit data store.
        let args = ProcessInfo.processInfo.arguments
        let layout = args.contains("-Duo") ? "Duo" : "iPhone"
        var startup = "window.orbidueStart = '\(layout)';"
        #if DEBUG
        if let pose = ["compact", "table", "regular"].first(where: { args.contains("-pose-" + $0) }) {
            startup += "window.orbidueStartPose = '\(pose)';"
        }
        #endif
        config.userContentController.addUserScript(WKUserScript(
            source: startup, injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        bridge.owner = self
        config.userContentController.add(bridge, name: "orbidue")
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsLinkPreview = false
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.bounces = false
        web.scrollView.showsVerticalScrollIndicator = false
        web.scrollView.showsHorizontalScrollIndicator = false
        web.scrollView.keyboardDismissMode = .interactive
        #if DEBUG
        web.isInspectable = true
        #endif
        web.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(web)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true
        view.addSubview(spinner)

        // WKWebView is already inside the safe area. The web app owns all inner scrolling.
        let safe = view.safeAreaLayoutGuide
        let fullHeight = web.bottomAnchor.constraint(equalTo: safe.bottomAnchor)
        fullHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            web.topAnchor.constraint(equalTo: safe.topAnchor),
            web.bottomAnchor.constraint(lessThanOrEqualTo: safe.bottomAnchor),
            web.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor),
            fullHeight,
            spinner.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: safe.centerYAnchor)
        ])
        load(webRoot.appendingPathComponent("index.html"))
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake {
            web.evaluateJavaScript("window.orbidueHost?.toggleTools()")
        } else {
            super.motionEnded(motion, with: event)
        }
    }

    func updateAppearance(light: Bool, duo: Bool) {
        self.light = light
        view.backgroundColor = light ? daylight : (duo ? UIColor(red: 6/255, green: 7/255, blue: 17/255, alpha: 1) : backdrop)
        setNeedsStatusBarAppearanceUpdate()
    }

    /// Limit top-level navigation and the native bridge to the single bundled entry point.
    func isPage(_ url: URL?) -> Bool {
        guard let url, url.isFileURL else { return false }
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return path == webRoot.appendingPathComponent("index.html").standardizedFileURL.resolvingSymlinksInPath().path
    }

    private func load(_ url: URL) {
        guard isPage(url), FileManager.default.fileExists(atPath: url.path) else {
            showError("Missing Web/\(url.lastPathComponent) in the app bundle.")
            return
        }
        currentURL = url
        spinner.startAnimating()
        web.loadFileURL(url, allowingReadAccessTo: webRoot)
    }

    // Called before either v52 store is copied. Both originals remain unchanged.
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard frame.isMainFrame, isPage(frame.request.url), presentedViewController == nil else {
            completionHandler(false)
            return
        }
        let alert = UIAlertController(title: "Orbidue", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "iPhone", style: .default) { _ in completionHandler(true) })
        alert.addAction(UIAlertAction(title: "iPhone Duo", style: .default) { _ in completionHandler(false) })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let allow = navigationAction.targetFrame?.isMainFrame == true && isPage(navigationAction.request.url)
        decisionHandler(allow ? .allow : .cancel)
    }

    #if DEBUG
    // Simulator branch only. Save the real rendered viewport, excluding the system status bar.
    private func captureViewport(attempt: Int = 0) {
        let directory = FileManager.default.temporaryDirectory
        let landscape = ProcessInfo.processInfo.arguments.contains("-ReviewLandscape")
        if web.bounds.isEmpty || (landscape && web.bounds.width <= web.bounds.height) {
            if attempt < 10 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    self?.captureViewport(attempt: attempt + 1)
                }
            }
            return
        }
        web.takeSnapshot(with: nil) { [weak self] image, _ in
            if let data = image?.pngData(), data.count > 30000 {
                try? data.write(to: directory.appendingPathComponent("viewport.png"), options: .atomic)
            } else if attempt < 3 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                    self?.captureViewport(attempt: attempt + 1)
                }
            }
        }
    }
    #endif

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        currentURL = webView.url ?? currentURL
        webView.evaluateJavaScript("window.orbidueHost?.readiness()") { [weak self] value, error in
            guard let self, !self.web.isLoading else { return }
            self.spinner.stopAnimating()
            guard let result = value as? [String: Any], result["ready"] as? Bool == true else {
                self.showError(error?.localizedDescription ?? "Could not initialize the bundled Orbidue interface.")
                return
            }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-SmokeTest") {
                if ProcessInfo.processInfo.arguments.contains("-ReviewViewport") {
                    if ProcessInfo.processInfo.arguments.contains("-ReviewLandscape") {
                        self.view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                        self?.captureViewport()
                    }
                }
                // Only UI readiness metrics. No ledger data is exported by this check.
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("orbidue-smoke.json")
                do {
                    try JSONSerialization.data(withJSONObject: result).write(to: file, options: .atomic)
                } catch { print("Simulator check failed: \(error.localizedDescription)") }
            }
            #endif
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        showError(error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        self.webView(webView, didFail: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if processRetries == 0, let url = currentURL {
            processRetries += 1
            load(url)
        } else {
            showError("The web content process stopped.")
        }
    }

    private func showError(_ message: String) {
        spinner.stopAnimating()
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: "Orbidue", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "重新加载 · Reload", style: .default) { [weak self] _ in
            guard let self, let url = self.currentURL else { return }
            self.processRetries = 0
            self.load(url)
        })
        present(alert, animated: true)
    }
}
