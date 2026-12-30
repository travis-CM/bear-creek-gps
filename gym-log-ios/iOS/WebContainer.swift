import SwiftUI
import WebKit
import UIKit
import UserNotifications

struct WebContainer: UIViewRepresentable {
    static let host = "gym-log.travis-107.workers.dev"
    static let home = URL(string: "https://\(host)/?native=1")!

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.allowsInlineMediaPlayback = true          // videos play inside the card, not full screen
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.allowsPictureInPictureMediaPlayback = true
        cfg.userContentController.add(HealthSync.shared, name: "health")   // page pings when food or sets change
        cfg.userContentController.add(ScreenAwake.shared, name: "awake")  // form coach keeps the screen on while filming
        cfg.userContentController.add(RestAlert.shared, name: "rest")     // rest timer: seconds left, 0 = cancelled
        cfg.userContentController.add(SaveFile.shared, name: "save")      // the backup file: downloaded to disk, then the share sheet
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.isOpaque = false
        wv.backgroundColor = UIColor(red: 0.027, green: 0.047, blue: 0.035, alpha: 1)
        wv.scrollView.backgroundColor = wv.backgroundColor
        wv.allowsBackForwardNavigationGestures = false
        wv.navigationDelegate = context.coordinator
        wv.uiDelegate = context.coordinator
        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.pull(_:)), for: .valueChanged)
        wv.scrollView.refreshControl = refresh
        context.coordinator.webView = wv
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.revive),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
        HealthSync.shared.webView = wv
        SaveFile.shared.webView = wv
        // The site only answers devices he has paired (see DeviceKey.swift). A new one shows a box for the 6-digit code from a device that is already in.
        let props: [HTTPCookiePropertyKey: Any] = [.domain: WebContainer.host, .path: "/", .name: "gymkey",
            .value: DeviceKey.value, .secure: "TRUE", .expires: Date().addingTimeInterval(60*60*24*3650)]
        if let c = HTTPCookie(properties: props) {
            cfg.websiteDataStore.httpCookieStore.setCookie(c) { wv.load(URLRequest(url: WebContainer.home)) }
        } else { wv.load(URLRequest(url: WebContainer.home)) }
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        weak var webView: WKWebView?
        private var hasPage = false   // a working page is on screen
        private var dead = false      // iOS closed the page while the app was in the background

        // Pull down: fetch what's new without reloading the page, so nothing on screen jumps or gets lost.
        // gymLive.poke (when the page has it) also tells Home, Food, Week and Piper to refresh.
        @objc func pull(_ sender: UIRefreshControl) {
            guard let wv = webView else { sender.endRefreshing(); return }
            let js = "typeof loadSets === 'function' ? (loadSets(), loadBody(), (window.gymLive && typeof window.gymLive.poke === 'function' ? void window.gymLive.poke() : 0), true) : false"
            wv.evaluateJavaScript(js) { result, _ in
                if (result as? Bool) != true { wv.reload() }
                sender.endRefreshing()
            }
        }

        // iOS can close the page to free memory. Load it again; it reopens on the same day, spot and timer.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            hasPage = false
            UIApplication.shared.isIdleTimerDisabled = false
            if UIApplication.shared.applicationState == .background { dead = true }
            else { webView.load(URLRequest(url: WebContainer.home)) }
        }
        @objc func revive() {
            if dead { dead = false; webView?.load(URLRequest(url: WebContainer.home)) }
        }

        // The app's own pages and the videos inside it stay in the app; other links open in Safari.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.allow); return }
            let scheme = url.scheme ?? ""
            let isMain = navigationAction.targetFrame?.isMainFrame ?? true
            if !isMain || ["about", "blob", "data"].contains(scheme) || url.host == WebContainer.host {
                decisionHandler(.allow)
            } else {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
            }
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url { UIApplication.shared.open(url) }
            return nil
        }

        // No signal: show the last copy, then keep retrying.
        private var triedSaved = false
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code == NSURLErrorCancelled { return }
            if hasPage { return }   // keep the page he is using
            if !triedSaved {
                triedSaved = true
                webView.load(URLRequest(url: WebContainer.home, cachePolicy: .returnCacheDataDontLoad, timeoutInterval: 10))
            } else {
                triedSaved = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { webView.load(URLRequest(url: WebContainer.home)) }
            }
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            triedSaved = false
            hasPage = true
            HealthSync.shared.schedule(after: 1)   // sync with Apple Health once the page is up, and show what Health has
        }

        // Mic permission for "say a set" goes straight through after iOS's own prompt.
        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                     decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            decisionHandler(origin.host == WebContainer.host ? .grant : .prompt)
        }
    }
}

/// The form coach films a set with the phone propped up, so the screen must not lock mid-set.
final class ScreenAwake: NSObject, WKScriptMessageHandler {
    static let shared = ScreenAwake()
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        let on = (message.body as? String) == "on"
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = on }
    }
}

/// "Rest is over" with a sound, even with the phone locked. The page can't make one itself on iOS.
final class RestAlert: NSObject, WKScriptMessageHandler, UNUserNotificationCenterDelegate {
    static let shared = RestAlert()
    private var turn = 0   // the newest message wins if he taps Done while iOS is still answering

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.removePendingNotificationRequests(withIdentifiers: ["rest"])
        turn += 1
        let mine = turn
        guard let seconds = (message.body as? NSNumber)?.doubleValue, seconds >= 1 else { return }
        let end = Date().addingTimeInterval(seconds)
        center.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            DispatchQueue.main.async {
                let left = end.timeIntervalSinceNow
                guard ok, mine == self.turn, left > 0.5 else { return }
                let note = UNMutableNotificationContent()
                note.title = "Rest is over"
                note.sound = .default
                let when = UNTimeIntervalNotificationTrigger(timeInterval: left, repeats: false)
                center.add(UNNotificationRequest(identifier: "rest", content: note, trigger: when), withCompletionHandler: nil)
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

/// The backup file (web/public/backup.js). A web view can't save a file by itself, so the app downloads it straight to disk,
/// checks that it is whole, and opens the share sheet (Save to Files, AirDrop, Mail). The page is told how it went: "done", "cancel" or "fail".
final class SaveFile: NSObject, WKScriptMessageHandler, WKDownloadDelegate {
    static let shared = SaveFile()
    weak var webView: WKWebView?
    private var running: WKDownload?   // held while it runs
    private var file: URL?

    // The page sends {path: "/api/backup?photos=1"}. Only the site's own page may ask, and only for the backup.
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard running == nil, message.frameInfo.isMainFrame, message.frameInfo.securityOrigin.host == WebContainer.host,
              let body = message.body as? [String: Any], let path = body["path"] as? String,
              path == "/api/backup?photos=1" || path == "/api/backup?photos=0",
              let url = URL(string: "https://\(WebContainer.host)\(path)"), let wv = webView else { return }
        clean()
        wv.startDownload(using: URLRequest(url: url)) { d in   // sends the page's own cookie, which is the device key
            d.delegate = self
            self.running = d
        }
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { completionHandler(nil); finish("fail"); return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let to = dir.appendingPathComponent((suggestedFilename as NSString).lastPathComponent)
            file = to
            completionHandler(to)
        } catch { completionHandler(nil); finish("fail") }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) { finish("fail") }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = file, isWhole(url), let wv = webView, var top = wv.window?.rootViewController else { finish("fail"); return }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = wv   // an iPad shows it as a popover and needs a place for it
        sheet.popoverPresentationController?.sourceRect = CGRect(x: wv.bounds.midX, y: wv.bounds.midY, width: 1, height: 1)
        sheet.popoverPresentationController?.permittedArrowDirections = []
        sheet.completionWithItemsHandler = { _, done, _, error in
            self.finish(done ? "done" : error != nil ? "fail" : "cancel")
        }
        top.present(sheet, animated: true)
    }

    // A whole file ends with its own "complete" line; one that was cut short does not.
    private func isWhole(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        guard let size = try? h.seekToEnd(), (try? h.seek(toOffset: size > 4000 ? size - 4000 : 0)) != nil,
              let tail = try? h.readToEnd() else { return false }
        let text = String(decoding: tail, as: UTF8.self)
        return text.contains("\nCOMMIT;\n-- complete: ") && text.hasSuffix("\n")
    }

    // The app's own copy goes once it is saved, or when the next one starts. After "cancel" it stays until then: he may have backed out of one way of saving with the share sheet still open.
    private func clean() {
        if let url = file { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        file = nil
    }
    private func finish(_ how: String) {
        if how != "cancel" { clean() }
        running = nil
        webView?.evaluateJavaScript("window.gymBackup && window.gymBackup.saved('\(how)')", completionHandler: nil)
    }
}
