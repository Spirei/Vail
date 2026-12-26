# Vail 开发指南

[返回首页](../README.md) · [版本记录](../CHANGELOG.md)

以下命令均在仓库根目录运行。请先按[快速开始](../README.md#快速开始)构建轻量版。

## 测试与界面预览

```sh
./Tests/run.sh
./Tests/controller.sh
./Tests/http.sh
./Tests/appearance.sh
./Tests/performance.sh
python3 -B Tests/Package.py
./Scripts/documentation.sh
```

首页图片使用 jsDelivr 提供的固定版本。运行 `./Scripts/documentation.sh` 生成预览后，先提交并推送 `Docs` 中的新图片，再把 README 中对应图片地址的 `@` 后版本更新为包含新图片的完整提交哈希。打开 GitHub 仓库首页，确认图标、双主题预览和外观面板均能首次加载。

构建脚本使用 Swift 编译器、codesign 和 Python 3。它会校验压缩包，若替换应用或压缩包失败则尝试恢复上一版。更换图标素材后，运行 `./Scripts/icon.sh` 重新生成资源。应用内图标来自 `Design/图标`，访达图标使用按 macOS 模板导出的 `Design/访达图标.png`，避免系统重复加框。

测试需要图形登录会话。临时应用会向本机回环服务发起请求，同时核对客户端的拒绝错误和服务端的接收记录。输入法切换使用模拟输入源，本机只读取输入源列表。打包测试在临时目录内模拟替换失败。

性能测试会读取本机应用目录，在独立偏好设置中测量搜索、筛选和列表刷新。输出单位为微秒。比较版本时，请先确认两次的应用数量及查询命中数一致。

## 可选的系统过滤版

> 系统过滤版目前已验证规则逻辑和未签名构建，尚未在完成授权的 Mac 上验证实际过滤效果。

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
