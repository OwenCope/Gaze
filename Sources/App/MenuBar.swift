import AppKit
import AVFoundation
import Darwin
import SwiftUI
import os

/// Whether the menu bar icon is currently shown, following `showsMenuBarIcon`.
///
/// The `MenuBarExtra` scene above exists only while this is true, so flipping the
/// Settings switch removes or re-adds the icon without relaunching. A shared object
/// rather than `@State` on the App: nothing else can reach into the App struct to
/// flip it when the preference changes, and `applicationShouldHandleReopen` reads
/// the same value outside any view.
@MainActor
final class MenuBarVisibility: ObservableObject {
	static let shared = MenuBarVisibility()

	/// Publishes only real changes. SwiftUI writes the `isInserted` binding back
	/// while it rebuilds scenes, and `@Published` announces every write, even an
	/// equal one: that rebuilt the App body, which wrote the binding again, until
	/// opening Settings overflowed the stack and Gaze crashed.
	var isVisible: Bool {
		get { visible }
		set {
			guard newValue != visible else { return }
			objectWillChange.send()
			visible = newValue
		}
	}

	private var visible = Preferences.shared.showsMenuBarIcon

	private var observer: NSObjectProtocol?

	private init() {
		observer = NotificationCenter.default.addObserver(
			forName: .gazeMenuBarVisibilityChanged, object: nil, queue: .main
		) { [weak self] _ in
			MainActor.assumeIsolated {
				self?.isVisible = Preferences.shared.showsMenuBarIcon
			}
		}
	}
}

struct GazeStatusItemLabel: View {
	var body: some View {
		Image(nsImage: GazeBrand.menuBarIcon)
			.renderingMode(.template)
			.accessibilityLabel("Gaze")
			.background(SettingsOpenerSetup())
	}
}

struct MenuBarContent: View {

	/// Just the time, in whatever form this Mac writes times. Built once — a
	/// `DateFormatter` per menu redraw is a surprising amount of work for six characters.
	private static let clock: DateFormatter = {
		let formatter = DateFormatter()
		formatter.timeStyle = .short
		formatter.dateStyle = .none
		return formatter
	}()

	let store: FaceEnrollmentStore
	let lockout: LockoutManager

	@Environment(\.openWindow) private var openWindow
	@State private var preferences = Preferences.shared

	private var menuStatus: String {
		switch AppServices.executionPolicy {
		case .uiReview: return tr("UI review: unlocking is off", "UI 审阅：解锁已关闭")
		case .scanOnly: return tr("Scan-only mode: unlocking is off", "仅扫描模式：解锁已关闭")
		case .browserOnly: return tr("Browser approvals only", "仅浏览器审批")
		case .normal: break
		}
		if lockout.isLockedOut { return tr("Locked out. Your password is needed", "已锁定，需要输入密码") }
		if !store.isEnrolled { return tr("No face enrolled", "未录入面容") }
		if preferences.isPaused {
			return tr(
				"Paused until \(Self.clock.string(from: preferences.pausedUntil ?? Date()))",
				"已暂停至 \(Self.clock.string(from: preferences.pausedUntil ?? Date()))")
		}
		if AVCaptureDevice.authorizationStatus(for: .video) != .authorized { return tr("Camera access needed", "需要相机权限") }
		if !PasswordReplaySafety.isEnabled { return tr("Mac unlocking is off", "Mac 解锁已关闭") }
		if preferences.unlockBackend == .none { return tr("Recognition only", "仅识别") }
		let backend: UnlockBackend = switch preferences.unlockBackend {
		case .none: NoUnlockBackend()
		case .authPlugin: AuthPluginUnlockBackend()
		case .keystroke: KeystrokeUnlockBackend()
		}
		switch backend.readiness() {
		case .ready: return tr("Gaze is ready", "Gaze 已就绪")
		case .needsSetup, .unavailable: return tr("Unlock needs attention. Open Settings", "解锁需要处理，请打开设置")
		}
	}

	/// Whether the status row opens Settings: the same conditions as
	/// `menuStatus`, minus the informational states (ready, paused,
	/// recognition-only, restricted execution modes). Matched on conditions,
	/// never on the displayed strings.
	private var menuStatusOpensSettings: Bool {
		switch AppServices.executionPolicy {
		case .uiReview, .scanOnly, .browserOnly: return false
		case .normal: break
		}
		if lockout.isLockedOut { return true }
		if !store.isEnrolled { return true }
		if preferences.isPaused { return false }
		if AVCaptureDevice.authorizationStatus(for: .video) != .authorized { return true }
		if !PasswordReplaySafety.isEnabled { return true }
		if preferences.unlockBackend == .none { return false }
		let backend: UnlockBackend = switch preferences.unlockBackend {
		case .none: NoUnlockBackend()
		case .authPlugin: AuthPluginUnlockBackend()
		case .keystroke: KeystrokeUnlockBackend()
		}
		switch backend.readiness() {
		case .ready: return false
		case .needsSetup, .unavailable: return true
		}
	}

	/// Gaze's colour, as the window and its controls wear it.
	private var colour: Color { AppColour.color(for: preferences.appColour) ?? .accentColor }
	@State private var places = PlacesGuard.shared

	var body: some View {
		VStack(spacing: 8) {
			// Where things stand: Gaze, and where this Mac is.
			HStack(spacing: 8) {
				MenuTile(symbol: statusSymbol, title: statusTitle, detail: statusDetail, colour: statusColour) {
					AppActivation.bringToFront(userInitiated: true)
					openWindow(id: "settings")
				}
				MenuTile(symbol: places.isEnabled ? "location.fill" : "location.slash",
					title: places.isEnabled ? (places.isTrustedHere ? tr("Trusted here", "此处受信任") : tr("Paused here", "此处暂停"))
						: tr("Places off", "地点已关闭"),
					detail: places.isEnabled ? (places.hereDescription ?? tr("Unknown place", "未知地点")) : tr("Unlocks anywhere", "随处解锁"),
					colour: places.isEnabled ? (places.isTrustedHere ? .green : .orange) : .secondary) {
					SettingsNavigator.shared.openPlaces()
					AppActivation.bringToFront(userInitiated: true)
					openWindow(id: "settings")
				}
			}

			if store.isEnrolled {
				MenuGroup {
					if preferences.isPaused {
						MenuRow(symbol: "play.fill", title: tr("Resume Gaze", "恢复 Gaze")) { preferences.resume() }
					} else {
						Menu {
							ForEach(Preferences.PauseSpan.allCases) { span in
								Button(span.title) { preferences.pause(for: span.seconds) }
							}
						} label: {
							MenuRowLabel(symbol: "pause.fill", title: tr("Pause Gaze", "暂停 Gaze"), trailing: "chevron.right")
						}
						.menuStyle(.button).buttonStyle(MenuRowStyle()).menuIndicator(.hidden)
					}
					MenuRow(symbol: "lock.fill", title: tr("Lock Screen Now", "立即锁定屏幕"), shortcut: "⌘L") { ScreenLock.now() }
						.keyboardShortcut("l")
				}
			}

			MenuGroup {
				if store.canAddFace {
					MenuRow(symbol: store.isEnrolled ? "person.crop.circle.badge.plus" : "faceid",
						title: store.isEnrolled ? tr("Add a Face…", "添加面容…") : tr("Set Up Gaze…", "设置 Gaze…")) {
						if store.isEnrolled { SetupRequest.begin() } else { SetupRequest.beginOnboarding() }
						AppActivation.bringToFront()
						openWindow(id: "enrollment")
					}
				}
				if store.isEnrolled {
					MenuRow(symbol: "viewfinder", title: tr("Test Recognition…", "测试识别…")) {
						AppActivation.bringToFront()
						openWindow(id: "test")
					}
				}
				MenuRow(symbol: "gearshape.fill", title: tr("Settings…", "设置…"), shortcut: "⌘,") {
					AppActivation.bringToFront(userInitiated: true)
					openWindow(id: "settings")
				}
			}

			MenuGroup {
				LanguageMenu()
				MenuRow(symbol: "power", title: tr("Quit Gaze", "退出 Gaze"), shortcut: "⌘Q") { NSApp.terminate(nil) }
					.keyboardShortcut("q")
			}
		}
		.padding(8)
		.frame(width: 320)
		// A thicker ground than the window's own glass: through that, whatever was behind the
		// menu bar showed through the words.
		.background(.thickMaterial)
		.tint(Self.deep(colour))
		.environment(\.menuColour, Self.deep(colour))
	}

	/// The colour deep enough for white on it: a pale pick (a light blue from the wallpaper)
	/// left the tiles' white symbols nearly invisible. Greys stay grey.
	static func deep(_ colour: Color) -> Color {
		guard let rgb = NSColor(colour).usingColorSpace(.sRGB) else { return colour }
		var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
		rgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
		guard s > 0.06 else { return Color(white: min(b, 0.5)) }
		return Color(hue: h, saturation: max(s, 0.6), brightness: min(max(b, 0.55), 0.85))
	}

	private var statusSymbol: String {
		if menuStatusOpensSettings { return "exclamationmark.triangle.fill" }
		return preferences.isPaused ? "pause.circle.fill" : "faceid"
	}
	private var statusColour: Color {
		menuStatusOpensSettings ? .orange : preferences.isPaused ? Color(white: 0.5) : Self.deep(colour)
	}
	/// The status line split into a short title and what follows it.
	private var statusTitle: String {
		if preferences.isPaused { return tr("Paused", "已暂停") }
		if menuStatusOpensSettings { return tr("Needs attention", "需要处理") }
		return tr("Gaze is on", "Gaze 已开启")
	}
	/// What follows the title: the reason when something needs attention or Gaze is paused, and
	/// where it works when all is well (the title already says it's on).
	private var statusDetail: String {
		if menuStatusOpensSettings || preferences.isPaused || AppServices.executionPolicy != .normal { return menuStatus }
		return tr("Ready at the lock screen", "在锁屏时就绪")
	}
}

/// One of the two tiles at the top: a symbol in its colour, a title and a line under it.
private struct MenuTile: View {
	let symbol: String
	let title: String
	let detail: String
	let colour: Color
	let action: () -> Void
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			HStack(spacing: 9) {
				Image(systemName: symbol)
					.font(.system(size: 14, weight: .semibold))
					.foregroundStyle(.white)
					.frame(width: 30, height: 30)
					.background(colour, in: Circle())
				VStack(alignment: .leading, spacing: 0) {
					Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
					Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
						.fixedSize(horizontal: false, vertical: true)
				}
				Spacer(minLength: 0)
			}
			.padding(.horizontal, 9)
			.padding(.vertical, 8)
			.frame(maxWidth: .infinity, minHeight: 54)
			.background(.primary.opacity(hovered ? 0.11 : 0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
			.contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
		}
		.buttonStyle(.plain)
		.onHover { hovered = $0 }
	}
}

/// Rows grouped on one rounded ground, as Control Center groups its modules.
private struct MenuGroup<Content: View>: View {
	@ViewBuilder let content: Content
	var body: some View {
		VStack(spacing: 0) { content }
			.padding(3)
			.background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
	}
}

private extension EnvironmentValues {
	@Entry var menuColour: Color = .accentColor
}

/// A row's contents: its symbol on a small tile in Gaze's colour, the words, and a shortcut or
/// an arrow on the right.
private struct MenuRowLabel: View {
	let symbol: String
	let title: String
	var shortcut: String? = nil
	var trailing: String? = nil
	@Environment(\.menuColour) private var colour

	var body: some View {
		HStack(spacing: 10) {
			Image(systemName: symbol)
				.font(.system(size: 10.5, weight: .semibold))
				.foregroundStyle(.white)
				.frame(width: 22, height: 22)
				.background(colour, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
			Text(title).font(.system(size: 13))
			Spacer(minLength: 8)
			if let shortcut {
				Text(shortcut).font(.system(size: 12)).foregroundStyle(.tertiary)
			}
			if let trailing {
				Image(systemName: trailing).font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
			}
		}
		.padding(.horizontal, 7)
		.padding(.vertical, 3.5)
		.contentShape(Rectangle())
	}
}

/// A row that highlights under the pointer, in Gaze's colour.
private struct MenuRowStyle: ButtonStyle {
	@State private var hovered = false
	@Environment(\.menuColour) private var colour
	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.background(colour.opacity(configuration.isPressed ? 0.32 : hovered ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
			.onHover { hovered = $0 }
	}
}

private struct MenuRow: View {
	let symbol: String
	let title: String
	var shortcut: String? = nil
	let action: () -> Void
	var body: some View {
		Button(action: action) { MenuRowLabel(symbol: symbol, title: title, shortcut: shortcut) }
			.buttonStyle(MenuRowStyle())
	}
}

/// A submenu that switches the interface language in place.
///
/// In the menu bar as well as Settings because it is the one setting someone who cannot
/// read the current language needs to reach without reading a menu first. Each language
/// names itself, so the choice is legible in either state.
private struct LanguageMenu: View {

	@State private var localization = Localization.shared

	var body: some View {
		Menu {
			ForEach(AppLanguage.allCases) { language in
				Button {
					localization.language = language
				} label: {
					if localization.language == language {
						Label(language.title, systemImage: "checkmark")
					} else {
						Text(language.title)
					}
				}
			}
		} label: {
			MenuRowLabel(symbol: "globe", title: tr("Language", "语言"), trailing: "chevron.right")
		}
		.menuStyle(.button).buttonStyle(MenuRowStyle()).menuIndicator(.hidden)
	}
}
