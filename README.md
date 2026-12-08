# PinePoints

PinePoints 是一个原生 Swift macOS 菜单栏应用。圣诞树悬挂在鼠标点击位置，树顶星尖就是点击热点。移动时树身随惯性摆动，急停会从枝头抖落雪花；左键按压树身并从点击处推开雪花，向上滚动会短暂托起飘雪。

## 构建与启动

需要 macOS 14+ 与提供 Swift 6 的 Command Line Tools。项目通过 SwiftPM 构建，零第三方依赖，仅依赖系统自带框架。

```sh
swift test && ./scripts/build_app.sh
open dist/PinePoints.app
```

打包脚本执行 Release 构建，创建并校验本地临时签名的 `dist/PinePoints.app`，适合在本机构建和使用。

## 菜单栏与行为

点击菜单栏中的小树图标可以暂停效果、保留系统箭头、切换拖尾或积雪，以及调整树的大小和灯光。菜单中的偏好会在重新启动后保留，灯光默认跟随系统深浅色外观自动昼夜点灯。

遇到文字、缩放或其他特殊指针时，PinePoints 会恢复系统指针。全屏、低电量模式或减弱动态效果会停止新粒子，并让树回到静止状态。积雪位于底部 Dock 的上沿（使用侧边 Dock 或隐藏 Dock 时落在屏幕底缘），约 20 秒自然融化；让指针贴着积雪线横向扫过可以扬起雪雾。

选择「退出并恢复系统指针」或在菜单内按 `⌘Q` 退出。需要同时看到系统箭头和圣诞树时，取消勾选「隐藏系统默认箭头」。PinePoints 使用 AppKit 的鼠标事件监听和公开窗口信息，启动时无需开启辅助功能或屏幕录制权限。后台隐藏箭头依赖 macOS 的 SkyLight 接口，接口失效时会保留系统指针。

## 代码结构

- `Sources/PineCore`：纯 Swift 物理与策略层（光标策略、钟摆、粒子、脉冲与积雪模拟），仅导入 `Foundation`，便于未来向其他平台移植。
- `Sources/PinePoints`：macOS 原生外壳（菜单栏、系统光标与环境监听、分屏覆盖窗，以及 2×/3× Retina 程序化精灵绘制）。
- `Tests/PineCoreTests`：基于 Swift Testing 的单元测试。

## License

MIT License — 详见 [LICENSE](LICENSE)。
