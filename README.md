<p align="center">
  <img src="NexBar/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="112" height="112" alt="NexBar Logo" />
</p>

<h1 align="center">NexBar</h1>

<p align="center">
  轻量级原生 macOS 状态栏助手 —— 实时监控 CPU、上下行网速与磁盘空间，并提供独立窗口的开发者磁盘空间清理工作台。
</p>

<p align="center">
  <img src="docs/monitor-screenshot.png" width="320" alt="NexBar 监控界面预览" />
</p>

<p align="center">
  <img src="docs/cleaner-screenshot.png" width="760" alt="NexBar 独立磁盘空间清理窗口预览" />
</p>

---

## 核心特性

- **紧凑状态栏常驻**
  - 纯菜单栏模式运行（`LSUIElement = YES`，不占用 Dock 空间），支持登录自启（`SMAppService`）。
  - 基于模板图像渲染（`isTemplate = true`），原生适配多屏焦点高亮 / 非焦点副屏自动变灰、亮暗壁纸反色与 Retina 清晰度。
  - 实时显示 CPU 百分比与双行等宽左对齐上下行网速（最小单位 `K/s`，固定列宽不抖动，每 2 秒刷新），可在设置中独立开关。
- **监控详情面板**
  - **CPU 负载**：总占比、用户/系统/空闲构成、实时折线图与逻辑多核负载柱状条（基于 Mach `host_processor_info`），点击卡片可一键打开系统「活动监视器」。
  - **网络流量**：实时上传/下载速度、双曲线趋势、活跃物理网卡标识与本次会话累计流量（基于 BSD `sysctl NET_RT_IFLIST2` 64 位计数，自动排除 VPN/AirDrop 虚拟接口防止双倍统计）。
  - **磁盘空间**：直观展示系统卷已用/可用空间，点击「管理与清理 ↗」打开独立清理窗口。
- **独立开发者磁盘清理窗口**
  - 覆盖 6 大类开发者高频大体积目录：**Xcode & iOS**（DerivedData、iOS 模拟器运行时 `xcrun simctl` 与模拟器数据、Archives、DeviceSupport）、**Android & Gradle**（Gradle 缓存/Wrapper、单个 AVD 模拟器、NDK、系统镜像）、**Flutter & Dart**（项目 `.dart_tool` / `build`、pub-cache、dartServer、asdf 多版本 Flutter）、**Node / 包管理**（npm 缓存、`pnpm store prune`）、**Docker / Colima** 虚拟磁盘以及常见开发工具缓存（SwiftPM、Go、pip、Playwright、Cypress、JetBrains、Huawei、Chrome 等）。
  - **风险两段分级 + 按体积降序**：自动区分「可安全清理」（默认勾选）与「按需清理 · 需手动确认」（默认不勾选），支持按「全部 / 安全清理 / 按需清理」筛选。
  - **完整安全护栏**：遍历体积时校验同文件系统 `st_dev` 自动跳过虚拟挂载点（如 `CoreDevice/DeviceFS`）与软链接；项目构建缓存自动执行 `git ls-files` 校验，删除前执行二次安全复检与确认提示。

---

## 运行环境

- **系统要求**：macOS 14.0 及以上（Apple Silicon）
- **分发方式**：本项目不上架 Mac App Store，直接通过 GitHub Releases 分发 `.dmg` 安装包（关闭 App Sandbox 以直接扫描构建缓存、执行 `git` 校验及调用 `xcrun` / `pnpm` 等 CLI）。

---

## 安装方式

1. 前往仓库的 **Releases** 页面下载最新版本的 `NexBar-<version>-arm64.dmg`。
2. 双击打开 DMG，将 `NexBar.app` 拖入 `Applications`（应用程序）文件夹。
3. 由于安装包采用 Ad-hoc 签名（未经过 Apple 公证），首次打开若遇到 macOS 提示“无法验证开发者”或“已损坏”，请任选以下一种方式放行：
   - **终端一键放行（推荐）**：
     ```bash
     xattr -cr /Applications/NexBar.app
     ```
   - 或前往 **系统设置 → 隐私与安全性**，在底部点击 **仍要打开**。

---

## 目录结构

```text
NexBar/
├── App/                  # AppDelegate（状态栏、Popover 与独立清理窗口生命周期）
├── Models/               # 指标数据模型、风险分级清理模型与持久化设置
├── Services/             # CPU/网速/磁盘采样器、格式化器与并发清理引擎（含 CLI 适配器）
├── Views/
│   ├── StatusBar/        # 菜单栏模板图像渲染器（支持多屏焦点状态）
│   ├── Popover/          # 监控 / 设置 Popover 与独立磁盘清理窗口 SwiftUI 界面
│   └── Components/       # Canvas 实时折线图组件
└── Assets.xcassets/      # AppIcon 与 BrandLogo 图标资源
Tests/                    # 核心逻辑单元测试（格式化、采样、清理引擎与 CLI 解析）
scripts/                  # 本地与 CI 共用的 DMG 打包脚本
.github/workflows/        # GitHub Actions 自动测试与 DMG 发布工作流
```

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
