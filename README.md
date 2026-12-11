# 车境面板工坊 · Driveframe Studio

一个独立的、本地优先的**燃油车**车况面板设计工作台，并带一条可验证的登录链路。项目根据 [MGControl-Public README](https://github.com/alanpfx/MGControl-Public/blob/main/README.md) 中公开描述的“UI 设计工作台”方向重新实现：调整主题色、明暗模式、卡片/快捷项显示与顺序、圆角、密度和文字尺寸；在手机面板与桌面小组件之间即时预览；将方案导入/导出为 JSON。视觉语言取自参考包「车境 · MG Fusion」的纸感米白 + 松绿 + 青柠高亮，数据模型为汽油车：油量、续航、百公里油耗、水温、机油寿命、胎压。

这是新写的独立实现，不包含 MGControl 的源码、UI 设计原稿、3D 模型、品牌标识或协议材料。未登录时画布使用固定演示数据；连接后换成接口返回的真实车况。

## 打包成 iOS App（IPA）

`ios/` 里是 WKWebView 外壳，GitHub Actions 在 macOS runner 上无签名 archive 并打成未签名 IPA。

```sh
# 本地先验证 Web 资源能打成单文件经典脚本
python3 scripts/bundle-web.py --out ios/DriveframeStudio/www
```

推送后在 Actions 里取 Artifact `DriveframeStudio-unsigned-ipa`；打 `v*` tag 会自动挂到 Release。详见 [ios/README.md](ios/README.md)。

两个必须记住的点：模块脚本在 `file://` 下会被 WebKit 拒绝，所以构建时要打成一个经典脚本并加 `defer`；`file://` 页面 `fetch` 带 `Origin: null`，所以客户端优先走原生网络桥，没有桥才退回 `fetch`。

## 运行

无需安装依赖。ES modules、PWA 与跨域都需要 HTTP 环境：

```sh
# 只做界面设计（静态）
python3 -m http.server 8765

# 带登录联调（静态 + 接口，同一源）
python3 mock/server.py 8799
```

- 纯界面：<http://127.0.0.1:8765/>
- 联调：<http://127.0.0.1:8799/>，服务地址填 `http://127.0.0.1:8799`

## 登录

「账号」页签有两条路，令牌都只写 `localStorage`，不上传。

### 方式一：手动令牌

1. 填服务地址（不含末尾斜杠）
2. 粘贴令牌，`Bearer ` 前缀、空格、换行会自动清掉
3. 点「校验并登录」→ 请求 `GET /api/v1/vehicle/status`

校验失败不会清掉已保存的令牌，画布回落到演示数据；令牌失效与权限不足分开展示。

### 方式二：短信登录（MGControl 线路）

服务地址默认为 `https://mp.ebanma.com`，走 MGControl 0.91.12 随包的登录参数与签名规则：

| 步骤 | 接口 |
|---|---|
| 发码 | `POST /app-mp/uais/1.1/graphicVerificationV2` |
| 登录 | `POST /app-mp/uais/1.0/quickLoginByVcodeV2` |
| 注册设备 | `POST /app-mp/user/1.0/registDeviceIdV2` |
| 车辆列表 | `POST /app-mp/user/1.0/findSimpleBoundVehicleList` |

签名 = `base64url(HMAC-SHA256(key=signingKey, msg=sorted([appType,timestamp,signedPath,dataJSON,signingKey]).join("")))`，
`appType = mgapp`，`timestamp` 为 13 位毫秒，`signedPath` 为完整 `/app-mp/...` 路径；
请求头为 `appType` / `timestamp` / `signedPath` / `signature`，登录后附带 `token`。
发码字段：`mobilePhone` / `NECaptchaValidate` / `captchaId` / `brandCode=2`；人机验证 token 从易盾拿到后粘进「人机验证 token」框。

### 方式二（旧）：自建后端短信登录

1. 填服务地址与手机号（支持 `+86`、空格、短横线，统一归一成 11 位）
2. 「发送验证码」→ `POST /api/v1/auth/sms/send`，成功后按钮进入 60 秒倒计时
3. 填验证码 →「登录并连接」→ `POST /api/v1/auth/sms/verify` 拿到令牌
4. 自动用该令牌再请求一次车况，通过才标记「已连接」

联调环境验证码固定 `123456`，手机号任意合法 11 位。

### 错误码

| 码 | 含义 |
|---|---|
| 14101 | 令牌已失效，需要重新登录 |
| 14102 | 令牌无效，或账号无该车权限 |
| 14108 | 会话过期 |
| 10500 | 验证码错误或已过期 |
| 10001 | 手机号格式不正确 |

未收录的业务码优先显示服务端返回的 `message`，不会只剩一个裸数字。

## 功能

- **外观**：纸感 / 夜行、4 种强调色（松绿、苔绿、燃油棕、石墨）、卡片圆角、画布密度、文字缩放
- **卡片 / 快捷项**：开关显示，上下箭头调整顺序
- **车辆信息**：编辑名称、描述、预览车牌
- **即时预览**：手机画布与桌面小组件双视图；登录后绑定真实油量、续航、油耗、水温、机油寿命、里程、锁态
- **本机保存**：设计方案与令牌都存 `localStorage`
- **JSON 交换**：带版本校验的导入/导出，上限 1 MB
- **PWA**：Service Worker 预缓存，可安装、离线打开

## 项目结构

```text
index.html                 应用入口
styles.css                 响应式样式
manifest.webmanifest       PWA 清单
sw.js                      离线缓存
src/app.js                 UI、预览、登录编排
src/model.js               默认方案、导入校验、顺序操作
src/net/client.js          带超时与单次重试的请求客户端
src/net/auth.js            短信发码 / 校验
src/net/token.js           令牌清洗、校验、存储
src/net/errors.js          业务码映射
mock/server.py             本地联调服务（静态 + 接口）
test/model.test.js         方案模型测试
test/net.test.js           网络层与令牌测试
test/auth.test.js          短信登录测试
assets/mark.svg            原创简易图标
```

## 测试

```sh
node --test
```

24 项，仅用 Node 自带测试运行器，无需 `npm install`。端到端另在 WebKit 实测：手动令牌成功/失效、短信发码倒计时、验证码错误、登录成功后车况刷新。

## 项目来源与许可

产品方向参考上方公开 README 对工作台能力的文字描述；该仓库声明应用 UI 实现、设计原稿和模型资源不公开，并使用自定义非商业协议。Driveframe Studio 未复制这些内容。此新项目目前没有附加开源许可证；如需向第三方再分发或用于其他用途，应先为本项目选择并添加明确许可证。