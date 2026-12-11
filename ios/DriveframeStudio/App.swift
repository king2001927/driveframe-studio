import SwiftUI
import UIKit
import WebKit

@main
struct DriveframeStudioApp: App {
    var body: some Scene {
        WindowGroup {
            WebCanvasView()
                .ignoresSafeArea()
                .preferredColorScheme(nil)
        }
    }
}

struct WebCanvasView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> WebCanvasController { WebCanvasController() }
    func updateUIViewController(_ controller: WebCanvasController, context: Context) {}
}

final class WebCanvasController: UIViewController, WKNavigationDelegate, WKScriptMessageHandler {
    private static let bridgeName = "net"
    private static let shareName = "share"

    // 注入到文档开头：把原生回调转成 Promise 的兑现函数
    private static let bridgeSource = """
    (function () {
      window.__driveframeNativePending = window.__driveframeNativePending || {};
      window.__driveframeNativeResolve = function (id, status, text, error) {
        var pending = window.__driveframeNativePending;
        var settle = pending[id];
        if (!settle) { return; }
        delete pending[id];
        settle(status, text, error);
      };
    })();
    """

    private var webView: WKWebView?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 13.0 / 255.0, green: 18.0 / 255.0, blue: 16.0 / 255.0, alpha: 1)

        let contentController = WKUserContentController()
        contentController.add(self, name: Self.bridgeName)
        contentController.add(self, name: Self.shareName)
        contentController.addUserScript(
            WKUserScript(source: Self.bridgeSource, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = contentController
        configuration.allowsInlineMediaPlayback = true
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: view.bounds, configuration: configuration)
        webView.navigationDelegate = self
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.pinchGestureRecognizer?.isEnabled = false
        if #available(iOS 14.0, *) { webView.configuration.ignoresViewportScaleLimits = false }
        webView.allowsBackForwardNavigationGestures = false
        view.addSubview(webView)
        self.webView = webView

        loadBundledPage()
    }

    deinit {
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.bridgeName)
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.shareName)
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    // MARK: - 载入内置页面

    private func loadBundledPage() {
        guard let root = Bundle.main.url(forResource: "www", withExtension: nil) else {
            showBundledError("找不到内置资源目录 www")
            return
        }
        let index = root.appendingPathComponent("index.html")
        guard FileManager.default.fileExists(atPath: index.path) else {
            showBundledError("内置资源里缺少 index.html")
            return
        }
        webView?.loadFileURL(index, allowingReadAccessTo: root)
    }

    private func showBundledError(_ message: String) {
        let html = """
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <body style="margin:0;background:#0d1210;color:#e8f1ea;font:15px -apple-system;padding:32px;line-height:1.7">
        <h2 style="font-size:18px;margin:0 0 12px">页面加载失败</h2>
        <p style="color:#9fb0a5">\(message)</p>
        </body>
        """
        webView?.loadHTMLString(html, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showBundledError(error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showBundledError(error.localizedDescription)
    }

    // MARK: - 原生网络桥

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == Self.shareName {
            if let payload = message.body as? [String: Any],
               let text = payload["text"] as? String {
                presentShare(text: text, filename: (payload["filename"] as? String) ?? "driveframe-log.txt")
            }
            return
        }

        guard message.name == Self.bridgeName,
              let payload = message.body as? [String: Any],
              let requestId = payload["id"] as? String,
              let urlString = payload["url"] as? String,
              let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { return }

        var request = URLRequest(url: url)
        request.httpMethod = (payload["method"] as? String) ?? "GET"
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData

        if let headers = payload["headers"] as? [String: Any] {
            for (key, value) in headers {
                if let text = value as? String { request.setValue(text, forHTTPHeaderField: key) }
            }
        }
        if let body = payload["body"] as? String {
            request.httpBody = body.data(using: .utf8)
        }

        let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let failure = error?.localizedDescription ?? ""
            DispatchQueue.main.async {
                guard let webView = self?.webView else { return }
                let script = "window.__driveframeNativeResolve(\(Self.jsString(requestId)), \(status), \(Self.jsString(text)), \(Self.jsString(failure)))"
                webView.evaluateJavaScript(script, completionHandler: nil)
            }
        }
        task.resume()
    }

    // MARK: - 分享面板

    private func presentShare(text: String, filename: String) {
        let safeName = filename.isEmpty ? "driveframe-log.txt" : filename
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(safeName)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            if let popover = activity.popoverPresentationController {
                popover.sourceView = self.view
                popover.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 0, height: 0)
                popover.permittedArrowDirections = []
            }
            self.present(activity, animated: true)
        }
    }

    private static func jsString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: []),
              let wrapped = String(data: data, encoding: .utf8)
        else { return "\"\"" }
        return String(wrapped.dropFirst().dropLast())
    }
}