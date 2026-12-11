# 车境蓝牙 0.4.0（40）

以车境 MG7 深色版 0.3.2 的页面和车况功能为基础，新增原生 CoreBluetooth 接口。独立应用标识 `app.mgfusion.bletest`，与 `app.mgfusion.offline` 稳定版共存。

## 已实现

- 系统蓝牙权限、12 秒附近设备扫描、实际 RSSI、显式选择连接、断开及后台停止。
- 连接后发现 GATT 服务；仅在同一服务的唯一 FFE1（read + notify）、FFFD（writeWithoutResponse）、FFFE（notify）三元组完整检测后报告兼容。
- 用户点击“初始化协议传输”后，读取并订阅 FFE1，随后订阅 FFFE。分包、CRC16、重组与写入队列根据用户提供 MGControl 0.91.12 的离线证据兼容实现。
- 原生 URLSession 网络桥、确认弹窗、系统诊断文件分享。
- 已保留稳定版燃油字段及上报时间、有限手动刷新流程。

## 尚未完成

**本工程不是完整可用的数字钥匙移植。** 尚未接通绑定账号/VIN/本机的合法钥匙领取、有效期核验、Keychain 凭据存储、双向认证、服务端签名时间、认证后初始化与开关锁回执。`authenticated` 和 `digitalKeyReady` 始终为 false，近车解锁和离车闭锁保持禁用。扫描结果不是车辆身份验证，传输就绪不是钥匙可用。

不会读取其他 App 的 Keychain，也不以修改 bundle ID 或权限来代替钥匙授权。可由用户显式点击打开已安装 MGControl 的蓝牙页面，该入口仅是跳转。

## 验证

GitHub Actions 在 macOS 上编译原生 iOS 15+ arm64 App，并执行纯 Swift 分包 CRC/边界/重组/队列测试。硬件扫描、配对和车辆互操作需要在 iPhone 及授权车辆上实测。未进行真实车辆指令测试。

源码：`Sources/`；网页：`Resources/web/`；构建：`ChejingBLE.xcodeproj`；纯算法测试：`Tests/BLECodecSmoke.swift`。
