<div align="center">
  <a href="https://gazeunlock.com/"><img src="docs/images/gaze-icon.webp" width="88" alt="Gaze 官网" /></a>
  <h1>Gaze</h1>
  <p><strong>看一眼，就能解锁 Mac。</strong><br />免费开源 · 适用于 macOS 26 或更高版本</p>
  <p>
    <strong><a href="https://gazeunlock.com/download">下载 Mac 版</a></strong> ·
    <a href="https://gazeunlock.com/home/gaze-film-1080.mp4">观看演示</a> ·
    <a href="https://github.com/OwenCope/Gaze/releases/tag/v1.0">1.0 版新功能</a>
  </p>
  <p><a href="README.md" lang="en">English</a> · 简体中文</p>
</div>

<p align="center">
  <a href="https://gazeunlock.com/#screenshots">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/images/gaze-dark.jpg" />
      <img src="docs/images/gaze-light.jpg" width="100%" alt="橙色 Mac 桌面上的 Gaze 设置向导和菜单栏选项" />
    </picture>
  </a>
</p>

唤醒 Mac，看向摄像头。Gaze 会在本机识别你的面容。如果你开启了自动解锁，识别成功后，Gaze 会替你输入已保存的登录密码。你也可以开启动作验证，按提示转头或眨眼后再解锁。

## 安装 Gaze

Gaze 需要 **macOS Tahoe 26 或更高版本**，支持搭载 Apple 芯片的 Mac 和配备 T2 芯片的英特尔 Mac。Gaze 1.0 已使用开发者 ID 签名，并通过 Apple 公证。

1. [下载 Gaze.dmg](https://gazeunlock.com/download) 并打开。
2. 打开 **Install Gaze**，将 Gaze 拖到 **Applications（应用程序）** 文件夹，或按回车键。
3. 选择 **Open Gaze**，允许访问摄像头并录入面容。如需自动解锁，请保存 Mac 登录密码，并按提示授予“辅助功能”权限。

也可以通过 Homebrew 安装，然后从“应用程序”中打开 Gaze。

```sh
brew install --cask owencope/gaze/gaze
```

Gaze 默认使用内置摄像头。如果你合上屏幕使用 Mac，请在**设置 → 安全**中开启**允许 USB 摄像头**，然后用该摄像头重新录入面容。

> [!IMPORTANT]
> **正在从 0.1.x 升级？** 由于签名证书已更换，需要手动[下载新版](https://gazeunlock.com/download)，替换“应用程序”中的旧版。请重新授予“摄像头”和“辅助功能”权限。如果钥匙串询问是否允许 Gaze 访问先前保存的项目，请选择“始终允许”。此后可直接在 Gaze 内更新。

## 主要功能

- **限定解锁地点。** 使用“地点”，只在信任的 Wi-Fi 网络或指定地点开启面容解锁。
- **单独锁定应用。** “应用锁定”会遮住你选中的应用，直到面容识别成功或你输入密码。
- **通过面容确认操作。** 可分别开启对部分 macOS 密码提示、管理员授权请求和 `sudo` 的面容验证。
- **自定义面板。** 可选刘海、宽刘海、悬浮或摄像头四种样式，搭配“实心”或“Liquid Glass”效果。强调色也能随墙纸变化。
- **从菜单栏操作。** 暂停 Gaze、锁定屏幕、测试面容识别，或在英语和简体中文之间切换。还可以在 Droppy 和 Atoll 中显示 Gaze 的状态。

[试试面板样式](https://gazeunlock.com/#make-it-yours) · [查看应用截图](https://gazeunlock.com/#screenshots) · [在 Discord 提问](https://discord.gg/2yNr5fWUEy)

## 隐私与安全

Gaze 在本机处理摄像头画面，将面容特征转换成数字。面容特征和已保存的登录密码均经加密，存放在本机钥匙串中，受安全隔区保护。这两项数据都不会离开你的 Mac。

**Mac 的普通摄像头无法像 Apple 的面容 ID 那样测量深度。** 即使开启动作验证，照片或视频仍可能骗过摄像头。你随时可以使用密码或触控 ID 解锁。Mac 重新启动后，首次登录需要输入密码。

**共享匿名使用情况**默认开启。你可以在**设置 → 通用**中关闭它。在已配置统计服务的版本中，开启此选项后，Gaze 可每天向 TelemetryDeck 发送一份摘要，包含应用和 macOS 版本、功能设置以及经哈希处理的安装标识符。报告不包含面容、密码、应用名称或地点。

[隐私详情](https://gazeunlock.com/privacy) · [安全机制与局限](https://gazeunlock.com/security) · [私下报告安全漏洞](SECURITY.md)

## 从源码构建

需要 Xcode 26 或更高版本，以及 Apple 开发签名证书。**面容识别模型需另行准备。** 直接从源码构建的应用可以练习识别。如需解锁 Mac，请在构建前添加兼容的模型。请先阅读[构建指南](CONTRIBUTING.md#the-recognition-model)和[模型许可说明](NOTICE.md)。

```sh
git clone https://github.com/OwenCope/Gaze.git
cd Gaze
./build.sh
open build/Gaze.app
```

欢迎提交拉取请求。请参阅[贡献指南](CONTRIBUTING.md)和[行为准则](CODE_OF_CONDUCT.md)。

## 致谢

Gaze 由 [Owen Cope](https://owencope.is-a.dev)、[u.nxnown](https://unxnown.is-a.dev) 和 [Benteltje](https://github.com/Benteltje) 共同制作，感谢 [Gaze 社区](https://gazeunlock.com/credits)的帮助。

特别感谢 TheBoringNotch 的作者 [Harsh Vardhan Goswami](https://github.com/theboringhumane) 提供 API 访问权限，为 Gaze 的开发提供了重要支持。

Gaze 使用了 [InsightFace](https://github.com/deepinsight/insightface)、[Sapphire](https://sapphire-app.tech)、[TourKit](https://github.com/rampatra/TourKit)、[Atoll](https://github.com/Ebullioscopic/Atoll)、[SkyLightWindow](https://github.com/Lakr233/SkyLightWindow) 和 [Face Spoof Detection 数据集](https://universe.roboflow.com/mohammeds-workspace-ft3sn/face-spoof-detection-liika)。设计灵感来自 [Glance](https://github.com/jonnyoo/glance) 和 [DynamicLake](https://dynamiclake.com)。

<sub>Gaze 源码采用 [MIT 许可证](LICENSE)。第三方模型、代码和数据适用[各自的条款](NOTICE.md)。Gaze 与 Apple 无关联。面容 ID、触控 ID 和 Mac 是 Apple Inc. 的商标。</sub>
