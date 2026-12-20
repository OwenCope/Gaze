import Foundation

/// One searchable row in Settings.
///
/// Foundation-only on purpose: the matching logic is compiled unchanged into a
/// small regression harness, so it must not import SwiftUI or touch preferences,
/// the keychain, the camera, enrolment or any security state. A result only
/// *navigates* — SettingsView maps `pane` back through `SettingsPane(rawValue:)`
/// and scrolls to `section`. Nothing here reads `PasswordVault.password` or
/// triggers a toggle, permission prompt or enrolment.
struct SettingsSearchItem: Identifiable, Hashable, Sendable {
	/// Stable across launches; used as the result row id and the scroll-task key.
	let id: String
	let title: String
	let subtitle: String
	let keywords: [String]
	/// A `SettingsPane` raw value (`face`, `general`, `notch`, `about`, `credits`).
	let pane: String
	/// The `ScrollViewReader` anchor in the detail scroll view (`hero`,
	/// `unlockSection`, …, `aboutSection`).
	let section: String

	/// Declared display order. `results(for:)` filters but never re-sorts, so
	/// matches always come back in this order.
	///
	/// Computed rather than stored: `tr` reads the current language, so a cached
	/// array would keep the labels of whichever language was active first.
	static var all: [SettingsSearchItem] {
		[
		SettingsSearchItem(
			id: "unlock",
			title: tr("Unlock my Mac", "解锁我的 Mac"),
			subtitle: tr("Use face recognition on the lock screen", "在锁屏上使用面容识别"),
			keywords: ["unlock", "unlocking", "backend", "recognition", "keystroke"],
			pane: "face",
			section: "unlockSection"
		),
		SettingsSearchItem(
			id: "password",
			title: tr("Account password", "账户密码"),
			subtitle: tr(
				"Store or revoke the password typed after verification", "存储或撤销验证后输入的密码"),
			keywords: ["password", "passcode", "store", "stored", "revoke", "change"],
			pane: "face",
			section: "unlockSection"
		),
		SettingsSearchItem(
			id: "screen-glow",
			title: tr("Light up the screen when it’s dark", "在暗处点亮屏幕"),
			subtitle: tr("Turns up the brightness so the camera can see you", "提高屏幕亮度，让相机能看清你"),
			keywords: ["light", "dark", "glow", "night", "brightness"],
			pane: "face",
			section: "unlockSection"
		),
		SettingsSearchItem(
			id: "mask-unlock",
			title: tr("Unlock with a mask", "戴口罩解锁"),
			subtitle: tr("Unlock while wearing a mask or glasses", "在戴口罩或戴眼镜时解锁"),
			keywords: ["mask", "glasses", "covering", "face"],
			pane: "face",
			section: "unlockSection"
		),
		SettingsSearchItem(
			id: "unlock-attempts",
			title: tr("Unlock Attempts", "解锁记录"),
			subtitle: tr(
				"Recent unlocks, and photos of people who couldn’t unlock",
				"最近的解锁记录，以及未能解锁者的照片"),
			keywords: ["attempts", "photo", "intruder", "history", "failed", "log"],
			pane: "face",
			section: "unlockAttemptsSection"
		),
		SettingsSearchItem(
			id: "detection-distance",
			title: tr("Detection distance", "检测距离"),
			subtitle: tr("How far away Gaze can recognise you", "Gaze 能在多远识别出你"),
			keywords: ["distance", "far", "close", "range", "lean"],
			pane: "face",
			section: "unlockSection"
		),
		SettingsSearchItem(
			id: "scan-triggers",
			title: tr("Start a scan automatically", "自动开始扫描"),
			subtitle: tr("On wake, on lock, on Space or on hover", "唤醒时、锁定时、按空格键时或悬停时"),
			keywords: ["scan", "scanning", "start", "automatic", "wake", "lock", "space", "hover", "screen saver", "trigger"],
			pane: "face",
			section: "unlockSection"
		),
		SettingsSearchItem(
			id: "app-lock",
			title: tr("App Lock", "应用锁定"),
			subtitle: tr("Apps you choose ask for your face before they open", "你选择的应用会在打开前要求验证面容"),
			keywords: ["lock", "apps", "face", "mask", "password"],
			pane: "apps",
			section: "appLockSection"
		),
		SettingsSearchItem(
			id: "app-lock-list",
			title: tr("Locked apps", "已锁定的应用"),
			subtitle: tr("Add or remove apps that need your face", "添加或移除需要验证面容的应用"),
			keywords: ["lock", "locked", "apps", "face", "add", "remove"],
			pane: "apps",
			section: "appLockListSection"
		),
		SettingsSearchItem(
			id: "app-lock-relock",
			title: tr("Lock again", "再次锁定"),
			subtitle: tr("When a locked app asks for your face again", "已锁定的应用何时再次要求验证面容"),
			keywords: ["lock", "relock", "apps", "quit", "quitting", "background", "face"],
			pane: "apps",
			section: "appLockOptionsSection"
		),
		SettingsSearchItem(
			id: "app-lock-finder",
			title: tr("Lock from Finder", "从访达锁定"),
			subtitle: tr("Right-click an app and choose Lock with Gaze", "右键点按一个应用，然后选择“用 Gaze 锁定”"),
			keywords: ["finder", "right-click", "right click", "contextual", "menu", "extension", "lock", "apps"],
			pane: "apps",
			section: "appLockOptionsSection"
		),
		SettingsSearchItem(
			id: "places",
			title: tr("Places", "地点"),
			subtitle: tr("Unlock only on networks and at places you trust", "仅在信任的网络和地点解锁"),
			keywords: ["places", "place", "location", "home", "work", "wifi", "wi-fi", "network", "trusted", "away", "travel", "geofence"],
			pane: "places",
			section: "placesSection"
		),
		SettingsSearchItem(
			id: "autofill",
			title: tr("Autofill", "自动填充"),
			subtitle: tr("Passwords and codes, filled when Gaze sees you", "密码和验证码，Gaze 认出你后即可填充"),
			keywords: ["autofill", "passwords", "password", "logins", "login", "keychain", "fill", "browser"],
			pane: "autofill",
			section: "autofillSection"
		),
		SettingsSearchItem(
			id: "autofill-codes",
			title: tr("Verification codes", "验证码"),
			subtitle: tr("Two-factor codes, kept with your passwords", "双重验证码，与密码一起保存"),
			keywords: ["codes", "code", "two-factor", "2fa", "totp", "authenticator", "otp", "verification"],
			pane: "autofill",
			section: "autofillSection"
		),
		SettingsSearchItem(
			id: "autofill-import",
			title: tr("Import passwords", "导入密码"),
			subtitle: tr("From Apple Passwords, Chrome, 1Password, Bitwarden or Firefox", "来自 Apple 密码、Chrome、1Password、Bitwarden 或 Firefox"),
			keywords: ["import", "passwords", "csv", "chrome", "1password", "bitwarden", "firefox", "export"],
			pane: "autofill",
			section: "autofillSection"
		),
		SettingsSearchItem(
			id: "apple-password-prompts",
			title: tr("Fill Apple’s password prompts", "填写 Apple 的密码提示"),
			subtitle: tr("AutoFill, Touch ID and passkey prompts, filled after a face check", "自动填充、Touch ID 和通行密钥提示，面容验证后自动填入"),
			keywords: ["autofill", "auto-fill", "apple passwords", "icloud keychain", "touch id", "use password", "passkey", "lid", "closed", "prompt", "sign in"],
			pane: "autofill",
			section: "autofillSection"
		),
		SettingsSearchItem(
			id: "camera-permission",
			title: tr("Camera", "相机"),
			subtitle: tr("Permission for Gaze to see you", "允许 Gaze 看到你的权限"),
			keywords: ["camera", "permission", "permissions", "privacy", "allow"],
			pane: "security",
			section: "permissionsSection"
		),
		SettingsSearchItem(
			id: "accessibility-permission",
			title: tr("Accessibility", "辅助功能"),
			subtitle: tr("Permission for Gaze to type your password", "允许 Gaze 代为输入你的密码的权限"),
			keywords: ["accessibility", "permission", "permissions", "typing", "type"],
			pane: "security",
			section: "permissionsSection"
		),
		SettingsSearchItem(
			id: "built-in-camera",
			title: tr("Only trust the built-in camera", "仅信任内置摄像头"),
			subtitle: tr("Pin recognition to the enrolled camera", "将识别固定到录入时使用的摄像头"),
			keywords: ["built-in", "builtin", "camera", "pin", "security", "hardening"],
			pane: "security",
			section: "securitySection"
		),
		SettingsSearchItem(
			id: "admin-prompts",
			title: tr("Approve admin prompts", "用面容批准管理员提示"),
			subtitle: tr("Fill in your password after a face check and a nod", "面容验证并点头后自动填入密码"),
			keywords: ["admin", "administrator", "password", "prompt", "approve", "padlock"],
			pane: "security",
			section: "securitySection"
		),
		SettingsSearchItem(
			id: "sudo",
			title: tr("Approve sudo", "用面容批准 sudo"),
			subtitle: tr("Run sudo in Terminal with your face and a nod", "在终端中用面容和点头运行 sudo"),
			keywords: ["sudo", "terminal", "command", "root"],
			pane: "security",
			section: "securitySection"
		),
		SettingsSearchItem(
			id: "input-monitoring",
			title: tr("Input Monitoring", "输入监控"),
			subtitle: tr("Press Space on the lock screen to try again", "在锁屏上按空格键重试"),
			keywords: ["space", "retry", "keyboard", "input monitoring", "try again"],
			pane: "security",
			section: "permissionsSection"
		),
		SettingsSearchItem(
			id: "first-match",
			title: tr("Unlock on first match", "首次匹配即解锁"),
			subtitle: tr("Skip the short steady look", "跳过短暂的稳定注视"),
			keywords: ["first match", "fast", "faster", "instant", "quick", "speed"],
			pane: "security",
			section: "movementsSection"
		),
		SettingsSearchItem(
			id: "diagnostics",
			title: tr("Save Diagnostics", "保存诊断"),
			subtitle: tr("A report to send when something isn’t working", "出现问题时可以发送的报告"),
			keywords: ["diagnostics", "logs", "report", "problem", "support", "bug"],
			pane: "about",
			section: "aboutSection"
		),
		SettingsSearchItem(
			id: "movements",
			title: tr("Movements to unlock this Mac", "解锁这台 Mac 所需的动作"),
			subtitle: tr(
				"How many completed responses unlocking requires",
				"解锁需要完成多少个动作响应"),
			keywords: ["movement", "movements", "challenge", "challenges", "liveness"],
			pane: "security",
			section: "movementsSection"
		),
		SettingsSearchItem(
			id: "sensitivity",
			title: tr("Recognition sensitivity", "识别灵敏度"),
			subtitle: tr("How strictly a face must match to unlock", "面容匹配达到多严格才能解锁"),
			keywords: ["sensitivity", "sensitive", "threshold", "strict", "relaxed", "matching", "dim"],
			pane: "security",
			section: "movementsSection"
		),
		SettingsSearchItem(
			id: "usb-cameras",
			title: tr("Allow USB cameras", "允许 USB 摄像头"),
			subtitle: tr("Use a USB webcam with the lid closed", "合盖时使用 USB 摄像头"),
			keywords: ["usb", "camera", "external", "webcam", "clamshell", "lid closed", "display"],
			pane: "security",
			section: "securitySection"
		),
		SettingsSearchItem(
			id: "walk-away",
			title: tr("Lock when I walk away", "当我离开时锁定"),
			subtitle: tr("Lock after absence is confirmed", "确认你不在后锁定"),
			keywords: ["walk", "away", "walk-away", "walkaway", "absence", "auto-lock", "lock"],
			pane: "security",
			section: "securitySection"
		),
		SettingsSearchItem(
			id: "touch-id",
			title: tr(
				"Ask before removing a face or changing the stored password",
				"移除面容或更改已存储的密码前先询问"),
			subtitle: tr("Ask macOS to confirm sensitive changes", "让 macOS 确认敏感更改"),
			keywords: ["touch", "touch id", "touchid", "biometric", "confirm", "authorization"],
			pane: "security",
			section: "securitySection"
		),
		SettingsSearchItem(
			id: "faces",
			title: tr("Enrolled faces", "已录入的面容"),
			subtitle: tr(
				"Add, rename or remove the faces that unlock this Mac",
				"添加、重命名或移除用于解锁这台 Mac 的面容"),
			keywords: ["face", "faces", "enroll", "enrol", "enrollment", "enrolment", "add", "remove", "rename", "portrait"],
			pane: "face",
			section: "hero"
		),
		SettingsSearchItem(
			id: "open-at-login",
			title: tr("Open at login", "登录时打开"),
			subtitle: tr(
				"Start Gaze with this Mac; it watches from the menu bar",
				"随这台 Mac 启动 Gaze；它会在菜单栏中运行"),
			keywords: ["login", "startup", "launch", "menu", "bar", "background", "behaviour", "behavior"],
			pane: "general",
			section: "behaviourSection"
		),
		SettingsSearchItem(
			id: "quit-password",
			title: tr("Ask for a password before quitting", "退出前要求输入密码"),
			subtitle: tr("Tamper protection for the running app", "针对运行中应用的防篡改保护"),
			keywords: ["quit", "tamper", "password", "protection"],
			pane: "general",
			section: "behaviourSection"
		),
		SettingsSearchItem(
			id: "menu-bar-icon",
			title: tr("Show in menu bar", "在菜单栏中显示"),
			subtitle: tr("Hide or show the Gaze icon in the menu bar", "隐藏或显示菜单栏中的 Gaze 图标"),
			keywords: ["menu bar", "icon", "hide", "status"],
			pane: "general",
			section: "behaviourSection"
		),
		SettingsSearchItem(
			id: "droppy",
			title: "Droppy",
			subtitle: tr("Unlocks and App Lock in Droppy’s notch, with the Gaze droplet",
				"通过 Gaze 插件在 Droppy 的刘海中显示解锁和应用锁定"),
			keywords: ["droppy", "droplet", "shelf", "notch", "extension", "external apps"],
			pane: "external",
			section: "droppySection"
		),
		SettingsSearchItem(
			id: "atoll",
			title: tr("Show Gaze in Atoll", "在 Atoll 中显示 Gaze"),
			subtitle: tr("Scans in Atoll’s notch, a line on the lock screen, and a Gaze tab",
				"在 Atoll 的刘海中显示扫描、在锁屏上显示一行状态，以及 Gaze 标签页"),
			keywords: ["atoll", "dynamic island", "live activity", "lock screen", "widget", "tab", "extension", "external apps"],
			pane: "external",
			section: "atollSection"
		),
		SettingsSearchItem(
			id: "share-status",
			title: tr("Share status with other apps", "与其他应用共享状态"),
			subtitle: tr(
				"Lets the Gaze droplet, DynamicLake and other apps show when Gaze is scanning or unlocking",
				"允许 Gaze 插件、DynamicLake 等应用显示 Gaze 正在扫描或解锁"),
			keywords: ["dynamiclake", "dynamic island", "notch", "integration", "broadcast", "other apps", "status feed", "developers"],
			pane: "external",
			section: "otherAppsSection"
		),
		SettingsSearchItem(
			id: "developer-mode",
			title: tr("Developer mode", "开发者模式"),
			subtitle: tr("Tools for testing Gaze, and a guide for AI agents", "用于测试 Gaze 的工具，以及给 AI 智能体的指南"),
			keywords: ["developer", "debug", "agent", "ai", "test", "claude", "codex"],
			pane: "general",
			section: "developerSection"
		),
		SettingsSearchItem(
			id: "onboarding",
			title: tr("Getting Started", "上手指引"),
			subtitle: tr("Review setup and onboarding", "回顾设置与引导流程"),
			keywords: ["setup", "onboarding", "welcome", "getting started", "guide"],
			pane: "general",
			section: "onboardingSection"
		),
		SettingsSearchItem(
			id: "updates",
			title: tr("Updates", "更新"),
			subtitle: tr("Installed version and released builds", "已安装的版本和已发布的构建"),
			keywords: ["update", "updates", "release", "releases", "version", "download", "check"],
			pane: "general",
			section: "updatesSection"
		),
		SettingsSearchItem(
			id: "appearance",
			title: tr("Theme", "主题"),
			subtitle: tr("Appearance of Settings and onboarding", "设置和引导流程的外观"),
			keywords: ["appearance", "theme", "dark", "light", "glass", "system", "color", "colour"],
			pane: "notch",
			section: "appearanceSection"
		),
		SettingsSearchItem(
			id: "notch",
			title: tr("Notch panel", "刘海面板"),
			subtitle: tr("How the panel under the notch looks", "刘海下方的面板外观"),
			keywords: ["notch", "panel", "style", "dynamic island", "island", "capsule", "caption", "captions", "instructions"],
			pane: "notch",
			section: "NotchSettingsSection"
		),
		SettingsSearchItem(
			id: "unlock-animation",
			title: tr("Native unlock animation", "原生解锁动画"),
			subtitle: tr(
				"The Face ID mark that scans and ticks, and its colour",
				"会扫描并打勾的 Face ID 标记及其颜色"),
			keywords: ["animation", "unlock animation", "native", "face id", "faceid", "tick", "colour", "color", "blue", "green", "mark", "glyph"],
			pane: "notch",
			section: "NotchSettingsSection"
		),
		SettingsSearchItem(
			id: "about",
			title: tr("About Gaze", "关于 Gaze"),
			subtitle: tr("What this app is, and what it isn't", "这个应用是什么，以及它不是什么"),
			keywords: ["about", "version", "model", "website", "release notes", "support", "face id", "source", "source folder", "checkout", "rebuild", "repository"],
			pane: "about",
			section: "aboutSection"
		),
		SettingsSearchItem(
			id: "credits",
			title: tr("Credits", "致谢"),
			subtitle: tr(
				"The people whose work this is built on",
				"这个应用所基于的各位作者的工作"),
			keywords: ["credits", "acknowledgements", "thanks", "contributors"],
			pane: "credits",
			section: "creditsSection"
		),
		]
	}

	/// Matches in declared order. The query is trimmed, folded for case and
	/// diacritics, and split on whitespace; every token must appear somewhere
	/// in the item's title, subtitle or keywords. Blank queries match nothing.
	static func results(for query: String) -> [SettingsSearchItem] {
		let tokens = normalized(query).split(whereSeparator: \.isWhitespace).map(String.init)
		guard !tokens.isEmpty else { return [] }
		return all.filter { item in
			let haystack = normalized(([item.title, item.subtitle] + item.keywords).joined(separator: " "))
			return tokens.allSatisfy { haystack.contains($0) }
		}
	}

	private static func normalized(_ text: String) -> String {
		text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
	}
}
