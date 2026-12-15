import SwiftUI
import WebKit

struct MGAuthChallengeSheet: View {
    let captchaID: String
    let complete: (Result<String, MGAuthError>) -> Void
    var body: some View {
        NavigationView {
            MGAuthChallengeWeb(captchaID:captchaID, complete:complete)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.principal) { Text("人机验证").font(.headline) }
                    ToolbarItem(placement:.cancellationAction) {
                        Button("取消") { complete(.failure(.cancelled)) }
                    }
                }
        }.navigationViewStyle(.stack)
    }
}

private struct MGAuthChallengeWeb: UIViewRepresentable {
    let captchaID: String
    let complete: (Result<String, MGAuthError>) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(complete:complete) }
    func makeUIView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        settings.defaultWebpagePreferences.allowsContentJavaScript = true
        settings.userContentController.add(context.coordinator, name:"challenge")
        let web = WKWebView(frame:.zero, configuration:settings)
        web.isOpaque = false
        web.backgroundColor = .systemBackground
        web.loadHTMLString(Self.page(captchaID:captchaID), baseURL:nil)
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.stopLoading()
        uiView.configuration.userContentController.removeScriptMessageHandler(forName:"challenge")
        coordinator.cancel()
    }
    final class Coordinator: NSObject, WKScriptMessageHandler {
        let complete: (Result<String, MGAuthError>) -> Void
        private var finished = false
        init(complete: @escaping (Result<String, MGAuthError>) -> Void) { self.complete = complete }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !finished, message.name == "challenge", let body = message.body as? [String:Any],
                  let kind = body["kind"] as? String else { return }
            switch kind {
            case "ok":
                guard let value = body["value"] as? String else { finish(.failure(.malformedResponse)); return }
                let token = value.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !token.isEmpty, token.utf8.count <= 16384 else { finish(.failure(.missingChallenge)); return }
                finish(.success(token))
            case "error": finish(.failure(.missingChallenge))
            case "cancel": finish(.failure(.cancelled))
            default: break
            }
        }
        func finish(_ result: Result<String, MGAuthError>) {
            guard !finished else { return }
            finished = true
            complete(result)
        }
        func cancel() { finish(.failure(.cancelled)) }
    }
    private static func page(captchaID: String) -> String {
        let id = captchaID.utf8.filter { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 95 }.map { String(UnicodeScalar($0)) }.joined()
        return """
        <!doctype html><html lang="zh-CN"><head><meta charset="utf-8"/><meta name="viewport" content="width=device-width,initial-scale=1"/>
        <style>html,body{margin:0;background:#f6f8fc;color:#172033;font-family:-apple-system,sans-serif}section{display:flex;justify-content:center;padding:24px 10px;min-height:320px;box-sizing:border-box}p{text-align:center;color:#667085;font-size:14px;line-height:1.7}</style></head>
        <body><section id="slot"></section><p id="hint">正在加载验证组件…</p>
        <script>
        const send=o=>window.webkit.messageHandlers.challenge.postMessage(o);
        let settled=false;
        function finish(value){if(settled)return;settled=true;send(value?{kind:'ok',value}:{kind:'error'});}
        let timer=setTimeout(()=>finish(null),25000);
        function boot(){clearTimeout(timer);if(typeof window.initNECaptcha!=='function'){finish(null);return;}
        document.getElementById('hint').textContent='请完成滑动验证。';
        window.initNECaptcha({captchaId:'\(id)',element:'#slot',mode:'float',width:'300px',
        onVerify(error,ret){if(error||!ret||typeof ret.validate!=='string'||!ret.validate.trim()||ret.validate.length>16384){finish(null);return;}finish(ret.validate);}},
        ()=>finish(null),()=>finish(null));}
        </script><script src="https://cstaticdun.126.net/load.min.js" onload="boot()" onerror="finish(null)"></script></body></html>
        """
    }
}
