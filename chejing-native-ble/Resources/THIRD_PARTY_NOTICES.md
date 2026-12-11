# 第三方来源

## 深色 MG7 界面使用的车辆图片

- 车辆：名爵 MG7 燃油车；图片来自名爵官方网站公开车型导航。
- 车型页：https://www.saicmg.com/vehicles/sedan/mg7.html
- 图片来源：https://oss.roewe.com.cn/wp-content/uploads/sites/2/2026/11/mg7cxt.png
- 本地文件：`web/mg7.png`，1125 × 492，透明 PNG。图片为车型示意，不代表用户实车颜色或配置。


## MG Linker（杨家三郎 / yangyachao-X）

- 仓库：[MG Linker](https://gitee.com/yangyachao-X/mg-linker)，固定参考提交 `4c12c871b9802a2cb3b11c94aa52f7ac49ece4a2`。
- 上游许可证：[Apache-2.0 原文](LICENSES/Apache-2.0.txt)。
- `web/logic.js` 中的能耗计算改编自 [`EnergyCalculator.kt`](https://gitee.com/yangyachao-X/mg-linker/blob/4c12c871b9802a2cb3b11c94aa52f7ac49ece4a2/app/src/main/java/com/my/mg/util/EnergyCalculator.kt)。保留了大于 5 km 的行程门槛、按容量与百分比估算消耗及 `0.31` 油电折算系数；改为 JavaScript，实现输入校验、禁用冲突快照并按动力类型分别展示油耗和电耗。
- 没有直接打包 Android 应用、车控、登录、私人配置或上游日志。油电折算系数来自上游代码，仅作为本演示的估算值，非认证能耗。

## MGControl（alanpfx）

- 项目：[MGControl-Public](https://github.com/alanpfx/MGControl-Public)，该仓库声明应用完整源码不公开。
- **车境**以其公开介绍中的车况卡片、车型切换和小组件式信息组织为功能参考。不复制 MGControl 代码、IPA、界面设计文件、模型、图标、3D 资产或认证材料。没有将其非商业许可内容重新授权。
- 车型名称仅用于描述模拟示例，不代表车企、MGControl 或 MG Linker 的官方、合并发布或授权。
