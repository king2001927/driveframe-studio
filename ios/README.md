# iOS 外壳与 IPA 构建

这个目录把 `driveframe-studio` 的燃油车面板界面装进一个 WKWebView 原生壳，由 GitHub Actions 在 macOS runner 上无签名 archive，再打包成未签名 `.ipa`。

## 为什么需要打包脚本

Web 版用 `<script type="module">`。WebKit 在 `file://` 下按 CORS 规则拒绝模块脚本，直接塞进 App 会白屏。所以构建时先跑：

```sh
python3 scripts/bundle-web.py --out ios/DriveframeStudio/www
```

它做三件事：按依赖顺序把 7 个 ES module 拼成单个经典脚本、去掉 `import`/`export`、把 `index.html` 的模块标签换成带 `defer` 的普通标签。`defer` 不能省——模块本来就是延迟执行的，换成经典脚本后不加 `defer` 会在 DOM 就绪前跑。

## 为什么有原生网络桥

`file://` 页面发 `fetch` 会带 `Origin: null`，真实接口通常会拒。所以 `src/net/client.js` 优先探测 `window.webkit.messageHandlers.net`：

- 有桥 → `postMessage` 交给原生 `URLSession` 发，回调用 `window.__driveframeNativeResolve(id, status, text, error)` 兑现 Promise
- 没桥 → 退回普通 `fetch`，浏览器里行为不变

桥只放行 `http` / `https`，其它 scheme 直接丢弃。

## 本地构建（需要 macOS + Xcode）

```sh
brew install xcodegen
python3 scripts/bundle-web.py --out ios/DriveframeStudio/www
cd ios && xcodegen generate
xcodebuild -project DriveframeStudio.xcodeproj -scheme DriveframeStudio \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -archivePath build/DriveframeStudio.xcarchive archive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM=""
```

打包：

```sh
mkdir -p build/ipa/Payload
cp -R build/DriveframeStudio.xcarchive/Products/Applications/DriveframeStudio.app build/ipa/Payload/
cd build/ipa && zip -qry ../../DriveframeStudio-unsigned.ipa Payload
```

## CI 触发

- push 到 `main` 且改动 `src/`、`ios/`、`scripts/`、页面或样式时
- 手动 `workflow_dispatch`
- 打 `v*` tag 时额外挂到 Release

产物：Artifact `DriveframeStudio-unsigned-ipa` → `DriveframeStudio-unsigned.ipa`（`Payload/DriveframeStudio.app`，arm64，iOS 15.0+）。

失败时自动上传 `archive-log`。

## 安装

未签名包不能直装，任选其一：

| 方式 | 说明 |
|---|---|
| TrollStore | 直接装未签名 IPA（需对应系统版本支持） |
| Sideloadly / AltStore | 用你自己的 Apple ID 重签后安装，7 天有效 |
| Xcode | 改 bundle id 后用免费账号真机运行 |

Bundle id 是 `studio.driveframe.app`，重签前建议改成你自己的，避免与已装应用冲突。

## 已验证 / 未验证

- 已验证（Linux）：打包产物 `node --check` 通过、无残留模块语法、在 WebKit 里实际加载并完成令牌登录，界面与日志正常。
- 未验证（本机无 Xcode）：`xcodebuild` 编译、`xcodegen` 工程生成、真机安装。这些在 CI 日志里能看到。