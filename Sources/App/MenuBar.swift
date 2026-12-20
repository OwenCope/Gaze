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
	@Environment(\.colorScheme) private var colorScheme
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

	@Namespace private var rows
	/// The one row under the pointer. A single highlight slides to it rather than each row
	/// lighting on its own, as in Gaze's other glass menus.
	@State private var hot: String?

	var body: some View {
		VStack(spacing: 0) {
			// Where things stand: Gaze, and where this Mac is.
			MenuStatusRow(id: "status", symbol: statusSymbol, title: statusTitle, detail: statusDetail, colour: statusColour) {
				AppActivation.bringToFront(userInitiated: true)
				openWindow(id: "settings")
			}
			MenuStatusRow(id: "place", symbol: places.isEnabled ? "location.fill" : "location.slash.fill",
				title: places.isEnabled ? (places.isTrustedHere ? tr("Trusted here", "此处受信任") : tr("Paused here", "此处暂停"))
					: tr("Places off", "地点已关闭"),
				detail: places.isEnabled ? (places.hereDescription ?? tr("Unknown place", "未知地点")) : tr("Unlocks anywhere", "随处解锁"),
				colour: places.isEnabled ? (places.isTrustedHere ? .green : .orange) : Color(white: 0.55)) {
				SettingsNavigator.shared.openPlaces()
				AppActivation.bringToFront(userInitiated: true)
				openWindow(id: "settings")
			}

			if store.isEnrolled {
				MenuDivider()
				if preferences.isPaused {
					MenuRow(id: "pause", symbol: "play.fill", title: tr("Resume Gaze", "恢复 Gaze")) { preferences.resume() }
				} else {
					MenuSubmenuRow(id: "pause", symbol: "pause.fill", title: tr("Pause Gaze", "暂停 Gaze")) {
						Preferences.PauseSpan.allCases.enumerated().map { index, span in
							GlassMenuItem(id: index, title: span.title, symbol: "timer") { preferences.pause(for: span.seconds) }
						}
					}
				}
				MenuRow(id: "lock", symbol: "lock.fill", title: tr("Lock Screen Now", "立即锁定屏幕"), keys: ["⌘", "L"]) { ScreenLock.now() }
					.keyboardShortcut("l")
			}

			MenuDivider()
			if store.canAddFace {
				MenuRow(id: "face", symbol: store.isEnrolled ? "person.crop.circle.badge.plus" : "faceid",
					title: store.isEnrolled ? tr("Add a Face…", "添加面容…") : tr("Set Up Gaze…", "设置 Gaze…")) {
					if store.isEnrolled { SetupRequest.begin() } else { SetupRequest.beginOnboarding() }
					AppActivation.bringToFront()
					openWindow(id: "enrollment")
				}
			}
			if store.isEnrolled {
				MenuRow(id: "test", symbol: "viewfinder", title: tr("Test Recognition…", "测试识别…")) {
					AppActivation.bringToFront()
					openWindow(id: "test")
				}
			}
			MenuRow(id: "settings", symbol: "gearshape", title: tr("Settings…", "设置…"), keys: ["⌘", ","]) {
				AppActivation.bringToFront(userInitiated: true)
				openWindow(id: "settings")
			}

			MenuDivider()
			LanguageMenu()
			MenuRow(id: "quit", symbol: "power", title: tr("Quit Gaze", "退出 Gaze"), keys: ["⌘", "Q"]) { NSApp.terminate(nil) }
				.keyboardShortcut("q")
		}
		.padding(MenuMetrics.inset)
		.background {
			if let hot {
				RoundedRectangle(cornerRadius: MenuMetrics.highlightRadius, style: .continuous)
					.fill(Theme.label.opacity(0.1))
					.matchedGeometryEffect(id: hot, in: rows, isSource: false)
			}
		}
		.animation(GlassMenuStyle.highlight, value: hot)
		.frame(width: MenuMetrics.width)
		.tint(AppColour.readable(colour, dark: colorScheme == .dark))
		.environment(\.menuRows, MenuRows(namespace: rows, hot: $hot))
		// Gaze's theme, not the Mac's: with Gaze set to Dark the menu was the one light thing.
		.background(MenuWindowTheme(theme: preferences.appTheme))
	}

	/// The colour deep enough for white on it, as Settings' controls wear it in Light Mode. The
	/// old clamp stopped at 85% brightness, which still left amber and yellow so pale that the
	/// white symbol on them all but vanished.
	static func deep(_ colour: Color) -> Color { AppColour.readable(colour, dark: false) }

	private var statusSymbol: String {
		if menuStatusOpensSettings { return "exclamationmark.triangle.fill" }
		return preferences.isPaused ? "pause.circle.fill" : "faceid"
	}
	private var statusColour: Color {
		menuStatusOpensSettings ? .orange : preferences.isPaused ? Color(white: 0.5) : colour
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

/// The menu's sizes, matched to Gaze's other glass menus: rows 34 tall inside a 5-point inset, a
/// symbol in a 20-point column, hairlines between groups.
private enum MenuMetrics {
	static let width: CGFloat = 288
	static let inset: CGFloat = 5
	static let row: CGFloat = 34
	static let lead: CGFloat = 12
	static let highlightRadius: CGFloat = 12
}

/// What every row needs to join the one sliding highlight.
private struct MenuRows {
	var namespace: Namespace.ID?
	var hot: Binding<String?>?
}

private extension EnvironmentValues {
	@Entry var menuRows = MenuRows()
}

private extension View {
	/// Marks a row as a place the highlight can go, and sends it there under the pointer.
	func menuRow(_ id: String) -> some View { modifier(MenuRowHover(id: id)) }
}

private struct MenuRowHover: ViewModifier {
	let id: String
	@Environment(\.menuRows) private var rows

	func body(content: Content) -> some View {
		if let namespace = rows.namespace, let hot = rows.hot {
			content
				.matchedGeometryEffect(id: id, in: namespace)
				.onHover { inside in
					if inside { hot.wrappedValue = id } else if hot.wrappedValue == id { hot.wrappedValue = nil }
				}
		} else {
			content
		}
	}
}

/// One of the two lines at the top: a symbol on a circle in its colour, what it is, and a
/// line under it. Each opens the part of Settings it describes.
private struct MenuStatusRow: View {
	let id: String
	let symbol: String
	let title: String
	let detail: String
	let colour: Color
	let action: () -> Void

	var body: some View {
		Button(action: action) {
			HStack(spacing: 9) {
				Image(systemName: symbol)
					.font(.system(size: 12.5, weight: .semibold))
					.foregroundStyle(.white)
					.frame(width: 28, height: 28)
					// White on it must read whatever the colour: deepened like the app colour.
					.background(MenuBarContent.deep(colour).gradient, in: Circle())
				VStack(alignment: .leading, spacing: 1) {
					Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.label)
					Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.secondaryLabel)
				}
				.lineLimit(1)
				Spacer(minLength: 0)
			}
			.padding(.horizontal, 8)
			.frame(height: 46)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.menuRow(id)
	}
}

/// Puts the menu's window in Gaze's theme: its glass, its rows and the submenus it opens.
/// Set on the window itself, so Auto hands it back to the Mac rather than leaving it stuck in
/// the last forced look.
private struct MenuWindowTheme: NSViewRepresentable {
	let theme: Preferences.AppTheme

	func makeNSView(context: Context) -> Probe { Probe(theme: theme) }
	func updateNSView(_ view: Probe, context: Context) { view.theme = theme }

	final class Probe: NSView {
		var theme: Preferences.AppTheme { didSet { if theme != oldValue { apply() } } }

		init(theme: Preferences.AppTheme) {
			self.theme = theme
			super.init(frame: .zero)
		}

		@available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			apply()
		}

		private func apply() {
			window?.appearance = switch theme {
			case .system: nil
			case .light: NSAppearance(named: .aqua)
			case .dark: NSAppearance(named: .darkAqua)
			}
		}
	}
}

/// A hairline between groups, inset to the words.
private struct MenuDivider: View {
	var body: some View {
		Rectangle().fill(Theme.separator).frame(height: 1)
			.padding(.horizontal, MenuMetrics.lead)
			.frame(height: 11)
	}
}

/// A shortcut as the keys you press, each on its own cap.
private struct MenuKeys: View {
	let keys: [String]
	var body: some View {
		HStack(spacing: 3) {
			ForEach(keys, id: \.self) { key in
				Text(key)
					.font(.system(size: 11, weight: .medium))
					.foregroundStyle(Theme.secondaryLabel)
					.frame(minWidth: 18, minHeight: 18)
					.background(Theme.label.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
					.overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.separator, lineWidth: 1))
			}
		}
		.accessibilityHidden(true)
	}
}

/// A row's contents: its symbol, the words, and its keys or an arrow on the right.
private struct MenuRowLabel: View {
	let id: String
	let symbol: String
	let title: String
	var keys: [String] = []
	var submenu = false

	var body: some View {
		HStack(spacing: 9) {
			Image(systemName: symbol)
				.font(.system(size: 13.5, weight: .medium))
				.frame(width: 20)
			Text(title).font(.body).lineLimit(1)
			Spacer(minLength: 8)
			if !keys.isEmpty { MenuKeys(keys: keys) }
			if submenu {
				Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.secondaryLabel)
			}
		}
		.foregroundStyle(Theme.label)
		.padding(.horizontal, MenuMetrics.lead)
		.frame(height: MenuMetrics.row)
		.contentShape(Rectangle())
		.menuRow(id)
	}
}

private struct MenuRow: View {
	let id: String
	let symbol: String
	let title: String
	var keys: [String] = []
	let action: () -> Void
	var body: some View {
		Button(action: action) { MenuRowLabel(id: id, symbol: symbol, title: title, keys: keys) }
			.buttonStyle(.plain)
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
		MenuSubmenuRow(id: "language", symbol: "globe", title: tr("Language", "语言")) {
			AppLanguage.allCases.enumerated().map { index, language in
				GlassMenuItem(id: index, title: language.title, isChosen: localization.language == language) {
					localization.language = language
				}
			}
		}
	}
}

/// A row whose choices open in glass beside the menu, the way Droppy's menus cascade, instead
/// of in macOS's own submenu: pointing at it opens them level with the row (a choice already
/// made sits right beside it), and pointing at another row closes them.
private struct MenuSubmenuRow: View {
	let id: String
	let symbol: String
	let title: String
	let items: () -> [GlassMenuItem]

	@Environment(\.menuRows) private var rows
	/// Marks this row's panel as the one open, for the presenter.
	@State private var source = UUID()
	/// The row in its window, y down, and that window.
	@State private var frame = CGRect.zero
	@State private var window: NSWindow?
	@State private var opening: Task<Void, Never>?

	private var presenter: GlassMenuPresenter { GlassMenuPresenter.shared }

	var body: some View {
		Button(action: open) {
			MenuRowLabel(id: id, symbol: symbol, title: title, submenu: true)
		}
		.buttonStyle(.plain)
		.background {
			GeometryReader { proxy in
				Color.clear
					.onAppear { frame = proxy.frame(in: .global) }
					.onChange(of: proxy.frame(in: .global)) { _, now in frame = now }
			}
		}
		.background(MenuWindowReader { window = $0 })
		.onHover { inside in
			opening?.cancel()
			guard inside else { return }
			// A short pause, so passing over the row on the way to another doesn't open it.
			opening = Task { @MainActor in
				try? await Task.sleep(for: .milliseconds(120))
				if !Task.isCancelled { open() }
			}
		}
		.onChange(of: rows.hot?.wrappedValue) { _, hot in
			if let hot, hot != id, presenter.source == source { presenter.dismiss() }
		}
		.onDisappear {
			opening?.cancel()
			if presenter.source == source { presenter.dismiss(animated: false) }
		}
	}

	private func open() {
		guard let window, presenter.source != source else { return }
		let list = items()
		// The row in screen space, y up. The glass opens out of the menu's left edge.
		let rowTop = window.frame.maxY - frame.minY
		let rowMiddle = rowTop - frame.height / 2
		let edge = window.frame.minX - 6
		let anchor = list.contains(where: \.isChosen)
			? CGRect(x: edge, y: rowMiddle, width: 0, height: 0)
			: CGRect(x: edge, y: rowTop + 6 - GlassMenuStyle.inset, width: 0, height: 0)
		presenter.show(list, from: source, anchor: anchor, in: window)
	}
}

/// Hands over the window a view is in.
private struct MenuWindowReader: NSViewRepresentable {
	let found: (NSWindow) -> Void

	func makeNSView(context: Context) -> Probe { Probe(found: found) }
	func updateNSView(_ view: Probe, context: Context) {}

	final class Probe: NSView {
		let found: (NSWindow) -> Void
		init(found: @escaping (NSWindow) -> Void) {
			self.found = found
			super.init(frame: .zero)
		}
		@available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			if let window { found(window) }
		}
	}
}
