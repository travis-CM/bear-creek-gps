import SwiftUI
import WebKit
import UIKit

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
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.isOpaque = false
        wv.backgroundColor = UIColor(red: 0.067, green: 0.075, blue: 0.082, alpha: 1)
        wv.scrollView.backgroundColor = wv.backgroundColor
        wv.allowsBackForwardNavigationGestures = false
        wv.navigationDelegate = context.coordinator
        wv.uiDelegate = context.coordinator
        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.pull(_:)), for: .valueChanged)
        wv.scrollView.refreshControl = refresh
        context.coordinator.webView = wv
        HealthSync.shared.webView = wv
        // The site only answers the phone it paired with (see DeviceKey.swift).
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
        @objc func pull(_ sender: UIRefreshControl) { webView?.reload(); sender.endRefreshing() }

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
