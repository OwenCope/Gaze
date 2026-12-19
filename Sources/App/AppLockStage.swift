import AVFoundation
import AppKit
import ApplicationServices
import CoreImage
import FinderSync
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
	/// How far the App Lock stage sits inside the page. None: the desktop picture fills the
	/// page to its own rounded edge. Inset, it drew a second dark rim inside the window's, and
	/// with the sidebar folded away the two read as a doubled frame.
	static let stageInset: CGFloat = 0
	/// Enough blur that the picture sits behind the page, not so much it stops being the desktop.
	static let stageBlur: CGFloat = 7
	/// Between a panel at the foot of a stage and the page's edge, the same on both sides and below.
	static let edgeGap: CGFloat = 10
	/// A panel's corners at that gap, concentric with the page's: the page's radius less the gap.
	static var concentricRadius: CGFloat { Theme.windowRadius - 8 - edgeGap }

	/// App Lock, modelled on iOS 18's "Require Face ID", as one window onto this Mac's desktop:
	/// the switch at the top, the apps it guards standing in the middle wearing their locks,
	/// the ones worth adding under them, and its two options in glass at the foot.
	var appLockStage: some View {
		let shape = RoundedRectangle(cornerRadius: Theme.windowRadius - 8 - Self.stageInset, style: .continuous)
		return ZStack {
			// This Mac's desktop picture, filling the page, softly blurred so it sits behind.
			AboutDesk(blur: Self.stageBlur, dim: 0.04)
			// Shade where the words sit, top and foot, so white reads on any picture.
			LinearGradient(stops: [.init(color: .black.opacity(0.26), location: 0), .init(color: .clear, location: 0.28),
				.init(color: .clear, location: 0.6), .init(color: .black.opacity(0.36), location: 1)],
				startPoint: .top, endPoint: .bottom)
				.allowsHitTesting(false)
			GeometryReader { proxy in
				// A short window keeps the switch, the apps and the options, and lets the
				// suggestions go: everything had to fit, and the options were running off the foot.
				let roomy = proxy.size.height >= 560
				VStack(spacing: 0) {
					appLockStageHeader
						.id("appLockSection").modifier(searchDestination("appLockSection"))
						// Below the window's buttons when the sidebar is hidden and they sit on the page.
						.padding(.top, sidebarShown ? 22 : 62)
						// In line with the words in the options panel below: its gap and its row inset.
						.padding(.horizontal, Self.edgeGap + 16)
					Spacer(minLength: 10)
					appLockShelf
						.id("appLockListSection").modifier(searchDestination("appLockListSection"))
						.layoutPriority(-1)
						.padding(.horizontal, 22)
						.padding(.bottom, appLockEnabled ? 0 : 12)
						.frame(maxWidth: Self.contentWidth)
					Spacer(minLength: 10)
					if appLockEnabled {
						VStack(spacing: 12) {
							if roomy { appLockSuggestionRow.padding(.horizontal, 22).frame(maxWidth: Self.contentWidth) }
							// An even gap to the page's edge on three sides, and corners drawn round
							// the page's own: its radius less the gap.
							appLockOptionsPanel
								.id("appLockOptionsSection").modifier(searchDestination("appLockOptionsSection"))
								.padding(.horizontal, Self.edgeGap)
						}
						.transition(.opacity.combined(with: .offset(y: 12)))
					}
				}
				.padding(.bottom, Self.edgeGap)
				.frame(width: proxy.size.width, height: proxy.size.height)
			}
		}
		.overlay {
			if let step = AppLockTour.shared.step, step == .hover || step == .swipeUp, let example = AppLockTour.shared.example {
				AppLockTourSpotlight(step: step, name: Self.appName(for: example), hole: AppLockTour.shared.targetFrame) { endTour() }
			}
		}
		.onAppear { startTourIfFirstVisit() }
		.environment(\.colorScheme, .dark)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.clipShape(shape)
		.animation(reduceMotion ? nil : .smooth(duration: 0.35), value: appLockEnabled)
		.animation(reduceMotion ? nil : .smooth(duration: 0.3), value: lockedApps)
	}

	/// Where things stand, and the switch at the end of the line, as System Settings pairs them.
	var appLockStageHeader: some View {
		HStack(alignment: .center, spacing: 16) {
			VStack(alignment: .leading, spacing: 3) {
				Text(appLockEnabled ? tr("App Lock is on", "应用锁定已开启") : tr("App Lock is off", "应用锁定已关闭"))
					.font(.title2.weight(.bold))
					.foregroundStyle(.white)
					.contentTransition(.opacity)
					.accessibilityAddTraits(.isHeader)
				Text(appLockSummary)
					.font(Typography.detail)
					.foregroundStyle(.white.opacity(0.8))
					.fixedSize(horizontal: false, vertical: true)
			}
			.shadow(color: .black.opacity(0.25), radius: 6, y: 1)
			Spacer(minLength: 8)
			appLockSwitch
		}
	}

	var appLockSwitch: some View {
		Toggle(tr("App Lock", "应用锁定"), isOn: Binding(get: { appLockEnabled },
			set: { newValue in
				// Turning it on only adds protection; turning it off asks first.
				guard !newValue else { setAppLockEnabled(true); return }
				Task {
					guard await authorizeAppLockChange() else { return }
					setAppLockEnabled(false)
				}
			}))
			.toggleStyle(.switch)
			.controlSize(.large)
			.labelsHidden()
			.accessibilityLabel(tr("App Lock", "应用锁定"))
	}

	/// On, the locked apps as a turning ring of tiles; off, the same apps standing still with
	/// their locks open, nothing guarding them. Under either, the apps as chips to manage.
	///
	/// The ring stays mounted and only hides and stops while App Lock is off: made fresh when
	/// the switch came on, SceneKit's view never started drawing.
	var appLockShelf: some View {
		// Off, the same ring stops and goes grey: the page keeps its shape either way.
		let ringShows = !lockedApps.isEmpty
		return VStack(spacing: 14) {
			ZStack {
				// The ring has 28 places; more icons than that only cost time.
				AppLockRing(icons: lockedApps.prefix(28).compactMap { Self.appIcon(for: $0) }
					.map { DockIconStyle.shared.styled($0, dark: colorScheme == .dark) }, turning: appLockEnabled)
					.opacity(ringShows ? 1 : 0)
					.allowsHitTesting(false)
					.accessibilityHidden(true)
				if lockedApps.isEmpty {
					Image(systemName: "lock.app.dashed")
						.font(.system(size: 54, weight: .light))
						.foregroundStyle(.white.opacity(0.75))
						.accessibilityHidden(true)
				}
			}
			// Its own shape at any size: in a narrow card the whole ring scales down rather than
			// running off both sides, and in a short one it gives up height first.
			.aspectRatio(3.4, contentMode: .fit)
			.frame(minHeight: 70, maxHeight: 180)
			appLockChips
		}
	}

	/// The locked apps as a glass dock of their icons, and a glass button to add another. Names
	/// show on hover, so two dozen apps fit where two dozen named chips lost their names; past
	/// what fits, the dock scrolls sideways and the add button stays where it is.
	var appLockChips: some View {
		HStack(spacing: 10) {
			if !lockedApps.isEmpty {
				ViewThatFits(in: .horizontal) {
					dockRow.glassEffect(.regular.tint(.black.opacity(0.14)), in: Capsule())
						.allowsHitTesting(appLockEnabled)
					ScrollView(.horizontal) { dockRow }
						.modifier(SidewaysScrollZone())
						.scrollIndicators(.never)
						.mask {
							LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05),
								.init(color: .black, location: 0.95), .init(color: .clear, location: 1)],
								startPoint: .leading, endPoint: .trailing)
						}
						.glassEffect(.regular.tint(.black.opacity(0.14)), in: Capsule())
				}
				// Off, the list can be seen but not changed: nothing is being guarded to change.
				.opacity(appLockEnabled ? 1 : 0.6)
			}
			if appLockEnabled {
			Button { addLockedApp() } label: {
				Image(systemName: "plus")
					.font(.system(size: 16, weight: .semibold))
					.foregroundStyle(.white)
					.frame(width: 48, height: 48)
					.contentShape(Circle())
			}
			.buttonStyle(.plain)
			.glassEffect(.regular.tint(.white.opacity(0.08)).interactive(), in: Circle())
			.help(tr("Add an app to lock", "添加要锁定的应用"))
			.accessibilityLabel(tr("Add an app to lock", "添加要锁定的应用"))
			}
		}
		.frame(height: 60)
	}

	var dockRow: some View {
		HStack(spacing: 6) {
			ForEach(lockedApps, id: \.self) { bundleID in
				AppLockDockIcon(name: Self.appName(for: bundleID), icon: Self.appIcon(for: bundleID),
					open: { genie(.app(bundleID), from: $0) }, tourTarget: AppLockTour.shared.example == bundleID) {
					// In the tour the example's × waits: removing it would end the lesson half way.
					guard AppLockTour.shared.example != bundleID || AppLockTour.shared.step == nil else { return }
					removeLockedApp(bundleID)
				}
				.contextMenu {
					Button(tr("Settings for \(Self.appName(for: bundleID))…", "\(Self.appName(for: bundleID)) 的设置…")) { open(.app(bundleID)) }
					Button(tr("Remove from App Lock", "从 App Lock 中移除"), role: .destructive) { removeLockedApp(bundleID) }
				}
				.transition(.scale(scale: 0.6).combined(with: .opacity))
			}
		}
		.padding(.horizontal, 10)
		.frame(height: 48)
		.fixedSize()
	}

	/// The apps people usually want private, quieter, one click each.
	@ViewBuilder var appLockSuggestionRow: some View {
		if !suggestedApps.isEmpty {
			VStack(spacing: 6) {
				Text(tr("Suggested", "推荐"))
					.font(Typography.detail.weight(.medium))
					.foregroundStyle(.white.opacity(0.7))
				HStack(spacing: 2) {
					ForEach(suggestedApps, id: \.self) { bundleID in
						AppLockTile(name: Self.appName(for: bundleID), icon: Self.appIcon(for: bundleID), kind: .suggested,
							size: 40) { lockSuggestedApp(bundleID) }
							.frame(width: 84)
							.transition(.opacity)
					}
				}
			}
		}
	}

	/// Touch ID or the password once per visit to the App Lock page, then not again until the
	/// page is left: removing several apps asked for every one.
	func authorizeAppLockChange() async -> Bool {
		if appLockVerifiedThisVisit && pane == .apps { return true }
		guard await BiometricGate.require(.changeAppLock) else { return false }
		appLockVerifiedThisVisit = pane == .apps
		return true
	}

	func setAppLockEnabled(_ enabled: Bool) {
		if !enabled { AppServices.shared.cancelAppLockLinks() }
		appLock.isEnabled = enabled
		appLockEnabled = enabled
		AppServices.shared.syncAppLock()
	}

	/// Apps people usually want private, that are installed and not locked yet.
	var suggestedApps: [String] {
		let candidates = [
			"com.apple.MobileSMS", "com.apple.Photos", "com.apple.Notes", "com.apple.mail",
			"net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.whispersystems.signal-desktop",
			"com.hnc.Discord", "com.apple.iCal", "com.apple.Passwords",
		]
		return candidates.filter { id in !lockedApps.contains(id) && Self.isInstalled(id) }
		.prefix(5).map { $0 }
	}

	func lockSuggestedApp(_ bundleID: String) {
		guard appLock.add(bundleID) else { return }
		withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
			lockedApps = appLock.lockedBundleIDs.sorted()
		}
	}

	var appLockSummary: String {
		guard appLockEnabled else {
			return lockedApps.isEmpty
				? tr("Turn on to have apps ask for your face before they open", "开启后，应用会在打开前要求验证你的面容")
				: tr("Your locked apps open without asking. Your list is kept.", "已锁定的应用会直接打开，不再询问。你的列表会保留。")
		}
		switch lockedApps.count {
		case 0: return tr("Add apps that should ask for your face", "添加需要在打开前验证面容的应用")
		case 1:
			return tr(
				"\(Self.appName(for: lockedApps[0])) asks for your face before it opens",
				"\(Self.appName(for: lockedApps[0])) 会在打开前要求验证你的面容")
		default:
			return tr(
				"\(lockedApps.count) apps ask for your face before they open",
				"\(lockedApps.count) 个应用会在打开前要求验证你的面容")
		}
	}

	/// The two options, on one pane of glass at the foot of the stage.
	var appLockOptionsPanel: some View {
		VStack(spacing: 0) {
			SettingRow(title: tr("Lock again", "再次锁定"), symbol: "timer") {
				SettingsChoiceMenu(title: tr("Lock again", "再次锁定"),
					values: Array(AppLockRelockPolicy.allCases),
					selection: Binding(get: { relockPolicy },
						set: { newValue in
							// Stricter needs nothing; looser asks first.
							let strictness: [AppLockRelockPolicy: Int] = [.afterQuit: 0, .afterFiveMinutesInBackground: 1, .everyTime: 2]
							let apply = {
								appLock.relockPolicy = newValue
								relockPolicy = newValue
							}
							guard strictness[newValue, default: 0] < strictness[relockPolicy, default: 0] else { apply(); return }
							Task {
								guard await authorizeAppLockChange() else { return }
								apply()
							}
						})) { Self.relockTitle(for: $0) }
			}
			RowDivider()
			SettingRow(
				title: tr("Lock from Finder", "从访达锁定"),
				detail: tr("Right-click an app and choose Lock with Gaze", "右键点按一个应用，然后选择“用 Gaze 锁定”"),
				symbol: "cursorarrow.click.2"
			) {
				if finderExtensionEnabled {
					Text(tr("On", "已开启")).foregroundStyle(Theme.secondaryLabel)
				} else {
					Button(tr("Turn On…", "开启…")) { openFinderExtensionSettings() }
						.gazeButton()
						.fixedSize()
				}
			}
			if !lockedApps.isEmpty {
				RowDivider()
				SettingRow(title: tr("Remove all apps", "移除所有应用"),
					detail: tr("Every app opens without asking again", "所有应用都将不再询问直接打开"),
					symbol: "lock.open") {
					Button(tr("Remove All", "全部移除"), role: .destructive) { removeAllLockedApps() }
						.gazeButton()
						.fixedSize()
				}
			}
		}
		.glassEffect(.regular.tint(.black.opacity(0.18)), in: RoundedRectangle(cornerRadius: Self.concentricRadius, style: .continuous))
	}

	/// Every app off the list at once, after one Touch ID or password check.
	/// The first time App Lock is open and on: an app is locked as the example (one already locked
	/// if there is one, so nothing is added), and the tour begins on it.
	func startTourIfFirstVisit() {
		let tour = AppLockTour.shared
		guard tour.step == nil, !UserDefaults.standard.bool(forKey: AppLockTour.seenKey), appLockEnabled else { return }
		if let first = lockedApps.first {
			tour.example = first
			tour.addedExample = false
		} else if let suggested = suggestedApps.first, appLock.add(suggested) {
			tour.example = suggested
			tour.addedExample = true
			lockedApps = appLock.lockedBundleIDs.sorted()
		} else { return }
		withAnimation(.smooth(duration: 0.4)) { tour.step = .hover }
	}

	/// Over, finished or skipped: the example lock the tour added comes off again, and it won't
	/// show again.
	func endTour() {
		let tour = AppLockTour.shared
		if tour.addedExample, let example = tour.example { appLock.remove(example) }
		UserDefaults.standard.set(true, forKey: AppLockTour.seenKey)
		withAnimation(.smooth(duration: 0.35)) {
			tour.step = nil
			tour.example = nil
			tour.addedExample = false
			lockedApps = appLock.lockedBundleIDs.sorted()
		}
	}

	func removeAllLockedApps() {
		Task {
			guard await authorizeAppLockChange() else { return }
			AppServices.shared.cancelAppLockLinks()
			for bundleID in appLock.lockedBundleIDs { appLock.remove(bundleID) }
			withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
				lockedApps = appLock.lockedBundleIDs.sorted()
			}
		}
	}

	/// What the "Lock again" options mean, in the row's own words.
	///
	/// The store's titles describe the trigger from the app's side ("Every time
	/// it opens"); these describe it from the reader's side — when they get
	/// asked again. Raw values persist, so this changes no behaviour.
	static func relockTitle(for policy: AppLockRelockPolicy) -> String {
		switch policy {
		case .afterQuit: return tr("When you quit the app", "当你退出应用时")
		case .afterFiveMinutesInBackground: return tr("After 5 minutes away", "离开 5 分钟后")
		case .everyTime: return tr("Every time you switch to it", "每次切换到该应用时")
		}
	}

	/// System Settings opens on General > Login Items & Extensions > Finder,
	/// where Finder extensions are enabled. macOS leaves that to the user.
	func openFinderExtensionSettings() {
		guard
			let url = URL(
				string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
		else { return }
		NSWorkspace.shared.open(url)
	}

	func addLockedApp() {
		let panel = NSOpenPanel()
		panel.directoryURL = URL(fileURLWithPath: "/Applications")
		panel.allowedContentTypes = [.applicationBundle]
		panel.allowsMultipleSelection = true
		panel.message = tr("Choose apps to lock", "选择要锁定的应用")
		panel.canChooseDirectories = false
		panel.canChooseFiles = true
		panel.begin { response in
			guard response == .OK else { return }
			var added = false
			for url in panel.urls {
				guard let bundleID = Bundle(url: url)?.bundleIdentifier,
					appLock.add(bundleID)
				else { continue }
				added = true
			}
			guard added else { return }
			withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
				lockedApps = appLock.lockedBundleIDs.sorted()
			}
		}
	}

	/// Removing an app weakens App Lock, so it asks for Touch ID or the password first.
	func removeLockedApp(_ bundleID: String) {
		Task {
			guard await authorizeAppLockChange() else { return }
			appLock.remove(bundleID)
			withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
				lockedApps = appLock.lockedBundleIDs.sorted()
			}
		}
	}

	static func appName(for bundleID: String) -> String {
		// Asked of macOS once, like the icons: with many apps locked, asking on every redraw
		// made App Lock's page lag.
		if let cached = nameCache[bundleID] { return cached }
		guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
		let stripped = (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
		let name = stripped.isEmpty ? bundleID : stripped
		nameCache[bundleID] = name
		return name
	}
	nonisolated(unsafe) private static var nameCache: [String: String] = [:]

	/// Each app's icon, asked of macOS once. A fresh icon object on every redraw made App Lock's
	/// ring take every app as new and rebuild all its tiles on each toggle and hover.
	@MainActor static var iconCache: [String: NSImage] = [:]

	static func appIcon(for bundleID: String) -> NSImage? {
		if let cached = iconCache[bundleID] { return cached }
		guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
		let icon = NSWorkspace.shared.icon(forFile: url.path)
		// Drawn once here, at the largest size Settings shows it: drawn from the icon file on
		// first sight instead, twenty-odd of them held a page still mid-swipe.
		var rect = NSRect(x: 0, y: 0, width: 256, height: 256)
		let drawn = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil)
			.map { NSImage(cgImage: $0, size: NSSize(width: 128, height: 128)) } ?? icon
		iconCache[bundleID] = drawn
		return drawn
	}

	/// Whether an app is on this Mac, asked of macOS once. Asked on every redraw, the suggested
	/// apps cost App Lock's page ten lookups each time anything on it changed.
	static func isInstalled(_ bundleID: String) -> Bool {
		if let known = installedCache[bundleID] { return known }
		let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
		installedCache[bundleID] = installed
		return installed
	}
	@MainActor static var installedCache: [String: Bool] = [:]

	/// App Lock's icons and names, got ready when Settings opens, a few at a time, so the first
	/// turn to App Lock has nothing left to load.
	func warmAppLock() async {
		try? await Task.sleep(for: .milliseconds(400))
		for id in appLock.lockedBundleIDs.sorted() + suggestedApps {
			guard !Task.isCancelled else { return }
			_ = Self.appIcon(for: id)
			_ = Self.appName(for: id)
			await Task.yield()
		}
	}
}

/// An app's icon marked as locked, open or suggested, in one of the looks Apple uses for a
/// state on an icon.
struct AppLockIcon: View {
	enum Badge { case locked, open, add, none }
	enum Look { case glass, padlock, frosted }
	/// Which look the page uses.
	static var look: Look = .glass
	let icon: NSImage?
	let size: CGFloat
	var badge: Badge = .locked

	var body: some View {
		ZStack(alignment: .bottomTrailing) {
			art
				.overlay {
					// Frosted: the icon behind a pane of frost with the lock in the middle, as
					// Screen Time marks an app that is off limits.
					if Self.look == .frosted, badge == .locked || badge == .open {
						ZStack {
							RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
								.fill(.ultraThinMaterial)
								.environment(\.colorScheme, .dark)
							Image(systemName: symbol)
								.font(.system(size: size * 0.34, weight: .semibold))
								.foregroundStyle(.white)
						}
						.compositingGroup()
					}
				}
			if badge == .add || Self.look != .frosted, badge != .none {
				corner
			}
		}
	}

	private var art: some View {
		Group {
			if let icon {
				LookIcon(icon: icon)
			} else {
				RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).fill(.quaternary)
			}
		}
		.frame(width: size, height: size)
		.shadow(color: .black.opacity(0.2), radius: size * 0.05, y: size * 0.025)
	}

	private var symbol: String {
		badge == .add ? "plus" : badge == .open ? "lock.open.fill" : "lock.fill"
	}

	@ViewBuilder private var corner: some View {
		let side = max(17, size * 0.4)
		if badge == .add {
			Image(systemName: "plus")
				.font(.system(size: side * 0.5, weight: .bold))
				.foregroundStyle(.white)
				.frame(width: side, height: side)
				.background(Circle().fill(.tint))
				.shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
				.offset(x: side * 0.25, y: side * 0.2)
		} else if Self.look == .padlock {
			// The padlock alone, as Finder marks a locked file: white, with a soft dark edge
			// so it holds on any icon.
			Image(systemName: symbol)
				.font(.system(size: side * 0.78, weight: .bold))
				.foregroundStyle(.white)
				.shadow(color: .black.opacity(0.55), radius: 1.2, y: 0.5)
				.shadow(color: .black.opacity(0.25), radius: 3)
				.offset(x: side * 0.12, y: side * 0.1)
		} else {
			// A small glass disc with the lock in it, as macOS 26 badges things: no ring.
			Image(systemName: symbol)
				.font(.system(size: side * 0.46, weight: .semibold))
				.foregroundStyle(.white)
				.frame(width: side, height: side)
				.glassEffect(.regular.tint(.black.opacity(0.35)), in: Circle())
				.environment(\.colorScheme, .dark)
				.offset(x: side * 0.25, y: side * 0.2)
		}
	}
}

/// One locked app in the dock: its icon. On hover it grows a little where it stands, shows its
/// name above, and frosts over with an × in the middle, as the round add button's glass does;
/// a click then takes it off the list. The same from the context menu or VoiceOver's actions.
struct AppLockDockIcon: View {
	let name: String
	let icon: NSImage?
	/// Its page, grown out of the icon: its own Lock again, Lock Now, Remove. Given the icon's
	/// frame in the pages' space.
	let open: (CGRect) -> Void
	/// The app the first-visit tour is showing: it tells the tour where it is and when it's pointed at.
	var tourTarget = false
	let remove: () -> Void
	/// Where the icon is, kept out of view state: written as the shelf scrolls, it redrew the
	/// whole page once per icon per frame.
	@State private var place = IconPlace()
	@State private var monitor: Any?
	@State private var lift: CGFloat = 0
	@State private var hovered = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		iconBody
			.onGeometryChange(for: CGRect.self) { $0.frame(in: .named("pages")) } action: {
				place.frame = $0
				if tourTarget { AppLockTour.shared.targetFrame = $0 }
			}
			.onHover { inside in
				inside ? watch() : stopWatching()
				if tourTarget, inside, AppLockTour.shared.step == .hover {
					withAnimation(.smooth(duration: 0.35)) { AppLockTour.shared.step = .swipeUp }
				}
			}
			.onDisappear { stopWatching() }
			.offset(y: -lift)
			.help(tr("Swipe up with two fingers for its settings", "双指向上轻扫打开其设置"))
	}

	/// Two fingers up over the icon lift it a little, then its page comes out of it.
	private func watch() {
		guard monitor == nil else { return }
		var travel: CGFloat = 0
		monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
			guard event.momentumPhase.isEmpty, !event.phase.isEmpty else { return event }
			let up = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
			if event.phase == .began { travel = 0 }
			// Only a swipe that is plainly upward is the icon's. An event with no movement in it,
			// as a gesture's first often is, belongs to nobody yet: taking it hid the start of
			// sideways page swipes over the shelf.
			guard abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) || travel > 0 else { return event }
			travel = max(0, travel + up)
			withAnimation(.interactiveSpring) { lift = min(10, travel * 0.25) }
			if travel > 44 {
				travel = -10_000
				withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { lift = 0 }
				open(place.frame)
			}
			if event.phase == .ended || event.phase == .cancelled {
				withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { lift = 0 }
			}
			return nil
		}
	}

	private func stopWatching() {
		if let monitor { NSEvent.removeMonitor(monitor) }
		monitor = nil
		withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { lift = 0 }
	}

	@ViewBuilder
	private var iconBody: some View {
		let shape = RoundedRectangle(cornerRadius: 34 * 0.225, style: .continuous)
		Button(action: remove) {
			ZStack {
				Group {
					if let icon {
						LookIcon(icon: icon)
					} else {
						shape.fill(.white.opacity(0.2))
					}
				}
				.frame(width: 34, height: 34)
				if hovered {
					// The icon frosted under glass, the × on it.
					shape.fill(.clear)
						.frame(width: 30, height: 30)
						.glassEffect(.regular.tint(.black.opacity(0.18)).interactive(), in: shape)
						.overlay {
							Image(systemName: "xmark")
								.font(.system(size: 12, weight: .bold))
								.foregroundStyle(.white)
						}
						.transition(.opacity.combined(with: .scale(scale: 0.8)))
				}
			}
			.frame(width: 34, height: 34)
			.contentShape(shape)
		}
		.buttonStyle(.plain)
		.scaleEffect(hovered && !reduceMotion ? 1.12 : 1)
		.overlay(alignment: .top) {
			if hovered {
				Text(name)
					.font(.system(size: 11.5, weight: .medium))
					.foregroundStyle(.white)
					.lineLimit(1)
					.fixedSize()
					.padding(.horizontal, 8)
					.frame(height: 22)
					.glassEffect(.regular.tint(.black.opacity(0.3)), in: Capsule())
					.offset(y: -32)
					.allowsHitTesting(false)
					.transition(.opacity.combined(with: .offset(y: 4)))
			}
		}
		.zIndex(hovered ? 1 : 0)
		.onHover { over in withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.78)) { hovered = over } }
		.help(tr("Remove \(name) from App Lock", "从应用锁定中移除 \(name)"))
		.contextMenu {
			Button(tr("Remove from App Lock", "从应用锁定中移除"), systemImage: "lock.open", role: .destructive, action: remove)
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(tr("\(name), locked", "\(name)，已锁定"))
		.accessibilityAction(named: tr("Remove from App Lock", "从应用锁定中移除"), remove)
	}
}

/// One app in the App Lock grid: its icon and name. A locked app shows a remove button on
/// hover and in its context menu; a suggestion locks with one click; the add tile opens the
/// app picker.
struct AppLockTile: View {
	enum Kind { case locked, suggested, add }
	let name: String
	let icon: NSImage?
	let kind: Kind
	var locked = true
	var size: CGFloat = 48
	let action: () -> Void
	@State private var hovered = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		Button(action: kind == .locked ? {} : action) {
			VStack(spacing: 7) {
				Group {
					switch kind {
					case .add:
						RoundedRectangle(cornerRadius: 11, style: .continuous)
							.strokeBorder(.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
							.overlay { Image(systemName: "plus").font(.system(size: size * 0.36, weight: .medium)).foregroundStyle(.white) }
							.frame(width: size, height: size)
					case .locked:
						AppLockIcon(icon: icon, size: size, badge: locked ? .locked : .open)
							.saturation(locked ? 1 : 0.35)
					case .suggested:
						AppLockIcon(icon: icon, size: size, badge: .add)
							.saturation(hovered ? 1 : 0.7)
							.opacity(hovered ? 1 : 0.7)
					}
				}
				.frame(height: size + 4)
				Text(name)
					.font(.system(size: size > 50 ? 12.5 : 11, weight: .medium))
					.foregroundStyle(.white.opacity(kind == .suggested && !hovered ? 0.75 : 1))
					.lineLimit(1)
					.truncationMode(.tail)
			}
			.frame(maxWidth: .infinity)
			.padding(.vertical, 10)
			.padding(.horizontal, 4)
			.background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(hovered ? Color.white.opacity(0.14) : .clear))
			.contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
		}
		.buttonStyle(.plain)
		.overlay(alignment: .topLeading) {
			if kind == .locked && hovered {
				Button(action: action) {
					Image(systemName: "minus.circle.fill")
						.font(.system(size: 17))
						.symbolRenderingMode(.palette)
						.foregroundStyle(.white, Color(nsColor: .systemGray))
				}
				.buttonStyle(.plain)
				.help(tr("Remove \(name) from App Lock", "从应用锁定中移除 \(name)"))
				.accessibilityLabel(tr("Remove from App Lock", "从应用锁定中移除"))
				.padding(4)
				.transition(.scale(scale: 0.6).combined(with: .opacity))
			}
		}
		.onHover { over in withAnimation(reduceMotion ? nil : .smooth(duration: 0.18)) { hovered = over } }
		.contextMenu {
			if kind == .locked {
				Button(tr("Remove from App Lock", "从应用锁定中移除"), systemImage: "lock.open", role: .destructive, action: action)
			}
		}
		.help(kind == .suggested ? tr("Lock \(name)", "锁定 \(name)") : "")
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(accessibilityTitle)
		.accessibilityAddTraits(kind == .locked ? [] : .isButton)
		.accessibilityAction(named: kind == .locked ? tr("Remove from App Lock", "从应用锁定中移除") : accessibilityTitle, action)
	}

	private var accessibilityTitle: String {
		switch kind {
		case .locked: tr("\(name), locked", "\(name)，已锁定")
		case .suggested: tr("Lock \(name)", "锁定 \(name)")
		case .add: tr("Add an app to lock", "添加要锁定的应用")
		}
	}
}

/// A frame remembered without redrawing anything when it changes.
final class IconPlace {
	var frame: CGRect = .zero
}

/// The first visit to App Lock, taught by doing: an example app, a spotlight on it, and a step
/// that waits for the person to do what it says.
@MainActor @Observable
final class AppLockTour {
	static let shared = AppLockTour()
	static let seenKey = "appLockTourSeen"
	enum Step { case hover, swipeUp, settings }
	var step: Step?
	var example: String?
	/// Locked by the tour, so it comes off again at the end.
	var addedExample = false
	/// The example's icon, in the pages' space.
	var targetFrame: CGRect = .zero
}

/// Everything dimmed but the example's icon, a ring breathing round it, and what to do next.
struct AppLockTourSpotlight: View {
	let step: AppLockTour.Step
	let name: String
	let hole: CGRect
	let skip: () -> Void
	@State private var breathe = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		// A circle round the icon, like a torch on it.
		let opening = hole.insetBy(dx: -16, dy: -16)
		let diameter = max(opening.width, opening.height)
		ZStack(alignment: .topLeading) {
			Rectangle().fill(.black.opacity(0.58))
				.mask {
					Rectangle().overlay {
						Circle()
							.frame(width: diameter, height: diameter)
							.position(x: opening.midX, y: opening.midY)
							.blur(radius: 6)
							.blendMode(.destinationOut)
					}
					.compositingGroup()
				}
				.allowsHitTesting(false)
			Circle()
				.strokeBorder(.white.opacity(breathe ? 0.75 : 0.3), lineWidth: 2)
				.frame(width: diameter + (breathe ? 10 : 0), height: diameter + (breathe ? 10 : 0))
				.position(x: opening.midX, y: opening.midY)
				.allowsHitTesting(false)
			AppLockTourNote(
				title: step == .hover ? tr("Point at \(name)", "指向 \(name)") : tr("Now swipe up", "现在向上轻扫"),
				detail: step == .hover
					? tr("\(name) is locked for this short tour. Rest the pointer on its icon.", "为了这个简短的导览，\(name) 已被锁定。把指针停在它的图标上。")
					: tr("Two fingers up on \(name) open its own settings. The × would remove it, so leave that for now.",
						"在 \(name) 上用两根手指向上轻扫，可打开它自己的设置。× 会移除它，现在先别点。"),
				skip: skip)
				.frame(width: 300)
				.position(x: opening.midX, y: max(90, opening.midY - diameter / 2 - 80))
		}
		.onAppear {
			guard !reduceMotion else { return }
			withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { breathe = true }
		}
		.transition(.opacity)
	}
}

/// What to do next, in a small piece of glass, with a way out.
struct AppLockTourNote: View {
	let title: String
	let detail: String
	let skip: () -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			Text(title).font(.system(size: 14, weight: .semibold))
			Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
			HStack {
				Spacer()
				Button(tr("Skip Tour", "跳过导览"), action: skip).buttonStyle(.plain)
					.font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7))
			}
		}
		.foregroundStyle(.white)
		.padding(14)
		.frame(maxWidth: 320, alignment: .leading)
		.glassEffect(.regular.tint(.black.opacity(0.25)), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
		.environment(\.colorScheme, .dark)
	}
}
