<div align="center">
  <a href="https://gazeunlock.com/"><img src="docs/images/gaze-icon.webp" width="88" alt="Gaze website" /></a>
  <h1>Gaze</h1>
  <p><strong>Unlock your Mac with your face.</strong><br />Free and open source · macOS 26 or later</p>
  <p>
    <strong><a href="https://gazeunlock.com/download">Download for Mac</a></strong> ·
    <a href="https://gazeunlock.com/home/gaze-film-1080.mp4" title="Watch the 32-second film">Watch film</a> ·
    <a href="https://github.com/OwenCope/Gaze/releases/tag/v1.0" title="Gaze 1.0 release notes">v1.0</a>
  </p>
  <p>English · <a href="README.zh-CN.md" lang="zh-CN">简体中文</a></p>
</div>

<p align="center">
  <a href="https://gazeunlock.com/#screenshots">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/images/gaze-dark.jpg" />
      <img src="docs/images/gaze-light.jpg" width="100%" alt="Gaze’s setup window and menu bar controls on the orange Mac desktop" />
    </picture>
  </a>
</p>

Wake your Mac and look at the camera. With automatic unlocking on, Gaze recognises you locally and enters your saved login password. For an extra check, you can ask it to wait for a head turn or a blink.

## Install Gaze

You need **macOS Tahoe 26 or later** and a Mac with Apple silicon or an Intel Mac with a T2 chip. Gaze 1.0 is signed with a Developer ID and notarised by Apple.

1. [Download Gaze.dmg](https://gazeunlock.com/download) and open it.
2. Open **Install Gaze** and drag Gaze onto **Applications**, or press Return.
3. Choose **Open Gaze**, allow camera access and add your face. To unlock automatically, save your Mac login password and grant Accessibility access when prompted.

Prefer Homebrew? Install the app with this command, then open Gaze from Applications.

```sh
brew install --cask owencope/gaze/gaze
```

Gaze uses the built-in camera by default. If you use your Mac with the lid closed, turn on **Settings → Security → Allow USB cameras** and add your face again with that camera.

> [!IMPORTANT]
> **Upgrading from 0.1.x?** The app’s signing certificate changed. [Download the new version](https://gazeunlock.com/download) once and replace the old copy in Applications. Allow Camera and Accessibility again. If Keychain asks whether Gaze can read its previously saved items, choose **Always Allow**. Future updates install inside Gaze.

## What you can do

- **Choose where to unlock.** Use Places to limit face unlock to trusted Wi-Fi networks or locations.
- **Lock individual apps.** App Lock covers the apps you choose until Gaze recognises you or you enter your password.
- **Approve prompts.** You can opt in to face checks for supported macOS password prompts, administrator requests and `sudo`.
- **Customise the panel.** Pick Notch, Wide notch, Floating or Camera. Choose solid black or Liquid Glass and match the accent colour to your wallpaper.
- **Use the menu bar.** Pause Gaze, lock the screen, test recognition or switch between English and Simplified Chinese. You can also show Gaze’s status in Droppy and Atoll.

[Try the panel styles](https://gazeunlock.com/#make-it-yours) · [See the app](https://gazeunlock.com/#screenshots) · [Ask on Discord](https://discord.gg/2yNr5fWUEy)

## Privacy and security

Gaze turns camera frames into a set of numbers on your Mac. It encrypts these measurements and your saved password using a key protected by the Secure Enclave, then stores them in the local Keychain. Your face data and password stay on your Mac.

**A Mac camera can’t measure depth like Apple’s Face ID.** Photos or video can fool camera-based recognition, even with movement checks. You can always use your password or Touch ID. After a restart, sign in with your password first.

**Share anonymous usage** is on by default. You can turn it off in **Settings → General**. On builds configured for reporting, Gaze can send TelemetryDeck a daily summary of app and macOS versions, feature settings and a hashed installation ID. It excludes faces, passwords, app names and locations.

[Privacy details](https://gazeunlock.com/privacy) · [Security and limitations](https://gazeunlock.com/security) · [Report a vulnerability privately](SECURITY.md)

## Build from source

Use Xcode 26 or later and an Apple Development signing identity. **The recognition model is separate.** A fresh clone lets you practise recognition without unlocking your Mac. To unlock a Mac, supply a compatible model before building. See the [build guide](CONTRIBUTING.md#the-recognition-model) and [model licensing notes](NOTICE.md).

```sh
git clone https://github.com/OwenCope/Gaze.git
cd Gaze
./build.sh
open build/Gaze.app
```

Pull requests are welcome. See [Contributing](CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md).

## Credits

Made by [Owen Cope](https://owencope.is-a.dev), [u.nxnown](https://unxnown.is-a.dev) and [Benteltje](https://github.com/Benteltje), with help from [the Gaze community](https://gazeunlock.com/credits).

Special thanks to [Harsh Vardhan Goswami](https://github.com/theboringhumane), creator of TheBoringNotch, for providing the API access that supported much of Gaze’s development.

Gaze uses [InsightFace](https://github.com/deepinsight/insightface), [Sapphire](https://sapphire-app.tech), [TourKit](https://github.com/rampatra/TourKit), [Atoll](https://github.com/Ebullioscopic/Atoll), [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow) and the [Face Spoof Detection dataset](https://universe.roboflow.com/mohammeds-workspace-ft3sn/face-spoof-detection-liika). [Glance](https://github.com/jonnyoo/glance) and [DynamicLake](https://dynamiclake.com) inspired the design.

<sub>Gaze’s source code is available under the [MIT licence](LICENSE). Third-party models, code and data have [separate terms](NOTICE.md). Gaze is independent of Apple. Face ID, Touch ID and Mac are trademarks of Apple Inc.</sub>
