import UIKit
import WebKit

final class NECaptcha: NSObject, WKScriptMessageHandler, UIAdaptivePresentationControllerDelegate {
    private var onResult: ((Result<String, MGError>) -> Void)?
    private let web: WKWebView
    private var running = false
    private var navigation: UINavigationController?
    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let scripts = WKUserContentController()
        config.userContentController = scripts
        web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .systemBackground
        super.init()
        scripts.add(self, name: "challenge")
    }
    func present(from host: UIViewController?, completion: @escaping (Result<String, MGError>) -> Void) {
        guard !running, let host = host else { completion(.failure(.captchaFailed)); return }
        running = true
        onResult = completion
        web.navigationDelegate = self
        web.loadHTMLString(Self.page, baseURL: nil)
        let controller = CaptchaController(web: web)
        controller.onCancel = { [weak self] in self?.finish(.failure(.cancelled)) }
        let nav = UINavigationController(rootViewController: controller)
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController { sheet.detents = [.large()]; sheet.prefersGrabberVisible = false }
        nav.view.backgroundColor = .systemBackground
        navigation = nav
        host.present(nav, animated: true) { [weak self] in
            nav.presentationController?.delegate = self
        }
    }
    private func finish(_ result: Result<String, MGError>) {
        guard running else { return }
        running = false
        web.stopLoading()
        let deliver = onResult; onResult = nil
        let done: () -> Void = { deliver?(result) }
        navigation?.presentationController?.delegate = nil
        if let nav = navigation { nav.dismiss(animated: true, completion: done) }
        else { done() }
        navigation = nil
    }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "challenge", let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        switch kind {
        case "ok":
            guard let raw = body["value"] as? String else { finish(.failure(.captchaFailed)); return }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, value.utf8.count <= 16384 else { finish(.failure(.captchaFailed)); return }
            finish(.success(value))
        case "error": finish(.failure(.captchaFailed))
        case "cancel": finish(.failure(.cancelled))
        default: break
        }
    }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finish(.failure(.cancelled)) }
    private static let page = """
    <!doctype html><html lang="zh-CN"><head><meta charset="utf-8"/><meta name="viewport" content="width=device-width,initial-scale=1"/>
    <style>html,body{margin:0;background:#f6f8fc;color:#172033;font-family:-apple-system,sans-serif}
    h1{font-size:17px;margin:0}header{padding:20px 16px;background:white}section{display:flex;justify-content:center;padding:24px 10px;min-height:350px;box-sizing:border-box}
    p{text-align:center;color:#667085;padding:0 20px;font-size:14px;line-height:1.7}button{border:0;border-radius:12px;padding:12px 22px;background:#1769e0;color:white}</style></head><body>
    <header><h1>安全验证</h1></header><section id="slot"></section><p id="hint">正在加载验证组件…</p>
    <div style="text-align:center"><button id="close" type="button">取消</button></div>
    <script>
    const send=o=>window.webkit.messageHandlers.challenge.postMessage(o);
    document.getElementById('close').onclick=()=>send({kind:'cancel'});
    let settled=false;
    function finish(value,message){if(settled)return;settled=true;document.getElementById('hint').textContent=message||'验证未完成';send(value?{kind:'ok',value}:{kind:'error'});}
    let timer=setTimeout(()=>finish(null,'验证组件加载超时，请重试。'),25000);
    function boot(){clearTimeout(timer);if(settled)return;
    if(typeof window.initNECaptcha!=='function'){finish(null,'验证组件不可用。');return;}
    document.getElementById('hint').textContent='请完成滑动验证。';
    window.initNECaptcha({captchaId:'b4800c43901c4113856a95938560ae0a',element:'#slot',mode:'float',width:'300px',
    onVerify(error,ret){if(error||!ret||typeof ret.validate!=='string'||!ret.validate.trim()||ret.validate.length>16384){finish(null,'验证未完成，请重试。');return;}finish(ret.validate,'验证已完成');}},()=>finish(null,'验证组件初始化失败。'),()=>finish(null,'验证未完成，请重试。'));}
    </script><script src="https://cstaticdun.126.net/load.min.js" onload="boot()" onerror="finish(null,'验证组件加载失败，请检查网络。')"></script></body></html>
    """
}
extension NECaptcha: WKNavigationDelegate {
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(.failure(.captchaFailed)) }
}
final class CaptchaController: UIViewController {
    let web: WKWebView
    var onCancel: (() -> Void)?
    init(web: WKWebView) { self.web = web; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "人机验证"
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "取消", style: .plain, target: self, action: #selector(cancel))
        view.addSubview(web)
        web.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([web.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),web.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),web.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),web.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)])
    }
    @objc func cancel() { if let onCancel = onCancel { onCancel() } else { dismiss(animated: true) } }
}
