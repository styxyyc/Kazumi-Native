import Foundation
import KazumiCore
import WebKit

/// Each resolution uses a new ephemeral web view. Only the app's static script runs in the isolated content world.
@MainActor
final class PageResolver: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private var continuation: CheckedContinuation<URL, Error>?
    private var webView: WKWebView?
    private var initialNavigation: WKNavigation?
    private var timeout: Task<Void, Never>?
    private let bridge = "kazumiMedia"

    static func direct(_ url: URL) -> Bool {
        url.isFileURL
            || ["mp4", "m4v", "mov", "m3u8", "m4a", "mp3", "mpd", "mkv", "webm"].contains(
                url.pathExtension.lowercased())
    }

    func resolve(
        _ address: URL, userAgent: String? = nil, referer: String? = nil, html: String? = nil
    ) async throws -> URL {
        guard WebAddress.allowed(address) else { throw MediaError.badAddress }
        if Self.direct(address), html == nil { return address }
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let config = WKWebViewConfiguration()
                config.websiteDataStore = .nonPersistent()
                #if os(iOS)
                config.allowsInlineMediaPlayback = true
                #endif
                config.mediaTypesRequiringUserActionForPlayback = .all
                config.preferences.javaScriptCanOpenWindowsAutomatically = false
                let content = config.userContentController
                content.add(self, contentWorld: .defaultClient, name: bridge)
                content.addUserScript(
                    WKUserScript(
                        source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: false,
                        in: .defaultClient))
                let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 720), configuration: config)
                self.webView = view
                view.customUserAgent = userAgent
                view.navigationDelegate = self
                if let html {
                    initialNavigation = view.loadHTMLString(html, baseURL: address)
                } else {
                    var req = URLRequest(url: address, timeoutInterval: 15)
                    if let referer { req.setValue(referer, forHTTPHeaderField: "Referer") }
                    initialNavigation = view.load(req)
                }
                timeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(18))
                    guard !Task.isCancelled else { return }
                    self?.complete(.failure(MediaError.message("页面未提供可播放的视频地址。请尝试另一条线路或使用媒体直链。")))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.complete(.failure(CancellationError())) }
        }
    }

    private static let script = #"""
        (() => {
          const seen = new Set();
          function offer(value, media) {
            if (!value || seen.has(value)) return;
            try {
              const u = new URL(value, document.baseURI);
              if (u.protocol !== 'https:' || u.username || u.password) return;
              if (!media && !/\.(?:m3u8|mp4|m4v|mov)$/i.test(u.pathname)) return;
              if (/(?:^|\/)(?:ads?|preroll|vast|advert)(?:[./_-]|$)/i.test(u.pathname)) return;
              seen.add(value);
              window.webkit.messageHandlers.kazumiMedia.postMessage(u.href);
            } catch {}
          }
          function scan() {
            for (const v of document.querySelectorAll('video,video source')) {
              offer(v.currentSrc || v.getAttribute('src'), true);
            }
            for (const f of document.querySelectorAll('iframe[src]')) offer(f.src, false);
            for (const e of performance.getEntriesByType('resource')) {
              if (e.initiatorType === 'video' || /\.m3u8(?:[?#]|$)/i.test(e.name)) offer(e.name, false);
            }
          }
          scan();
          const timer = setInterval(scan, 350);
          setTimeout(() => clearInterval(timer), 18000);
        })();
        """#

    func userContentController(
        _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
    ) {
        guard message.name == bridge, let value = message.body as? String, value.utf8.count <= 16384,
            let url = try? WebAddress.checked(value)
        else { return }
        complete(.success(url))
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        if url.absoluteString == "about:blank" { return .allow }
        guard WebAddress.allowed(url), navigationAction.targetFrame != nil else { return .cancel }
        if Self.direct(url) {
            complete(.success(url))
            return .cancel
        }
        return .allow
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        guard let navigation, navigation === initialNavigation else { return }
        if (error as? URLError)?.code != .cancelled { complete(.failure(error)) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        complete(.failure(MediaError.message("网页进程已退出，请重试。")))
    }

    private func complete(_ result: Result<URL, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(
            forName: bridge, contentWorld: .defaultClient)
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
        initialNavigation = nil
        continuation.resume(with: result)
    }
}
