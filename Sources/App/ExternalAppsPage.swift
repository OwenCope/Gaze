import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings › External apps: where Gaze shows itself in other apps' notches. Droppy through
/// the Gaze droplet, Atoll through its extension server, and anything else through the
/// public status feed.
///
/// Nothing here reaches a security setting. Each app hears only what the status feed says
/// (and Atoll's tab, whether Gaze is paused and this week's counts), never a name, a face or
/// a password.
struct ExternalAppsSection: View {
	@Bindable var settings: Preferences
	/// The section a search result just landed on, for its highlight.
	var highlighted: String?

	/// Re-read when the page appears and when apps open or quit, so the lines under each app
	/// say what's true now.
	@State private var droppy = ExternalApp.droppy
	@State private var atoll = ExternalApp.atoll

	var body: some View {
		VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
			droppySection.id("droppySection")
				.modifier(SearchDestinationHighlight(section: "droppySection", highlightedSection: highlighted))
			atollSection.id("atollSection")
				.modifier(SearchDestinationHighlight(section: "atollSection", highlightedSection: highlighted))
			otherSection.id("otherAppsSection")
				.modifier(SearchDestinationHighlight(section: "otherAppsSection", highlightedSection: highlighted))
		}
		.onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in reread() }
		.onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in reread() }
		.onAppear(perform: reread)
	}

	private func reread() {
		droppy = ExternalApp.droppy
		atoll = ExternalApp.atoll
	}

	// MARK: - Droppy

	private var droppySection: some View {
		SettingsSection(
			title: "Droppy",
			footer: tr(
				"The droplet hears only what Share status with other apps sends: never your face, a name or your password.",
				"这个插件只会收到“与其他应用共享状态”发送的内容：绝不包括你的面容、名字或密码。")
		) {
			ExternalAppRow(app: droppy, title: "Droppy", detail: droppy.status) {
				if droppy.url == nil {
					Button(tr("Get Droppy", "获取 Droppy")) { NSWorkspace.shared.open(ExternalApp.droppyWebsite) }
						.gazeButton()
						.fixedSize()
				} else {
					Button(droppy.isRunning ? tr("Show", "显示") : tr("Open", "打开")) { droppy.open() }
						.gazeButton()
						.fixedSize()
				}
			}
			RowDivider()
			SettingRow(
				title: tr("Gaze droplet", "Gaze 插件"),
				detail: tr(
					"Unlocks and App Lock in Droppy’s notch, and whether Gaze is on, from your shelf",
					"在 Droppy 的刘海中显示解锁和应用锁定，并在置物架上显示 Gaze 是否开启"),
				portrait: NSApp.applicationIconImage
			) {
				Button(tr("Open Droplet Store", "打开插件商店")) { ExternalApp.openDroppyStore() }
					.gazeButton()
					.fixedSize()
					.disabled(droppy.url == nil)
			}
			if !settings.broadcastStatus {
				RowDivider()
				StatusFeedNeeded(settings: settings)
					.transition(.opacity)
			}
		}
		.animation(.smooth(duration: 0.3), value: settings.broadcastStatus)
	}

	// MARK: - Atoll

	private var atollSection: some View {
		SettingsSection(
			title: "Atoll",
			footer: tr(
				"Atoll asks you to allow Gaze the first time. The tab also needs Allow extension notch experiences in Atoll’s Extensions settings.",
				"首次使用时 Atoll 会请你允许 Gaze。标签页还需要在 Atoll 的“扩展”设置中打开“允许扩展刘海体验”。")
		) {
			ExternalAppRow(app: atoll, title: tr("Show Gaze in Atoll", "在 Atoll 中显示 Gaze"), detail: atoll.status) {
				if atoll.url == nil {
					Button(tr("Get Atoll", "获取 Atoll")) { NSWorkspace.shared.open(ExternalApp.atollWebsite) }
						.gazeButton()
						.fixedSize()
				} else {
					Toggle(tr("Show Gaze in Atoll", "在 Atoll 中显示 Gaze"), isOn: $settings.showInAtoll.animation(.smooth(duration: 0.3)))
						.labelsHidden()
						.toggleStyle(.switch)
						.controlSize(.small)
				}
			}
			.onChange(of: settings.showInAtoll) { _, isOn in
				if isOn { AtollBridge.shared.requestAuthorization() }
				AtollBridge.shared.settingsChanged()
			}
			if settings.showInAtoll, atoll.url != nil {
				Group {
					RowDivider()
					SettingToggle(
						title: tr("In the notch", "在刘海中"),
						detail: tr("Scans, movement prompts and results as live activities",
							"以实时活动显示扫描、动作提示和结果"),
						symbol: "rectangle.topthird.inset.filled",
						isOn: $settings.atollActivities)
					RowDivider()
					SettingToggle(
						title: tr("On the lock screen", "在锁屏上"),
						detail: tr("What Gaze is doing, or what to do instead, under the clock",
							"在时钟下方显示 Gaze 正在做什么，或者你该怎么做"),
						symbol: "lock.rectangle",
						isOn: $settings.atollLockScreen)
					RowDivider()
					SettingToggle(
						title: tr("Gaze tab", "Gaze 标签页"),
						detail: tr("Whether Gaze is on, and this week’s unlocks, in Atoll’s open notch",
							"在 Atoll 展开的刘海中显示 Gaze 是否开启和本周的解锁次数"),
						symbol: "rectangle.on.rectangle",
						isOn: $settings.atollNotchTab)
				}
				.transition(.opacity)
				.onChange(of: settings.atollActivities) { AtollBridge.shared.settingsChanged() }
				.onChange(of: settings.atollLockScreen) { AtollBridge.shared.settingsChanged() }
				.onChange(of: settings.atollNotchTab) { AtollBridge.shared.settingsChanged() }
			}
		}
	}

	// MARK: - Everything else

	private var otherSection: some View {
		SettingsSection(title: tr("Other apps", "其他应用")) {
			SettingToggle(
				title: tr("Share status with other apps", "与其他应用共享状态"),
				detail: tr(
					"Lets the Gaze droplet, DynamicLake and other apps show when Gaze is scanning or unlocking. Never shares your face or password.",
					"允许 Gaze 插件、DynamicLake 等应用显示 Gaze 正在扫描或解锁。绝不会共享你的面容或密码。"),
				symbol: "dot.radiowaves.left.and.right",
				isOn: $settings.broadcastStatus)
			RowDivider()
			SettingRow(
				title: tr("For developers", "开发者"),
				detail: tr("Every event Gaze sends, what it carries, and how to listen",
					"Gaze 发送的每个事件、其中的内容以及如何接收"),
				symbol: "chevron.left.forwardslash.chevron.right"
			) {
				Button(tr("Open Guide", "打开指南")) { NSWorkspace.shared.open(ExternalApp.statusFeedGuide) }
					.gazeButton()
					.fixedSize()
			}
		}
	}
}

/// A row for an app: its own icon, a title, whether it's installed and open, and a control.
private struct ExternalAppRow<Trailing: View>: View {
	let app: ExternalApp
	let title: String
	let detail: String
	@ViewBuilder var trailing: Trailing

	var body: some View {
		SettingRow(title: title, detail: detail, portrait: app.icon) { trailing }
	}
}

/// Shown where a droplet needs the status feed and it's off: one button turns it on.
private struct StatusFeedNeeded: View {
	@Bindable var settings: Preferences

	/// The warning in the same column as the app icons above it, so every line starts together.
	private static let warning: NSImage? = NSImage(systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: nil)?
		.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)
			.applying(NSImage.SymbolConfiguration(paletteColors: [.white, .systemOrange])))

	var body: some View {
		SettingRow(
			title: tr("Share status is off", "共享状态已关闭"),
			detail: tr("The droplet needs it to see what Gaze is doing", "插件需要它才能看到 Gaze 正在做什么"),
			portrait: Self.warning
		) {
			Button(tr("Turn On", "打开")) { withAnimation(.smooth(duration: 0.3)) { settings.broadcastStatus = true } }
				.gazeButton()
				.fixedSize()
		}
	}
}

/// Another app Gaze can show itself in: where it is, whether it's open, and its icon.
struct ExternalApp: Equatable {
	let bundleIDs: [String]
	let url: URL?
	let isRunning: Bool
	/// Its icon, kept in Gaze for when the app isn't on this Mac (`Art/<name>.png`).
	var fallbackIcon: String?

	static let droppyIDs = ["iordv.Droppy", "app.getdroppy.Droppy"]
	static let droppyWebsite = URL(string: "https://getdroppy.app")!
	static let atollWebsite = URL(string: "https://github.com/Ebullioscopic/Atoll")!
	static let statusFeedGuide = URL(string: "https://github.com/OwenCope/Gaze/blob/main/docs/status-notifications.md")!

	static var droppy: ExternalApp { ExternalApp(bundleIDs: droppyIDs, fallbackIcon: "external-droppy") }
	static var atoll: ExternalApp { ExternalApp(bundleIDs: AtollBridge.atollBundleIDs, fallbackIcon: "external-atoll") }

	init(bundleIDs: [String], fallbackIcon: String? = nil) {
		self.bundleIDs = bundleIDs
		self.fallbackIcon = fallbackIcon
		url = bundleIDs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
		isRunning = bundleIDs.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
	}

	/// Its icon as Finder shows it; when it isn't installed, the copy Gaze keeps, so the row still
	/// says which app it is (the plain app icon was a blank tile).
	var icon: NSImage {
		if let url { return NSWorkspace.shared.icon(forFile: url.path) }
		// Not on this Mac: its icon as Gaze keeps it, so the row still says which app it is.
		if let fallbackIcon, let path = Bundle.main.path(forResource: fallbackIcon, ofType: "png", inDirectory: "Art"),
			let image = NSImage(contentsOfFile: path) { return image }
		return NSWorkspace.shared.icon(for: .applicationBundle)
	}

	/// One line: open, installed, or not on this Mac.
	var status: String {
		if isRunning { return tr("Open", "已打开") }
		if url != nil { return tr("Installed, not open", "已安装，未打开") }
		return tr("Not on this Mac", "未安装在这台 Mac 上")
	}

	func open() {
		guard let url else { return }
		NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
	}

	/// Droppy's own page for the Gaze droplet, in its Droplet Store.
	static func openDroppyStore() {
		// In the Mac app itself: Droppy Companion (the iPhone app on a Mac) answers droppy://
		// links too, and macOS handed them to it.
		guard let link = URL(string: "droppy://droplet/gaze") else { return }
		if let app = droppy.url {
			NSWorkspace.shared.open([link], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
		} else {
			NSWorkspace.shared.open(droppyWebsite)
		}
	}
}
