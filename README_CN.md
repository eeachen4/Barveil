# Barveil

[![CI](https://github.com/eeachen4/Barveil/actions/workflows/ci.yml/badge.svg)](https://github.com/eeachen4/Barveil/actions/workflows/ci.yml)
[![Platform](https://img.shields.io/badge/macOS-14.0%2B-blue.svg)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.10%2B-orange.svg)](https://swift.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

[English](README.md) | 简体中文

原生 macOS 状态栏图标管理工具（`com.barveil.app`），基于 **Swift + AppKit + SwiftUI** 开发，最低支持 **macOS 14.0**。

<p align="center">
  <img src="docs/images/social-preview.png" alt="Barveil — 原生 macOS 状态栏图标管理工具" width="860" />
</p>

Barveil 采用面向新旧系统的双引擎架构（macOS 14–26 与 macOS 27+），支持一键隐藏/收起状态栏图标、刘海屏 Ice Bar 风格毛玻璃悬浮副栏预览，以及通过代理图标自定义替换第三方应用状态栏 Icon——**核心隐藏与代理图标功能无需授予“屏幕录制”权限即可完整运行**。

---

## 实机效果截图

| 收起后的极简状态栏 | 毛玻璃悬浮副栏（单次高清捕获 16 枚隐藏图标） |
| --- | --- |
| ![收起状态栏](docs/images/menubar-collapsed.png) | ![悬浮副栏预览](docs/images/floating-bar.png) |

| 自定义代理图标（`18×18 pt` 模板色自适应） | 原生设置界面（`NavigationSplitView`） |
| --- | --- |
| ![代理图标效果](docs/images/menubar-proxy-icon.png) | ![设置界面](docs/images/settings-general.png) |

<details>
<summary>查看更多设置界面截图（自定义图标 & 权限中心）</summary>

| 自定义代理图标管理 | 实时权限中心 |
| --- | --- |
| ![自定义图标](docs/images/settings-custom-icons.png) | ![权限中心](docs/images/settings-permissions.png) |

</details>

---

## 为什么选择 Barveil？

| 能力维度 | Barveil | 常见状态栏工具 |
| --- | --- | --- |
| **零录屏强依赖** | ✅ 核心隐藏与代理图标无需“屏幕录制”权限 | 往往首次启动即要求录屏权限 |
| **杜绝常驻 `SCStream` 轮询** | ✅ 仅副栏打开瞬间单次并发抓图，关闭即释放缓存 | 部分工具长期占用抓屏流 |
| **版本双引擎架构** | ✅ `Legacy`（macOS 14–26）+ `Modern`（macOS 27+ `MenuBarAgent` 就绪） | 多为单一实现 |
| **第三方状态栏换 Icon** | ✅ 内置 SF Symbol / `18×18 pt` PNG & SVG 代理图标引擎 | 较少支持或需付费扩展 |
| **退出防丢失保障** | ✅ `applicationWillTerminate` + `SIGTERM`/`SIGINT` + `backup.json` 回滚 | 实现不一 |
| **分发与协议** | ✅ Universal Binary（`arm64 + x86_64`）、Homebrew 一键安装、MIT 开源 | 部分闭源或收费 |

---

## 通过 Homebrew 安装

```bash
brew install --cask eeachen4/tap/barveil
```

> **自签名预览版说明**：如果首次打开被 macOS Gatekeeper 拦截，可在终端执行以下命令放行：
> ```bash
> xattr -cr /Applications/Barveil.app
> ```

后续升级：

```bash
brew upgrade --cask barveil
```

---

## 核心特性

- **版本双引擎自动路由（`EngineRouter`）**
  - **Legacy 引擎（`macOS 14–26`）**：双 `NSStatusItem` 推挤隐藏（主控制按钮 + 左侧分隔符，折叠时宽度设为 `10_000 pt`，展开时复位为 `NSStatusItem.variableLength`）；支持默认 `⌃⌥H` 全局热键（Carbon `RegisterEventHotKey`）、鼠标移出菜单栏延时自动收起，以及外接无刘海显示器自动展开（基于 `NSScreen.main?.auxiliaryTopLeftArea != nil`）。
  - **Modern 引擎（`macOS 27+`）**：面向 `MenuBarAgent` 单窗口架构设计。无需录屏权限，通过 `NSWorkspace` 与控制中心配置读取应用列表；修改配置前自动将原始状态原子备份至 `~/Library/Application Support/Barveil/backup.json`，支持展开或退出时精准回滚（含移除原本不存在的键值），未授权完全磁盘访问时防御性返回权限提示，绝不崩溃。
- **刘海屏悬浮副栏预览（`macOS 14–26`）**
  - 通过 `CGWindowListCopyWindowInfo` 过滤 `kCGStatusWindowLevel` 层级窗口，精确定位分隔符左侧的隐藏图标。
  - 打开副栏瞬间通过 `ScreenCaptureKit`（`SCScreenshotManager.captureImage` + `withTaskGroup`）并发抓取单次高清单帧快照，关闭立即释放缓存——**严禁常驻 `SCStream` 后台轮询**。
  - 若未授予“屏幕录制”权限，自动降级显示 App 图标并附带可选授权入口。
  - 无边框非激活毛玻璃 `NSPanel` 锚定在主按钮正下方 `6 pt`，自动做多屏左右边缘防溢出裁剪，支持点击外部或按 `Esc` 淡出关闭；点击转发优先走 Accessibility（`AXUIElement`），不响应时自动兜底“保存鼠标坐标 → 临时展开 → 合成 `CGEvent` 点击 → 瞬移鼠标回原位 → 菜单关闭自动收起”。
- **代理图标引擎（自定义修改状态栏 Icon）**
  - 为任意第三方应用创建自定义代理 `NSStatusItem`，支持 SF Symbol 或导入本地 PNG/SVG（自动缩放裁剪为 `18×18 pt` 并支持 Monochrome 模板色深浅自适应）。
  - 监听 `NSWorkspace` 应用启动/退出通知，目标应用启动时自动挂载、退出时自动销毁。
  - 左键支持原图标转发（`AXUIElement` 优先，失败降级 `activate()`）、直接激活应用或打开 Deep Link URL；右键弹出快捷菜单（更换图标、恢复原图标、打开设置）。
- **退出防丢失保护**
  - 在 `applicationWillTerminate`、`SIGTERM`、`SIGINT` 钩子中无条件调用 `restoreAllOnExit()`，确保隐藏图标绝不残留丢失。

---

## 项目架构

```text
Barveil/
├── App/
│   ├── BarveilApp.swift                   # SwiftUI @main 入口与 Settings 场景
│   └── AppDelegate.swift                  # 生命周期、信号捕获与各引擎/副栏/代理组装
├── Core/
│   ├── Engine/
│   │   ├── MenuBarItem.swift              # 统一状态栏图标模型与展开模式
│   │   ├── MenuBarEngine.swift            # 引擎协议与领域错误定义
│   │   ├── EngineRouter.swift             # 按系统大版本路由：<= 26 Legacy / >= 27 Modern
│   │   ├── LegacyHidingStateMachine.swift # 推挤隐藏、自动收起与多屏适配纯状态机
│   │   ├── LegacyMenuBarEngine.swift      # macOS 14–26 双 NSStatusItem 引擎
│   │   ├── ModernMenuBarEngine.swift      # macOS 27+ MenuBarAgent 适配层
│   │   ├── ControlCenterConfigStore.swift # 控制中心 plist 安全读写、Dry-Run 与 backup.json 回滚
│   │   ├── GlobalHotkeyManager.swift      # Carbon 全局快捷键管理（默认 ⌃⌥H）
│   │   ├── PreferencesStore.swift         # 统一 JSON 偏好设置原子持久化
│   │   └── LaunchAtLoginManager.swift     # SMAppService.mainApp 开机自启封装
│   ├── Permissions/
│   │   └── PermissionManager.swift        # 辅助功能 / 完全磁盘访问 / 屏幕录制检测与系统设置深链
│   ├── Capture/
│   │   ├── MenuBarWindowScanner.swift     # kCGStatusWindowLevel 窗口扫描与过滤
│   │   ├── MenuBarCaptureService.swift    # 单次并发 SCScreenshotManager 抓图与降级图标
│   │   ├── FloatingBarLayout.swift        # 6pt 锚定与屏幕左右边缘防溢出坐标计算
│   │   └── FloatingBarClickForwarder.swift# AXUIElement 优先 + CGEvent 兜底点击转发
│   └── Proxy/
│       ├── ProxyIconConfig.swift          # 代理图标配置模型
│       ├── ProxyIconManager.swift         # 动态 NSStatusItem 生命周期与 18×18 pt 渲染
│       └── EventForwarder.swift           # 左键事件分发与右键快捷菜单
├── UI/
│   ├── FloatingBar/
│   │   ├── FloatingBarPanel.swift         # 无边框非激活毛玻璃 NSPanel
│   │   ├── FloatingBarView.swift          # Ice Bar 悬浮副栏视图
│   │   └── FloatingBarController.swift    # 悬浮副栏控制器
│   └── Settings/
│       ├── SettingsViewModel.swift        # 主线程设置状态管理与引擎同步
│       ├── SettingsView.swift             # 原生 NavigationSplitView 设置主窗体
│       ├── GeneralSettingsView.swift      # 通用设置（自启、展开模式、热键、延时、多屏）
│       ├── MenuBarItemsSettingsView.swift # 图标管理与当前引擎状态标识
│       ├── CustomIconsSettingsView.swift  # 代理图标管理、SF Symbol 选择与本地 PNG/SVG 导入
│       └── PermissionsSettingsView.swift  # 实时权限状态卡片与一键跳转系统设置
├── Resources/
│   ├── Assets.xcassets/                   # 原生 macOS AppIcon 图标集
│   ├── Info.plist                         # LSUIElement=true, com.barveil.app, macOS 14.0+
│   └── Barveil.entitlements               # 关闭沙盒（独立站外分发）
├── Tests/BarveilTests/                    # 覆盖 Milestone 1–6 的完整单元测试
├── scripts/build_release.sh               # Universal Binary (arm64 + x86_64) 构建/签名/公证/DMG 脚本
├── Package.swift                          # Swift Package Manager 清单
└── project.yml                            # XcodeGen 工程配置（生成 Barveil.xcodeproj）
```

---

## 环境要求

- **macOS 14.0+**（Sonoma 及以上）
- **Xcode 15.0+** / Swift 5.10+
- 可选：[XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`，修改 `project.yml` 后重新生成工程）

---

## 本地构建与测试

### 1. Swift Package Manager（快速构建与单元测试）

```bash
swift build
swift test
```

### 2. Xcode 工程（推荐真机调试）

```bash
open Barveil.xcodeproj
```

或通过命令行 `xcodebuild` 构建：

```bash
# 如增删文件，可先同步 Xcode 工程
xcodegen generate

# 构建 Debug 版 Barveil.app
xcodebuild \
  -project Barveil.xcodeproj \
  -scheme Barveil \
  -configuration Debug \
  CODE_SIGNING_ALLOWED=NO \
  build
```

### 3. Universal Binary（`arm64 + x86_64`）发布与打包

```bash
# 本地构建 Universal Binary 并生成 DMG 与 SHA256SUMS.txt（输出到 dist/）
CREATE_DMG=1 ./scripts/build_release.sh

# 带 Developer ID 签名与 Apple 公证的完整分发构建
SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="BarveilNotary" \
CREATE_DMG=1 \
./scripts/build_release.sh
```

---

## 权限说明与真机调试指引

Barveil 采用独立站外分发架构（`com.apple.security.app-sandbox = false`，`LSUIElement = true`）。

| 权限 | 是否必需 | 用途说明 | 系统设置入口 |
| --- | --- | --- | --- |
| **辅助功能（Accessibility）** | 推荐开启 | 悬浮副栏点击转发、代理图标触发原状态栏菜单（`AXUIElement` / `CGEvent`） | `隐私与安全性 → 辅助功能` |
| **完全磁盘访问（Full Disk Access）** | 仅 macOS 27+ | 安全读取、备份（`backup.json`）并回滚控制中心菜单栏图标开关 | `隐私与安全性 → 完全磁盘访问权限` |
| **屏幕录制（Screen Recording）** | **可选增强** | 仅用于 macOS 14–26 悬浮副栏打开瞬间的单次高清缩略图抓取；未授权时核心隐藏、行内展开、代理图标及降级副栏均可正常使用 | `隐私与安全性 → 录屏与系统录音` |

### 真机调试提示

1. **状态栏操作（macOS 14–26）**：运行后状态栏出现 `›`/`‹` 按钮及其左侧分隔符；按住 `⌘` 将需要隐藏的第三方图标拖至分隔符左侧，左键点击按钮或按 `⌃⌥H` 即可收起/展开。
2. **重新签名后 TCC 权限失效**：本地开发更换签名后若权限不生效，可执行：
   ```bash
   tccutil reset Accessibility com.barveil.app
   tccutil reset ScreenCapture com.barveil.app
   ```
3. **退出自动恢复**：正常退出或收到 `SIGTERM`/`SIGINT` 时会自动复位分隔符宽度（Legacy）或按 `backup.json` 回滚（Modern）。
4. **开机自启（`SMAppService`）**：需运行完整打包的 `Barveil.app`（Xcode 或 `scripts/build_release.sh` 构建），裸命令行二进制不支持注册登录项。

---

## 路线图（Roadmap）

- [x] **v0.1.0（Pre-release）**：双引擎自动路由、分隔符推挤隐藏、悬浮副栏单次高清预览、代理图标引擎、原生 SwiftUI 设置界面、原生 AppIcon、Universal Binary DMG 与 Homebrew Cask（`eeachen4/tap/barveil`）。
- [ ] **v0.2.0**：自定义快捷键录制器、Legacy 模式双分隔符（独立 `Always Hidden` 区域）、App 内中英文双语本地化（`Localizable.xcstrings`）、配置导入/导出。
- [ ] **v1.0.0**：集成 Sparkle 应用内自动更新、Apple Developer ID 签名与公证、macOS 27 真机 `MenuBarAgent` 全面实测验证。

---

## 参与贡献、AI Agent 与社区规范

- **贡献指南**：详见 [CONTRIBUTING.md](CONTRIBUTING.md)
- **AI 编程 Agent 协作规范**：详见 [AGENTS.md](AGENTS.md)
- **更新日志**：详见 [CHANGELOG.md](CHANGELOG.md)
- **安全政策**：详见 [SECURITY.md](SECURITY.md)
- **行为准则**：详见 [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)

## 开源协议

Barveil 基于 [MIT License](LICENSE) 开源。
