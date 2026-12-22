<p align="center">
  <img width="104" src="assets/logo.svg" alt="Clean Tray">
</p>

<h1 align="center">Clean Tray</h1>

<p align="center">
  macOS 菜单栏收纳工具。把多余的状态图标放到菜单栏正下方的实时浮动面板里，避开刘海遮挡。
</p>

<p align="center">
  <a href="README.md">English</a> | <strong>简体中文</strong>
</p>

<p align="center">
  <img width="760" src="assets/screenshots/settings-grid-zh.png" alt="Clean Tray 设置 - 应用网格">
</p>

## 它做什么

- **避开刘海**：被收纳的图标展开在菜单栏箭头正下方，不在顶部横向挤占空间。
- **两种面板布局**：支持**紧凑单行**和 **5 列应用网格**，设置页 1:1 实时预览。
- **真实实时图标**：通过 ScreenCaptureKit 渲染原状态窗口，百分比、未读数和徽章直接可见。
- **系统栏独立隔离**：分隔线右侧的系统原生项（时钟、Wi-Fi、控制中心、电池）保持只读，不会混进面板。
- **四区拖拽整理**：在设置里直接拖动图标分配到**常驻**、**收纳**或**完全隐藏**（也支持右键移区）。顶部放不下时，常驻项自动溢入面板。
- **本地运行**：图像只在内存里复用，不写磁盘、不联网、无统计。内置中英文界面，设置里切换立即生效。

## 界面截图

| 紧凑单行 | 应用网格（5 列） |
| :---: | :---: |
| <img src="assets/screenshots/drawer-compact.png" alt="紧凑单行浮动面板"> | <img src="assets/screenshots/drawer-grid.png" alt="5 列应用网格浮动面板"> |

| 设置页（紧凑单行） | 面板与行为设置 |
| :---: | :---: |
| <img src="assets/screenshots/settings-compact-en.png" alt="紧凑单行设置页"> | <img src="assets/screenshots/settings-panel-en.png" alt="面板与行为设置页"> |

## 构建与安装

目前只提供源码本地签名构建，暂无公证安装包。本机钥匙串需要有一个 **Apple Development** 证书，这样重编升级后 macOS 才会保留权限（脚本会拒绝 ad-hoc `-` 签名）。

```sh
git clone https://github.com/KasparChen/clean-tray.git
cd clean-tray
./scripts/build-local.sh
```

把生成的 `DerivedData/Build/Products/Release/Clean Tray.app` 复制到 `/Applications`。

- 钥匙串里有多个证书时，通过 `SIGNING_IDENTITY="<SHA-1 或证书名>"` 指定（可附带 `DEVELOPMENT_TEAM`）。
- 覆盖升级旧版本前，先校验两次构建的签名互认：

```sh
bash Tests/SigningTests.sh "/Applications/Clean Tray.app" "DerivedData/Build/Products/Release/Clean Tray.app"
```

## 上手使用

### 1. 开启权限

先退出其他菜单栏管理工具，避免分隔线冲突。Clean Tray 需要两项系统权限：

- **辅助功能**：点击面板里的图标时，触发它原来的系统菜单。
- **屏幕录制**：读取菜单栏图标图像与实时状态。

正常启动只被动检查权限，不会乱弹系统设置。想走一次引导授权窗口，退出应用后执行：

```sh
open "/Applications/Clean Tray.app" --args --request-screen-recording
```

### 2. 四个分区

| 分区 | 说明 |
| --- | --- |
| **系统栏** | 分隔线右侧的系统原生图标。只读，不进面板。 |
| **常驻** | 固定显示在箭头左侧。顶部空间不够时自动溢入面板。 |
| **收纳** | 显示在浮动面板中（单行或 5 列网格）。 |
| **完全隐藏** | 同时从折叠后的菜单栏和面板中移除。 |

### 3. 常用操作

| 操作 | 效果 |
| --- | --- |
| 点箭头或按 `⌃⌥Space` | 展开 / 收起面板（`Esc` 关闭，快捷键可在设置里改）。 |
| 右键箭头或点齿轮 | 打开设置（或在 Finder 里双击运行中的应用）。 |
| 设置页拖拽 / 右键图标 | 调序或跨区移动（常驻 / 收纳 / 完全隐藏）。 |
| `⌥`+点箭头（或**整理菜单栏**） | 临时展开原生菜单栏，按住 `⌘` 把图标拖过分隔线。 |
| **重置排序** | 恢复默认顺序。 |

**面板与行为**里的两个常用开关：
- **收纳面板也显示常驻项**：默认面板只显示收纳项和溢出的常驻项，开启后会把顶部已显示的受管常驻项一并列出。
- **启用永久隐藏区**：增加第二条分隔线隔离常年不用的图标（点**整理菜单栏**后按住 `⌘` 拖到左侧）。这只是布局工具，不作为隐私隔离。

## 兼容性

- **系统要求**：macOS 14.0+（Sonoma 及以上），Xcode + Swift Package Manager。
- **已实测**：macOS 15（Sequoia）。
- **未实测**：macOS 26/27 尚未测试，受 Apple 系统策略调整影响，传统菜单栏隐藏机制可能受限。

## 常见问题与单测

<details>
<summary><strong>权限开了，重编或升级后还是读不到图标？</strong></summary>

macOS 会把 ad-hoc 签名权限绑在单个二进制哈希上，旧条目看着是开着的，对新构建实际已失效。先退出 Clean Tray，到**系统设置 → 隐私与安全性 → 辅助功能**和**录屏与系统录音**删掉旧条目，重新添加 `/Applications/Clean Tray.app`，再从 Finder 启动。详见 [Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)。

</details>

<details>
<summary><strong>为什么时钟、Wi-Fi 拖不进面板？</strong></summary>

分隔线右侧属于 macOS 原生系统栏，在**系统栏**里固定只读。要把普通第三方图标移过分隔线，点**整理菜单栏**（或 `⌥`+点箭头）后在顶部按住 `⌘` 拖动。

</details>

<details>
<summary><strong>图标多久刷新一次？会耗电吗？</strong></summary>

启动预热一次后常驻内存。面板打开时约每 5 秒刷新，面板关闭且有可见常驻项时约每 15 秒刷新；面板关闭且无可见常驻项时停止后台抓拍。系统栏只在打开设置窗口时抓取。

</details>

<details>
<summary><strong>运行独立单元测试</strong></summary>

```sh
swiftc -parse-as-library Sources/CleanTray/Features/StatusBar/TrayLayout.swift Tests/LayoutTests.swift -o /tmp/clean-tray-layout-tests && /tmp/clean-tray-layout-tests
swiftc -parse-as-library -framework AppKit -framework ApplicationServices -framework ScreenCaptureKit Sources/CleanTray/Common/Constant.swift Sources/CleanTray/Features/StatusBar/Tray{Layout,Items}.swift Tests/CaptureTests.swift -o /tmp/clean-tray-capture-tests && /tmp/clean-tray-capture-tests
```

</details>

## 隐私与许可

- **隐私**：捕获的图标仅在内存中用于显示，不写盘、不联网、无统计。详见 [PRIVACY_POLICY.md](PRIVACY_POLICY.md)。
- **许可**：[MIT 协议](LICENSE)。基于 [Hidden Bar](https://github.com/consolelabs/hidden) 提交 [`a971149`](https://github.com/consolelabs/hidden/commit/a971149e7a662c5a37e3ef7b8c9864c52bb2cc20) 独立开发，[LICENSE](LICENSE) 保留 Dwarves Foundation 原版权声明。
- **参与贡献**：见 [CONTRIBUTING.md](CONTRIBUTING.md)。
