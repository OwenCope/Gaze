import AVFoundation
import AppKit
import ApplicationServices
import CoreImage
import FinderSync
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SettingsPane: String, CaseIterable, Hashable, Identifiable {
	case face, movements, security, places, attempts, apps, autofill, notch, external, general, about, credits

	static let sidebarGroups: [[Self]] = [[.face, .security, .places, .apps, .autofill], [.notch, .external, .general], [.about]]

	var sidebarPane: Self {
		switch self {
		case .movements: .security
		case .attempts: .face
		case .credits: .about
		default: self
		}
	}

	var id: String { rawValue }

	var title: String {
		switch self {
		case .general: return tr("General", "通用")
		case .notch: return tr("Appearance", "外观")
		case .external: return tr("External Apps", "外部应用")
		case .face: return tr("Unlock", "解锁")
		case .movements: return tr("Movements", "动作")
		case .security: return tr("Security", "安全")
		case .places: return tr("Places", "地点")
		case .attempts: return tr("Unlock Attempts", "解锁记录")
		case .apps: return tr("App Lock", "应用锁定")
		case .autofill: return tr("Autofill", "自动填充")
		case .credits: return tr("Credits", "致谢")
		case .about: return tr("About", "关于")
		}
	}

	var symbol: String {
		switch self {
		case .general: return "gearshape"
		case .notch: return "swatchpalette"
		case .external: return "app.connected.to.app.below.fill"
		case .face: return "faceid"
		case .movements: return "figure.run"
		case .security: return "lock.shield"
		case .places: return "location.fill"
		case .attempts: return "clock.arrow.circlepath"
		case .apps: return "lock.app.dashed"
		case .autofill: return "key.horizontal"
		case .credits: return "heart.fill"
		case .about: return "info.circle"
		}
	}

	/// The pane header draws much larger than the sidebar tile, and not every symbol
	/// survives the scale. `info` is a bare lowercase i — inside a 24pt tile it reads as the
	/// familiar ⓘ because the tile supplies the enclosure, but at 34pt on open background it
	/// is a stick with a dot over it.
	var headerSymbol: String {
		self == .about ? "info.circle" : symbol
	}

	/// Green for the app's own mark, neutral for everything else.
	///
	/// All one colour. Green means "recognised" everywhere else in the app; spending it on
	/// a sidebar row that is simply *labelled* Gaze diluted that, and made the row look
	/// selected when it wasn't (Jis' note). The sidebar icons are a shape to scan by, not a
	/// palette.
	var tint: Color {
		Theme.grey
	}

	/// One line under the pane's title, saying what the pane is for.
	var summary: String {
		switch self {
		case .general:
			return tr(
				"How Gaze behaves on this Mac, and how it keeps itself up to date",
				"Gaze 在这台 Mac 上的运行方式，以及它如何保持更新")
		case .notch:
			return tr("The theme, and how the panel under the notch looks", "主题，以及刘海下方的面板外观")
		case .external:
			return tr("Gaze in Droppy, Atoll and other apps’ notches", "在 Droppy、Atoll 和其他应用的刘海中显示 Gaze")
		case .face:
			return tr(
				"Unlock your Mac by looking at it, and what that's allowed to do",
				"看一眼就能解锁 Mac，以及允许它做什么")
		case .movements:
			return tr(
				"What Gaze asks you to do to prove you're there",
				"Gaze 要求你做什么来证明你在场")
		case .security:
			return tr("Permissions, and how hard Gaze is to fool", "权限，以及 Gaze 有多难被欺骗")
		case .places:
			return tr("Where Gaze unlocks, and where it waits for your password", "Gaze 在哪里解锁，以及在哪里等待你输入密码")
		case .attempts:
			return tr(
				"Recent unlocks, and photos of people who couldn't unlock",
				"最近的解锁记录，以及未能解锁者的照片")
		case .apps:
			return tr("Apps that ask for your face before they open", "打开前需要验证面容的应用")
		case .autofill:
			return tr("Passwords and codes, filled when Gaze sees you", "密码和验证码，Gaze 认出你后即可填充")
		case .credits:
			return tr("The people whose work this is built on", "这个应用所基于的各位作者的工作")
		case .about:
			return tr("What this app is, and what it isn't", "这个应用是什么，以及它不是什么")
		}
	}

}

struct SettingsView: View {

	/// The width of the settings column, matching System Settings' own detail measure.
	/// Wider than this and a row's label and its control stop reading as one row.
	static let contentWidth: CGFloat = 660

	static let relative: RelativeDateTimeFormatter = {
		let formatter = RelativeDateTimeFormatter()
		formatter.unitsStyle = .full
		return formatter
	}()

	let store: FaceEnrollmentStore
	let lockout: LockoutManager

	/// `--settings-pane=general|face|credits|about` opens straight onto one pane.
	///
	/// Same reason as `--setup-step`: working on a pane, or photographing one, otherwise
	/// means clicking to it after every rebuild.
	@State var pane: SettingsPane = {
		guard
			let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--settings-pane=") }),
			let name = argument.split(separator: "=").last,
			let pane = SettingsPane(rawValue: String(name))
		else { return .face }
		return pane
	}()
	@State var settings = Preferences.shared
	@State var localization = Localization.shared
	@State var updates = RepoRevealHelper.shared
	@State var releases = ReleaseUpdateChecker.shared
	@State var navigator = SettingsNavigator.shared
	@State var passwordEntry = ""
	@State var passwordError: String?
	/// The small sheet for changing the stored password, in place of the whole setup card.
	@State var showsPasswordSheet = false
	@State var isCheckingPassword = false
	/// Whether a password is stored, re-read whenever this window comes forward.
	///
	/// `@State` initialises once, and until "Change" existed that was harmless: the only
	/// things that could store or revoke a password were the two buttons in this row, and
	/// both set this themselves. "Change" hands the job to the setup window, so the password
	/// can now change while Settings is sitting behind it — and the row would still be
	/// showing whatever was true when the window opened, offering to store a password that
	/// is already stored.
	@State var hasStoredPassword = PasswordVault.hasPassword
	@State var lockoutPassword = ""
	@State var lockoutError: String?
	@State var accessibilityGranted = SetupPermissionStatus.current.isReady
	@State var cameraGranted = Self.cameraAuthorized
	@State var inputMonitoringGranted = SpaceKeyMonitor.isAllowed
	@State var sudoInstalled = SudoApproval.isInstalled
	@State var sudoError: String?
	@State var loginItemEnabled = LoginItem.isEnabled
	@State var loginItemNeedsApproval = LoginItem.needsApproval
	@State var loginItemError: String?
	@State var loginItemFailedRequest: Bool?
	/// App Lock state. `AppLockStore` is a plain class, not `@Observable`, so the
	/// pane keeps local copies and writes every change straight through to it.
	let appLock = AppLockStore()
	@State var appLockEnabled = false
	/// Set by one Touch ID or password check on the App Lock page, so the changes after it on
	/// the same visit do not ask again. Cleared on leaving the page, closing the window or
	/// switching to another app: the next visit asks again.
	@State var appLockVerifiedThisVisit = false
	@State var lockedApps: [String] = []
	@State var relockPolicy: AppLockRelockPolicy = .afterQuit
	@State var finderExtensionEnabled = false
	/// The settings search field. Blank means no search: the panes show as before.
	@State var searchQuery = ""
	@State var pauseExpiryRevision = 0
	/// The section a search result asked to reveal.
	///
	/// Set together with the destination pane and the cleared query; a `.task(id:)`
	/// on the detail scroll view scrolls to it after layout, then clears it.
	/// Navigation only — it never reads the vault or flips a setting.
	@State var pendingSearchSection: SettingsSearchItem?
	/// The section a search navigation just revealed, highlighted briefly.
	///
	/// Owned separately from `pendingSearchSection` so the scroll task clearing
	/// on arrival never cuts the highlight short. Set together with the pane so
	/// a search-driven pane change keeps it; a manual pane switch, a new search
	/// or disappearance clears it instead. Never read for anything but display.
	@State var highlightedSearchSection: SettingsSearchItem?
	/// Restarts the highlight expiry on every selection, including a repeat of
	/// the same section.
	@State var highlightToken: UUID?

	@State var sidebarShown = true
	/// The sidebar called up over the page by the pointer at the window's edge, without being
	/// pinned: the page stays where it is, and the sidebar goes again when the pointer leaves.
	@State var peeking = false
	@State var peekExit: Task<Void, Never>?
	/// A full-screen window has no corners to round.
	@State var isFullScreen = false
	/// The panes looked at before this one, for Back.
	@State var visited: [SettingsPane] = []
	/// True while Back is changing the pane, so going back is not itself a visit.
	@State var returning = false
	/// Two fingers sideways over the page turn it, with the page following them a little.
	@State var pageSwipe = PageSwipe()
	/// A page inside the sidebar's page, opened from a row on it: a login, a face, an app.
	@State var subpage: SettingsPlace?
	/// A sidebar page picked while the pages were still turning, gone to once they land.
	@State var queuedPane: SettingsPane?
	/// Redraws an app's page after its rule or its state changes: neither is observed.
	@State var appPageRevision = 0
	var place: SettingsPlace { subpage ?? .pane(pane) }

	static let sidebarWidth: CGFloat = 220
	/// Clears the window buttons, which sit over the panel only when the sidebar is hidden.
	/// The peek's slide: slower than pinning and without any bounce, so it glides rather than
	/// arrives. Both the sidebar and the page's edge run on it, so they move as one.
	static let peekSlide = Animation.spring(response: 0.42, dampingFraction: 0.95)

	/// The pointer over the sidebar while it is folded away: in calls it up, out lets it go a
	/// moment later, so crossing its edge on the way somewhere does not flicker it.
	func hoverSidebar(_ inside: Bool) {
		guard !sidebarShown else { return }
		peekExit?.cancel()
		if inside {
			peeking = true
		} else if !searchQuery.isEmpty {
			// A search in progress holds it out, as typing in Radian's sidebar does.
			return
		} else {
			peekExit = Task { @MainActor in
				try? await Task.sleep(for: .milliseconds(260))
				guard !Task.isCancelled else { return }
				peeking = false
			}
		}
	}

	var paneTop: CGFloat { sidebarShown ? 30 : 60 }
	/// The page's name is in the toolbar, over the top of a sidebar page.
	var titleOverPage: Bool { !sidebarShown }

	@Environment(\.openWindow) var openWindow
	@Environment(\.colorScheme) var colorScheme
	@Environment(\.accessibilityReduceMotion) var reduceMotion

	var body: some View {
		let _ = pauseExpiryRevision
		let searching = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		// One sheet of glass with the pane lying on it as a panel of its own. A split view cannot
		// draw this: it puts its own material behind the sidebar and a straight divider beside it.
		//
		// The sidebar stays in the tree and the panel slides over it. Position, opacity and the
		// panel's edge each run on their own curve, which is what keeps it from moving as a slab.
		// A rim of the window's glass all round the page, so the edges are glass too.
		let rim: CGFloat = isFullScreen ? 0 : 8
		let panel = RoundedRectangle(cornerRadius: isFullScreen ? 0 : Theme.windowRadius - rim, style: .continuous)
		let showing = sidebarShown || peeking
		let floating = peeking && !sidebarShown
		ZStack(alignment: .leading) {
			GazeSettingsPicker(selection: sidebarSelection, search: $searchQuery) {
				if let first = SettingsSearchItem.results(for: searchQuery).first {
					selectSearchResult(first)
				}
			}
			.frame(width: Self.sidebarWidth)
			.onHover { inside in hoverSidebar(inside) }
			// The same sidebar sliding in from the window's edge, its right edge travelling with
			// the page's: no shrinking or blurring on the way, which read as something else
			// arriving rather than the sidebar coming back.
			.offset(x: showing || reduceMotion ? 0 : -Self.sidebarWidth)
			.animation(reduceMotion ? nil : (sidebarShown ? Theme.Motion.sidebarEdge : Self.peekSlide), value: showing)
			.opacity(showing ? 1 : 0)
			.animation(reduceMotion ? nil : .easeOut(duration: showing ? 0.14 : 0.36), value: showing)
			.disabled(!showing)
			.accessibilityHidden(!showing)
			.zIndex(floating ? 2 : 0)

			Group {
				if searching {
					searchResults.mask { ScrollEdgeFade() }.background { SettingsPanelGround() }
				} else {
					pager
				}
			}
			.frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
			.background {
				PageSwipeCatcher(swipe: pageSwipe, reduceMotion: reduceMotion,
					beside: { paneBeside($0) }, turn: { turnPage(to: $0) }, collapse: { collapseIntoIcon() })
			}
			.clipShape(panel)

			// Called up by the pointer, the sidebar is the pinned one, on the same glass. What moves
			// is the page's edge: it rounds and draws back to uncover it, while everything on the
			// page stays where it is, partly covered. Pinning it is what makes the page resize.
			.mask(alignment: .leading) {
				HStack(spacing: 0) {
					// Exactly where the pinned page will start, so pinning a peeked sidebar moves
					// nothing at that edge: the sidebar stays put and only the page reflows.
					Color.clear.frame(width: floating ? Self.sidebarWidth - rim : 0)
					// Round on the right too, matching the page's own corners inside the rim.
					// Always round: switching these to square while the page was still moving is
					// what dropped its corners for a moment as it resized.
					UnevenRoundedRectangle(topLeadingRadius: Theme.windowRadius - rim,
						bottomLeadingRadius: Theme.windowRadius - rim,
						bottomTrailingRadius: Theme.windowRadius - rim, topTrailingRadius: Theme.windowRadius - rim,
						style: .continuous)
				}
				// Pinning runs on the page's own spring, so the mask gives way exactly as fast as the
				// page moves in: on two springs the edge overshot and the page slid back over the
				// sidebar. A peek that ends by itself keeps its slower glide.
				.animation(reduceMotion ? nil : (sidebarShown ? Theme.Motion.sidebarEdge : Self.peekSlide), value: floating)
			}
			.padding(.leading, sidebarShown ? Self.sidebarWidth : rim)
			.padding(.top, rim)
			.padding([.bottom, .trailing], rim)
			.animation(reduceMotion ? nil : Theme.Motion.sidebarEdge, value: sidebarShown)

			// The edge that calls the sidebar up while it is folded away.
			if !sidebarShown {
				Color.clear
					.frame(width: 10)
					.frame(maxHeight: .infinity)
					.contentShape(Rectangle())
					.onHover { inside in if inside { hoverSidebar(true) } }
					.zIndex(1)
					.accessibilityHidden(true)
			}
		}
		.ignoresSafeArea(.container, edges: .top)
		.background { SettingsWindowGlass() }
		.background { WindowCorners(radius: isFullScreen ? 0 : Theme.windowRadius) }
		// The toolbar's capsule would otherwise start right on the page's top edge.
		.background { TitlebarDrop(points: TitlebarDrop.settings) }
		.background { PaneShortcuts(pane: sidebarSelection) }
		.sheet(isPresented: $showsPasswordSheet) { passwordSheet }
		.onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { _ in isFullScreen = true }
		.onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { _ in isFullScreen = false }
		.navigationTitle(searching ? tr("Search results", "搜索结果") : pane.title)
		// AppKit hands first focus to the first text field, which was the enrolled
		// face's name: opening Settings selected it, one keystroke from renaming.
		.task { await warmAppLock() }
		.onAppear {
			// After the window has become key and AppKit has picked its first responder.
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
				for window in NSApp.windows {
					if let field = window.firstResponder as? NSTextView, field.isFieldEditor {
						window.makeFirstResponder(nil)
					}
				}
			}
		}
		.onChange(of: pane) { _, next in
			if next != .apps { appLockVerifiedThisVisit = false }
		}
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
			appLockVerifiedThisVisit = false
			// The passwords lock, and a login showing them closes there and then.
			AutofillSession.shared.lock()
			if case .login = subpage { subpage = nil }
		}
		.onDisappear {
			appLockVerifiedThisVisit = false
			AutofillSession.shared.lock()
			subpage = nil
		}
		.onChange(of: subpage) { _, now in
			// The tour follows the person: the swipe up opened the example's page; going back ends it.
			let tour = AppLockTour.shared
			if tour.step == .swipeUp, case .app(let id) = now, id == tour.example {
				withAnimation(.smooth(duration: 0.35)) { tour.step = .settings }
			} else if tour.step == .settings, now == nil {
				endTour()
			}
		}
		.onChange(of: pane) { previous, next in
			if AppLockTour.shared.step != nil, next != .apps { endTour() }
			searchQuery = ""
			subpage = nil
			if previous == .autofill { AutofillSession.shared.lock() }
			if returning { returning = false } else { visited.append(previous) }
			// A manual pane switch drops the highlight; a search-driven one
			// lands on the highlighted section's own pane and keeps it.
			if highlightedSearchSection?.pane != next.rawValue {
				highlightedSearchSection = nil
				highlightToken = nil
			}
		}
		.onChange(of: navigator.pending) { _, _ in consumeNavigatorRequest() }
		.onChange(of: searchQuery) { _, query in
			// Typing a new search supersedes the previous destination.
			// (Selections set the query back to empty, so they keep it.)
			if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				highlightedSearchSection = nil
				highlightToken = nil
			}
		}
		.toolbar {
			// The sidebar button and Back as one capsule, in every state: splitting them while the
			// sidebar was out made the toolbar regroup them with a jump each time it folded.
			ToolbarItemGroup(placement: .navigation) {
				Button {
					peekExit?.cancel()
					peeking = false
					withAnimation(reduceMotion ? nil : Theme.Motion.sidebarEdge) { sidebarShown.toggle() }
				} label: {
					Label(sidebarShown ? tr("Hide Sidebar", "隐藏边栏") : tr("Show Sidebar", "显示边栏"), systemImage: "sidebar.leading")
						.labelStyle(.iconOnly)
				}
				.help(sidebarShown ? tr("Hide Sidebar", "隐藏边栏") : tr("Show Sidebar", "显示边栏"))
				Button {
					if subpage != nil { closeSubpage(); return }
					guard let last = visited.popLast() else { return }
					returning = true
					pane = last
				} label: {
					Label(tr("Back", "返回"), systemImage: "chevron.left").labelStyle(.iconOnly)
				}
				.disabled(visited.isEmpty && subpage == nil)
				.keyboardShortcut("[", modifiers: .command)
				.help(tr("Back", "返回"))
			}
			ToolbarItem(placement: .navigation) {
				// Through a swipe or a click the pages' own progress; growing out of an icon or back
				// into it, the genie's.
				// The strip reads the swipe itself, so following the fingers redraws only it.
				PageTitleStrip(current: label(for: place), neighbour: pageSwipe.neighbour.map { label(for: $0) },
					swipe: pageSwipe,
					leading: sidebarShown && !peeking ? 60 : 20, hidesTopLevel: sidebarShown, back: { closeSubpage() })
					.animation(reduceMotion ? nil : Theme.Motion.sidebarEdge, value: sidebarShown)
					.opacity(peeking || searching ? 0 : 1)
					.animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: sidebarShown || peeking)
			}
			.sharedBackgroundVisibility(.hidden)
			ToolbarSpacer(.flexible)
			ToolbarItem(placement: .primaryAction) {
				if isUpdateBadgeVisible {
					Group {
						if isInstallerBusy {
							ProgressView()
								.progressViewStyle(.circular)
								.controlSize(.small)
						} else {
							Button {
								pane = .general
								revealSettingsSection("updatesSection")
							} label: {
								Label(tr("Update", "更新"), systemImage: "arrow.down.circle.fill")
									.labelStyle(.titleAndIcon)
							}
							// A plain toolbar button: macOS sizes its glass like the pane
							// icons beside it. Custom styles here stretched to the row height.
							.foregroundStyle(.blue)
							.help(tr("Gaze \(availableDisplayVersion) is ready to install", "Gaze \(availableDisplayVersion) 已可安装"))
							.accessibilityLabel(tr("Update available", "有可用更新"))
						}
					}
					.transition(reduceMotion ? .identity : .scale.combined(with: .opacity))
					.animation(reduceMotion ? nil : Theme.Motion.quick, value: isUpdateBadgeVisible)
				}
			}
		}
		.frame(minWidth: 760, idealWidth: 900, maxWidth: .infinity,
			minHeight: 500, idealHeight: 680, maxHeight: .infinity)
		// Nil for "follow system", which is what following the system means — forcing a
		// scheme is the thing this setting exists to make optional.
		.preferredColorScheme(settings.appTheme.colorScheme)
		// The app's colour, when one is picked: every control's accent, and a wash through the
		// window's glass so the sidebar and the rim round the page carry it too.
		.modifier(AppColourWash(colour: AppColour.color(for: settings.appColour), strength: settings.appColourStrength))
		.environment(\.concentricCorners, settings.concentricCorners)

		.onChange(of: settings.appColour, initial: true) { _, value in
			GlassMenuStyle.tint = AppColour.color(for: value).map { NSColor($0) }
		}
		.onAppear {
			AppActivation.bringToFront()
			refreshExternalState()
			consumePendingPane()
			consumeNavigatorRequest()
		}
		// Both of these can be changed outside this window — the password by the setup flow
		// that "Change" opens, Accessibility in System Settings — and neither sends a
		// notification of its own. Coming back to the app is the moment to ask again.
		.onReceive(
			NotificationCenter.default.publisher(
				for: NSApplication.didBecomeActiveNotification)
		) { _ in
			refreshExternalState()
		}
		.task(id: settings.pausedUntil) {
			guard let until = settings.pausedUntil, until > Date() else { return }
			do { try await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow))) }
			catch { return }
			// Pause expiry changes with time, without changing the stored preference.
			pauseExpiryRevision &+= 1
		}
		.task(id: highlightToken) {
			// The highlight's own lifetime: a newer selection replaces the token
			// and cancels this, so only the latest destination stays highlighted.
			guard highlightToken != nil else { return }
			try? await Task.sleep(for: .seconds(1.8))
			guard !Task.isCancelled else { return }
			highlightedSearchSection = nil
		}
		.onDisappear {
			highlightedSearchSection = nil
			highlightToken = nil
			AppActivation.returnToBackgroundIfIdle()
		}
	}

	// MARK: - Detail

	/// The pages side by side under the fingers: this one, and while a swipe is under way the
	/// one beside it, joined at the edge and moving together. Each keeps its identity as it
	/// slides across, so the page that arrives is the one that was already there, not a new one.
	var pager: some View {
		GeometryReader { proxy in
			ZStack(alignment: .topLeading) {
				ForEach([place] + (pageSwipe.neighbour.map { [$0] } ?? []), id: \.self) { shown in
					placePage(shown)
						// Filling the container, not sized from the reading: the reading jumps to its final
						// width while the window animates (pinning the sidebar), and the page overflowed.
						.frame(maxWidth: .infinity, maxHeight: .infinity)
						// Where the page is under the swipe, read there and not here: read here, every
						// movement of the fingers rebuilt the whole window, both pages and every row on
						// them, and the pages stood still until the fingers let go.
						.modifier(SwipePlacement(swipe: pageSwipe, isCurrent: shown == place, isStage: shown.isStage,
							size: proxy.size, radius: pageRadius, reduceMotion: reduceMotion))
						.zIndex(pageSwipe.genieClosing ? (shown == place ? 1 : 0) : (shown == place ? 0 : 1))
						.allowsHitTesting(shown == place)
						.accessibilityHidden(shown != place)
				}
			}
			.coordinateSpace(name: "pages")
			.onAppear { pageSwipe.width = proxy.size.width + Self.pageGap }
			.onChange(of: proxy.size.width) { _, width in pageSwipe.width = width + Self.pageGap }
		}
		.clipped()
	}

	/// What the toolbar calls a place: a sidebar page's own name, or a page inside one under the
	/// name of the page it's in.
	func label(for shown: SettingsPlace) -> PlaceLabel {
		switch shown {
		case .pane(let sidebarPage):
			return PlaceLabel(pane: sidebarPage, title: sidebarPage.title)
		case .login(let id):
			let login = AutofillVault.shared.logins.first { $0.id == id }
			return PlaceLabel(pane: .autofill, title: login?.displayTitle ?? "", icon: login.map { AutofillIcons.shared.tile(for: $0) }, inside: true)
		case .face(let id):
			return PlaceLabel(pane: .face, title: store.faces.first { $0.id == id }?.name ?? "", icon: store.portrait(for: id), inside: true, isPhoto: true)
		case .app(let bundleID):
			return PlaceLabel(pane: .apps, title: Self.appName(for: bundleID), icon: Self.appIcon(for: bundleID), inside: true)
		case .developer:
			return PlaceLabel(pane: .general, title: tr("Developer", "开发者"), inside: true)
		}
	}

	/// Between two pages under a swipe: the window's rim, as between the sidebar and the page.
	static let pageGap: CGFloat = 8
	/// A page's corners: the panel's own.
	var pageRadius: CGFloat { isFullScreen ? 0 : Theme.windowRadius - 8 }

	/// A sidebar page, or a page inside one.
	@ViewBuilder
	func placePage(_ shown: SettingsPlace) -> some View {
		switch shown {
		case .pane(let sidebarPage):
			page(sidebarPage)
		case .login(let id):
			AutofillLoginPage(vault: AutofillVault.shared, loginID: id, sidebarShown: sidebarShown) { closeSubpage() }
		case .face(let id):
			facePage(id)
		case .app(let bundleID):
			appPage(bundleID)
		case .developer:
			developerPage
		}
	}

	/// One face as a page of Unlock: its picture and name, whether it unlocks, and removing it.
	func facePage(_ id: UUID) -> some View {
		let face = store.faces.first { $0.id == id }
		let _ = store.portraitRevision
		return ScrollView {
			VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
				if let face {
					HStack(spacing: 16) {
						Group {
							if let portrait = store.portrait(for: id) {
								Image(nsImage: portrait).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
							} else {
								Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(Theme.tertiaryLabel)
							}
						}
						.frame(width: 64, height: 64)
						.clipShape(Circle())
						.shadow(color: .black.opacity(0.18), radius: 6, y: 2)
						VStack(alignment: .leading, spacing: 3) {
							Text(face.name).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
							Text(face.isEnabled ? tr("Can unlock this Mac", "可以解锁这台 Mac") : tr("Turned off", "已关闭"))
								.font(Typography.detail).foregroundStyle(Theme.secondaryLabel)
						}
					}
					SettingsSection(title: tr("This face", "此面容")) {
						SettingRow(title: tr("Unlock with this face", "用此面容解锁"),
							detail: tr("Off, it stays enrolled but opens nothing", "关闭后仍保留录入，但不会解锁任何内容")) {
							Toggle(tr("Unlock with this face", "用此面容解锁"), isOn: Binding(
								get: { store.faces.first { $0.id == id }?.isEnabled ?? false },
								set: { enabled in
									Task {
										// Off only narrows who can unlock; on widens it, so it asks.
										if enabled { guard await BiometricGate.authorize(.removeEnrollment) else { return } }
										store.setEnabled(id, enabled)
									}
								}))
								.labelsHidden().toggleStyle(.switch)
						}
						RowDivider()
						SettingRow(title: tr("Picture", "照片"), detail: tr("Shown beside the name, in Settings only", "显示在名称旁，仅在设置中")) {
							HStack(spacing: 8) {
								if store.portrait(for: id) != nil {
									Button(tr("Remove", "移除")) { store.setPortrait(nil, for: id) }.gazeButton().fixedSize()
								}
								Button(tr("Choose…", "选择…")) {
									let panel = NSOpenPanel()
									panel.allowedContentTypes = [.image]
									if panel.runModal() == .OK, let url = panel.url, let image = NSImage(contentsOf: url) {
										store.setPortrait(image, for: id)
									}
								}
								.gazeButton().fixedSize()
							}
						}
					}
					SettingsSection(title: tr("Remove", "移除")) {
						SettingRow(title: tr("Remove this face", "移除此面容"),
							detail: tr("It no longer unlocks anything. Asks for your password first.", "它将不再解锁任何内容。会先要求输入密码。")) {
							Button(tr("Remove…", "移除…"), role: .destructive) {
								Task {
									guard await BiometricGate.authorize(.removeEnrollment) else { return }
									closeSubpage()
									store.remove(id)
								}
							}
							.gazeButton().fixedSize()
						}
					}
				}
				Spacer(minLength: 0)
			}
			.frame(maxWidth: Self.contentWidth, alignment: .leading)
			.frame(maxWidth: .infinity)
			.padding(.horizontal, 24)
			// Inside a page the toolbar always carries the breadcrumb, so it keeps clear of it.
			.padding(.top, 62)
			.padding(.bottom, 24)
		}
		.scrollIndicators(.never)
		.mask { ScrollEdgeFade(underTitle: true) }
	}

	/// One locked app as a page of App Lock: whether it's open now, its own Lock again, locking
	/// it now, and taking it out of App Lock.
	func appPage(_ bundleID: String) -> some View {
		let _ = appPageRevision
		let open = AppServices.shared.isAppUnlocked(bundleID)
		let panelShape = RoundedRectangle(cornerRadius: Self.concentricRadius, style: .continuous)
		return ZStack {
			AboutDesk(blur: Self.stageBlur, dim: 0.04)
			LinearGradient(stops: [.init(color: .black.opacity(0.32), location: 0), .init(color: .clear, location: 0.35),
				.init(color: .clear, location: 0.6), .init(color: .black.opacity(0.3), location: 1)],
				startPoint: .top, endPoint: .bottom)
				.allowsHitTesting(false)
			ScrollView {
				VStack(alignment: .leading, spacing: 14) {
					HStack(spacing: 16) {
						Group {
							if let icon = Self.appIcon(for: bundleID) {
								LookIcon(icon: icon)
							} else {
								RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.2))
							}
						}
						.frame(width: 64, height: 64)
						.shadow(color: .black.opacity(0.25), radius: 8, y: 3)
						VStack(alignment: .leading, spacing: 3) {
							Text(Self.appName(for: bundleID)).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
							Text(open ? tr("Open now, until it locks again", "现已打开，直到再次锁定") : tr("Locked: it asks for your face when it opens", "已锁定：打开时会要求面容"))
								.font(Typography.detail).foregroundStyle(.white.opacity(0.75))
						}
						.foregroundStyle(.white)
						.shadow(color: .black.opacity(0.25), radius: 6, y: 1)
					}
					.padding(.top, 62)
					.padding(.horizontal, 16)
					.padding(.bottom, 6)
					VStack(spacing: 0) {
						SettingRow(title: tr("Lock again", "再次锁定"), symbol: "timer") {
							SettingsChoiceMenu(title: tr("Lock again", "再次锁定"),
								values: [nil] + AppLockRelockPolicy.allCases.map(Optional.some),
								selection: Binding(get: { appLock.relockOverride(for: bundleID) },
									set: { newValue in
										// Stricter needs nothing; looser asks first, as for every app.
										let strictness: [AppLockRelockPolicy: Int] = [.afterQuit: 0, .afterFiveMinutesInBackground: 1, .everyTime: 2]
										let now = appLock.relockPolicy(for: bundleID), next = newValue ?? appLock.relockPolicy
										let apply = { appLock.setRelockOverride(newValue, for: bundleID); appPageRevision += 1 }
										guard strictness[next, default: 0] < strictness[now, default: 0] else { apply(); return }
										Task {
											guard await authorizeAppLockChange() else { return }
											apply()
										}
									})) { $0.map(\.title) ?? tr("Like other apps (\(appLock.relockPolicy.title.lowercased()))", "与其他 App 相同（\(appLock.relockPolicy.title)）") }
						}
						RowDivider()
						SettingRow(title: tr("Lock now", "立即锁定"), detail: tr("The next time it comes forward it asks for your face", "下次切换到它时会要求面容")) {
							Button(tr("Lock Now", "立即锁定")) {
								AppServices.shared.lockAppNow(bundleID)
								appPageRevision += 1
							}
							.gazeButton().fixedSize()
							.disabled(!open)
						}
					}
					.glassEffect(.regular.tint(.black.opacity(0.18)), in: panelShape)
					VStack(spacing: 0) {
						SettingRow(title: tr("Remove from App Lock", "从 App Lock 中移除"), detail: tr("It opens without asking again", "它将不再要求面容即可打开")) {
							Button(tr("Remove", "移除"), role: .destructive) {
								closeSubpage()
								removeLockedApp(bundleID)
							}
							.gazeButton().fixedSize()
						}
					}
					.glassEffect(.regular.tint(.black.opacity(0.18)), in: panelShape)
				}
				.padding(.horizontal, Self.edgeGap)
				.padding(.bottom, Self.edgeGap + 12)
				.frame(maxWidth: 640)
				.frame(maxWidth: .infinity)
			}
			.scrollIndicators(.never)
			.mask { ScrollEdgeFade(underTitle: true) }
		}
		.overlay(alignment: .bottom) {
			if AppLockTour.shared.step == .settings, AppLockTour.shared.example == bundleID {
				AppLockTourNote(title: tr("\(Self.appName(for: bundleID))'s own page", "\(Self.appName(for: bundleID)) 的专属页面"),
					detail: tr("Its own Lock again, Lock Now and Remove live here. Swipe right with two fingers to go back.",
						"它自己的再次锁定、立即锁定和移除都在这里。用两根手指向右轻扫返回。")) { endTour() }
					.padding(.bottom, 24)
					.transition(.move(edge: .bottom).combined(with: .opacity))
			}
		}
		.environment(\.colorScheme, .dark)
		.onAppear { appPageRevision += 1 }
	}

	/// One page. Rows fade away into the page under its top and bottom edges instead of being
	/// cut off there; App Lock's and Autofill's stages don't scroll and have edges of their own.
	@ViewBuilder
	func page(_ shown: SettingsPane) -> some View {
		if shown == .apps {
			// A page of its own shape: one window onto this Mac's desktop, the apps it
			// guards standing on it, rather than a column of groups.
			appLockStage
		} else if shown == .autofill {
			AutofillPage(vault: AutofillVault.shared, sidebarShown: sidebarShown, isCurrent: place == .pane(shown),
				openLogin: { open(.login($0.id)) })
				.id("autofillSection").modifier(searchDestination("autofillSection"))
		} else {
			detail(shown).mask { ScrollEdgeFade(underTitle: titleOverPage) }
		}
	}

	func detail(_ shown: SettingsPane) -> some View {
		ScrollViewReader { proxy in
			ScrollView {
			VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
				switch shown {
				// Everything about unlocking with your face, in the order it becomes
				// relevant: whether it works, whose face it knows, what it does when it
				// recognises you, what it needs permission to do that, and how strict it
				// is about accepting you.
				//
				// Permissions and Hardening used to sit on General, which put the camera
				// permission three panes away from the camera and the anti-spoof switch
				// nowhere near the faces it accepts or rejects. They were on General for the
				// same reason everything was: General was where anything went that was not
				// obviously a face. That left it carrying five groups while this pane carried
				// three, and split one subject across two panes.
				case .face:
					hero.id("hero").modifier(searchDestination("hero"))
					if lockout.isLockedOut { lockoutSection }
					if store.isEnrolled { manageSection }
					unlockSection.id("unlockSection").modifier(searchDestination("unlockSection"))
					UnlockAttemptsSection().id("unlockAttemptsSection").modifier(searchDestination("unlockAttemptsSection"))
				// Movements and the security checks share a tab: both decide how hard Gaze
				// is to fool. `movements` and `attempts` stay as `--settings-pane` aliases.
				case .security, .movements:
					movementsSection.id("movementsSection").modifier(searchDestination("movementsSection"))
					securitySection.id("securitySection").modifier(searchDestination("securitySection"))
					permissionsSection.id("permissionsSection").modifier(searchDestination("permissionsSection"))
				case .places:
					PlacesSection().id("placesSection").modifier(searchDestination("placesSection"))
				case .attempts:
					UnlockAttemptsSection().id("unlockAttemptsSection").modifier(searchDestination("unlockAttemptsSection"))
				// Its own pane, like Screen Time or Passwords in System Settings: a switch,
				// the list it governs, then its options. As a group at the bottom of Unlock
				// it was hard to find, and its list sat above its own heading.
				case .apps, .autofill:
					// Drawn as stages of their own, outside this column (see `appLockStage`).
					EmptyView()
				case .general:
					// Updates first, so a waiting update is the first thing General shows.
					updatesSection.id("updatesSection").modifier(searchDestination("updatesSection"))
					behaviourSection.id("behaviourSection").modifier(searchDestination("behaviourSection"))
					developerSection.id("developerSection").modifier(searchDestination("developerSection"))
					onboardingSection.id("onboardingSection").modifier(searchDestination("onboardingSection"))
				case .external:
					ExternalAppsSection(settings: settings, highlighted: highlightedSearchSection?.section)
				case .notch:
					appearanceSection.id("appearanceSection").modifier(searchDestination("appearanceSection"))
					NotchSettingsSection(settings: settings).id("NotchSettingsSection").modifier(searchDestination("NotchSettingsSection"))
				case .credits:
					SettingsCreditsPane().id("creditsSection").modifier(searchDestination("creditsSection"))
				case .about:
					SettingsAboutPane(store: store, updates: updates).id("aboutSection").modifier(searchDestination("aboutSection"))
					SettingsCreditsPane()
				}

				Spacer(minLength: 0)
			}
			// A measure, then centred — not stretched to whatever width the window is.
			//
			// The groups were pinned left at full width, so dragging the window wider pulled
			// every row's control away from its label until a switch could sit 600pt from
			// the word it belonged to, with the right half of the window empty. Settings
			// panes have a column width and keep it; the window growing gives you more rows
			// on screen, not wider ones.
			.frame(maxWidth: Self.contentWidth, alignment: .leading)
			.frame(maxWidth: .infinity)
			.padding(.horizontal, 24)
			.padding(.top, paneTop)
			.padding(.bottom, 24)
		}
		.scrollIndicators(.never)
			// Scrolls to a search result's section after the pane switch lays out,
			// so the anchor exists when it scrolls. Keyed by the destination rather
			// than delayed by a fixed interval; unanimated, and cleared on arrival.
			#if PRODUCT_CAPTURE
			// Capture tool only: `--settings-section=<anchor>` scrolls a section into view
			// for a screenshot. Never compiled into the shipping app.
			.task {
				guard ProductCaptureDemo.isOn,
					let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--settings-section=") })
				else { return }
				try? await Task.sleep(for: .milliseconds(600))
				proxy.scrollTo(String(arg.dropFirst("--settings-section=".count)), anchor: .top)
			}
			#endif
			.task(id: pendingSearchSection?.id) {
				guard let target = pendingSearchSection else { return }
				proxy.scrollTo(target.section, anchor: .top)
				pendingSearchSection = nil
			}
		}
	}

	/// The search results, replacing the panes while the query is nonempty.
	///
	/// One restrained row per match — title and subtitle, nothing more. Each row
	/// only navigates: it switches to the result's pane, clears the query, and
	/// asks the detail scroll view to reveal the matching section. Selecting a
	/// result never reads the vault, toggles a setting, or opens a permission
	/// prompt or enrolment flow.
	var searchResults: some View {
		let matches = SettingsSearchItem.results(for: searchQuery)
		return ScrollView {
			VStack(alignment: .leading, spacing: 0) {
				if matches.isEmpty {
					Text(
						tr(
							"No settings match \"\(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines))\".",
							"没有匹配“\(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines))”的设置。")
					)
						.font(Typography.detail)
						.foregroundStyle(Theme.secondaryLabel)
						.padding(.horizontal, Theme.rowInset)
						.padding(.vertical, 14)
					Button(tr("Clear search", "清除搜索")) {
						searchQuery = ""
						highlightedSearchSection = nil
						highlightToken = nil
					}
						.gazeButton()
						.padding(.horizontal, Theme.rowInset)
				} else {
					ForEach(matches) { item in
						Button { selectSearchResult(item) } label: {
							VStack(alignment: .leading, spacing: 3) {
								Text(item.title)
									.font(Typography.control)
									.foregroundStyle(Theme.label)
								Text(item.subtitle)
									.font(Typography.detail)
									.foregroundStyle(Theme.secondaryLabel)
							}
							.frame(maxWidth: .infinity, alignment: .leading)
							.padding(.horizontal, Theme.rowInset)
							.padding(.vertical, 10)
						}
						.buttonStyle(.plain)
						if item.id != matches.last?.id {
							RowDivider(inset: 0)
						}
					}
				}

				Spacer(minLength: 0)
			}
			.frame(maxWidth: Self.contentWidth, alignment: .leading)
			.frame(maxWidth: .infinity)
			.padding(.horizontal, 24)
			.padding(.top, paneTop)
			.padding(.bottom, 24)
		}
		.scrollIndicators(.never)
	}

	/// The page beside this one: `step` 1 is the next one down the sidebar, -1 the one above.
	/// Inside a page, the only one beside it is the page it came from, on the left. None at either
	/// end, and none while searching, where the page is a list of results.
	func paneBeside(_ step: Int) -> SettingsPlace? {
		if let subpage { return step < 0 ? subpage.parent.map { .pane($0) } : nil }
		let panes = SettingsPane.sidebarGroups.flatMap { $0 }
		guard searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
			let index = panes.firstIndex(of: pane), panes.indices.contains(index + step) else { return nil }
		return .pane(panes[index + step])
	}

	/// Into a page inside this one out of the thing it belongs to, as a window comes out of the
	/// Dock: the page grows from that frame, narrow first and widening as it rises.
	func genie(_ next: SettingsPlace, from frame: CGRect) {
		guard !pageSwipe.settling, next != place else { return }
		guard !reduceMotion else { turnPage(to: next); return }
		if case .app(let id) = next { pageSwipe.genieOrigins[id] = frame }
		var still = Transaction(); still.disablesAnimations = true
		withTransaction(still) {
			pageSwipe.neighbour = next
			pageSwipe.side = 0
			pageSwipe.genieFrom = frame
			pageSwipe.genie = 0
			pageSwipe.genieClosing = false
		}
		pageSwipe.settling = true
		TrackpadHaptics.tap(.medium)
		runGenie(opening: true) {
			turnPage(to: next)
			pageSwipe.genieFrom = nil
			pageSwipe.settling = false
		}
	}

	/// Runs the genie frame by frame, eased out over half a second. A spring on the shape's own value
	/// was handed only its ends and showed nothing in between.
	func runGenie(opening: Bool, then finish: @escaping () -> Void) {
		Task { @MainActor in
			let start = Date.now, duration = opening ? 0.5 : 0.42
			while true {
				let t = min(1, Date.now.timeIntervalSince(start) / duration)
				let eased = 1 - pow(1 - t, 3)
				var still = Transaction(); still.disablesAnimations = true
				withTransaction(still) { pageSwipe.genie = opening ? eased : 1 - eased }
				if t >= 1 { break }
				try? await Task.sleep(for: .milliseconds(8))
			}
			finish()
		}
	}

	/// Two fingers down on an app's page: it goes back into its icon, the genie in reverse.
	/// False anywhere else, so the swipe is left alone.
	func collapseIntoIcon() -> Bool {
		guard case .app(let id)? = subpage, let parent = subpage?.parent, !pageSwipe.settling else { return false }
		guard !reduceMotion else { turnPage(to: .pane(parent)); return true }
		let into = pageSwipe.genieOrigins[id] ?? CGRect(x: pageSwipe.width / 2 - 20, y: 420, width: 40, height: 40)
		var still = Transaction(); still.disablesAnimations = true
		withTransaction(still) {
			pageSwipe.neighbour = .pane(parent)
			pageSwipe.side = 0
			pageSwipe.genieFrom = into
			pageSwipe.genieClosing = true
			pageSwipe.genie = 1
		}
		pageSwipe.settling = true
		TrackpadHaptics.tap(.medium)
		runGenie(opening: false) {
			turnPage(to: .pane(parent))
			pageSwipe.genieFrom = nil
			pageSwipe.genieClosing = false
			pageSwipe.settling = false
		}
		return true
	}

	/// Into a page inside this one, the way a swipe turns: it comes in from the right, joined.
	func open(_ next: SettingsPlace) { slide(to: next, side: 1) }

	/// The sidebar's choice. Picking a page turns the pages to it, as a swipe would, rather than
	/// swapping them; the highlight is on it from the click, not from when it lands.
	var sidebarSelection: Binding<SettingsPane> {
		Binding(get: {
			if let queuedPane { return queuedPane }
			if pageSwipe.settling, case .pane(let next)? = pageSwipe.neighbour { return next }
			return pane
		}, set: { goToPane($0) })
	}

	/// To another sidebar page: pages further down come in from the right and pages above from
	/// the left, wherever they are. Picked while a turn is still landing, it goes on from there.
	func goToPane(_ next: SettingsPane) {
		let target = SettingsPlace.pane(next)
		// Searching, the pages aren't showing: the results go and the page is just there.
		let searching = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		guard !searching, !reduceMotion else { pane = next; return }
		guard target != place else { queuedPane = nil; return }
		guard !pageSwipe.settling else { queuedPane = next; return }
		let order = SettingsPane.sidebarGroups.flatMap { $0 }
		let from = order.firstIndex(of: pane) ?? 0, to = order.firstIndex(of: next) ?? 0
		// Back out of a page inside this one to the page itself: the way back.
		let side = next == pane ? -1 : (to > from ? 1 : -1)
		slide(to: target, side: side)
	}

	/// Back out to the page it was opened from.
	func closeSubpage() {
		guard let parent = subpage?.parent else { return }
		slide(to: .pane(parent), side: -1)
	}

	/// A turn made by a click rather than the fingers: the same joined pages, carried across on
	/// the same spring. The page coming in is put in place first and moves from the next frame,
	/// so it slides rather than appearing where it will end.
	func slide(to next: SettingsPlace, side: Int) {
		guard !pageSwipe.settling, next != place else { return }
		guard !reduceMotion else { turnPage(to: next); return }
		var still = Transaction(); still.disablesAnimations = true
		withTransaction(still) {
			pageSwipe.neighbour = next
			pageSwipe.side = side
			pageSwipe.drag = 0
		}
		pageSwipe.settling = true
		Task { @MainActor in
			try? await Task.sleep(for: .milliseconds(16))
			withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) {
				pageSwipe.drag = -CGFloat(side) * pageSwipe.width
			} completion: {
				turnPage(to: next)
				pageSwipe.settling = false
				// A page picked in the sidebar while this one was still coming in: on to it now.
				if let queued = queuedPane {
					queuedPane = nil
					goToPane(queued)
				}
			}
		}
	}

	/// The swipe has carried the next page all the way in: it becomes the page, where it already
	/// stands, in one unanimated step so nothing moves.
	func turnPage(to next: SettingsPlace) {
		var still = Transaction(); still.disablesAnimations = true
		withTransaction(still) {
			switch next {
			case .pane(let sidebarPage):
				if subpage?.parent == sidebarPage { subpage = nil } else { pane = sidebarPage }
			default:
				subpage = next
			}
			pageSwipe.drag = 0
			pageSwipe.neighbour = nil
			pageSwipe.side = 0
			pageSwipe.pastHalf = false
		}
	}

	func selectSearchResult(_ item: SettingsSearchItem) {
		if let next = SettingsPane(rawValue: item.pane) { pane = next }
		searchQuery = ""
		pendingSearchSection = item
		highlightedSearchSection = item
		highlightToken = UUID()
	}

	func revealSettingsSection(_ section: String) {
		guard let item = SettingsSearchItem.all.first(where: { $0.section == section }) else { return }
		selectSearchResult(item)
	}

	/// Applies an external open-Settings request (notification click): selects the pane
	/// and reveals the section, then clears it so repeating the same destination still
	/// observes a change.
	func consumeNavigatorRequest() {
		guard let next = navigator.pending else { return }
		navigator.pending = nil
		if let destination = SettingsPane(rawValue: next.pane) { pane = destination }
		revealSettingsSection(next.section)
	}

	var isUpdateBadgeVisible: Bool {
		if case .available = releases.state { return true }
		return false
	}

	var isInstallerBusy: Bool {
		switch releases.installer.state {
		case .downloading, .installing: return true
		case .idle, .failed: return false
		}
	}

	var availableDisplayVersion: String {
		guard case .available(let release) = releases.state else { return "" }
		return ReleaseUpdateChecker.displayVersion(for: release.tag)
	}

	/// The highlight for one searchable section, active only while it is the
	/// latest search destination.
	func searchDestination(_ section: String) -> SearchDestinationHighlight {
		SearchDestinationHighlight(section: section, highlightedSection: highlightedSearchSection?.section)
	}

	// MARK: - Overview

	/// Opens setup on one screen.
	///
	/// The password and permission screens are skipped during a normal run once they are
	/// satisfied, which is right the first time through and leaves them unreachable ever
	/// after. Settings is where someone goes looking for them, so Settings is what names
	/// them.
	func openSetup(at step: SetupStep) {
		SetupRequest.begin(at: step)
		AppActivation.bringToFront()
		openWindow(id: "enrollment")
	}

	/// Re-reads the state this window shows but does not own.
	func refreshExternalState() {
		hasStoredPassword = PasswordVault.hasPassword
		cameraGranted = Self.cameraAuthorized
		accessibilityGranted = SetupPermissionStatus.current.isReady
		inputMonitoringGranted = SpaceKeyMonitor.isAllowed
		appLockEnabled = appLock.isEnabled
		lockedApps = appLock.lockedBundleIDs.sorted()
		relockPolicy = appLock.relockPolicy
		finderExtensionEnabled = FIFinderSyncController.isExtensionEnabled
		refreshLoginItemState()
	}

	/// Navigates to a pane staged by a handing-off `--settings-pane=` launch.
	///
	/// A handoff reuses this process, so argv never carries the new request — the
	/// handing-off process leaves the validated pane name under
	/// `SettingsLaunchHandoff.pendingPaneKey` instead. Only a known pane wins;
	/// anything else leaves the argv-derived initial pane alone. Consumed once.
	func consumePendingPane() {
		guard
			let name = UserDefaults.standard.string(forKey: SettingsLaunchHandoff.pendingPaneKey),
			let staged = SettingsPane(rawValue: name)
		else { return }
		pane = staged
		UserDefaults.standard.removeObject(forKey: SettingsLaunchHandoff.pendingPaneKey)
	}

	// MARK: - Unlocking

	func bind(_ path: ReferenceWritableKeyPath<Preferences, Bool>) -> Binding<Bool> {
		Binding(
			get: { settings[keyPath: path] },
			set: { settings[keyPath: path] = $0 })
	}

	func storePassword() {
		Task {
			guard await BiometricGate.authorize(.storePassword) else { return }
			do {
				if try PasswordVault.store(passwordEntry) {
					passwordEntry = ""
					passwordError = nil
					hasStoredPassword = true
				} else {
					passwordError = tr("That password didn't match your account.", "该密码与你的账户不匹配。")
				}
			} catch {
				passwordError = error.localizedDescription
			}
		}
	}

	/// Clear the stored password. Brings the entry field (and Store) back, so it reads as
	/// a toggle between "stored" and "not stored" rather than a one-way door.
	func revokePassword() {
		Task {
			guard await BiometricGate.authorize(.storePassword) else { return }
			do {
				try PasswordVault.remove()
				passwordEntry = ""
				passwordError = nil
				hasStoredPassword = false
			} catch {
				passwordError = error.localizedDescription
			}
		}
	}

	func clearLockout() {
		if PasswordVault.verify(lockoutPassword) {
			lockout.clearAfterPasswordAuth()
			lockoutError = nil
			lockoutPassword = ""
		} else {
			lockoutPassword = ""
			lockoutError = tr("That password didn’t match. Try again.", "该密码不匹配。请重试。")
		}
	}
}

struct SearchDestinationHighlight: ViewModifier {
	let section: String
	let highlightedSection: String?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	func body(content: Content) -> some View {
		content.overlay {
			RoundedRectangle(cornerRadius: Theme.cornerRadius)
				.fill(Theme.selection)
				.opacity(highlightedSection == section ? 1 : 0)
				.animation(reduceMotion ? nil : Theme.Motion.quick, value: highlightedSection == section)
				.allowsHitTesting(false)
				.accessibilityHidden(true)
		}
	}
}

/// ⌘1 to ⌘6 for the pages, in the sidebar's order, whether the sidebar is out or folded away.
/// Invisible buttons rather than the sidebar's own rows: those are switched off while it hides.
struct PaneShortcuts: View {
	@Binding var pane: SettingsPane

	var body: some View {
		let panes = SettingsPane.sidebarGroups.flatMap { $0 }
		ZStack {
			ForEach(Array(panes.prefix(9).enumerated()), id: \.offset) { index, item in
				Button(item.title) { pane = item }
					.keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
			}
		}
		.opacity(0)
		.frame(width: 0, height: 0)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

/// Where Settings is: a page of the sidebar, or a page inside one, opened from a row on it.
enum SettingsPlace: Hashable {
	case pane(SettingsPane)
	case login(UUID)
	case face(UUID)
	case app(String)
	/// General › Developer, there while Developer mode is on.
	case developer

	/// The sidebar page a page inside one belongs to.
	var parent: SettingsPane? {
		switch self {
		case .pane: nil
		case .login: .autofill
		case .face: .face
		case .app: .apps
		case .developer: .general
		}
	}

	/// Pages that are a stage of their own, the desk behind them, rather than a column on the ground.
	var isStage: Bool {
		switch self {
		case .pane(let page): page == .apps || page == .autofill
		case .login, .app: true
		case .face, .developer: false
		}
	}
}

/// What the toolbar shows for a place.
struct PlaceLabel: Equatable {
	/// The sidebar page, or for a page inside one, the page it is in.
	var pane: SettingsPane
	var title: String
	var icon: NSImage?
	var inside = false
	/// A photo (a face's picture): shown as it is, never restyled like an app icon.
	var isPhoto = false
}
