import SwiftUI
import UIKit
import WebKit

@main
struct ChejingApp: App {
    var body: some Scene {
        WindowGroup {
            ChejingCanvas().ignoresSafeArea()
        }
    }
}
struct ChejingCanvas: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> ChejingController { ChejingController() }
    func updateUIViewController(_ controller: ChejingController, context: Context) {}
}
private final class ScriptProxy: NSObject, WKScriptMessageHandler {
    weak var target: ChejingController?
    init(_ target: ChejingController) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.handle(message)
    }
}
final class ChejingController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private var web: WKWebView!
    private let bluetooth = NativeBluetooth()
    private var observers: [NSObjectProtocol] = []
    private var tasks: [String: URLSessionDataTask] = [:]
    private var requestRegistry = BridgeRequestRegistry()
    private var taskReplies: [String: String] = [:]
    private static let bootstrap = """
    (()=>{
      const pending = new Map();
      let sequence=0;
      const page=Date.now().toString(36)+'-'+Math.random().toString(36).slice(2);
      window.__chejingResolve=(id,value,error)=>{
        const p=pending.get(id);if(!p)return;pending.delete(id);clearTimeout(p.timer);
        if(error){p.reject(new Error(error));}else{p.resolve(value);}
      };
      window.__chejingEvent=(name,detail)=>window.dispatchEvent(new CustomEvent(name,{detail}));
      window.ChejingNative=Object.freeze({
        version:'0.6.2',
        request:(channel,payload={})=>new Promise((resolve,reject)=>{
          const id='n'+page+'-'+(++sequence);
          const timer=setTimeout(()=>{pending.delete(id);reject(new Error('原生操作超时'));},channel==='share'?300000:30000);
          pending.set(id,{resolve,reject,timer});
          window.webkit.messageHandlers[channel].postMessage({...payload,id});
        })
      });
    })();
    """
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(red: 0.035, green: 0.051, blue: 0.102, alpha: 1) : UIColor(red: 0.949, green: 0.965, blue: 0.984, alpha: 1)
        }
        let controller = WKUserContentController()
        let proxy = ScriptProxy(self)
        for name in ["ble", "network", "share", "app", "appearance"] { controller.add(proxy, name: name) }
        controller.addUserScript(WKUserScript(source: Self.bootstrap, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let initial = "window.chejingInitialAppearance=" + Self.json(appearance) + ";"
        controller.addUserScript(WKUserScript(source: initial, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.allowsInlineMediaPlayback = true
        config.ignoresViewportScaleLimits = false
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.translatesAutoresizingMaskIntoConstraints = false
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = view.backgroundColor
        web.scrollView.pinchGestureRecognizer?.isEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        view.addSubview(web)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: view.topAnchor), web.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor), web.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        bluetooth.onEvent = { [weak self] value in self?.event("chejing-bluetooth", value) }
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.bluetooth.suspend() })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.bluetooth.resume() })
        if let folder = Bundle.main.url(forResource: "web", withExtension: nil) {
            web.loadFileURL(folder.appendingPathComponent("index.html"), allowingReadAccessTo: folder)
        }
    }
    private var appearance: String { UserDefaults.standard.string(forKey: "chejing.appearance") ?? "system" }
    private func applyAppearance() {
        let style: UIUserInterfaceStyle = appearance == "dark" ? .dark : (appearance == "light" ? .light : .unspecified)
        view.window?.overrideUserInterfaceStyle = style
        setNeedsStatusBarAppearanceUpdate()
        view.window?.rootViewController?.setNeedsStatusBarAppearanceUpdate()
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyAppearance()
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applyAppearance()
    }
    override var preferredStatusBarStyle: UIStatusBarStyle { .default }
    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) }; tasks.values.forEach { $0.cancel() } }

    private static func json(_ value: Any) -> String {
        guard let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]),
              let text = String(data: bytes, encoding: .utf8) else { return "null" }
        return text
    }
    private func resolve(_ id: String, _ value: Any = NSNull(), error: String? = nil) {
        let failure: Any = error.map { $0 as Any } ?? NSNull()
        web.evaluateJavaScript("window.__chejingResolve(\(Self.json(id)),\(Self.json(value)),\(Self.json(failure)))", completionHandler: nil)
    }
    private func event(_ name: String, _ detail: [String: Any]) {
        web.evaluateJavaScript("window.__chejingEvent(\(Self.json(name)),\(Self.json(detail)))", completionHandler: nil)
    }
    func handle(_ message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.isFileURL == true,
              let payload = message.body as? [String: Any], let id = payload["id"] as? String else { return }
        switch message.name {
        case "appearance":
            guard let mode = payload["mode"] as? String, ["light", "dark", "system"].contains(mode) else {
                resolve(id, error: "外观选项无效"); return
            }
            UserDefaults.standard.set(mode, forKey: "chejing.appearance")
            applyAppearance()
            resolve(id, mode)
        case "ble":
            switch payload["action"] as? String {
            case "context":
                do {
                    let account = payload["account"] as? String
                    let vehicle = payload["vehicle"] as? String
                    let expiry = (payload["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
                    try bluetooth.setContext(account: account, vehicle: vehicle, expiresAt: expiry)
                    resolve(id, bluetooth.snapshot())
                } catch { resolve(id, error: "账号车辆上下文无效，请重新登录") }
            case "state": bluetooth.resume(); resolve(id, bluetooth.snapshot())
            case "scan": bluetooth.startScan(); resolve(id, bluetooth.snapshot())
            case "stop": bluetooth.stopScan(); resolve(id, bluetooth.snapshot())
            case "connect":
                guard let device = payload["device"] as? String else { resolve(id, error: "请先选择设备"); return }
                bluetooth.connect(id: device); resolve(id, bluetooth.snapshot())
            case "disconnect": bluetooth.disconnect(); resolve(id, bluetooth.snapshot())
            case "prepare": bluetooth.prepareTransport(); resolve(id, bluetooth.snapshot())
            default: resolve(id, error: "未知蓝牙操作")
            }
        case "network": sendRequest(id, payload)
        case "share": share(id, payload)
        case "app":
            guard let route = payload["route"] as? String,
                  ["mgcontrol://bluetooth", "app-settings:"].contains(route),
                  let url = URL(string: route) else { resolve(id, error: "该页面入口未配置"); return }
            UIApplication.shared.open(url, options: [:]) { [weak self] opened in
                self?.resolve(id, ["opened": opened], error: opened ? nil : "请先安装 MGControl 0.92.1")
            }
        default: resolve(id, error: "未知原生功能")
        }
    }
    private func sendRequest(_ id: String, _ payload: [String: Any]) {
        if payload["action"] as? String == "cancel", let requestID = payload["requestID"] as? String {
            requestRegistry.cancel(requestID)
            tasks.removeValue(forKey: requestID)?.cancel()
            if let original = taskReplies.removeValue(forKey: requestID) { resolve(original, error: "操作已取消") }
            resolve(id, ["cancelled": true]); return
        }
        guard let text = payload["url"] as? String, let url = URL(string: text), let host = url.host?.lowercased(),
              (url.scheme == "https" && host == "mp.ebanma.com") || (url.scheme == "http" && ["127.0.0.1", "localhost", "::1"].contains(host)) else {
            resolve(id, error: "网络地址不在车镜配置范围"); return
        }
        let method = (payload["method"] as? String ?? "GET").uppercased()
        guard ["GET", "POST"].contains(method) else { resolve(id, error: "请求方式不支持"); return }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 22
        if let headers = payload["headers"] as? [String: String] {
            for (name, value) in headers where !["host", "connection", "content-length"].contains(name.lowercased()) {
                request.setValue(value, forHTTPHeaderField: name)
            }
        }
        if let body = payload["body"] as? String {
            guard body.utf8.count < 262144 else { resolve(id, error: "请求内容过大"); return }
            request.httpBody = body.data(using: .utf8)
        }
        let taskKey = (payload["requestID"] as? String) ?? id
        guard tasks[taskKey] == nil, let identity = requestRegistry.begin(taskKey) else { resolve(id, error: "请等待当前请求完成"); return }
        taskReplies[taskKey] = id
        tasks[taskKey] = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self, self.requestRegistry.finish(taskKey, identity: identity) else { return }
                self.taskReplies.removeValue(forKey: taskKey)
                self.tasks.removeValue(forKey: taskKey)
                if let error { self.resolve(id, error: error.localizedDescription); return }
                guard let data, data.count <= 524288 else { self.resolve(id, error: "响应内容异常"); return }
                self.resolve(id, ["status": (response as? HTTPURLResponse)?.statusCode ?? 0, "text": String(data: data, encoding: .utf8) ?? ""])
            }
        }
        tasks[taskKey]?.resume()
    }
    private func share(_ id: String, _ payload: [String: Any]) {
        guard presentedViewController == nil else { resolve(id, error: "请先关闭当前窗口"); return }
        guard let text = payload["text"] as? String, text.utf8.count < 2097152 else { resolve(id, error: "日志内容异常"); return }
        let raw = payload["filename"] as? String ?? "chejing-diagnostics.log"
        let name = URL(fileURLWithPath: raw).lastPathComponent
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent(name.isEmpty ? "chejing-diagnostics.log" : name)
            try text.write(to: file, atomically: true, encoding: .utf8)
            let activity = UIActivityViewController(activityItems: [file], applicationActivities: nil)
            if let popover = activity.popoverPresentationController {
                popover.sourceView = view; popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            }
            activity.completionWithItemsHandler = { [weak self] _, completed, _, _ in
                try? FileManager.default.removeItem(at: directory)
                self?.resolve(id, ["shared": completed])
            }
            present(activity, animated: true)
        } catch { resolve(id, error: "日志文件创建失败") }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        event("chejing-bluetooth", bluetooth.snapshot())
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard presentedViewController == nil else { completionHandler(false); return }
        let alert = UIAlertController(title: "车镜", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "确认", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard presentedViewController == nil else { completionHandler(); return }
        let alert = UIAlertController(title: "车镜", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "知道了", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        if navigationAction.targetFrame?.isMainFrame == true && !url.isFileURL {
            decisionHandler(.cancel)
            if ["https", "maps"].contains(url.scheme ?? "") { UIApplication.shared.open(url) }
            return
        }
        decisionHandler(.allow)
    }
}
