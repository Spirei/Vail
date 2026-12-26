<p align="center">
  <img src="Resources/Icons/断网.png" width="96" alt="Vail 默认图标，断开的橙色插头">
</p>

<h1 align="center">Vail</h1>

<p align="center">在 Mac 上，让单个应用离线运行。</p>

<p align="center">
  macOS 14 及以上 · SwiftUI · 本地运行 · <a href="CHANGELOG.md">版本记录</a>
</p>

## 禁止联网与恢复

搜索应用，点击右侧的「禁止联网」并确认。Vail 会在网络限制下启动它。正在运行的应用需要重启，Vail 会先请求正常退出。**左侧显示当前状态，右侧按钮表示接下来要做的事。**

<p align="center">
  <img src="Docs/apps.png" width="46%" alt="浅色列表。音乐处于限制状态，可点击允许联网。">
  <img src="Docs/apps-dark.png" width="46%" alt="深色列表。受限应用的状态及恢复操作使用橙红色。">
</p>

上图用系统应用和模拟的运行状态演示，不会更改这些应用的联网设置。

| 现在的状态 | 可以执行的操作 | 确认后的结果 |
| --- | --- | --- |
| 运行中 · 允许联网 | 禁止联网 | 请求应用正常退出，在网络限制下重新启动 |
| 未运行 · 允许联网 | 禁止联网 | 直接在网络限制下打开应用 |
| 主进程已禁止联网 | 允许联网 | 请求应用正常退出，通过 macOS 正常打开 |
| 仅部分实例受限 | 先退出多余实例 | 只保留一个实例后再操作，避免误关其他窗口 |

「允许联网」只表示 Vail 没有限制该次运行，不能用来判断应用是否正在收发数据。若有工作尚未保存，请先保存。Vail 不会强制结束应用。

按 ⌘F 搜索，⌘R 刷新，⌘O 添加。你也可以把应用拖入窗口，再点星标收藏。

**微信输入法**支持用「微信输入法」「微信键盘」或 WeType 搜索。如果它是当前输入法，确认对话框会说明临时切换的键盘。Vail 使用系统中已有的键盘布局，优先选 ABC。切换成功后才会请求退出输入法，断网重启时会等到受限实例就绪再尝试切回。中途手动改选其他输入法时保留用户选择。若 macOS 接管重启、应用拒绝退出或没有备用布局，请按窗口提示操作。

**要恢复联网**，也可以完全退出受限应用，再从访达打开。退出 Vail 本身不会移除已运行进程的限制。目标应用退出后，本次限制结束。再次从访达或登录项打开时默认恢复正常。输入法由系统管理，重新选用前请检查列表里的状态。

### 限制范围

- 轻量版通过系统自带的 `/usr/bin/sandbox-exec` 启动应用包内的可执行文件。它限制主进程和继承限制的子进程直接使用 IP 网络，包含互联网、局域网及本机回环 TCP 和 UDP。保留 Unix 域套接字，用于本机进程间通信。
- 由系统或独立服务代发的请求、已运行的辅助进程、独立启动的扩展，以及应用自动重启后的新进程，可能仍能联网。微信输入法的 WeTypeFinderSync 属于独立的访达插件。轻量版不提供全局永久拦截保证。
- 部分软件已启用 App Sandbox，叠加启动限制可能导致 macOS 拒绝启动。轻量版检测到该权限后，会在请求退出前停止操作。系统过滤版可以使用独立的网络扩展处理此类应用。
- 部分应用需要特殊启动环境、会自行转交启动请求或无法在附加限制下运行。若启动失败，Vail 不会自行回退到允许联网的普通启动。可在终端运行 `man sandbox-exec` 查看系统说明，该工具已被标记为弃用。
- Vail 不修改目标软件或全机代理，不读取输入内容。它在本机保存图标、收藏、手动添加的路径和用于核对运行实例的进程信息。

## 菜单栏

Vail 运行时，屏幕顶部会显示一枚单色插头，随菜单栏自动切换深浅。关闭主窗口后，点插头可重新打开 Vail、进入「外观与使用说明」或退出。

## 外观

默认图标「断网」是一枚断开的橙色插头。点按左上角的图标或右上角的齿轮即可换图标。选中的名称会加粗并显示为强调色。选择会更新窗口和运行时程序坞，访达使用默认图标。

![琥珀、蜜橘、朱砂、断网和星云](Design/图标总览.png)

**强调色**可以跟随系统或选择预设。选「自定义」后，点小圆点打开系统调色板，从屏幕取色。单击色号可编辑，用 ⌘V 替换整个色号，双击复制含 `#` 的六位色号。按 Esc 可取消本次编辑。Vail 会按背景亮度调整文字对比度，保存和复制的色号保持原值。

<p align="center">
  <img src="Docs/appearance.png" width="480" alt="外观面板，五款图标和一行自定义颜色控件">
</p>

[透明底图标](Design/图标) · [设计提示词](Design/Prompt.txt)

## 构建轻量版

在已安装 Xcode 命令行工具的 Mac 上进入本项目目录。运行下方命令后，双击生成的 `dist/Vail.app` 即可使用。脚本会同时生成 `dist/Vail.zip`。本地构建使用当前 Mac 的处理器架构和临时签名，未做公证。

```sh
./Scripts/build.sh
open dist/Vail.app
```

### 测试与界面预览

```sh
./Tests/run.sh
./Tests/controller.sh
./Tests/http.sh
./Tests/appearance.sh
./Tests/performance.sh
python3 -B Tests/Package.py
./Scripts/documentation.sh
```

构建脚本使用 Swift 编译器、codesign 和 Python 3。它会校验压缩包，若替换应用或压缩包失败则尝试恢复上一版。更换图标素材后，运行 `./Scripts/icon.sh` 重新生成资源。应用内图标来自 `Design/图标`，访达图标使用按 macOS 模板导出的 `Design/访达图标.png`，避免系统重复加框。

测试需要图形登录会话。临时应用会向本机回环服务发起请求，同时核对客户端的拒绝错误和服务端的接收记录。输入法切换使用模拟输入源，本机只读取输入源列表。打包测试在临时目录内模拟替换失败。

性能测试会读取本机应用目录，在独立偏好设置中测量搜索、筛选和列表刷新。输出单位为微秒。比较版本时，请先确认两次的应用数量及查询命中数一致。

## 可选的系统过滤版

Xcode 工程包含独立的 VailFirewall 和 VailFilter 目标。选择应用后按绝对路径匹配新连接的源应用和发起进程，也匹配该包内的插件。已经建立的连接可能继续传输。可能需要重启目标应用。无法解析来源、由其他进程代发且无法归属的流量会被放行。系统过滤范围可能覆盖同一台 Mac 上的其他登录用户。

系统过滤版和轻量版有各自的配置。使用过滤版前，先正常重启轻量版限制过的应用。规则会保存在系统网络扩展偏好设置中，退出窗口后继续生效。停用系统过滤可暂停规则，清空规则或卸载扩展可移除设置。显示「过滤状态待确认」时请重新载入，等待系统确认后再操作。

构建时打开 Vail.xcodeproj，选择 VailFirewall 方案。使用支持 Network Extensions 和 System Extension 的 Apple 开发团队为宿主和扩展签名。将项目的 VAIL_BASE_ID 改为该团队可用的唯一标识，两个目标共用它。项目中的权限用于 Apple Development 开发签名。Developer ID 分发还需相应的权限值、描述文件、签名和公证。授权版本应从 /Applications 启动，由用户主动启用并批准扩展和过滤。轻量版压缩包不含此扩展。

开发资料见 [Apple 对网络扩展的部署要求](https://developer.apple.com/documentation/technotes/tn3134-network-extension-provider-deployment)、[macOS 签名能力表](https://developer.apple.com/help/account/reference/supported-capabilities-macos/) 和 [Network Extensions 权限说明](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.networkextension)。

只检查编译和嵌入，不安装扩展，可运行下方命令。修改 project.yml 后可以用 XcodeGen 重新生成工程。

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project Vail.xcodeproj -scheme VailFirewall -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build/Xcode CODE_SIGNING_ALLOWED=NO build
```
