<div align="center">
  <img src="docs/images/icon.png" width="128" alt="Gaze 应用图标" />
  <h1>Gaze</h1>
  <p>Gaze 把 iPhone 上的 Face ID 体验带到你的 Mac。</p>
  <p>看 Mac 一眼就能解锁。私密、完全在本地运行，并且免费。</p>
  <p>
    <a href="https://gazeunlock.com"><img src="docs/images/badge-macos.png" width="179" alt="macOS 26 或更高版本" /></a>
    <a href="https://www.swift.org"><img src="docs/images/badge-swift.png" width="112" alt="Swift 6" /></a>
    <a href="LICENSE"><img src="docs/images/badge-license.png" width="143" alt="许可证：MIT" /></a>
    <a href="https://gazeunlock.com"><img src="docs/images/badge-website.png" width="222" alt="gazeunlock.com" /></a>
  </p>
  <p><a href="README.md">English</a> · 简体中文</p>
</div>

<p align="center">
  <a href="https://gazeunlock.com"><img src="docs/images/hero.png" width="100%" alt="一台 MacBook 的锁屏界面，刘海下方展开着 Gaze 面板，正在识别它的主人" /></a>
</p>

<p align="center">
  <a href="https://gazeunlock.com"><img src="docs/images/download-button.png" width="253" alt="下载 Mac 版" /></a>
</p>

## 功能

Mac 上的 Face ID，一切都不离开你的电脑。

<p align="center">
  <img src="docs/images/card-unlock.png" width="49%" alt="看你就解锁。在锁屏界面，Gaze 找到你的面容并解锁，刘海上的表情认出你时会露出微笑。" />
  <img src="docs/images/card-local.png" width="49%" alt="始终留在你的 Mac 上。密码由本机安全隔区中的密钥加密存储，任何数据都不会离开你的电脑。" />
  <img src="docs/images/card-recognition.png" width="49%" alt="确认是你本人。解锁前，Gaze 可以要求你做一个快速头部动作，并拒绝照片和屏幕。" />
  <img src="docs/images/card-choice.png" width="49%" alt="始终由你决定。随时开关解锁、添加另一张面容，或测试识别效果。" />
</p>

## 安装很简单。

用 Homebrew 安装，打开时不会有任何警告。

```sh
brew install --cask owencope/gaze/gaze
```

或者从 [gazeunlock.com](https://gazeunlock.com) 下载，把 Gaze 拖进“应用程序”。第一次打开时，前往“系统设置”→“隐私与安全性”，点击“仍要打开”。

## 看你就解锁。

Mac 锁屏后，Gaze 会打开摄像头寻找你。它把你和当初录入的面容进行比对，可能会请你转头，然后输入密码完成解锁。如果任何一步不匹配，按平常的方式登录即可。

## 私密设计。

识别在本机的 Mac 上运行，不会上传任何内容。面容数据经过加密，密码由安全隔区中的密钥保护。Mac 摄像头无法像 Face ID 那样测量深度，因此 Gaze 会拒绝照片和屏幕，而你的密码也始终可用。如需报告安全问题，请参阅 [SECURITY.md](SECURITY.md)。

## 系统要求。

macOS 26 Tahoe 或更高版本的 Mac，内置或外接摄像头，以及你的登录密码。

## 开源。

Gaze 公开开发。构建它需要 Xcode 26。

```sh
git clone https://github.com/OwenCope/Gaze.git
cd Gaze
./build.sh
open build/Gaze.app
```

源码归档不包含识别模型，原因见 [NOTICE.md](NOTICE.md)。欢迎提交 Pull Request。请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md) 和[行为准则](CODE_OF_CONDUCT.md)。

## 致谢。

没有 [Harsh Vardhan Goswami](https://github.com/theboringhumane) 就不会有 Gaze。他是 TheBoringNotch 的作者，其 GPT-6 Astra API 密钥为 Gaze 的许多开发工作提供了支持。

Gaze 还基于 [InsightFace](https://github.com/deepinsight/insightface) 实现识别，[Sapphire](https://sapphire-app.tech) 提供 Core ML 模型，[TourKit](https://github.com/rampatra/TourKit) 提供欢迎引导，[Atoll](https://github.com/Ebullioscopic/Atoll) 和 [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow) 用于锁屏面板，并使用了 [Face Spoof Detection](https://universe.roboflow.com/mohammeds-workspace-ft3sn/face-spoof-detection-liika) 数据集。设计上受到 [Glance](https://github.com/jonnyoo/glance) 和 [DynamicLake](https://dynamiclake.com) 的启发。

<sub>以 [MIT 许可证](LICENSE)发布。部分模型、代码和数据另有条款，列于 [NOTICE.md](NOTICE.md)。Gaze 与 Apple 无关联。Face ID、iPhone 和 Mac 是 Apple Inc. 的商标。</sub>