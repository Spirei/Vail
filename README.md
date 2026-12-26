<p align="center">
  <img src="https://cdn.jsdelivr.net/gh/Spirei/Vail@71ce2c29e19026ef75da080103b903ff6efcc5b8/Docs/vail.png" width="100" alt="Vail 的橙色断开插头">
</p>

<h1 align="center">Vail</h1>

<p align="center"><strong>让一个 Mac 应用离线运行，其他应用照常联网。</strong></p>

<p align="center">macOS 14+　·　SwiftUI　·　0.1.6（Build 8）</p>

<p align="center">
  <a href="#快速开始">快速开始</a>　·　<a href="#控制联网">控制联网</a>　·　<a href="#菜单栏与外观">菜单栏与外观</a>　·　<a href="Docs/Development.md">开发指南</a>　·　<a href="CHANGELOG.md">版本记录</a>
</p>

<p align="center">
  <img src="https://cdn.jsdelivr.net/gh/Spirei/Vail@71ce2c29e19026ef75da080103b903ff6efcc5b8/Docs/preview.png" width="100%" alt="Vail 应用列表，左侧为浅色，右侧为深色">
</p>

<p align="center"><sub><a href="Docs/apps.png">浅色原图</a> · <a href="Docs/apps-dark.png">深色原图</a> · 图中使用模拟的联网状态</sub></p>

## 快速开始

在装有 Xcode 命令行工具和 Python 3 的 Mac 上，打开终端运行以下命令。

```sh
git clone https://github.com/Spirei/Vail.git
cd Vail
./Scripts/build.sh
open dist/Vail.app
```

构建脚本会生成适合当前 Mac 架构的 `dist/Vail.app` 和 `dist/Vail.zip`。轻量版使用本地临时签名，未经公证，无需安装系统扩展。

> **轻量版的限制只对本次运行生效。** 它限制主进程和继承限制的子进程，独立插件仍可能联网。应用完全退出后，再从访达打开即可恢复正常启动。[了解限制范围](#限制范围)

## 控制联网

1. **找到应用**　按 <kbd>⌘</kbd> <kbd>F</kbd> 搜索。也可以把应用拖进窗口，或按 <kbd>⌘</kbd> <kbd>O</kbd> 手动添加。
2. **禁止联网**　保存正在编辑的内容，再点「禁止联网」并确认。Vail 会请求正在运行的应用正常退出，然后在限制下启动它。
3. **恢复联网**　点击「允许联网」并确认，Vail 会按正常方式重启应用。单独退出 Vail 会保留当前进程的限制。

**左侧显示当前状态，右侧按钮表示下一步操作。** 看到「允许联网」按钮时，当前进程仍处于受限状态。

| 当前状态 | 下一步 | 确认后 |
| :--- | :--- | :--- |
| 未运行 | 禁止联网 | 直接离线启动 |
| 运行中，未受限 | 禁止联网 | 正常退出，再离线启动 |
| 主进程已禁止联网 | 允许联网 | 正常退出，再常规启动 |
| 仅部分实例受限 | 先退出多余实例 | 只保留一个实例后再操作 |

星标可以收藏常用应用。按 <kbd>⌘</kbd> <kbd>R</kbd> 刷新列表。Vail 展示的是限制状态，无法据此判断应用是否正在收发数据。

<details>
<summary><strong>如何限制微信输入法？</strong></summary>

搜索「微信输入法」「微信键盘」或 `WeType`。如果它正被使用，确认窗口会显示备用键盘，优先使用 ABC。

Vail 会先切换键盘，成功后才请求输入法退出。受限实例就绪后，Vail 会尝试切回原输入法。若你中途手动选择了其他输入法，Vail 会保留你的选择。

若没有备用布局、输入法拒绝退出或 macOS 接管了重启，请按窗口提示操作，并在重新选用前核对列表状态。独立的访达插件 WeTypeFinderSync 仍可能联网。

</details>

## 菜单栏与外观

关闭主窗口后，点击屏幕顶部的**单色插头**，即可重新打开 Vail、查看「外观与使用说明」或退出。插头会随菜单栏背景切换深浅。

<p align="center">
  <img src="https://cdn.jsdelivr.net/gh/Spirei/Vail@71ce2c29e19026ef75da080103b903ff6efcc5b8/Docs/appearance.png" width="480" alt="外观面板中的五款应用图标与自定义强调色">
</p>

- **应用图标**　点窗口左上角的图标或右上角的齿轮，可在琥珀、蜜橘、朱砂、断网和星云间切换。窗口和运行中的程序坞同步更新，访达保留默认的「断网」图标。
- **强调色**　可跟随系统、选择预设或自定义。点小圆点打开系统调色板并从屏幕取色。单击编辑色号，双击复制，按 <kbd>⌘</kbd> <kbd>V</kbd> 整体替换，按 <kbd>Esc</kbd> 取消。界面会自动调整文字对比度，保留原始色号。

[外观面板原图](Docs/appearance.png) · [查看图标总览](Design/图标总览.png) · [透明底图标](Design/图标) · [设计提示词](Design/Prompt.txt)

## 限制范围

- 轻量版通过系统自带的 `/usr/bin/sandbox-exec` 启动应用包内的可执行文件。它限制主进程和继承限制的子进程直接使用 IP 网络，包含互联网、局域网及本机回环 TCP 和 UDP。保留 Unix 域套接字，用于本机进程间通信。
- 由系统或独立服务代发的请求、已运行的辅助进程、独立启动的扩展，以及应用自动重启后的新进程，可能仍能联网。微信输入法的 WeTypeFinderSync 属于独立的访达插件。轻量版不提供全局永久拦截保证。
- 部分软件已启用 App Sandbox，叠加启动限制可能导致 macOS 拒绝启动。轻量版检测到该权限后，会在请求退出前停止操作。系统过滤版可以使用独立的网络扩展处理此类应用。
- 部分应用需要特殊启动环境、会自行转交启动请求或无法在附加限制下运行。若启动失败，Vail 不会自行回退到允许联网的普通启动。可在终端运行 `man sandbox-exec` 查看系统说明，该工具已被标记为弃用。
- Vail 不修改目标软件或全机代理，不读取输入内容。它在本机保存图标、收藏、手动添加的路径和用于核对运行实例的进程信息。

## 开发与版本

[开发指南](Docs/Development.md) 包含测试命令、界面预览生成方法和可选系统过滤版的签名与构建说明。轻量版压缩包不包含系统过滤扩展。

[查看版本记录](CHANGELOG.md) · [报告问题](https://github.com/Spirei/Vail/issues)
