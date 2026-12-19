import AVFoundation
import AppKit
import ApplicationServices
import CoreImage
import FinderSync
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SettingsPane: String, CaseIterable, Hashable, Identifiable {
	case face, movements, security, places, attempts, apps, autofill, notch, general, about, credits

	static let sidebarGroups: [[Self]] = [[.face, .security, .places, .apps, .autofill], [.notch, .general], [.about]]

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
	private static let contentWidth: CGFloat = 660

	private static let relative: RelativeDateTimeFormatter = {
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
	@State private var pane: SettingsPane = {
		guard
			let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--settings-pane=") }),
			let name = argument.split(separator: "=").last,
			let pane = SettingsPane(rawValue: String(name))
		else { return .face }
		return pane
	}()
	@State private var settings = Preferences.shared
	@State private var localization = Localization.shared
	@State private var updates = RepoRevealHelper.shared
	@State private var releases = ReleaseUpdateChecker.shared
	@State private var navigator = SettingsNavigator.shared
	@State private var passwordEntry = ""
	@State private var passwordError: String?
	/// The small sheet for changing the stored password, in place of the whole setup card.
	@State private var showsPasswordSheet = false
	@State private var isCheckingPassword = false
	/// Whether a password is stored, re-read whenever this window comes forward.
	///
	/// `@State` initialises once, and until "Change" existed that was harmless: the only
	/// things that could store or revoke a password were the two buttons in this row, and
	/// both set this themselves. "Change" hands the job to the setup window, so the password
	/// can now change while Settings is sitting behind it — and the row would still be
	/// showing whatever was true when the window opened, offering to store a password that
	/// is already stored.
	@State private var hasStoredPassword = PasswordVault.hasPassword
	@State private var lockoutPassword = ""
	@State private var lockoutError: String?
	@State private var accessibilityGranted = SetupPermissionStatus.current.isReady
	@State private var cameraGranted = Self.cameraAuthorized
	@State private var inputMonitoringGranted = SpaceKeyMonitor.isAllowed
	@State private var sudoInstalled = SudoApproval.isInstalled
	@State private var sudoError: String?
	@State private var loginItemEnabled = LoginItem.isEnabled
	@State private var loginItemNeedsApproval = LoginItem.needsApproval
	@State private var loginItemError: String?
	@State private var loginItemFailedRequest: Bool?
	/// App Lock state. `AppLockStore` is a plain class, not `@Observable`, so the
	/// pane keeps local copies and writes every change straight through to it.
	private let appLock = AppLockStore()
	@State private var appLockEnabled = false
	/// Set by one Touch ID or password check on the App Lock page, so the changes after it on
	/// the same visit do not ask again. Cleared on leaving the page, closing the window or
	/// switching to another app: the next visit asks again.
	@State private var appLockVerifiedThisVisit = false
	@State private var lockedApps: [String] = []
	@State private var relockPolicy: AppLockRelockPolicy = .afterQuit
	@State private var finderExtensionEnabled = false
	/// The settings search field. Blank means no search: the panes show as before.
	@State private var searchQuery = ""
	@State private var pauseExpiryRevision = 0
	/// The section a search result asked to reveal.
	///
	/// Set together with the destination pane and the cleared query; a `.task(id:)`
	/// on the detail scroll view scrolls to it after layout, then clears it.
	/// Navigation only — it never reads the vault or flips a setting.
	@State private var pendingSearchSection: SettingsSearchItem?
	/// The section a search navigation just revealed, highlighted briefly.
	///
	/// Owned separately from `pendingSearchSection` so the scroll task clearing
	/// on arrival never cuts the highlight short. Set together with the pane so
	/// a search-driven pane change keeps it; a manual pane switch, a new search
	/// or disappearance clears it instead. Never read for anything but display.
	@State private var highlightedSearchSection: SettingsSearchItem?
	/// Restarts the highlight expiry on every selection, including a repeat of
	/// the same section.
	@State private var highlightToken: UUID?

	@State private var sidebarShown = true
	/// The sidebar called up over the page by the pointer at the window's edge, without being
	/// pinned: the page stays where it is, and the sidebar goes again when the pointer leaves.
	@State private var peeking = false
	@State private var peekExit: Task<Void, Never>?
	/// A full-screen window has no corners to round.
	@State private var isFullScreen = false
	/// The panes looked at before this one, for Back.
	@State private var visited: [SettingsPane] = []
	/// True while Back is changing the pane, so going back is not itself a visit.
	@State private var returning = false
	/// Two fingers sideways over the page turn it, with the page following them a little.
	@State private var pageSwipe = PageSwipe()
	/// A page inside the sidebar's page, opened from a row on it: a login, a face, an app.
	@State private var subpage: SettingsPlace?
	/// A sidebar page picked while the pages were still turning, gone to once they land.
	@State private var queuedPane: SettingsPane?
	/// Redraws an app's page after its rule or its state changes: neither is observed.
	@State private var appPageRevision = 0
	private var place: SettingsPlace { subpage ?? .pane(pane) }

	private static let sidebarWidth: CGFloat = 220
	/// Clears the window buttons, which sit over the panel only when the sidebar is hidden.
	/// The peek's slide: slower than pinning and without any bounce, so it glides rather than
	/// arrives. Both the sidebar and the page's edge run on it, so they move as one.
	private static let peekSlide = Animation.spring(response: 0.42, dampingFraction: 0.95)

	/// The pointer over the sidebar while it is folded away: in calls it up, out lets it go a
	/// moment later, so crossing its edge on the way somewhere does not flicker it.
	private func hoverSidebar(_ inside: Bool) {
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

	private var paneTop: CGFloat { sidebarShown ? 30 : 60 }
	/// The page's name is in the toolbar, over the top of a sidebar page.
	private var titleOverPage: Bool { !sidebarShown }

	@Environment(\.openWindow) private var openWindow
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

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
	private var pager: some View {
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
	private func label(for shown: SettingsPlace) -> PlaceLabel {
		switch shown {
		case .pane(let sidebarPage):
			return PlaceLabel(pane: sidebarPage, title: sidebarPage.title)
		case .login(let id):
			let login = AutofillVault.shared.logins.first { $0.id == id }
			return PlaceLabel(pane: .autofill, title: login?.displayTitle ?? "", icon: login.map { AutofillIcons.shared.tile(for: $0) }, inside: true)
		case .face(let id):
			return PlaceLabel(pane: .face, title: store.faces.first { $0.id == id }?.name ?? "", icon: store.portrait(for: id), inside: true)
		case .app(let bundleID):
			return PlaceLabel(pane: .apps, title: Self.appName(for: bundleID), icon: Self.appIcon(for: bundleID), inside: true)
		}
	}

	/// Between two pages under a swipe: the window's rim, as between the sidebar and the page.
	static let pageGap: CGFloat = 8
	/// A page's corners: the panel's own.
	private var pageRadius: CGFloat { isFullScreen ? 0 : Theme.windowRadius - 8 }

	/// A sidebar page, or a page inside one.
	@ViewBuilder
	private func placePage(_ shown: SettingsPlace) -> some View {
		switch shown {
		case .pane(let sidebarPage):
			page(sidebarPage)
		case .login(let id):
			AutofillLoginPage(vault: AutofillVault.shared, loginID: id, sidebarShown: sidebarShown) { closeSubpage() }
		case .face(let id):
			facePage(id)
		case .app(let bundleID):
			appPage(bundleID)
		}
	}

	/// One face as a page of Unlock: its picture and name, whether it unlocks, and removing it.
	private func facePage(_ id: UUID) -> some View {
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
	private func appPage(_ bundleID: String) -> some View {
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
	private func page(_ shown: SettingsPane) -> some View {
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

	private func detail(_ shown: SettingsPane) -> some View {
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
					onboardingSection.id("onboardingSection").modifier(searchDestination("onboardingSection"))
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
	private var searchResults: some View {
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
	private func paneBeside(_ step: Int) -> SettingsPlace? {
		if let subpage { return step < 0 ? subpage.parent.map { .pane($0) } : nil }
		let panes = SettingsPane.sidebarGroups.flatMap { $0 }
		guard searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
			let index = panes.firstIndex(of: pane), panes.indices.contains(index + step) else { return nil }
		return .pane(panes[index + step])
	}

	/// Into a page inside this one out of the thing it belongs to, as a window comes out of the
	/// Dock: the page grows from that frame, narrow first and widening as it rises.
	private func genie(_ next: SettingsPlace, from frame: CGRect) {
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
	private func runGenie(opening: Bool, then finish: @escaping () -> Void) {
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
	private func collapseIntoIcon() -> Bool {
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
	private func open(_ next: SettingsPlace) { slide(to: next, side: 1) }

	/// The sidebar's choice. Picking a page turns the pages to it, as a swipe would, rather than
	/// swapping them; the highlight is on it from the click, not from when it lands.
	private var sidebarSelection: Binding<SettingsPane> {
		Binding(get: {
			if let queuedPane { return queuedPane }
			if pageSwipe.settling, case .pane(let next)? = pageSwipe.neighbour { return next }
			return pane
		}, set: { goToPane($0) })
	}

	/// To another sidebar page: pages further down come in from the right and pages above from
	/// the left, wherever they are. Picked while a turn is still landing, it goes on from there.
	private func goToPane(_ next: SettingsPane) {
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
	private func closeSubpage() {
		guard let parent = subpage?.parent else { return }
		slide(to: .pane(parent), side: -1)
	}

	/// A turn made by a click rather than the fingers: the same joined pages, carried across on
	/// the same spring. The page coming in is put in place first and moves from the next frame,
	/// so it slides rather than appearing where it will end.
	private func slide(to next: SettingsPlace, side: Int) {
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
	private func turnPage(to next: SettingsPlace) {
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

	private func selectSearchResult(_ item: SettingsSearchItem) {
		if let next = SettingsPane(rawValue: item.pane) { pane = next }
		searchQuery = ""
		pendingSearchSection = item
		highlightedSearchSection = item
		highlightToken = UUID()
	}

	private func revealSettingsSection(_ section: String) {
		guard let item = SettingsSearchItem.all.first(where: { $0.section == section }) else { return }
		selectSearchResult(item)
	}

	/// Applies an external open-Settings request (notification click): selects the pane
	/// and reveals the section, then clears it so repeating the same destination still
	/// observes a change.
	private func consumeNavigatorRequest() {
		guard let next = navigator.pending else { return }
		navigator.pending = nil
		if let destination = SettingsPane(rawValue: next.pane) { pane = destination }
		revealSettingsSection(next.section)
	}

	private var isUpdateBadgeVisible: Bool {
		if case .available = releases.state { return true }
		return false
	}

	private var isInstallerBusy: Bool {
		switch releases.installer.state {
		case .downloading, .installing: return true
		case .idle, .failed: return false
		}
	}

	private var availableDisplayVersion: String {
		guard case .available(let release) = releases.state else { return "" }
		return ReleaseUpdateChecker.displayVersion(for: release.tag)
	}

	/// The highlight for one searchable section, active only while it is the
	/// latest search destination.
	private func searchDestination(_ section: String) -> SearchDestinationHighlight {
		SearchDestinationHighlight(section: section, highlightedSection: highlightedSearchSection?.section)
	}

	// MARK: - Overview

	/// Where things stand, in one row: Gaze, one line, and the fix when there is one.
	private var hero: some View {
		SettingsSection {
			HStack(spacing: 14) {
				GazeTile(symbol: heroBadge.symbol, tint: heroBadge.tint, moves: true)

				VStack(alignment: .leading, spacing: 2) {
					Text(heroTitle)
						.font(Typography.heroTitle)
						.foregroundStyle(Theme.label)
						.accessibilityAddTraits(.isHeader)
					Text(heroDetail)
						.font(Typography.detail)
						.foregroundStyle(Theme.secondaryLabel)
						.fixedSize(horizontal: false, vertical: true)
				}
				Spacer(minLength: 12)
				heroAction
			}
			.padding(.horizontal, Theme.rowInset)
			.padding(.vertical, 14)
		}
	}

	/// The title's state as a tile: the face in blue or grey, or the thing to fix.
	private var heroBadge: (symbol: String?, tint: Color?) {
		if lockout.isLockedOut { return ("lock.fill", Theme.danger) }
		if !store.isEnrolled { return (nil, Theme.secondaryLabel) }
		if settings.isPaused { return ("pause.fill", Theme.secondaryLabel) }
		if !cameraGranted { return ("exclamationmark", Theme.warning) }
		if !PasswordReplaySafety.isEnabled || settings.unlockBackend == .none { return (nil, Theme.secondaryLabel) }
		if readinessProblem != nil { return ("exclamationmark", Theme.warning) }
		return (nil, nil)
	}

	/// The one thing to do next, in the order the title reports it. Nothing when all is well.
	@ViewBuilder private var heroAction: some View {
		if !store.isEnrolled {
			Button {
				SetupRequest.beginOnboarding()
				AppActivation.bringToFront()
				openWindow(id: "enrollment")
			} label: {
				Text(tr("Add my face", "录入我的面容"))
			}
			.gazeButton(.primary)
			.fixedSize()
			.disabled(!store.canAddFace)
			.help(
				store.canAddFace
					? tr("Add your face to unlock this Mac", "添加你的面容以解锁这台 Mac")
					: tr("Remove an enrolled face before adding another", "请先移除一个已录入的面容，再添加新的面容"))
		} else if settings.isPaused {
			Button { settings.resume() } label: {
				Text(tr("Resume Gaze", "恢复 Gaze"))
			}
			.gazeButton(.primary)
			.fixedSize()
		} else if !cameraGranted {
			Button { revealSettingsSection("permissionsSection") } label: {
				Text(tr("Review permissions", "查看权限"))
			}
			.gazeButton(.primary)
			.fixedSize()
		} else if PasswordReplaySafety.isEnabled, settings.unlockBackend != .none, readinessProblem != nil {
			Button {
				revealSettingsSection(accessibilityGranted ? "unlockSection" : "permissionsSection")
			} label: {
				Text(tr("Review setup", "查看设置"))
			}
			.gazeButton(.primary)
			.fixedSize()
		}
	}

	private var onboardingSection: some View {
		SettingsSection(title: tr("Getting Started", "上手指引")) {
			SettingsNavigationRow(
				title: tr("Welcome to Gaze", "欢迎使用 Gaze"),
				detail: tr("Reopen the setup walkthrough.", "重新打开设置引导。")
			) {
				SetupRequest.beginOnboarding()
				AppActivation.bringToFront(userInitiated: true)
				openWindow(id: "enrollment")
			}
			RowDivider()
			SettingsNavigationRow(
				title: tr("Movement guide", "动作指南"),
				detail: tr("Preview the prompts with the camera off.", "在关闭相机的情况下预览提示。")
			) {
				AppActivation.bringToFront(userInitiated: true)
				openWindow(id: "movement-guide")
			}
		}
	}

	private var heroTitle: String {
		if lockout.isLockedOut { return tr("Gaze is locked out", "Gaze 已被锁定") }
		if !store.isEnrolled { return tr("Set up Gaze", "设置 Gaze") }
		if settings.isPaused { return tr("Gaze is paused", "Gaze 已暂停") }
		if !cameraGranted { return tr("Camera access needed", "需要相机权限") }
		if !PasswordReplaySafety.isEnabled { return tr("Mac unlocking is off", "Mac 解锁已关闭") }
		if settings.unlockBackend == .none { return tr("Recognition only", "仅识别") }
		if readinessProblem != nil { return tr("Unlock needs attention", "解锁需要处理") }
		return tr("Gaze is ready", "Gaze 已就绪")
	}

	private var heroDetail: String {
		if lockout.isLockedOut {
			return tr(
				"Enter your account password below to enable Gaze again.",
				"在下方输入你的账户密码，以重新启用 Gaze。")
		}
		if store.isCorrupted {
			return tr(
				"Your enrolled face couldn’t be read. Enroll it again.",
				"无法读取你已录入的面容。请重新录入。")
		}
		if !store.isEnrolled { return tr("Look at your Mac to unlock it with your face.", "看一眼 Mac 即可用面容解锁。") }
		if settings.isPaused, let until = settings.pausedUntil {
			return tr(
				"Face recognition resumes at \(until.formatted(date: .omitted, time: .shortened)). You can resume it sooner here.",
				"面容识别将于 \(until.formatted(date: .omitted, time: .shortened)) 恢复。你也可以在这里提前恢复。")
		}
		if !cameraGranted { return tr("Allow the camera so Gaze can recognise you.", "允许访问相机，Gaze 才能识别你。") }
		if !PasswordReplaySafety.isEnabled {
			return tr(
				"Enable Unlock my Mac to use face verification. Your password and Touch ID remain available.",
				"启用“解锁我的 Mac”以使用面容验证。你的密码和 Touch ID 仍然可用。")
		}
		if settings.unlockBackend == .none {
			return tr(
				"Try Test Recognition below. Nothing runs on the lock screen in this mode.",
				"请在下方试用“测试识别”。此模式下锁屏上不会运行任何东西。")
		}
		if let problem = readinessProblem { return problem.message }
		return store.faces.count == 1
			? tr("Your face can unlock this Mac.", "你的面容可以解锁这台 Mac。")
			: tr("Your enrolled faces can unlock this Mac.", "你已录入的面容可以解锁这台 Mac。")
	}

	/// The enrolled faces, one row each.
	///
	/// A list rather than a single "Remove enrolled face" button, because there can
	/// be several now. The line under "Add a face" is the important part: every face
	/// here opens *this* account with *this* password, so a second face is not a second
	/// user, it is giving somebody your login. That has to be said where faces are added,
	/// not buried in a document nobody opens.
	private var manageSection: some View {
		SettingsSection(
			title: store.faces.count == 1
				? tr("Enrolled face", "已录入的面容")
				: tr("Enrolled faces", "已录入的面容"),
			footer: manageFooter
		) {
			ForEach(Array(store.faces.enumerated()), id: \.element.id) { index, face in
				if index > 0 { RowDivider() }
				// Touched so the row redraws when a picture is chosen: portraits live on
				// disk rather than on `face`, and `portrait(for:)` observes nothing.
				let _ = store.portraitRevision
				FaceRow(
					face: face,
					portrait: store.portrait(for: face.id),
					isEnabled: Binding(
						get: { store.faces.first(where: { $0.id == face.id })?.isEnabled ?? face.isEnabled },
						set: { enabled in
							Task {
								// Switching off only narrows who can unlock, so it
								// needs no check. Switching on widens it again, so
								// it goes through the same confirmation as removing
								// a face. The store is untouched when the prompt is
								// cancelled, and the switch reads back from the
								// store, so it settles back on its own.
								if enabled {
									guard await BiometricGate.authorize(.removeEnrollment) else { return }
								}
								store.setEnabled(face.id, enabled)
							}
						}),
					rename: { store.rename(face.id, to: $0) },
					setPortrait: { store.setPortrait($0, for: face.id) },
					remove: {
						Task {
							guard await BiometricGate.authorize(.removeEnrollment) else { return }
							store.remove(face.id)
						}
					},
					open: { open(.face(face.id)) })
			}

			if store.canAddFace {
				RowDivider()
				AddFaceRow {
					SetupRequest.begin()
					AppActivation.bringToFront()
					openWindow(id: "enrollment")
				}
			}
		}
	}

	private var manageFooter: String {
		var lines: [String] = []
		if !store.faces.isEmpty, !store.anyEnabled {
			lines.append(FaceEnrollmentStore.allFacesOffMessage)
		}
		if store.faces.count > 1 {
			lines.append(
				tr(
					"Any of these faces unlocks this Mac with your password. They are not separate accounts.",
					"这些面容中的任何一个都可以用你的密码解锁这台 Mac。它们并不是各自独立的账户。"))
		}
		if !store.canAddFace {
			lines.append(
				tr(
					"Gaze holds up to \(FaceEnrollmentStore.maximumFaces) faces.",
					"Gaze 最多可保存 \(FaceEnrollmentStore.maximumFaces) 个面容。"))
		}
		if store.embedder.identifier.hasPrefix("landmark") {
			lines.append(
				tr(
					"No recognition model is installed, so Gaze is matching face geometry only. That tells you from a stranger but is much weaker than a trained model.",
					"未安装识别模型，因此 Gaze 仅按面部几何特征进行匹配。这足以把陌生人区分出来，但比训练过的模型弱得多。"))
		}
		return lines.joined(separator: " ")
	}

	// MARK: - Lockout

	private var lockoutSection: some View {
		SettingsSection(
			title: tr("Locked out", "已锁定"),
			footer: tr(
				"Gaze is disabled after \(LockoutManager.maxAttempts) failed attempts.",
				"连续 \(LockoutManager.maxAttempts) 次尝试失败后，Gaze 会被禁用。")
		) {
			VStack(spacing: 0) {
				SettingRow(
					title: tr("Account password", "账户密码"),
					symbol: "exclamationmark.lock.fill", symbolTint: Theme.danger
				) {
					HStack(spacing: 6) {
						SettingsField(placeholder: tr("Required", "必填"), text: $lockoutPassword)
							.frame(width: 140)
							.onChange(of: lockoutPassword) { _, value in
								if !value.isEmpty { lockoutError = nil }
							}
						Button(tr("Unlock", "解锁")) { clearLockout() }
							.gazeButton()
							.fixedSize()
							.disabled(lockoutPassword.isEmpty)
					}
				}
				if let lockoutError {
					StatusLine(kind: .error, message: lockoutError)
				}
			}
		}
	}

	/// Opens setup on one screen.
	///
	/// The password and permission screens are skipped during a normal run once they are
	/// satisfied, which is right the first time through and leaves them unreachable ever
	/// after. Settings is where someone goes looking for them, so Settings is what names
	/// them.
	private func openSetup(at step: SetupStep) {
		SetupRequest.begin(at: step)
		AppActivation.bringToFront()
		openWindow(id: "enrollment")
	}

	/// Re-reads the state this window shows but does not own.
	private func refreshExternalState() {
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
	private func consumePendingPane() {
		guard
			let name = UserDefaults.standard.string(forKey: SettingsLaunchHandoff.pendingPaneKey),
			let staged = SettingsPane(rawValue: name)
		else { return }
		pane = staged
		UserDefaults.standard.removeObject(forKey: SettingsLaunchHandoff.pendingPaneKey)
	}

	// MARK: - Unlocking

	private var unlockSection: some View {
		SettingsSection(title: tr("Unlocking", "解锁"),
			footer: settings.unlockBackend == .authPlugin ? unlockFooter : nil, info: unlockInfo) {
			SettingToggle(title: tr("Unlock my Mac", "解锁我的 Mac"),
				detail: !PasswordReplaySafety.isEnabled
					? tr("Your Mac stays locked", "你的 Mac 会保持锁定")
					: settings.unlockBackend == .keystroke
						? tr("Use face recognition on the lock screen", "在锁屏上使用面容识别")
						: tr("Your Mac stays locked", "你的 Mac 会保持锁定"),
				isOn: Binding(get: { PasswordReplaySafety.isEnabled && settings.unlockBackend == .keystroke },
					set: { unlockBinding.wrappedValue = $0 ? .keystroke : .none }))
				.disabled(AppServices.isUIReview && !ProductCaptureDemo.isOn)

		if settings.unlockBackend == .keystroke {
			RowDivider()
			passwordRow
		}

		// A password stored under "Unlock my Mac" survives a step down to
		// recognition-only mode: switching modes never touches the vault. Say so
		// where it applies, with the same Change / Revoke actions — reusing them,
		// not re-enabling unlock. Gated on the `hasStoredPassword` state (re-read
		// whenever this window comes forward), never on a vault read at draw time.
		if settings.unlockBackend == .none, hasStoredPassword {
			RowDivider()
			retainedPasswordRow
		}

		RowDivider()
		VStack(alignment: .leading, spacing: 0) {
			SettingRow(
				title: tr("Start a scan automatically", "自动开始扫描"),
				detail: tr("When Gaze looks for your face on the lock screen", "Gaze 何时在锁定屏幕上寻找你的面容"),
				symbol: "eye"
			) { EmptyView() }
			ScanTriggerChoices(selection: $settings.autoScanTriggers)
				// Under the row's words: these rows carry no icon column.
				.padding(.leading, Theme.rowInset)
				.padding(.top, -4)
				.padding(.bottom, 14)
		}

		RowDivider()
		SettingToggle(
			title: tr("Screen light", "屏幕补光"),
			detail: tr("Brighten the screen in low light so the camera can see you", "光线较暗时提高屏幕亮度，让相机看清你"),
			symbol: "sun.max",
			isOn: $settings.screenGlowInDark)

		RowDivider()
		SettingToggle(
			title: tr("Unlock with a mask", "戴口罩解锁"),
			detail: maskUnlockAvailable
				? tr("Unlock while wearing a mask or glasses", "在戴口罩或戴眼镜时解锁")
				: tr("Scan your face again to use this", "重新扫描你的面容以使用此功能"),
			symbol: "facemask.fill",
			isEnabled: maskUnlockAvailable,
			isOn: $settings.unlockWithMask)

		RowDivider()
		SettingRow(
			title: tr("Detection distance", "检测距离"),
			detail: tr("How far away Gaze can recognise you", "Gaze 能在多远识别出你"),
			symbol: "ruler"
		) {
			SettingsChoiceMenu(title: tr("Detection distance", "检测距离"),
				values: Array(DetectionDistance.allCases),
				selection: $settings.detectionDistance) { $0.title }
		}

		if store.isEnrolled {
			RowDivider()
			SettingRow(
				title: tr("Test recognition", "测试面容识别"),
				detail: tr("Check that Gaze knows you, without unlocking anything", "在不解锁任何内容的情况下，检查 Gaze 是否认识你")
			) {
				Button(tr("Test…", "测试…")) {
					AppActivation.bringToFront()
					openWindow(id: "test")
				}
				.gazeButton()
				.fixedSize()
				.accessibilityLabel(tr("Test recognition", "测试面容识别"))
			}
		}

			if let problem = readinessProblem, PasswordReplaySafety.isEnabled || settings.unlockBackend == .authPlugin {
				RowDivider(inset: 0)
				StatusLine(kind: problem.kind, message: problem.message)
			}
		}
	}

	// MARK: - App Lock

	/// How far the App Lock stage sits inside the page. None: the desktop picture fills the
	/// page to its own rounded edge. Inset, it drew a second dark rim inside the window's, and
	/// with the sidebar folded away the two read as a doubled frame.
	private static let stageInset: CGFloat = 0
	/// Enough blur that the picture sits behind the page, not so much it stops being the desktop.
	static let stageBlur: CGFloat = 7
	/// Between a panel at the foot of a stage and the page's edge, the same on both sides and below.
	static let edgeGap: CGFloat = 10
	/// A panel's corners at that gap, concentric with the page's: the page's radius less the gap.
	static var concentricRadius: CGFloat { Theme.windowRadius - 8 - edgeGap }

	/// App Lock, modelled on iOS 18's "Require Face ID", as one window onto this Mac's desktop:
	/// the switch at the top, the apps it guards standing in the middle wearing their locks,
	/// the ones worth adding under them, and its two options in glass at the foot.
	private var appLockStage: some View {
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
	private var appLockStageHeader: some View {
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

	private var appLockSwitch: some View {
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
	private var appLockShelf: some View {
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
	private var appLockChips: some View {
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

	private var dockRow: some View {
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
	@ViewBuilder private var appLockSuggestionRow: some View {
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
	private func authorizeAppLockChange() async -> Bool {
		if appLockVerifiedThisVisit && pane == .apps { return true }
		guard await BiometricGate.require(.changeAppLock) else { return false }
		appLockVerifiedThisVisit = pane == .apps
		return true
	}

	private func setAppLockEnabled(_ enabled: Bool) {
		if !enabled { AppServices.shared.cancelAppLockLinks() }
		appLock.isEnabled = enabled
		appLockEnabled = enabled
		AppServices.shared.syncAppLock()
	}

	/// Apps people usually want private, that are installed and not locked yet.
	private var suggestedApps: [String] {
		let candidates = [
			"com.apple.MobileSMS", "com.apple.Photos", "com.apple.Notes", "com.apple.mail",
			"net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "org.whispersystems.signal-desktop",
			"com.hnc.Discord", "com.apple.iCal", "com.apple.Passwords",
		]
		return candidates.filter { id in !lockedApps.contains(id) && Self.isInstalled(id) }
		.prefix(5).map { $0 }
	}

	private func lockSuggestedApp(_ bundleID: String) {
		guard appLock.add(bundleID) else { return }
		withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
			lockedApps = appLock.lockedBundleIDs.sorted()
		}
	}

	private var appLockSummary: String {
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
	private var appLockOptionsPanel: some View {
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
	private func startTourIfFirstVisit() {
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
	private func endTour() {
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

	private func removeAllLockedApps() {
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
	private static func relockTitle(for policy: AppLockRelockPolicy) -> String {
		switch policy {
		case .afterQuit: return tr("When you quit the app", "当你退出应用时")
		case .afterFiveMinutesInBackground: return tr("After 5 minutes away", "离开 5 分钟后")
		case .everyTime: return tr("Every time you switch to it", "每次切换到该应用时")
		}
	}

	/// System Settings opens on General > Login Items & Extensions > Finder,
	/// where Finder extensions are enabled. macOS leaves that to the user.
	private func openFinderExtensionSettings() {
		guard
			let url = URL(
				string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
		else { return }
		NSWorkspace.shared.open(url)
	}

	private func addLockedApp() {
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
	private func removeLockedApp(_ bundleID: String) {
		Task {
			guard await authorizeAppLockChange() else { return }
			appLock.remove(bundleID)
			withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
				lockedApps = appLock.lockedBundleIDs.sorted()
			}
		}
	}

	private static func appName(for bundleID: String) -> String {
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
	@MainActor private static var iconCache: [String: NSImage] = [:]

	private static func appIcon(for bundleID: String) -> NSImage? {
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
	private static func isInstalled(_ bundleID: String) -> Bool {
		if let known = installedCache[bundleID] { return known }
		let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
		installedCache[bundleID] = installed
		return installed
	}
	@MainActor private static var installedCache: [String: Bool] = [:]

	/// App Lock's icons and names, got ready when Settings opens, a few at a time, so the first
	/// turn to App Lock has nothing left to load.
	private func warmAppLock() async {
		try? await Task.sleep(for: .milliseconds(400))
		for id in appLock.lockedBundleIDs.sorted() + suggestedApps {
			guard !Task.isCancelled else { return }
			_ = Self.appIcon(for: id)
			_ = Self.appName(for: id)
			await Task.yield()
		}
	}

	private var unlockBinding: Binding<UnlockBackendKind> {
		Binding(
			get: { settings.unlockBackend },
			set: {
				guard !AppServices.isUIReview else { return }
				PasswordReplaySafety.setEnabled($0 == .keystroke)
				settings.unlockBackend = $0
				// Apply immediately rather than at next launch.
				AppServices.shared.startUnlockTrigger()
			})
	}

	/// Whether any switched-on face can unlock with a mask: only faces enrolled
	/// with upper-face prints can.
	private var maskUnlockAvailable: Bool {
		store.faces.contains { $0.isEnabled && !$0.upperPrints.isEmpty }
	}

	private var unlockInfo: String {
		tr(
			"When enabled, Gaze enters your stored account password after verification. Password and Touch ID remain available. The password is stored on this Mac in recoverable form so Gaze can type it. Turning this off does not delete the stored password; use Revoke to remove it. Use Test Recognition to practice without unlocking anything.",
			"启用后，Gaze 会在验证通过后输入你已存储的账户密码。密码和 Touch ID 仍然可用。密码以可解密的形式存储在这台 Mac 上，以便 Gaze 能够代为输入。关闭此功能不会删除已存储的密码；如需移除，请使用“撤销”。使用“测试识别”可以在不解锁任何内容的情况下练习。")
	}

	private var capsuleOutcomeLine: String {
		guard let capsule = NotchCapsuleController.lastBuildOutcome else { return tr("Not built yet", "尚未构建") }
		return capsule.message + " (" + Self.relative.localizedString(for: capsule.at, relativeTo: Date()) + ")"
	}

	/// Explains the selected option, and the plugin's removal when that is what is selected.
	private var unlockFooter: String? {
		if settings.unlockBackend == .authPlugin {
			return tr(
				"Legacy authorization is disabled in this source, but existing installations are unchanged. Have an administrator review the installed components and Apple's lock-screen configuration separately.",
				"此源码中已禁用旧版授权，但现有安装保持不变。请让管理员分别检查已安装的组件和 Apple 的锁屏配置。")
		}
		return UnlockBackendKind.selectableCases
			.first { $0 == settings.unlockBackend }?.detail
	}

	/// The readiness line, but only when there is something wrong with it.
	///
	/// A green "Ready." sitting permanently in the window is noise: the state it reports is
	/// the state the user already expects.
	private var readinessProblem: (kind: StatusLine.Kind, message: String)? {
		let backend: UnlockBackend =
			switch settings.unlockBackend {
			case .none: NoUnlockBackend()
			case .authPlugin: AuthPluginUnlockBackend()
			case .keystroke: KeystrokeUnlockBackend()
			}

		switch backend.readiness() {
		case .ready: return nil
		case .needsSetup(let message): return (.warning, message)
		case .unavailable(let message): return (.error, message)
		}
	}

	/// Changing the password asks for it here, in a sheet, rather than opening setup's big card.
	/// The same store as before: the same approval first, and macOS checks the password before
	/// anything is saved.
	private var passwordSheet: some View {
		VStack(alignment: .leading, spacing: 14) {
			Text(tr("Change your login password", "更改登录密码"))
				.font(.system(size: 15, weight: .semibold))
			Text(tr("Enter the password you use to log in to this Mac. macOS checks it before Gaze saves it.",
				"输入你登录这台 Mac 的密码。Gaze 保存前，macOS 会先验证它。"))
				.font(Typography.detail).foregroundStyle(Theme.secondaryLabel)
				.fixedSize(horizontal: false, vertical: true)
			SecureField(tr("Mac login password", "Mac 登录密码"), text: $passwordEntry)
				.textFieldStyle(.roundedBorder)
				.controlSize(.large)
				.disabled(isCheckingPassword)
				.onSubmit { changePassword() }
			if let passwordError {
				Text(passwordError).font(.caption).foregroundStyle(Theme.danger)
					.fixedSize(horizontal: false, vertical: true)
			}
			HStack {
				Spacer()
				Button(tr("Cancel", "取消")) { showsPasswordSheet = false; passwordEntry = "" }
					.keyboardShortcut(.cancelAction)
				Button(isCheckingPassword ? tr("Checking…", "正在检查…") : tr("Save", "保存")) { changePassword() }
					.keyboardShortcut(.defaultAction)
					.disabled(passwordEntry.isEmpty || isCheckingPassword)
			}
			.controlSize(.large)
		}
		.padding(20)
		.frame(width: 380)
	}

	private func changePassword() {
		guard !passwordEntry.isEmpty, !isCheckingPassword else { return }
		isCheckingPassword = true
		Task {
			defer { isCheckingPassword = false }
			guard await BiometricGate.authorize(.storePassword) else { return }
			do {
				if try PasswordVault.store(passwordEntry) {
					passwordEntry = ""
					passwordError = nil
					hasStoredPassword = true
					showsPasswordSheet = false
				} else {
					passwordError = tr("That password didn't match your account.", "该密码与你的账户不匹配。")
					passwordEntry = ""
				}
			} catch {
				passwordError = error.localizedDescription
			}
		}
	}

	private var passwordActions: some View {
		GlassMenuButton(title: tr("Manage account password", "管理账户密码")) {
			[
				GlassMenuItem(id: 0, title: tr("Change…", "更改…"), symbol: "key") {
					passwordEntry = ""
					passwordError = nil
					showsPasswordSheet = true
				},
				GlassMenuItem(id: 1, title: tr("Revoke", "撤销"), symbol: "trash", isDestructive: true, startsGroup: true) { revokePassword() },
			]
		} label: {
			SettingsMenuLabel(tr("Manage", "管理"))
		}
		.buttonStyle(.bordered)
		.buttonBorderShape(.capsule)
		.controlSize(.large)
		.fixedSize()
	}

	/// A stored password kept while recognition-only mode is selected.
	///
	/// Same state and same actions as the stored branch of `passwordRow` (Change
	/// opens the setup screen that verifies before saving; Revoke clears the vault
	/// through the existing `authorize(.storePassword)` path). Nothing here flips
	/// the backend back to keystroke, so automatic unlock stays off.
	private var retainedPasswordRow: some View {
		VStack(spacing: 0) {
			SettingRow(
				title: tr("Account password", "账户密码"),
				detail: tr("Stored earlier. Gaze doesn’t use it to unlock in this mode.", "此前已存储。此模式下 Gaze 不会用它来解锁。"),
				symbol: "key.fill"
			) {
				passwordActions
			}
			if let passwordError {
				StatusLine(kind: .error, message: passwordError)
			}
		}
	}

	private var passwordRow: some View {
		VStack(spacing: 0) {
			SettingRow(
				title: tr("Account password", "账户密码"),
				detail: hasStoredPassword
					? tr("Saved and encrypted with a Secure Enclave key", "已使用这台 Mac 的安全隔区密钥加密保存")
					: tr("Checked against your account before it's stored", "存储前会与你的账户进行核对"),
				symbol: "key.fill"
			) {
				HStack(spacing: 6) {
					if hasStoredPassword {
						passwordActions
					} else {
						SettingsField(placeholder: tr("Required", "必填"), text: $passwordEntry)
							.frame(width: 140)
						Button(tr("Store", "存储")) { storePassword() }
							.gazeButton()
							.disabled(passwordEntry.isEmpty)
							.fixedSize()
					}

					// The answer where the question gets asked.
					//
					// "How is my password stored?" is the first thing anyone security-minded
					// wants to know, and it was only answered in a file on GitHub. It belongs
					// at the field you type the password into, at the moment you are deciding
					// whether to.
					InfoButton(title: tr("How your password is stored", "你的密码如何存储")) {
						Text(
							tr(
								"It's encrypted with a key generated inside this Mac's Secure Enclave, which never leaves it. Copied to another Mac, the stored file is useless.",
								"它使用这台 Mac 安全隔区内生成的密钥加密，该密钥从不离开安全隔区。即使复制到另一台 Mac，存储的文件也无法使用。")
						)
						Text(
							tr(
								"It is not hashed. The app has to reproduce your exact password in order to type it, so it keeps something it can decrypt. Anything running as your user account could decrypt it too. Your face decides when it gets typed; it isn't part of the encryption.",
								"它没有经过哈希处理。应用必须还原出你的完整密码才能代为输入，因此它保存的是可以解密的内容。以你的用户账户身份运行的任何程序同样可以解密它。你的面容只决定何时输入，并不参与加密。")
						)
						Text(
							tr(
								"\"Just recognise me\" does not use an account password to unlock your Mac. Switching modes does not delete an existing password. Use Revoke and check that removal succeeds; saved autofill passwords are separate.",
								"“仅识别我”不会使用账户密码来解锁你的 Mac。切换模式不会删除已有密码。请使用“撤销”并确认移除成功；已保存的自动填充密码与此无关。")
						)
					}
				}
			}
			if let passwordError {
				StatusLine(kind: .error, message: passwordError)
			}
		}
	}

	// MARK: - Security

	/// Two groups, not one.
	///
	/// Five switches under a single unlabelled heading mixed two different questions — how
	/// hard Gaze is to fool, and how the app behaves on this Mac. Splitting them is also
	/// what lets the icon colours mean something: the first group is the hardening group and
	/// reads as one family, the second is plumbing and stays grey.
	/// What Gaze has been allowed to do, and a way to change it.
	///
	/// There was no such group. Both permissions were asked for once during setup and then
	/// never mentioned again — and because the setup flow skips a step whose answer is
	/// already on disk, the screen that asked for Accessibility became unreachable the
	/// moment it was granted. So the two things the app cannot work without had no status
	/// anywhere in the interface, and revoking one in System Settings left Gaze silently
	/// unable to type a password with nothing on screen saying why.
	///
	/// Refreshed when Settings appears or the app becomes active (see
	/// `refreshExternalState`): both can still be changed in System Settings while
	/// this window is open, so the rows show the last refresh rather than a live read.
	private var permissionsSection: some View {
		SettingsSection(
			title: tr("Permissions", "权限"),
			info: tr(
				"Gaze needs the camera to see you and Accessibility to type your password. Input Monitoring is optional and only lets Space try again.",
				"Gaze 需要相机才能看到你，需要“辅助功能”权限才能输入密码。“输入监控”是可选的，仅用于让空格键重试。")
		) {
			SettingRow(
				title: tr("Camera", "相机"),
				detail: cameraAccessGranted
					? tr("Allowed", "已允许") : tr("Not allowed, so Gaze can't see you", "未允许，Gaze 看不到你"),
				symbol: "camera.fill",
				symbolTint: cameraAccessGranted ? nil : Theme.warning
			) {
				Button(tr("Open Settings", "打开设置")) {
					openPrivacySettings("Privacy_Camera")
				}
				.gazeButton()
				.fixedSize()
			}

			RowDivider(inset: 0)
			SettingRow(
				title: tr("Accessibility", "辅助功能"),
				detail: accessibilityGranted
					? tr("Allowed", "已允许")
					: tr("Not allowed. If Gaze is already on, remove it and add it again.", "未允许。如果 Gaze 已在列表中，请先移除再重新添加。"),
				symbol: "accessibility",
				symbolTint: accessibilityGranted ? nil : Theme.warning
			) {
				// Once granted there is nothing to review, so it matches the Camera row.
				if accessibilityGranted {
					Button(tr("Open Settings", "打开设置")) { openPrivacySettings("Privacy_Accessibility") }
						.gazeButton()
						.fixedSize()
				} else {
					Button(tr("Review", "检查")) { openSetup(at: .permission) }
						.gazeButton()
						.fixedSize()
				}
			}

			RowDivider(inset: 0)
			// Optional: without it everything works except Space to try again.
			SettingRow(
				title: tr("Input Monitoring", "输入监控"),
				detail: inputMonitoringDetail,
				symbol: "keyboard"
			) {
				Button(inputMonitoringGranted ? tr("Open Settings", "打开设置") : tr("Allow…", "允许…")) {
					// The first ask shows macOS's own prompt; after that, only System
					// Settings can change it.
					if inputMonitoringGranted || !SpaceKeyMonitor.requestAccess() {
						openPrivacySettings("Privacy_ListenEvent")
					}
					inputMonitoringGranted = SpaceKeyMonitor.isAllowed
				}
				.gazeButton()
				.fixedSize()
			}
		}
	}

	/// Whether the camera has been granted, refreshed when Settings appears or the app becomes active.
	private var cameraAccessGranted: Bool {
		cameraGranted
	}

	private func openPrivacySettings(_ anchor: String) {
		guard
			let url = URL(
				string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
		else { return }
		NSWorkspace.shared.open(url)
	}

	/// What Gaze asks you to do before it unlocks, on its own tab: it made the old
	/// Security checks group the longest thing in Settings.
	private var movementsSection: some View {
		SettingsSection(title: tr("Movements", "动作"),
			info: tr(
				"Movement verification asks for a random action each time. Password and Touch ID remain available on the lock screen.",
				"动作验证每次都会随机要求一个动作。密码和 Touch ID 在锁屏上仍然可用。")) {
			VStack(spacing: 0) {
				SettingRow(
					title: tr("Movements to unlock", "解锁所需动作"),
					detail: tr("Two is safest. One is quicker.", "两个最安全。一个更快。"),
					symbol: "figure.walk.motion"
				) {
					SettingsSegments(title: tr("Movements to unlock", "解锁所需动作"),
						values: Preferences.UnlockMovementCount.allCases,
						selection: $settings.unlockMovementCount,
						width: 210,
						label: \.shortTitle)
				}
				if settings.unlockMovementCount != .none {
					RowDivider()
					VStack(alignment: .leading, spacing: 0) {
						SettingRow(title: tr("Gaze picks from", "Gaze 从中挑选"),
							detail: tr("A different one each time. Keep at least one.", "每次不同。至少保留一个。"),
							symbol: "shuffle"
						) { EmptyView() }
						MovementCards(disabled: $settings.disabledMovements)
							.padding(.horizontal, Theme.rowInset)
							.padding(.top, 2)
							.padding(.bottom, 14)
					}
				}
				RowDivider()
				// One switch, for the movement setting that is chosen. Each setting keeps its own
				// answer, so switching between None, One and Two brings back what was set for it.
				SettingToggle(
					title: tr("Unlock on first match", "首次匹配即解锁"),
					detail: tr("Skip the short steady look before unlocking", "解锁前跳过短暂的稳定注视"),
					symbol: "bolt",
					isOn: Binding(
						get: { _ = settings.instantUnlockRevision; return settings.instantUnlock(for: settings.unlockMovementCount) },
						set: { settings.setInstantUnlock($0, for: settings.unlockMovementCount) }))
				let instant = { _ = settings.instantUnlockRevision; return settings.instantUnlock(for: settings.unlockMovementCount) }()
				if settings.unlockMovementCount == .none {
					StatusLine(kind: .warning,
						message: instant
							? tr(
								"With no movement and Unlock on first match, a good photo or video of you could unlock this Mac. The photo and screen check still runs.",
								"在不要求动作且启用“首次匹配即解锁”时，一张或一段足够好的你的照片或视频就可能解锁这台 Mac。照片和屏幕检查仍会执行。")
							: tr(
								"Without a movement, a good photo or video is more likely to get through. The photo and screen checks still run.",
								"不要求动作时，一张或一段足够好的照片或视频更容易通过。照片和屏幕检查仍会执行。"))
				} else if instant {
					StatusLine(kind: .warning,
						message: tr(
							"Unlock on first match makes a good photo or video of you more likely to get through. The movement is still asked for.",
							"“首次匹配即解锁”会让一张或一段足够好的你的照片或视频更容易通过。动作仍会被要求。"))
				}
			}

			RowDivider()
			SettingRow(
				title: tr("Sensitivity", "灵敏度"),
				detail: tr("Relaxed suits dim rooms", "宽松适合昏暗环境"),
				symbol: "slider.horizontal.3"
			) {
				SettingsSegments(title: tr("Recognition sensitivity", "识别灵敏度"),
					values: Preferences.RecognitionSensitivity.allCases,
					selection: $settings.recognitionSensitivity,
					width: 260,
					label: \.shortTitle)
			}
		}
	}

	private var securitySection: some View {
		VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
		SettingsSection(title: tr("Cameras", "摄像头"), footer: SpoofDetector.isAvailable ? nil : tr(
				"The anti-spoof model is missing, so Gaze won't unlock this Mac. Reinstall Gaze to restore it.",
				"缺少防欺骗模型，因此 Gaze 不会解锁这台 Mac。请重新安装 Gaze 以恢复该模型。"),
			info: tr(
				"Choose which checks Gaze requires before unlocking. Movement verification asks for a random action each time. Password and Touch ID remain available on the lock screen.",
				"选择 Gaze 在解锁前要求哪些检查。动作验证每次都会随机要求一个动作。密码和 Touch ID 在锁屏上仍然可用。")) {
		if settings.unlockBackend == .keystroke {
			VStack(spacing: 0) {
				SettingToggle(
					title: tr("Allow USB cameras", "允许 USB 摄像头"),
					detail: tr("For clamshell mode. Each face only unlocks on the camera it was set up with", "用于合盖模式。每个面容只能在它设置时所用的摄像头上解锁"),
					symbol: "web.camera",
					isOn: $settings.allowExternalCamera)
				if settings.allowExternalCamera {
					StatusLine(kind: .warning,
						message: tr(
							"A USB device can pretend to be a camera and replay a video of you. Turn this on only if you use your Mac with the lid closed, then add your face again with that camera.",
							"USB 设备可以伪装成摄像头并回放你的视频。仅当你合上盖子使用 Mac 时才开启此项，然后使用该摄像头重新添加你的面容。"))
				}
			}
		} else {
			SettingToggle(
				title: tr("Only trust the built-in camera", "仅信任内置摄像头"),
				detail: tr("Each face only works on the camera it was set up with", "每个面容只能在它设置时所用的摄像头上使用"),
				symbol: "camera.fill",
				isEnabled: settings.unlockBackend != .keystroke,
				isOn: Binding(get: { settings.unlockBackend == .keystroke || settings.requireBuiltInCamera },
					set: { settings.requireBuiltInCamera = $0 }))
			RowDivider()
			VStack(spacing: 0) {
				SettingToggle(
					title: tr("Allow USB cameras", "允许 USB 摄像头"),
					detail: tr("For clamshell mode. Each face only unlocks on the camera it was set up with", "用于合盖模式。每个面容只能在它设置时所用的摄像头上解锁"),
					symbol: "web.camera",
					isOn: $settings.allowExternalCamera)
				if settings.allowExternalCamera {
					StatusLine(kind: .warning,
						message: tr(
							"A USB device can pretend to be a camera and replay a video of you. Turn this on only if you use your Mac with the lid closed, then add your face again with that camera.",
							"USB 设备可以伪装成摄像头并回放你的视频。仅当你合上盖子使用 Mac 时才开启此项，然后使用该摄像头重新添加你的面容。"))
				}
			}
		}
		}

		SettingsSection(title: tr("When you leave", "离开时")) {
			SettingRow(
				title: tr("Lock when I walk away", "当我离开时锁定"),
				detail: walkAwayDetail,
				symbol: "figure.walk.departure"
			) {
				HStack(spacing: 8) {
					InfoButton(title: tr("How walk-away lock checks", "离开锁定如何检查")) {
						Text(
							tr(
								"Opens the camera briefly after \(walkAwayWait) without keyboard or pointer input. Any face found counts as someone there, and the check ends.",
								"在键盘或指针输入停止 \(walkAwayWait)后短暂打开相机。只要发现任何面容，就视为有人在，检查随即结束。")
						)
						Text(
							tr(
								"While input stays idle, it checks again after another \(walkAwayWait). Any input starts the wait again.",
								"在输入持续空闲时，会在再过 \(walkAwayWait)后再次检查。任何输入都会重新开始等待。")
						)
						Text(
							tr(
								"Locks after four seconds of fresh no-face evidence. When an app keeps the display awake, checks pause.",
								"在持续四秒未发现面容后锁定。当某个应用让显示器保持唤醒时，检查会暂停。")
						)
						Text(
							tr(
								"Needs Camera and Accessibility access. If the camera cannot confirm absence, Gaze leaves the Mac unlocked. You can still lock it yourself.",
								"需要相机和“辅助功能”权限。如果相机无法确认你不在，Gaze 会让 Mac 保持解锁。你仍然可以自己锁定它。")
						)
					}
					Toggle(tr("Lock when I walk away", "当我离开时锁定"), isOn: walkAwayBinding)
						.labelsHidden()
						.accessibilityLabel(tr("Lock when I walk away", "当我离开时锁定"))
						.accessibilityHint(walkAwayDetail)
						.toggleStyle(.switch)
						.controlSize(.small)
				}
			}
			if settings.walkAwayLock {
				RowDivider(inset: 0)
				NotchAdjustmentRow(title: tr("Wait", "等待"), value: $settings.walkAwayDelay,
					range: Preferences.walkAwayDelayRange, step: Preferences.walkAwayDelayStep) { tr("\(Int($0)) s", "\(Int($0)) 秒") }
			}
			if settings.walkAwayLock && walkAwayNeedsAttention {
				RowDivider(inset: 0)
				walkAwayNotice
			}
		}

		SettingsSection(title: tr("Approvals", "批准"),
			footer: BiometricGate.isAvailable ? nil : tr("This Mac has no Touch ID sensor.", "这台 Mac 没有 Touch ID 传感器。")) {
		if BiometricGate.isAvailable {
			// Titled by what the switch actually gates: `BiometricGate.authorize()`
			// (remove-enrolment, store/revoke password) honours it; `require()`
			// (adding a face, trusting an autofill app) always prompts regardless.
			// No-sensor Macs hide the row outright — a switch that can never fire
			// is not a setting — with the footer below saying why.
			SettingToggle(
				title: tr("Ask before removing a face or changing the stored password", "移除面容或更改已存储的密码前先询问"),
				detail: tr("Adding a face always asks, even when this is off.", "添加面容时总会询问，即使此项已关闭。"),
				// Pink because Apple's own Touch ID icon is pink, not because a fifth hue
				// was needed. Every tint in this window now points at a System Settings row
				// that uses the same one.
				symbol: "touchid",
				isEnabled: BiometricGate.isAvailable,
				isOn: bind(\.touchIDFallback))
			RowDivider()
		}

			SettingToggle(
				title: tr("Approve admin prompts with your face", "用面容批准管理员提示"),
				detail: tr(
					"When macOS asks for your password to make a change, Gaze fills it in after a face check.\nApproving gives that app full control of your Mac. Gaze never fills prompts for scripts or Terminal.",
					"当 macOS 要求输入密码以进行更改时，Gaze 会在面容验证后代为填入。\n批准即表示授予该应用对这台 Mac 的完全控制权。Gaze 从不为脚本或终端填入提示。"),
				symbol: "lock.shield",
				isOn: Binding(
					get: { settings.approveAdminPrompts },
					set: { on in
						guard on else { settings.approveAdminPrompts = false; return }
						// Turning it on always asks: it lets a face approve system changes.
						Task { @MainActor in
							if await BiometricGate.require(.approveAdminPrompts) { settings.approveAdminPrompts = true }
						}
					}))

			RowDivider()
			SettingToggle(
				title: tr("Approve sudo with your face", "用面容批准 sudo"),
				detail: sudoInstalled
					? tr("In Terminal, Gaze shows the command and asks for your face.", "在终端中，Gaze 会显示该命令并请你用面容确认。")
					: tr("In Terminal, Gaze shows the command and asks for your face. Needs your password once to install.", "在终端中，Gaze 会显示该命令并请你用面容确认。安装时需要输入一次你的密码。"),
				symbol: "terminal",
				isOn: Binding(
					get: { sudoInstalled },
					set: { on in
						Task { @MainActor in
							if on { guard await BiometricGate.require(.approveSudo) else { return } }
							do {
								if on { try await SudoApproval.install() } else { try await SudoApproval.uninstall() }
								sudoError = nil
							} catch SudoApprovalError.cancelled {
								sudoError = nil
							} catch {
								sudoError =
									(on
										? tr("Couldn’t turn on sudo approval. ", "无法开启 sudo 批准。")
										: tr("Couldn’t turn off sudo approval. ", "无法关闭 sudo 批准。"))
									+ error.localizedDescription
							}
							sudoInstalled = SudoApproval.isInstalled
						}
					}))
			if let sudoError {
				StatusLine(kind: .error, message: sudoError)
			}
		}
		}
	}

	private var walkAwayWait: String { tr("\(Int(settings.walkAwayDelay)) seconds", "\(Int(settings.walkAwayDelay)) 秒") }

	private var walkAwayDetail: String {
		tr("Checks for absence after \(walkAwayWait) without input", "在 \(walkAwayWait)无输入后检查你是否不在")
	}

	private var inputMonitoringDetail: String {
		guard settings.autoScanTriggers.contains(.space) else {
			return inputMonitoringGranted
				? tr("Allowed. Turn on “On Space” in Unlock to use it.", "已允许。在“解锁”中开启“按空格键时”即可使用。")
				: tr("Optional. Turn on “On Space” in Unlock to use it.", "可选。在“解锁”中开启“按空格键时”即可使用。")
		}
		return inputMonitoringGranted
			? tr("Allowed. Press Space on the lock screen to try again.", "已允许。在锁屏上按空格键即可重试。")
			: tr("Optional. Lets you press Space on the lock screen to try again.", "可选。让你可以在锁屏上按空格键重试。")
	}

	// MARK: - Behaviour

	@ViewBuilder private var behaviourSection: some View {
		SettingsSection(title: tr("This Mac", "这台 Mac"),
			footer: behaviourFooter) {
			SettingRow(title: tr("Reverse page swipes", "反向翻页"),
				detail: tr("Two fingers to the left go back a page instead of on", "双指向左返回上一页，而不是前往下一页"),
				symbol: "hand.draw") {
				Toggle(tr("Reverse page swipes", "反向翻页"), isOn: $settings.invertPageSwipe)
					.labelsHidden()
					.toggleStyle(.switch)
			}
			RowDivider()
			SettingRow(
				title: tr("Language", "语言"),
				detail: tr("Switches the whole interface immediately.", "立即切换整个界面语言。"),
				symbol: "globe"
			) {
				SettingsChoiceMenu(title: tr("Language", "语言"),
					values: Array(AppLanguage.allCases),
					selection: Binding(
						get: { localization.language },
						set: { localization.language = $0 })) { $0.title }
			}

			RowDivider()
			SettingToggle(
				title: tr("Open at login", "登录时打开"),
				detail: loginItemNeedsApproval
					? tr("Waiting for approval in System Settings.", "正在等待在“系统设置”中批准。") : nil,
				// Grey, like Login Items in System Settings — and because `Theme.faceID` is
				// documented as Gaze identity only. A power button is not Gaze.
				symbol: "power",
				isOn: Binding(
					get: { loginItemEnabled || loginItemNeedsApproval },
					set: { setLoginItemEnabled($0) }))

			if loginItemNeedsApproval || loginItemError != nil {
				RowDivider()
				SettingRow(
					title: loginItemError == nil
						? tr("Approval needed", "需要批准")
						: tr("Open at login couldn’t be changed", "无法更改“登录时打开”"),
					detail: loginItemError,
					symbol: "exclamationmark.circle"
				) {
					Button(tr("Open Login Items", "打开登录项")) { SMAppService.openSystemSettingsLoginItems() }
						.gazeButton()
				}
			}

			RowDivider()
			SettingToggle(
				title: tr("Ask for a password before quitting", "退出前要求输入密码"),
				symbol: "lock.fill",
				isOn: bind(\.tamperProtection))

			RowDivider()
			SettingToggle(
				title: tr("Show in menu bar", "在菜单栏中显示"),
				detail: tr("Open Gaze from Spotlight or Finder when it’s hidden", "隐藏时可从聚焦搜索或访达打开 Gaze"),
				symbol: "menubar.rectangle",
				isOn: $settings.showsMenuBarIcon)

			RowDivider()
			SettingToggle(
				title: tr("Share anonymous usage", "共享匿名使用情况"),
				detail: tr("Once a day: that Gaze is running, its version and which features are on. Never your face, passwords, apps or places.",
					"每天一次：Gaze 正在运行、它的版本以及开启了哪些功能。绝不包括你的面容、密码、应用或地点。"),
				symbol: "chart.bar",
				isOn: $settings.shareUsage)
		}

		SettingsSection(title: tr("Other notch apps", "其他刘海应用")) {
			SettingToggle(
				title: tr("Share status with other apps", "与其他应用共享状态"),
				detail: tr(
					"Lets apps like DynamicLake show when Gaze is scanning or unlocking. Never shares your face or password.",
					"允许 DynamicLake 等应用显示 Gaze 正在扫描或解锁。绝不会共享你的面容或密码。"),
				symbol: "dot.radiowaves.left.and.right",
				isOn: $settings.broadcastStatus)

			RowDivider()
			SettingToggle(
				title: tr("Show in Atoll", "在 Atoll 中显示"),
				detail: tr("Scanning, movement prompts and unlocks in Atoll’s notch. Atoll asks you to allow Gaze the first time.",
					"在 Atoll 的刘海中显示扫描、动作提示和解锁。首次使用时 Atoll 会请你允许 Gaze。"),
				symbol: "rectangle.topthird.inset.filled",
				isOn: $settings.showInAtoll)
				.onChange(of: settings.showInAtoll) { _, isOn in
					if isOn { AtollBridge.shared.requestAuthorization() } else { AtollBridge.shared.dismissAll() }
				}
		}
	}

	private func setLoginItemEnabled(_ requested: Bool) {
		let succeeded = LoginItem.setEnabled(requested)
		loginItemFailedRequest = succeeded ? nil : requested
		loginItemError =
			succeeded
			? nil
			: tr(
				"Couldn’t change Open at login. Review Login Items in System Settings, then try again.",
				"无法更改“登录时打开”。请在“系统设置”中检查登录项，然后重试。")
		refreshLoginItemState()
	}

	private func refreshLoginItemState() {
		loginItemEnabled = LoginItem.isEnabled
		loginItemNeedsApproval = LoginItem.needsApproval
		if let requested = loginItemFailedRequest,
			requested == (loginItemEnabled || loginItemNeedsApproval) {
			loginItemError = nil
			loginItemFailedRequest = nil
		}
	}

	/// Sync only the presence watcher; changing this switch must not restart unlock.
	private var walkAwayBinding: Binding<Bool> {
		Binding(
			get: { settings.walkAwayLock },
			set: {
				settings.walkAwayLock = $0
				AppServices.shared.syncPresenceWatcher()
			})
	}

	private var walkAwayNeedsAttention: Bool {
		!AppServices.executionPolicy.permitsAutomaticLocking || !cameraGranted || !accessibilityGranted
	}

	@ViewBuilder
	private var walkAwayNotice: some View {
		if !AppServices.executionPolicy.permitsAutomaticLocking {
			StatusLine(
				kind: .warning,
				message: tr("Automatic locking is disabled for this diagnostic session.", "此诊断会话中已禁用自动锁定。"))
		} else {
			VStack(alignment: .leading, spacing: 0) {
				StatusLine(kind: .warning, message: walkAwayPermissionMessage)
				HStack(spacing: 6) {
					if !cameraGranted {
						Button(tr("Open Camera Settings", "打开相机设置")) { openPrivacySettings("Privacy_Camera") }
							.gazeButton()
							.fixedSize()
					}
					if !accessibilityGranted {
						Button(tr("Review Accessibility", "检查辅助功能")) { openSetup(at: .permission) }
							.gazeButton()
							.fixedSize()
					}
				}
				.padding(.horizontal, Theme.rowInset)
				.padding(.bottom, 10)
			}
		}
	}

	private var walkAwayPermissionMessage: String {
		switch (cameraGranted, accessibilityGranted) {
		case (false, false):
			return tr(
				"Camera and Accessibility access are off, so walk-away lock can neither check nor lock.",
				"相机和“辅助功能”权限均已关闭，因此离开锁定既无法检查也无法锁定。")
		case (false, true):
			return tr("Camera access is off, so walk-away lock cannot check.", "相机权限已关闭，因此离开锁定无法进行检查。")
		case (true, false):
			return tr(
				"Accessibility access is off, so walk-away lock cannot lock the Mac.",
				"“辅助功能”权限已关闭，因此离开锁定无法锁定这台 Mac。")
		case (true, true):
			return ""
		}
	}

	private var behaviourFooter: String {
		var notes: [String] = []
		if loginItemNeedsApproval {
			notes.append(tr("Approve Gaze in System Settings › General › Login Items.", "在“系统设置”›“通用”›“登录项”中批准 Gaze。"))
		}
		notes.append(tr("Gaze only watches for your screen locking while it's running.", "Gaze 仅在运行时监视你的屏幕是否锁定。"))
		return notes.joined(separator: " ")
	}

	// MARK: - Appearance

	/// The app's own look, at the foot of the pane.
	///
	/// Last on purpose: everything above it configures what Gaze *does*, and this
	/// configures what the window you are reading is made of. It is the one setting whose
	/// effect you can see the instant you change it, so it does not need to be found first.
	private var appearanceSection: some View {
		SettingsSection(
			title: tr("Theme", "主题"),
			info: tr(
				"Applies to Settings and onboarding. The recognition test keeps a neutral camera surround. The notch panel has its own style below.",
				"适用于设置和引导流程。识别测试保留中性的相机取景边框。刘海面板的样式在下方单独设置。")
		) {
			ThemePreviewPicker(selection: $settings.appTheme)
				.padding(.horizontal, Theme.rowInset)
				.padding(.vertical, 16)
			RowDivider()
			SettingRow(title: tr("Colour", "颜色"), detail: tr("The sidebar, the window's rim and every control", "侧边栏、窗口边缘和所有控件")) {
				AppColourSwitcher(selection: $settings.appColour)
			}
			// Only with a colour picked: following the Mac there is nothing to wash in.
			if !settings.appColour.isEmpty {
				RowDivider()
				HStack(spacing: 16) {
					VStack(alignment: .leading, spacing: 2) {
						Text(tr("Sidebar tint", "侧边栏色调")).font(Typography.row).foregroundStyle(Theme.label)
						Text(tr("How much of the colour shows in the glass", "颜色在玻璃中显示的程度"))
							.font(Typography.detail).foregroundStyle(Theme.secondaryLabel)
					}
					Spacer(minLength: 12)
					Slider(value: $settings.appColourStrength, in: 0...0.6)
						.controlSize(.small)
						.frame(width: 180)
						.accessibilityLabel(tr("Sidebar tint", "侧边栏色调"))
						.accessibilityValue("\(Int((settings.appColourStrength / 0.6 * 100).rounded()))%")
					Text("\(Int((settings.appColourStrength / 0.6 * 100).rounded()))%")
						.font(Typography.detail.monospacedDigit())
						.foregroundStyle(Theme.secondaryLabel)
						.frame(minWidth: 36, alignment: .trailing)
						.accessibilityHidden(true)
				}
				.padding(.horizontal, Theme.rowInset)
				.padding(.vertical, 12)
				.transition(.opacity)
			}
			RowDivider()
			// Changed in an animation, so every corner in the window eases to its new curve.
			SettingToggle(title: tr("Concentric corners", "同心圆角"),
				detail: tr("Panels and selections follow the window's curve", "面板和选中项随窗口弧度"),
				isOn: Binding(get: { settings.concentricCorners },
					// Every corner eases together, over the same half second as the window's own.
					set: { on in withAnimation(.timingCurve(0.65, 0, 0.35, 1, duration: WindowCorners.Host.easeDuration)) { settings.concentricCorners = on } }))
		}
	}

	// MARK: - Updates

	private var updatesSection: some View {
		UpdatesCard(version: updates.currentVersion, releases: releases) { SettingsDesk() }
	}

	// MARK: - Actions

	private func bind(_ path: ReferenceWritableKeyPath<Preferences, Bool>) -> Binding<Bool> {
		Binding(
			get: { settings[keyPath: path] },
			set: { settings[keyPath: path] = $0 })
	}

	private func storePassword() {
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
	private func revokePassword() {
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

	private func clearLockout() {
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

/// The Credits pane: the people whose work this is built on.
///
/// Its own pane rather than a group tucked under About.
///
/// Not ceremony: nearly everything specific about this app came from someone else — the
/// recognition model, and most of what the settings window looks like. A line at the
/// bottom of an About page is not where you put that.
///
/// Split out of `SettingsView` so the settings hotspot stays navigable; renders exactly
/// what `creditsSection` rendered. Static rows only, so it takes no store or updates.
private struct SettingsCreditsPane: View {
	var body: some View {
		VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
			// One glyph per row, not the app's name on a capsule.
			//
			// Each of these was a filled button labelled with the app it opens — "Sapphire",
			// "DynamicLake", "Atoll" — which went wrong twice over. The name was already the
			// first word of the row's own subtitle, so the button restated it; and because
			// the three names are different lengths, the three capsules were different
			// widths, leaving a ragged right edge down a group whose rows are otherwise
			// identical in shape. Three mismatched pills is what the eye catches first.
			//
			// They all do the same thing — open a link — so they take the same control, at
			// the same width, and the row's text says which link it is. The name moves to
			// the tooltip and the accessibility label, where a control's purpose belongs.
			// Kept in step with `credits.ts` on the site, which is the list that gets maintained.
			// People without a public page (nautey) get no link rather than an invented one.
			SettingsSection(
				title: tr("Thanks to", "感谢"),
				footer: tr(
					"One borrowed model, one app that showed the way, and the people who made it better.",
					"一个借来的模型，一个指明方向的应用，以及让它变得更好的人们。")
			) {
				creditRow(
					name: "Harsh Vardhan Goswami",
					detail: tr(
						"Gave Gaze an API key for OpenAI's GPT-6 Astra, which powered much of its development",
						"为 Gaze 提供了 OpenAI GPT-6 Astra 的 API 密钥，其开发中的很大一部分由此驱动"),
					symbol: "person.fill",
					link: "https://github.com/theboringhumane",
					linkName: tr("Harsh Vardhan Goswami on GitHub", "Harsh Vardhan Goswami 的 GitHub 主页"),
					app: .init(
						name: "TheBoringNotch", what: tr("The open-source notch app for Mac.", "面向 Mac 的开源刘海应用。"),
						icon: "app-boringnotch", href: "https://github.com/TheBoredTeam/boring.notch"))

				RowDivider()
				// The recognition model is InsightFace's ArcFace. It was credited to Sapphire,
				// which bundles the same model, but the model and its licence are InsightFace's.
				creditRow(
					name: "deepinsight",
					detail: tr(
						"Made the ArcFace model this app recognises faces with (weights for non-commercial use)",
						"制作了本应用用于面容识别的 ArcFace 模型（权重仅限非商业使用）"),
					symbol: "brain.head.profile",
					link: "https://github.com/deepinsight/insightface",
					linkName: tr("InsightFace on GitHub", "InsightFace 的 GitHub 主页"),
					app: nil)

				RowDivider()
				creditRow(
					name: "cshariq",
					detail: tr("The Core ML build of that model, from Sapphire", "该模型的 Core ML 版本，来自 Sapphire"),
					symbol: "cpu",
					link: "https://github.com/cshariq",
					linkName: tr("cshariq on GitHub", "cshariq 的 GitHub 主页"),
					app: .init(
						name: "Sapphire", what: tr("The notch, reimagined.", "重新构想的刘海。"),
						icon: "app-sapphire", href: "https://sapphire-app.tech/"))

				RowDivider()
				creditRow(
					name: "Aviorrok",
					detail: tr(
						"The notch panel and this window both follow its lead",
						"刘海面板和这个窗口都沿用了它的做法"),
					symbol: "macbook",
					link: nil, linkName: nil,
					app: .init(
						name: "DynamicLake", what: tr("Dynamic Island for Mac.", "Mac 上的灵动岛。"),
						icon: "app-dynamiclake", href: "https://dynamiclake.com"))

				RowDivider()
				creditRow(
					name: "Vanilla",
					detail: tr("Built the anti-spoofing pipeline", "构建了防欺骗处理流程"),
					symbol: "eye.slash.fill",
					link: "https://github.com/howjin",
					linkName: tr("Vanilla on GitHub", "Vanilla 的 GitHub 主页"),
					app: nil)

				RowDivider()
				creditRow(
					name: "Benteltje",
					detail: tr(
						"A big helper: the Face ID unlock animation, the camera picker, and panels on every display",
						"出了大力：Face ID 解锁动画、相机选择器，以及在每个显示器上显示的面板"),
					symbol: "sparkles",
					link: "https://github.com/Benteltje",
					linkName: tr("Benteltje on GitHub", "Benteltje 的 GitHub 主页"),
					app: nil)

				RowDivider()
				creditRow(
					name: "Unxnown",
					detail: tr("Helped develop Gaze and set up the Discord", "协助开发 Gaze 并搭建了 Discord"),
					symbol: "bubble.left.and.bubble.right.fill",
					link: "https://github.com/UnxnownYT",
					linkName: tr("Unxnown on GitHub", "Unxnown 的 GitHub 主页"),
					app: .init(
						name: "WallX", what: nil,
						icon: "app-wallx", href: "https://github.com/UnxnownYT/WallX"))

				RowDivider()
				// Atoll is his, and belongs here — under him, labelled as his app.
				//
				// It was removed from this pane earlier for a good reason and the wrong one.
				// The good reason: Gaze is not built on Atoll, so it cannot be the *credit* —
				// he is credited for ideas and feedback, which is what he actually gave.
				// The wrong one: dropping the app entirely, when the question "who is this
				// person" has an obvious answer that a reader would want.
				creditRow(
					name: "DanFQ",
					detail: tr(
						"Ideas for the app, and a great deal of feedback on it",
						"为应用提供了想法，并给出了大量反馈"),
					symbol: "lightbulb.fill",
					link: "https://github.com/danfq",
					linkName: tr("DanFQ on GitHub", "DanFQ 的 GitHub 主页"),
					app: .init(
						name: "Atoll", what: nil,
						icon: "app-atoll", href: "https://getatoll.app"))

				RowDivider()
				creditRow(
					name: "nautey",
					// "…on the macOS beta" was in the site's copy and does not survive the trip
					// into a credits row: it reads as a detail about his machine rather than
					// as a thing he did. What he does is find the breakages first.
					detail: tr(
						"Moderates the Discord, and finds what's broken before anyone else",
						"管理 Discord，并且总能最先发现问题"),
					symbol: "checkmark.seal.fill",
					link: nil, linkName: nil,
					app: nil)

				RowDivider()
				creditRow(
					name: "Jonathan Zhou",
					detail: tr("The Space-to-retry approach, from Glance (MIT), and the ideas behind the edge light, Floating going back into the notch, and Places",
						"来自 Glance（MIT）的空格键重试方案，以及边缘补光、浮动面板收回刘海和地点功能的灵感"),
					symbol: "keyboard",
					link: "https://github.com/jonnyoo/glance",
					linkName: tr("Glance on GitHub", "Glance 的 GitHub 主页"),
					app: .init(
						name: "Glance", what: nil,
						icon: "app-glance", href: "https://tryglance.app"))
			}

			// Plain text, not a group. An empty card with a caption under it is a group that
			// forgot to have any rows.
			//
			// This was headed "And everyone who said what was wrong", over a paragraph
			// listing everything the Discord had criticised — the settings layout, light
			// mode, "what this app should not claim about itself" — ending "most of it was
			// right".
			//
			// Which is the app talking about itself, at length, in the one section that
			// exists to talk about other people. A reader learns nothing about the Discord
			// from it; they learn that the author feels sheepish. Thanks are for the people
			// who gave the feedback, not an inventory of the feedback.
			VStack(alignment: .leading, spacing: 6) {
				Text(tr("And the Discord", "以及 Discord"))
					.font(Typography.groupTitle)
					.foregroundStyle(Theme.label)
				Text(
					tr(
						"Every screenshot in this app was picked apart by people there before it shipped. Most of what they said was right, and most of it is in here.",
						"这个应用里的每一张截图在发布之前都被那里的人仔细挑过毛病。他们说的多数都对，而且多数已经改进在这里了。")
				)
				.font(Typography.detail)
				.foregroundStyle(Theme.secondaryLabel)
				.fixedSize(horizontal: false, vertical: true)
			}
			.padding(.horizontal, 4)
		}
	}

	/// Somebody's own picture, or their app's icon, from the bundle.
	///
	/// Nil is a normal answer, not a failure: the row falls back to its glyph, so a checkout
	/// without `Resources/Credits` still builds and still reads correctly. That matches how
	/// the setup card art behaves, and it is why nothing here throws.
	private func creditPortrait(_ name: String) -> NSImage? {
		guard
			let url = Bundle.main.url(
				forResource: name.lowercased(), withExtension: "png", subdirectory: "Credits")
		else { return nil }
		return NSImage(contentsOf: url)
	}

	/// An app one of the credited people made.
	struct CreditApp {
		let name: String
		/// The app's own one-line description, in its author's words — and nil when nobody
		/// has written one.
		///
		/// Optional because `credits.ts` only carries a description for the two apps Gaze is
		/// actually built on. WallX is listed there as something Unxnown made, with a name,
		/// an icon and a link and no words. Inventing a line for it would be writing someone
		/// else's product description for them, which is how this pane got into trouble the
		/// first time.
		let what: String?
		/// Bundled icon, named `app-<something>` so a person's portrait and an app's icon
		/// cannot collide in the same folder.
		let icon: String
		let href: String
	}

	/// One credited person: their picture, what they did, and links to them and to their app.
	///
	/// The person is the credit; the app is a fact about the person, so it is a small labelled
	/// chip beside them rather than a second row that read like a second person.
	private func creditRow(
		name: String, detail: String, symbol: String,
		link: String?, linkName: String?, app: CreditApp?
	) -> some View {
		HStack(spacing: 12) {
			Group {
				if let portrait = creditPortrait(name) {
					Image(nsImage: portrait).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
				} else {
					Image(systemName: symbol)
						.font(.system(size: 14, weight: .semibold))
						.foregroundStyle(Theme.secondaryLabel)
						.frame(maxWidth: .infinity, maxHeight: .infinity)
						.background(Color.primary.opacity(0.07))
				}
			}
			.frame(width: 36, height: 36)
			.clipShape(Circle())
			.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: 2) {
				Text(name)
					.font(Typography.row.weight(.semibold))
					.foregroundStyle(Theme.label)
				Text(detail)
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
					.fixedSize(horizontal: false, vertical: true)
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			if let app { appChip(app) }
			if let link, let linkName {
				CreditLink(label: linkName) { Self.open(link) } content: {
					Image(systemName: "arrow.up.forward")
						.font(.system(size: 11, weight: .bold))
						.frame(width: 28, height: 28)
				}
			}
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 11)
		.accessibilityElement(children: .contain)
	}

	private func appChip(_ app: CreditApp) -> some View {
		CreditLink(label: tr("Open \(app.name)", "打开 \(app.name)")) { Self.open(app.href) } content: {
			HStack(spacing: 6) {
				if let icon = creditPortrait(app.icon) {
					Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
						.frame(width: 18, height: 18)
						.clipShape(.rect(cornerRadius: 5, style: .continuous))
				}
				Text(app.name)
					.font(Typography.detail.weight(.medium))
					.lineLimit(1)
				Image(systemName: "arrow.up.forward")
					.font(.system(size: 8, weight: .bold))
					.foregroundStyle(Theme.secondaryLabel)
			}
			.padding(.leading, 6)
			.padding(.trailing, 10)
			.frame(height: 28)
		}
		.help(app.what ?? app.name)
	}

	private static func open(_ address: String) {
		guard let url = URL(string: address) else { return }
		NSWorkspace.shared.open(url)
	}
}

/// An app's icon marked as locked, open or suggested, in one of the looks Apple uses for a
/// state on an icon.
private struct AppLockIcon: View {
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
private struct AppLockDockIcon: View {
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
private struct AppLockTile: View {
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

/// The app's colours, as the Mac's accent colour switcher offers them, and a colour of your own.
enum AppColour {
	struct Swatch: Identifiable {
		let id: String
		let name: String
		let color: Color
	}

	static let swatches: [Swatch] = [
		Swatch(id: "blue", name: tr("Blue", "蓝色"), color: Color(nsColor: .systemBlue)),
		Swatch(id: "purple", name: tr("Purple", "紫色"), color: Color(nsColor: .systemPurple)),
		Swatch(id: "pink", name: tr("Pink", "粉色"), color: Color(nsColor: .systemPink)),
		Swatch(id: "red", name: tr("Red", "红色"), color: Color(nsColor: .systemRed)),
		Swatch(id: "orange", name: tr("Orange", "橙色"), color: Color(nsColor: .systemOrange)),
		Swatch(id: "yellow", name: tr("Yellow", "黄色"), color: Color(nsColor: .systemYellow)),
		Swatch(id: "green", name: tr("Green", "绿色"), color: Color(nsColor: .systemGreen)),
		Swatch(id: "graphite", name: tr("Graphite", "石墨色"), color: Color(nsColor: .systemGray)),
	]

	/// The swatch that follows the desktop picture's colour, as the welcome window does.
	static let auto = "auto"

	/// Nil follows the Mac. "auto" is the desktop picture's colour, made lively enough to be an
	/// accent, and changes with the picture.
	@MainActor static func color(for value: String) -> Color? {
		if value.isEmpty { return nil }
		if value == auto { return WallpaperTint.flood(of: DesktopWallpaper.shared.image).top }
		if let swatch = swatches.first(where: { $0.id == value }) { return swatch.color }
		return Color(notchHex: value)
	}

	static func hex(_ color: NSColor) -> String {
		guard let rgb = color.usingColorSpace(.sRGB) else { return "" }
		return String(format: "%02X%02X%02X", Int(rgb.redComponent * 255), Int(rgb.greenComponent * 255), Int(rgb.blueComponent * 255))
	}
}

/// The app's colour applied: the accent of every control, and a light wash through the
/// window's glass. The page itself stays white or black, so text keeps its contrast.
private struct AppColourWash: ViewModifier {
	let colour: Color?
	/// 0 to 0.6, as Appearance's Sidebar tint sets it.
	var strength: Double = 0.18

	func body(content: Content) -> some View {
		if let colour {
			content
				.tint(colour)
				.accentColor(colour)
				.background {
					colour.opacity(min(0.6, max(0, strength)))
						.ignoresSafeArea()
						.allowsHitTesting(false)
				}
		} else {
			content
		}
	}
}

/// Round swatches in a row, as the Mac's own accent colour picker has them: the Mac's colour
/// first, then the colours, then one of your own from the colour panel.
private struct AppColourSwitcher: View {
	@Binding var selection: String
	@State private var panel = ColourPanelBridge()

	var body: some View {
		HStack(spacing: 7) {
			swatch(id: "", name: tr("Follow the Mac", "跟随 Mac"),
				fill: AnyShapeStyle(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .pink, .red], center: .center)))
			// Auto: your desktop picture's colour, in its two shades, so it reads apart from the
			// flat swatches without a symbol in the way of the chosen dot.
			let flood = WallpaperTint.flood(of: DesktopWallpaper.shared.image)
			swatch(id: AppColour.auto, name: tr("Auto, from your wallpaper", "自动，取自墙纸"),
				fill: AnyShapeStyle(LinearGradient(colors: [flood.top, flood.foot], startPoint: .topLeading, endPoint: .bottomTrailing)))
			ForEach(AppColour.swatches) { swatch(id: $0.id, name: $0.name, fill: AnyShapeStyle($0.color)) }
			let custom = AppColour.swatches.contains { $0.id == selection } || selection.isEmpty || selection == AppColour.auto
				? nil : AppColour.color(for: selection)
			Button {
				panel.open(current: custom) { selection = AppColour.hex($0) }
			} label: {
				ZStack {
					Circle().fill(custom.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.quaternary))
					Image(systemName: "eyedropper")
						.font(.system(size: 9, weight: .bold))
						.foregroundStyle(custom == nil ? Theme.secondaryLabel : .white)
				}
				.frame(width: 18, height: 18)
				.overlay(ring(selected: custom != nil))
			}
			.buttonStyle(.plain)
			.help(tr("A colour of your own", "自定颜色"))
			.accessibilityLabel(tr("Custom colour", "自定颜色"))
		}
	}

	private func swatch(id: String, name: String, fill: AnyShapeStyle) -> some View {
		Button { selection = id } label: {
			Circle()
				.fill(fill)
				.frame(width: 18, height: 18)
				.overlay {
					if selection == id { Circle().fill(.white).frame(width: 6, height: 6) }
				}
				.overlay(ring(selected: selection == id))
		}
		.buttonStyle(.plain)
		.help(name)
		.accessibilityLabel(name)
		.accessibilityAddTraits(selection == id ? .isSelected : [])
	}

	private func ring(selected: Bool) -> some View {
		Circle()
			.strokeBorder(Color.primary.opacity(selected ? 0.35 : 0.12), lineWidth: selected ? 1.5 : 0.5)
			.padding(selected ? -3 : 0)
	}
}

/// Opens the Mac's colour panel and reports the colour picked in it.
@MainActor private final class ColourPanelBridge: NSObject {
	private var picked: ((NSColor) -> Void)?

	func open(current: Color?, picked: @escaping (NSColor) -> Void) {
		self.picked = picked
		let panel = NSColorPanel.shared
		panel.showsAlpha = false
		if let current { panel.color = NSColor(current) }
		panel.setTarget(self)
		panel.setAction(#selector(changed(_:)))
		panel.orderFront(nil)
	}

	@objc private func changed(_ sender: NSColorPanel) { picked?(sender.color) }
}

/// This Mac's desktop picture behind the About header's Mac, out of focus, so the Mac in
/// front reads as an object standing on it rather than as more of the same picture.
struct AboutDesk: View {
	var blur: CGFloat = 28
	var dim: Double = 0.18
	@State private var wallpaper = DesktopWallpaper.shared
	/// The same picture blurred once, small, and kept. Blurring the whole picture live on every
	/// frame cost the pages that slide over it their smoothness, and something this soft loses
	/// nothing at this size. Until it's ready, the live blur.
	@State private var soft: NSImage?

	var body: some View {
		ZStack {
			if let image = wallpaper.image ?? wallpaper.darkTile {
				GeometryReader { proxy in
					Group {
						if let soft {
							Image(nsImage: soft).resizable().scaledToFill()
						} else {
							Image(nsImage: image).resizable().scaledToFill().blur(radius: blur, opaque: true)
						}
					}
					.frame(width: proxy.size.width, height: proxy.size.height)
					.clipped()
				}
				.task(id: DeskBlur.Key(image: image, blur: blur)) { soft = await DeskBlur.soft(image, blur: blur) }
				Color.black.opacity(dim)
			} else {
				// A desktop with no picture of itself (a live wallpaper like the Macintosh one):
				// a soft field of Gaze's own colour, fading to dark, not a black hole.
				let colour = AppColour.color(for: Preferences.shared.appColour) ?? .accentColor
				LinearGradient(colors: [colour.opacity(0.6), colour.opacity(0.28), .black.opacity(0.9)],
					startPoint: .top, endPoint: .bottom)
					.background(.black)
			}
		}
		.accessibilityHidden(true)
		.allowsHitTesting(false)
	}
}

/// Desk pictures blurred once and kept, a few at a time.
@MainActor
enum DeskBlur {
	struct Key: Hashable {
		let image: ObjectIdentifier
		let blur: CGFloat
		init(image: NSImage, blur: CGFloat) { self.image = ObjectIdentifier(image); self.blur = blur }
	}
	private static var kept: [(key: Key, image: NSImage)] = []
	/// Wide enough for a picture this soft at any window size.
	private static let width: CGFloat = 720

	static func soft(_ image: NSImage, blur: CGFloat) async -> NSImage? {
		let key = Key(image: image, blur: blur)
		if let found = kept.first(where: { $0.key == key }) { return found.image }
		guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
		let picture = Picture(image: source)
		let width = Self.width, context = Self.context
		let made = await Task.detached(priority: .utility) { () -> CGImage? in
			let input = CIImage(cgImage: picture.image)
			let scale = min(1, width / input.extent.width)
			let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
			// The page is about a thousand points wide; the live blur's radius was in those points.
			let radius = blur * width / 1000
			guard let blurred = CIFilter(name: "CIGaussianBlur", parameters: [
				kCIInputImageKey: small.clampedToExtent(), kCIInputRadiusKey: radius])?.outputImage
			else { return nil }
			return context.context.createCGImage(blurred, from: small.extent)
		}.value
		guard let made else { return nil }
		let result = NSImage(cgImage: made, size: NSSize(width: made.width, height: made.height))
		kept.append((key, result))
		if kept.count > 4 { kept.removeFirst() }
		return result
	}

	/// Core Image's context is safe to use from any thread.
	private struct Context: @unchecked Sendable { let context: CIContext }
	private static let context = Context(context: CIContext(options: [.cacheIntermediates: false]))

	private struct Picture: @unchecked Sendable { let image: CGImage }
}

/// The About pane: version facts, links out, and the plain-language disclaimer.
///
/// Split out of `SettingsView` so the settings hotspot stays navigable; renders exactly
/// what `aboutSection` rendered. `store` and `updates` are shared reference types, so
/// plain `let`s observe the same instances the settings window holds.
private struct SettingsAboutPane: View {
	let store: FaceEnrollmentStore
	let updates: RepoRevealHelper
	@State private var savingDiagnostics = false

	/// The Mac in the header: how much under real size, how far down from the card's top
	/// edge, and how far its lid leans back, in degrees.
	private static let macScale: CGFloat = 0.72
	private static let macDrop: CGFloat = 30
	private static let macLean: Double = 12

	var body: some View {
		VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
			SettingsSection {
				// The header is the top of a Mac standing on this Mac's own desktop, a little
				// under real size and leaning back, with Gaze's panel at the camera and the name
				// on the screen under it.
				ZStack(alignment: .top) {
					AboutDesk()
					// Tall enough that, shrunk and lowered, its screen still runs past the card's
					// foot: a shorter one ended in a hard line across the header.
					MacTopUnlock(height: (330 - Self.macDrop) / Self.macScale + 4)
						.scaleEffect(Self.macScale, anchor: .top)
						.rotation3DEffect(.degrees(Self.macLean), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.4)
						.padding(.top, Self.macDrop)
						.shadow(color: .black.opacity(0.32), radius: 16, y: 8)
					LinearGradient(stops: [.init(color: .clear, location: 0.4), .init(color: .black.opacity(0.55), location: 1)],
						startPoint: .top, endPoint: .bottom)
						.allowsHitTesting(false)
					VStack(spacing: 2) {
						Spacer(minLength: 0)
						Text("Gaze")
							.font(.title.weight(.bold))
							.foregroundStyle(.white)
							.accessibilityAddTraits(.isHeader)
						Text(tr("Version \(updates.currentVersion)", "版本 \(updates.currentVersion)"))
							.font(Typography.row)
							.foregroundStyle(.white.opacity(0.82))
						// The routes out of the app. "Gaze isn't working" with nowhere in the app to say
						// so is how a bug becomes a person quietly giving up.
						HStack(spacing: 8) {
							link(tr("Website", "网站"), symbol: "safari", url: "https://gazeunlock.com")
							link(tr("Release notes", "发布说明"), symbol: "sparkles", url: "https://gazeunlock.com/releases")
							// The Discord, not the issue tracker: it is where somebody answers.
							link(tr("Get help", "获取帮助"), symbol: "bubble.left.and.bubble.right", url: "https://discord.gg/BFgKT5YJH")
						}
						.padding(.top, 14)
					}
					.padding(.bottom, 22)
					.environment(\.colorScheme, .dark)
				}
				// Takes the width it is given: the Mac in it is wider than most windows, and without a
				// minimum of zero it widened the whole page and cut both sides off.
				.frame(minWidth: 0, maxWidth: .infinity)
				.frame(height: 330)
				.clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
			}

			SettingsSection(title: tr("On this Mac", "在这台 Mac 上")) {
				SettingRow(
					title: tr("Recognition", "识别"),
					detail: tr("Runs here. No picture of you leaves this Mac.", "在本机运行。你的照片不会离开这台 Mac。")
				) {
					Text("ArcFace")
						.font(Typography.control)
						.foregroundStyle(Theme.secondaryLabel)
				}
				RowDivider(inset: Theme.rowInset)
				SettingRow(
					title: tr("Diagnostics", "诊断"),
					detail: tr(
						"A report to send when something isn’t working. Never your password or photos.",
						"出现问题时可发送的报告。绝不包含你的密码或照片。")
				) {
					Button(savingDiagnostics ? tr("Saving…", "正在保存…") : tr("Save to Desktop", "保存到桌面")) {
						savingDiagnostics = true
						Task {
							if let url = try? await GazeDiagnostics.save() {
								NSWorkspace.shared.activateFileViewerSelecting([url])
							}
							savingDiagnostics = false
						}
					}
					.gazeButton()
					.disabled(savingDiagnostics)
					.fixedSize()
				}
			}

			if updates.repositoryURL != nil {
				SettingsSection(
					title: tr("Source build", "源码构建"),
					footer: tr("For source builds, review and rebuild in your trusted checkout.", "对于源码构建，请在你信任的代码检出中检查并重新构建。")
				) {
					SettingRow(
						title: tr("Source folder", "源码文件夹"),
						symbol: "folder"
					) {
						Button(tr("Open Source Folder", "打开源码文件夹")) { updates.revealRepository() }
							.gazeButton()
					}
				}
			}

			if let donationURL {
				SettingsSection(
					title: tr("Support", "支持"),
					footer: tr(
						"Gaze is free and always will be. This only exists for anyone who wants to.",
						"Gaze 是免费的，并且永远免费。这一项只为那些想支持的人而存在。")
				) {
					SettingRow(
						title: tr("Buy me a coffee", "请我喝杯咖啡"),
						detail: tr("Opens in your browser", "在浏览器中打开"),
						symbol: "heart.fill", symbolTint: Theme.danger
					) {
						Button(tr("Open", "打开")) { NSWorkspace.shared.open(donationURL) }
							.gazeButton()
					}
				}
			}

			// Said plainly, and said here rather than in a README nobody opens.
			//
			// atmos raised it in the server: the name invites people to assume this is what
			// an iPhone does, and it isn't. The built-in camera has no depth sensor, so the
			// honest version of this app's security claim has to be on its face.
			//
			// Text, not a row with a warning triangle. An orange hazard icon reads as
			// something having gone wrong; this is a permanent, unalarming fact about how the
			// hardware works, and dressing it as an error is its own kind of dishonesty.
			SettingsSection(title: tr("What this is", "这是什么")) {
				// Headed by what this *is*, not by whose trademark it is not.
				//
				// It read "Not Apple's Face ID", which made a registered mark the largest
				// words in the pane and defined the app by a comparison to something it was
				// never trying to be. Leading with the plain description is both more useful
				// to a reader and a smaller target: the honest sentence is "a facial
				// recognition app for Mac", and the Face ID paragraph stays because the
				// difference is worth knowing — as the second thing said, not the first.
				VStack(alignment: .leading, spacing: 8) {
				Text(
					tr(
						"Gaze is a facial recognition app for Mac. It matches the face at your built-in camera against the one you enrolled, and types your login password when they agree.",
						"Gaze 是一款面向 Mac 的面容识别应用。它会将内置摄像头拍到的面容与你录入的面容进行比对，两者一致时自动输入你的登录密码。")
				)
				.font(Typography.detail)
				.foregroundStyle(Theme.secondaryLabel)
				.fixedSize(horizontal: false, vertical: true)

				Text(
					tr(
						"It is not Apple's Face ID, and not connected to Apple. Face ID uses a TrueDepth camera that measures the shape of your face with infrared dots; Macs have no such sensor. Gaze sees a flat image from an ordinary camera, so it cannot tell a face from a good photograph of one the way an iPhone can.",
						"它不是 Apple 的 Face ID，也与 Apple 无关。Face ID 使用 TrueDepth 相机，通过红外点阵测量你面部的形状；Mac 没有这样的传感器。Gaze 看到的只是普通相机拍摄的平面图像，因此无法像 iPhone 那样区分真实面容与一张足够好的照片。")
				)
				.font(Typography.detail)
				.foregroundStyle(Theme.secondaryLabel)
				.fixedSize(horizontal: false, vertical: true)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(.horizontal, Theme.rowInset)
				.padding(.vertical, 13)
			}
		}
	}

	/// One way out of the app, as a piece of glass on the picture.
	private func link(_ title: String, symbol: String, url: String) -> some View {
		Button {
			guard let link = URL(string: url) else { return }
			NSWorkspace.shared.open(link)
		} label: {
			Label(title, systemImage: symbol)
		}
		.buttonStyle(.glass)
		// Clear glass on the photo whatever the app's colour: tinted, they turned into solid slabs.
		.tint(nil)
		.buttonBorderShape(.capsule)
		.controlSize(.large)
		.help(tr("Open \(title)", "打开 \(title)"))
	}

	/// Where donations go, or nil while there is nowhere to send them.
	///
	/// The row does not appear until this is set. A Support button that opens a
	/// page which does not exist is worse than no button, and this way the app
	/// ships with the feature dormant rather than broken.
	///
	/// A link out, never a form. Taking card details inside a Mac app means a
	/// merchant agreement and PCI obligations for a tip jar; every indie app
	/// sends you to a page that already handles that properly.
	private var donationURL: URL? { nil }
}

private struct SearchDestinationHighlight: ViewModifier {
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

/// One enrolled face: who it is, whether it unlocks this Mac, and one switch.
///
/// The name is editable in place. Everything else a face can have done to it lives in one
/// menu, so nothing destructive sits in the row waiting to be hit.
private struct FaceRow: View {

	let face: FaceEnrollment
	let portrait: NSImage?
	let isEnabled: Binding<Bool>
	let rename: (String) -> Void
	let setPortrait: (NSImage?) -> Void
	let remove: () -> Void
	/// The face's own page.
	var open: (() -> Void)? = nil

	/// The name being typed, committed on Return or when focus leaves.
	///
	/// Bound straight through, every keystroke rewrote the vault and re-encrypted
	/// the whole record, and deleting the last character wrote an empty name that
	/// the store then rejected, so the field could not be cleared to retype.
	@State private var draft: String
	@FocusState private var isEditing: Bool

	init(
		face: FaceEnrollment,
		portrait: NSImage?,
		isEnabled: Binding<Bool>,
		rename: @escaping (String) -> Void,
		setPortrait: @escaping (NSImage?) -> Void,
		remove: @escaping () -> Void,
		open: (() -> Void)? = nil
	) {
		self.face = face
		self.portrait = portrait
		self.isEnabled = isEnabled
		self.rename = rename
		self.setPortrait = setPortrait
		self.remove = remove
		self.open = open
		_draft = State(initialValue: face.name)
	}

	var body: some View {
		HStack(spacing: 12) {
			avatar
			VStack(alignment: .leading, spacing: 2) {
				TextField(tr("Name", "名称"), text: $draft)
					.textFieldStyle(.plain)
					.font(Typography.row)
					.foregroundStyle(face.isEnabled ? Theme.label : Theme.secondaryLabel)
					.lineLimit(1)
					.focused($isEditing)
					.onSubmit(commit)
					.onExitCommand {
						draft = face.name
						isEditing = false
					}
					.accessibilityLabel(tr("Name for \(face.name)", "\(face.name) 的名称"))
					.onChange(of: isEditing) { _, editing in if !editing { commit() } }
					// Someone else's edit (a rename from another window, or the record
					// reloading) should show here rather than being overwritten by a
					// draft the user never touched.
					.onChange(of: face.name) { _, name in if !isEditing { draft = name } }
				Text(face.isEnabled
					? tr("Can unlock this Mac", "可以解锁这台 Mac")
					: tr("Off, can't unlock", "已关闭，无法解锁"))
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
			}
			GlassMenuButton(title: tr("More for \(face.name)", "\(face.name) 的更多选项"), items: menuItems) {
				Image(systemName: "ellipsis")
					.foregroundStyle(Theme.secondaryLabel)
					.frame(width: 28, height: 24)
					.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.help(tr("Photo, name and removal", "照片、名称和移除"))

			Toggle(tr("Use \(face.name) to unlock", "使用 \(face.name) 解锁"), isOn: isEnabled)
				.labelsHidden()
				.accessibilityLabel(tr("Use \(face.name) to unlock", "使用 \(face.name) 解锁"))
				.toggleStyle(.switch)
				.controlSize(.small)
			if let open {
				Button(action: open) {
					Image(systemName: "chevron.forward")
						.font(.system(size: 12, weight: .semibold))
						.foregroundStyle(Theme.tertiaryLabel)
						.frame(width: 20, height: 28)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.help(tr("Open \(face.name)", "打开 \(face.name)"))
				.accessibilityLabel(tr("Open \(face.name)", "打开 \(face.name)"))
			}
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 10)
		.contentShape(Rectangle())
		.contextMenu { actions }
		.accessibilityElement(children: .contain)
		.accessibilityLabel(tr("Enrolled face, \(face.name)", "已录入的面容：\(face.name)"))
		.accessibilityAction(named: Text(tr("Remove \(face.name)", "移除 \(face.name)")), remove)
		.accessibilityAction(named: Text(tr("Choose a photo for \(face.name)", "为 \(face.name) 选择照片")), choosePortrait)
	}

	/// A portrait when there is one, initials when there is not: macOS's own fallback for a
	/// person with no picture. A circle, because that is how macOS draws people.
	private var avatar: some View {
		Circle()
			.fill(Theme.surface)
			.frame(width: SettingsAvatar.size, height: SettingsAvatar.size)
			.overlay {
				if let portrait {
					Image(nsImage: portrait)
						.resizable()
						.interpolation(.high)
						.aspectRatio(contentMode: .fill)
						.frame(width: SettingsAvatar.size, height: SettingsAvatar.size)
						.clipShape(.circle)
				} else {
					Text(initials)
						.font(.system(size: 13, weight: .semibold, design: .rounded))
						.foregroundStyle(Theme.secondaryLabel)
				}
			}
			.opacity(face.isEnabled ? 1 : 0.5)
			.accessibilityHidden(true)
	}

	private func menuItems() -> [GlassMenuItem] {
		var items = [
			GlassMenuItem(id: 0, title: tr("Rename", "重命名"), symbol: "pencil") { isEditing = true },
			GlassMenuItem(id: 1, title: tr("Choose Photo…", "选择照片…"), symbol: "photo", action: choosePortrait),
		]
		if portrait != nil {
			items.append(GlassMenuItem(id: 2, title: tr("Remove Photo", "移除照片"), symbol: "person.crop.circle.badge.minus") { setPortrait(nil) })
		}
		items.append(GlassMenuItem(id: 3, title: tr("Remove Face…", "移除面容…"), symbol: "trash", isDestructive: true, startsGroup: true, action: remove))
		return items
	}

	/// The same actions on a right click, where macOS's own menu is what people expect.
	@ViewBuilder private var actions: some View {
		Button(tr("Rename", "重命名"), systemImage: "pencil") { isEditing = true }
		Button(tr("Choose Photo…", "选择照片…"), systemImage: "photo") { choosePortrait() }
		if portrait != nil {
			Button(tr("Remove Photo", "移除照片"), systemImage: "person.crop.circle.badge.minus") { setPortrait(nil) }
		}
		Divider()
		Button(tr("Remove Face…", "移除面容…"), systemImage: "trash", role: .destructive) { remove() }
	}

	/// Opens the system picker and hands back what was chosen.
	///
	/// `NSOpenPanel` rather than a drop target or a `PhotosPicker`: this is a Mac, the file
	/// is on disk, and the panel is the thing people already know. Restricted to images so
	/// the panel cannot return something the store then has to reject.
	private func choosePortrait() {
		let panel = NSOpenPanel()
		panel.allowedContentTypes = [.image]
		panel.allowsMultipleSelection = false
		panel.canChooseDirectories = false
		panel.prompt = tr("Choose", "选择")
		panel.message = tr("Pick a photo for \(face.name).", "为 \(face.name) 选择一张照片。")
		guard panel.runModal() == .OK, let url = panel.url,
			let image = NSImage(contentsOf: url)
		else { return }
		setPortrait(image)
	}

	/// One letter, or two when the name has a surname to take one from.
	///
	/// Taken from the committed `face.name` rather than the draft, so it does not flicker
	/// through partial initials while somebody is retyping the name beside it.
	private var initials: String {
		let words = face.name.split(separator: " ").filter { !$0.isEmpty }
		let letters = words.prefix(2).compactMap(\.first)
		guard !letters.isEmpty else { return "?" }
		return String(letters).uppercased()
	}

	private func commit() {
		let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
		// An empty name is a slip, not an instruction. Put the old one back rather
		// than leaving a row with no name in it.
		guard !trimmed.isEmpty else {
			draft = face.name
			return
		}
		guard trimmed != face.name else { return }
		rename(trimmed)
	}
}

/// This Mac's desktop picture, blurred until it is only its colours.
private struct SettingsDesk: View {
	/// The picture as it is, rather than out of focus.
	var sharp = false
	@State private var desktop = DesktopWallpaper.shared
	@Environment(\.colorScheme) private var colorScheme

	var body: some View {
		if sharp, let image = desktop.image {
			GeometryReader { proxy in
				Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
					.frame(width: proxy.size.width, height: proxy.size.height)
					.clipped()
			}
			.accessibilityHidden(true)
		} else if let tile = colorScheme == .dark ? desktop.darkTile : desktop.lightTile {
			GeometryReader { proxy in
				Image(nsImage: tile).resizable().scaledToFill()
					.frame(width: proxy.size.width, height: proxy.size.height)
					.blur(radius: 38, opaque: true)
					.clipped()
			}
			.accessibilityHidden(true)
		}
	}
}

private enum SettingsAvatar {
	static let size: CGFloat = 34
}

/// The row that starts another enrolment, at the end of the faces it adds to.
private struct AddFaceRow: View {
	var action: () -> Void

	var body: some View {
		HStack(spacing: 12) {
			Circle()
				.fill(Theme.surface)
				.frame(width: SettingsAvatar.size, height: SettingsAvatar.size)
				.overlay {
					Image(systemName: "plus")
						.font(.system(size: 14, weight: .semibold))
						.foregroundStyle(Theme.secondaryLabel)
				}
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 2) {
				Text(tr("Add a face", "添加新面容"))
					.font(Typography.row)
					.foregroundStyle(Theme.label)
				Text(tr("Anyone you add unlocks this Mac as you", "你添加的人会以你的身份解锁这台 Mac"))
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
					.fixedSize(horizontal: false, vertical: true)
			}
			Spacer(minLength: 8)
			Button(tr("Add…", "添加…"), action: action)
				.gazeButton()
				.environment(\.settingsRowControl, true)
				.fixedSize()
				.accessibilityLabel(tr("Add a face", "添加新面容"))
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 10)
	}
}

/// A row you can two-finger swipe left on the trackpad to reveal Remove, like Mail and
/// Reminders. A short swipe leaves Remove showing; a long one removes straight away.
///
/// Settings rows sit in a plain stack rather than a `List`, which is where SwiftUI's own
/// swipe actions live, so this reads the trackpad's scroll events itself: only horizontal
/// swipes that start over the row are taken; vertical scrolling passes through untouched.
private struct TrackpadSwipeToRemove<Content: View>: View {
	let onRemove: () -> Void
	@ViewBuilder let content: Content

	@State private var offset: CGFloat = 0
	@State private var hovering = false
	@State private var tracking = false
	/// The flick that follows a swipe belongs to the swipe, not to the page.
	@State private var swallowMomentum = false
	@State private var monitor: Any?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private static var reveal: CGFloat { 88 }
	private static var removeDistance: CGFloat { 200 }

	var body: some View {
		content
			.offset(x: offset)
			.frame(maxWidth: .infinity)
			// Behind the row, so revealing it never changes the row's height. The label
			// keeps its natural width and is clipped by the red area as it opens, the way
			// Mail's is; letting it shrink wrapped "Remove" into a column of letters.
			.background(alignment: .trailing) {
				if offset < 0 {
					ZStack(alignment: .leading) {
						Theme.danger
						Text(tr("Remove", "移除"))
							.font(.system(size: 13, weight: .semibold))
							.foregroundStyle(.white)
							.lineLimit(1)
							.fixedSize()
							.padding(.leading, 22)
							.opacity(min(1, Double(-offset / 60)))
					}
					.frame(width: -offset)
					.clipped()
					.contentShape(Rectangle())
					.onTapGesture {
						settle(to: 0)
						onRemove()
					}
					.accessibilityHidden(true)
				}
			}
			.clipped()
			.onHover { inside in
				if inside != hovering { PageSwipe.rowsUnderPointer = max(0, PageSwipe.rowsUnderPointer + (inside ? 1 : -1)) }
				hovering = inside
				if !inside, !tracking, offset != 0 { settle(to: 0) }
			}
			.onAppear { install() }
			.onDisappear {
				// Gone from under the pointer: give back the count it held.
				PageSwipe.rowsUnderPointer = max(0, PageSwipe.rowsUnderPointer - (hovering ? 1 : 0))
				hovering = false
				uninstall()
			}
	}

	private func settle(to value: CGFloat) {
		withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { offset = value }
	}

	private func install() {
		guard monitor == nil else { return }
		monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
			// Trackpad gestures have phases; a mouse wheel doesn't, and is left alone.
			if event.phase == .began {
				tracking = hovering && abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
			}
			if !event.momentumPhase.isEmpty {
				guard swallowMomentum else { return event }
				if event.momentumPhase == .ended { swallowMomentum = false }
				return nil
			}
			guard tracking else { return event }
			let wasPast = offset <= -Self.removeDistance
			offset = min(0, max(-Self.removeDistance - 40, offset + event.scrollingDeltaX))
			// A tap under the fingers as the swipe crosses into "remove", like Mail.
			if wasPast != (offset <= -Self.removeDistance) {
				NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
			}
			if event.phase == .ended || event.phase == .cancelled {
				tracking = false
				swallowMomentum = true
				if offset <= -Self.removeDistance {
					settle(to: 0)
					onRemove()
				} else {
					settle(to: offset < -Self.reveal / 2 ? -Self.reveal : 0)
				}
			}
			return nil
		}
	}

	private func uninstall() {
		if let monitor { NSEvent.removeMonitor(monitor) }
		monitor = nil
	}
}

/// The movements Gaze may ask for, each a card showing the mark doing it.
///
/// Click one to turn it on or off. The last one on stays on, so there is always something to
/// ask for.
private struct MovementCards: View {
	@Binding var disabled: Set<String>

	private struct Movement: Identifiable {
		let id: String
		let title: String
		let detail: String
		let icon: String
		let phase: NotchCapsuleModel.Phase
	}

	/// Computed rather than stored: `tr` reads the current language, so a stored array would
	/// keep the labels of whichever language was active first.
	private var movements: [Movement] {
		func pose(_ symbol: String, _ x: CGFloat, _ y: CGFloat) -> NotchCapsuleModel.Phase {
			.challenge(prompt: "", symbol: symbol, hintX: x, hintY: y, pulses: true)
		}
		return [
			Movement(id: "turn", title: tr("Turn", "转头"), detail: tr("Turn your head left or right", "向左或向右转头"),
				icon: "arrow.left.arrow.right", phase: pose(LivenessChallenge.Action.turnLeft.symbol, -1, 0)),
			Movement(id: "nod", title: tr("Nod", "点头"), detail: tr("Nod your head", "点头"),
				icon: "arrow.up.arrow.down", phase: pose(LivenessChallenge.Action.nod.symbol, 0, 1)),
			Movement(id: "blink", title: tr("Blink", "眨眼"), detail: tr("Blink", "眨眼"),
				icon: "eye", phase: pose(LivenessChallenge.Action.blink.symbol, 0, 0)),
			Movement(id: "openMouth", title: tr("Open mouth", "张嘴"), detail: tr("Open your mouth", "张嘴"),
				icon: "mouth", phase: pose(LivenessChallenge.Action.openMouth.symbol, 0, 0)),
			Movement(id: "followLight", title: tr("Follow the light", "跟随光点"),
				detail: tr("Follow a light on the screen with your eyes. Works best close to the screen.",
					"用眼睛跟随屏幕上移动的光点。靠近屏幕时效果最好。"),
				icon: "light.max", phase: pose(LivenessChallenge.Action.lookRight.symbol, 1, 0)),
		]
	}

	var body: some View {
		let all = movements
		HStack(spacing: 8) { ForEach(all) { card($0, of: all.count) } }
	}

	private func card(_ movement: Movement, of total: Int) -> some View {
		let isOn = !disabled.contains(movement.id)
		let isLast = isOn && total - disabled.count == 1
		return Button {
			if !isOn { disabled.remove(movement.id) } else if !isLast { disabled.insert(movement.id) }
		} label: {
			MovementCard(title: movement.title, icon: movement.icon, phase: movement.phase, isOn: isOn)
		}
		.buttonStyle(MovementCardButton())
		.help(isLast ? tr("At least one movement stays on", "至少会保留一个动作") : movement.detail)
		.accessibilityLabel(movement.title)
		.accessibilityHint(movement.detail)
		.accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
	}
}

private struct MovementCard: View {
	let title: String
	let icon: String
	let phase: NotchCapsuleModel.Phase
	let isOn: Bool
	@State private var hovering = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
		VStack(spacing: 6) {
			// It plays for the ones that are on, and for whichever the pointer is over.
			NativeMovementMark(phase: phase, colour: .blue, active: (isOn || hovering) && !reduceMotion)
				.frame(width: 32, height: 32)
				.saturation(isOn ? 1 : 0)
				.opacity(isOn ? 1 : 0.42)
				.accessibilityHidden(true)
			Text(title)
				.font(.system(size: 12, weight: .semibold))
				.lineLimit(1)
				.minimumScaleFactor(0.8)
				.foregroundStyle(.white.opacity(isOn ? 1 : 0.5))
		}
		.padding(.horizontal, 6)
		.frame(maxWidth: .infinity)
		.frame(height: 78)
		// Dark in both looks: the mark is drawn to sit on black, like the panel it comes from.
		.background(shape.fill(Color(white: hovering ? 0.15 : 0.11)))
		.overlay {
			shape.strokeBorder(isOn ? AnyShapeStyle(.tint.opacity(0.85)) : AnyShapeStyle(.white.opacity(0.07)), lineWidth: isOn ? 1.5 : 1)
		}
		.contentShape(shape)
		.animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isOn)
		.animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
		.onHover { hovering = $0 }
	}
}

private struct MovementCardButton: ButtonStyle {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
			.animation(reduceMotion ? nil : Theme.Motion.quick, value: configuration.isPressed)
	}
}

/// A link in the credits: a soft capsule that brightens under the pointer.
private struct CreditLink<Content: View>: View {
	let label: String
	let action: () -> Void
	@ViewBuilder let content: Content
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			content
				.foregroundStyle(Theme.label)
				.background(Capsule().fill(Color.primary.opacity(hovered ? 0.13 : 0.07)))
				.contentShape(Capsule())
		}
		.buttonStyle(.plain)
		.onHover { hovered = $0 }
		.animation(.easeOut(duration: 0.12), value: hovered)
		.help(label)
		.accessibilityLabel(label)
	}
}

/// ⌘1 to ⌘6 for the pages, in the sidebar's order, whether the sidebar is out or folded away.
/// Invisible buttons rather than the sidebar's own rows: those are switched off while it hides.
private struct PaneShortcuts: View {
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


/// Two fingers sideways on the trackpad turn Settings to the page beside this one, the way pages
/// turn on a phone: the next page is joined to the edge of this one, both move with the fingers
/// one to one, a tap under them says when letting go will turn it, and the turn finishes on its
/// own from wherever the fingers left it.
@MainActor @Observable
final class PageSwipe {
	/// How far the pages have moved with the fingers. Negative brings the next page in.
	var drag: CGFloat = 0
	/// The page coming in, and which side it comes from: 1 the next, on the right; -1 the one before.
	var neighbour: SettingsPlace?
	var side = 0
	/// The page's width, which is how far a turn travels.
	var width: CGFloat = 600
	/// A turn or a spring back is finishing; a new swipe waits for it.
	var settling = false { didSet { settlingSince = settling ? .now : nil } }
	/// When the settle began, so one whose end never came can't hold every swipe after it.
	private(set) var settlingSince: Date?
	/// How far the page goes for each point the fingers go, and where letting go turns it: a
	/// page follows a little ahead of the fingers, and a third of the way is enough.
	static let gain: CGFloat = 1.5
	static let turnAt: CGFloat = 0.32
	/// Past halfway: the tap has been given, the incoming page has come sharp, the outgoing one
	/// has begun to blur, and the title has swapped.
	var pastHalf = false
	/// A page growing out of something on the page, rather than sliding in: where from, and how far.
	var genieFrom: CGRect?
	var genie: CGFloat = 0
	/// The genie running backwards: the page shrinking into the icon it came out of.
	var genieClosing = false
	/// Where each app's page grew from, so it can go back into the same icon.
	var genieOrigins: [String: CGRect] = [:]
	/// Rows with a swipe of their own (Remove) under the pointer: a gesture that starts over one
	/// is the row's.
	static var rowsUnderPointer = 0
	/// Things that scroll sideways themselves, by frame in the window: a swipe that starts over
	/// one is theirs. SwiftUI's scrollers are not AppKit scroll views a hit test can find.
	static var sidewaysZones: [UUID: SidewaysZone] = [:]

	/// A sideways scroller, and whether it has more to show each way. At its end, a swipe over
	/// it turns the page instead.
	struct SidewaysZone {
		var frame: CGRect = .zero
		var moreBefore = false
		var moreAfter = false
		/// Whether a swipe bringing in the page on `side` (1 the next) would scroll this instead.
		func keeps(side: Int) -> Bool { side > 0 ? moreAfter : moreBefore }
	}

	/// Share of the way across, for things that move with the pages: -1 to 1.
	var progress: CGFloat { width > 0 ? max(-1, min(1, drag / width)) : 0 }

	/// How soft a page is while the swipe is under way: the one leaving stays sharp to halfway
	/// and softens after it; the one arriving is soft until it is nearly halfway in.
	func blur(leaving: Bool) -> CGFloat {
		func step(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
			let t = max(0, min(1, (x - a) / (b - a)))
			return t * t * (3 - 2 * t)
		}
		let along = abs(progress)
		return 7 * (leaving ? step(0.5, 0.85, along) : 1 - step(0.2, 0.5, along))
	}

	/// At either end there is no page to bring in: the page gives a little and no more.
	static func rubber(_ travel: CGFloat) -> CGFloat {
		(travel < 0 ? -1 : 1) * 44 * (1 - exp(-abs(travel) / 110))
	}
}

/// Behind the page: reads the trackpad's scroll events for the page's own window and area.
/// It never takes a click, and vertical scrolling, a mouse wheel and anything that scrolls
/// sideways under the fingers pass through untouched.
private struct PageSwipeCatcher: NSViewRepresentable {
	let swipe: PageSwipe
	let reduceMotion: Bool
	/// The page beside the current one: 1 the next, -1 the one before; nil at an end.
	let beside: (Int) -> SettingsPlace?
	/// Makes the page that has come all the way in the current one.
	let turn: (SettingsPlace) -> Void
	/// Two fingers down: closes a page that came out of an icon. False where nothing closes that way.
	var collapse: () -> Bool = { false }

	func makeNSView(context: Context) -> CatcherView {
		let view = CatcherView()
		view.swipe = swipe
		update(view)
		return view
	}

	func updateNSView(_ view: CatcherView, context: Context) { update(view) }

	private func update(_ view: CatcherView) {
		view.beside = beside
		view.turn = turn
		view.collapse = collapse
		view.reduceMotion = reduceMotion
	}

	final class CatcherView: NSView {
		var swipe: PageSwipe?
		var beside: ((Int) -> SettingsPlace?)?
		var turn: ((SettingsPlace) -> Void)?
		var collapse: (() -> Bool)?
		var reduceMotion = false
		/// A downward pull is being read, and how far it has come.
		private var pulling = false
		private var pull: CGFloat = 0
		private var monitor: Any?
		private var tracking = false
		private var travel: CGFloat = 0
		/// Finishes a swipe whose end never arrives: something else can take the gesture's last
		/// events for itself, and the pages were left halfway.
		private var watchdog: DispatchWorkItem?
		/// The last few movements, for a flick that turns the page short of halfway.
		private var recent: [CGFloat] = []
		/// Past halfway, where letting go turns the page; the tap is given each time it's crossed.
		private var pastHalf = false
		private var tapped = false
		/// The pages have started to move under the fingers: one light tap says so.
		private var started = false
		/// At either end the page has given as far as it will: one bump says there's nothing more.
		private var bumped = false
		/// The flick after a swipe belongs to the swipe, not to the page under it.
		private var swallowMomentum = false
		/// A gesture is under way, and which way it goes isn't known yet: its first events can be
		/// tiny or a little diagonal, and deciding from the first alone left the page standing.
		private var inGesture = false
		private var deciding = false
		private var sum = CGSize.zero
		private var eligible = false
		private var startPoint = NSPoint.zero

		override func hitTest(_ point: NSPoint) -> NSView? { nil }

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			if window == nil { uninstall() } else { install() }
		}

		private func install() {
			guard monitor == nil else { return }
			monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
				guard let self else { return event }
				return MainActor.assumeIsolated { self.takes(event) } ? nil : event
			}
		}

		private func uninstall() {
			if let monitor { NSEvent.removeMonitor(monitor) }
			monitor = nil
		}

		/// Whether this event is the page's: true swallows it.
		private func takes(_ event: NSEvent) -> Bool {
			guard let window, event.window === window, let swipe else { return false }
			if !event.momentumPhase.isEmpty {
				guard swallowMomentum else { return false }
				if event.momentumPhase == .ended || event.momentumPhase == .cancelled { swallowMomentum = false }
				return true
			}
			let phase = event.phase
			let ends = phase == .ended || phase == .cancelled
			// A new gesture, also when something else took its first event.
			if phase == .began || (phase == .changed && !inGesture) {
				recoverStaleSettle(swipe)
				inGesture = true
				deciding = true
				sum = .zero
				startPoint = event.locationInWindow
				eligible = bounds.contains(convert(startPoint, from: nil)) && !swipe.settling
					&& PageSwipe.rowsUnderPointer == 0
				tracking = false
				pulling = false
				pull = 0
				travel = 0
				recent = []
				pastHalf = false
				tapped = false
				started = false
				bumped = false
			}
			guard inGesture else { return false }
			if ends { inGesture = false }

			if deciding {
				sum.width += event.scrollingDeltaX
				sum.height += event.scrollingDeltaY
				// A few points of movement say which way it goes.
				guard hypot(sum.width, sum.height) >= 4 || ends else { return false }
				deciding = false
				guard eligible else { return false }
				if abs(sum.width) > abs(sum.height) * 1.2 {
					let first = fingers(sum.width, event)
					// Bringing in the next page is fingers to the left.
					let side = first < 0 ? 1 : -1
					let fromTop = CGPoint(x: startPoint.x, y: (window.contentView?.bounds.height ?? 0) - startPoint.y)
					let scrollerHasMore = PageSwipe.sidewaysZones.values.contains { $0.frame.contains(fromTop) && $0.keeps(side: side) }
					guard !scrollerHasMore, !scrollsSideways(at: startPoint, in: window) else { return false }
					tracking = true
					travel = first
					recent = [first]
					follow(swipe)
				} else {
					// Mostly downward: a pull that may close a page grown from an icon.
					let down = event.isDirectionInvertedFromDevice ? sum.height : -sum.height
					guard down > 0, abs(sum.height) > abs(sum.width) * 1.5 else { return false }
					pulling = true
					pull = down
				}
			} else if pulling {
				pull += event.isDirectionInvertedFromDevice ? event.scrollingDeltaY : -event.scrollingDeltaY
			} else if tracking, phase == .changed || phase == .began {
				let moved = fingers(event.scrollingDeltaX, event)
				travel += moved
				recent = Array((recent + [moved]).suffix(4))
				follow(swipe)
			}

			if pulling {
				if pull > 36 {
					pulling = false
					if collapse?() == true { swallowMomentum = true; return true }
				}
				if ends { pulling = false }
				return false
			}
			guard tracking else { return false }
			watchdog?.cancel()
			if ends {
				tracking = false
				swallowMomentum = true
				release(swipe, cancelled: phase == .cancelled)
			} else {
				let item = DispatchWorkItem { [weak self] in
					guard let self, self.tracking, let swipe = self.swipe else { return }
					self.tracking = false
					self.inGesture = false
					self.release(swipe, cancelled: false)
				}
				watchdog = item
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: item)
			}
			return true
		}

		/// Which way the fingers went, whichever way scrolling is set to run.
		private func fingers(_ deltaX: CGFloat, _ event: NSEvent) -> CGFloat {
			let raw = event.isDirectionInvertedFromDevice ? deltaX : -deltaX
			return Preferences.shared.invertPageSwipe ? -raw : raw
		}

		/// A turn or spring back whose end never came: put the pages back where they rest, so
		/// it can't hold every swipe after it.
		private func recoverStaleSettle(_ swipe: PageSwipe) {
			guard swipe.settling, swipe.genieFrom == nil, let since = swipe.settlingSince,
				Date().timeIntervalSince(since) > 1.2 else { return }
			var still = Transaction(); still.disablesAnimations = true
			withTransaction(still) {
				swipe.drag = 0
				swipe.neighbour = nil
				swipe.side = 0
				swipe.pastHalf = false
				swipe.settling = false
			}
		}

		/// The pages under the fingers.
		private func follow(_ swipe: PageSwipe) {
			// Fingers to the left bring the next page in from the right, as on a phone.
			let side = travel < 0 ? 1 : -1
			let neighbour = travel == 0 ? nil : beside?(side)
			if reduceMotion {
				// No sliding: the page turns once the fingers have gone far enough.
				if let neighbour, abs(travel) > 90, !pastHalf {
					pastHalf = true
					TrackpadHaptics.tap(.firm)
					turn?(neighbour)
				}
				return
			}
			if swipe.neighbour != neighbour || swipe.side != side {
				swipe.neighbour = neighbour
				swipe.side = neighbour == nil ? 0 : side
			}
			guard neighbour != nil else {
				swipe.drag = PageSwipe.rubber(travel)
				// The page has given most of what it will at the end: a bump, once.
				if !bumped, abs(swipe.drag) > 30 {
					bumped = true
					TrackpadHaptics.tap(.medium)
				}
				return
			}
			swipe.drag = max(-swipe.width, min(swipe.width, travel * PageSwipe.gain))
			if !started, abs(swipe.drag) > 10 {
				started = true
				TrackpadHaptics.tap(.light)
			}
			let past = abs(swipe.drag) > swipe.width * PageSwipe.turnAt
			if past != pastHalf {
				pastHalf = past
				tapped = true
				// The firm one: from here letting go turns the page, and back past it, it won't.
				TrackpadHaptics.tap(.firm)
				swipe.pastHalf = past
			}
		}

		/// Letting go: past halfway, or flicked towards the next page, it turns; otherwise it
		/// goes back. Either way from where the fingers left it, on a spring.
		private func release(_ swipe: PageSwipe, cancelled: Bool) {
			guard !reduceMotion else { return }
			let speed = recent.isEmpty ? 0 : recent.reduce(0, +) / CGFloat(recent.count)
			let flicked = abs(speed) > 9 && (speed < 0) == (swipe.drag < 0)
			if !cancelled, let neighbour = swipe.neighbour, abs(swipe.drag) > swipe.width * PageSwipe.turnAt || flicked {
				if !tapped { TrackpadHaptics.tap(.firm) }
				swipe.pastHalf = true
				let end = -CGFloat(swipe.side) * swipe.width
				swipe.settling = true
				withAnimation(.spring(response: 0.34, dampingFraction: 0.92)) {
					swipe.drag = end
				} completion: { [weak self] in
					self?.turn?(neighbour)
					swipe.settling = false
					// And one as it lands.
					TrackpadHaptics.tap(.medium)
				}
			} else {
				swipe.settling = true
				swipe.pastHalf = false
				withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
					swipe.drag = 0
				} completion: {
					swipe.neighbour = nil
					swipe.side = 0
					swipe.settling = false
				}
			}
		}

		/// A carousel or other sideways scroller under the fingers keeps the swipe.
		private func scrollsSideways(at point: NSPoint, in window: NSWindow) -> Bool {
			var view = window.contentView?.hitTest(window.contentView?.convert(point, from: nil) ?? point)
			while let current = view {
				if let scroll = current as? NSScrollView, let document = scroll.documentView,
					document.frame.width > scroll.contentView.bounds.width + 1 { return true }
				view = current.superview
			}
			return false
		}
	}
}

/// Where Settings is: a page of the sidebar, or a page inside one, opened from a row on it.
enum SettingsPlace: Hashable {
	case pane(SettingsPane)
	case login(UUID)
	case face(UUID)
	case app(String)

	/// The sidebar page a page inside one belongs to.
	var parent: SettingsPane? {
		switch self {
		case .pane: nil
		case .login: .autofill
		case .face: .face
		case .app: .apps
		}
	}

	/// Pages that are a stage of their own, the desk behind them, rather than a column on the ground.
	var isStage: Bool {
		switch self {
		case .pane(let page): page == .apps || page == .autofill
		case .login, .app: true
		case .face: false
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
}

/// The page's icon and name in the toolbar while the sidebar is folded away, and inside a page
/// always, as "App Lock › Safari", since nothing else then says where this is. It slides with
/// the pages, and the next name takes the old one's place as the pages pass halfway.
private struct PageTitleStrip: View {
	let current: PlaceLabel
	let neighbour: PlaceLabel?
	let swipe: PageSwipe
	/// Through a swipe or a click the pages' own progress; growing out of an icon or back into
	/// it, the genie's.
	private var progress: CGFloat {
		swipe.genieFrom == nil ? swipe.progress : (swipe.genieClosing ? 1 - swipe.genie : swipe.genie)
	}
	private var side: Int { swipe.side }
	/// Further in while the sidebar is out, so the breadcrumb starts on the page, not across its edge.
	var leading: CGFloat = 20
	/// The sidebar already says which page this is: only a page inside one gets a name here, and
	/// it comes and goes with the pages rather than all at once at the end.
	var hidesTopLevel = false
	let back: () -> Void
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	/// How far the next name has taken over: nothing until the pages are a third of the way,
	/// all of it by two thirds, eased, so it changes under the fingers rather than on a timer, and
	/// is half done at halfway, where the firm tap is.
	private var handover: CGFloat {
		guard neighbour != nil else { return 0 }
		let t = max(0, min(1, (abs(progress) - 0.3) / 0.4))
		return t * t * (3 - 2 * t)
	}

	var body: some View {
		let taken = handover
		ZStack(alignment: .leading) {
			// The old name drifts out the way the pages go, fading and softening.
			label(current)
				.offset(x: -CGFloat(side) * 18 * taken)
				.opacity(visibility(current) * (1 - taken))
				.blur(radius: reduceMotion ? 0 : 3 * taken)
				.allowsHitTesting(visibility(current) > 0)
				// Its own identity, so a page changed from the sidebar fades one name out and the
				// next in, rather than the new name showing and then fading.
				.id(Self.key(current))
				.transition(.opacity)
			// The new one comes from the side the next page comes from, into the old one's place.
			if let neighbour {
				label(neighbour)
					.offset(x: CGFloat(side) * 18 * (1 - taken))
					.opacity(visibility(neighbour) * taken)
					.blur(radius: reduceMotion ? 0 : 3 * (1 - taken))
					.allowsHitTesting(false)
			}
		}
		// A turn finished by the pages swaps these in a step with animations off, where both look
		// the same; only a change made elsewhere, like the sidebar, fades.
		.animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: Self.key(current))
		.frame(width: 360, alignment: .leading)
		.mask {
			LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.02),
				.init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
				startPoint: .leading, endPoint: .trailing)
		}
	}

	private func visibility(_ place: PlaceLabel) -> Double { hidesTopLevel && !place.inside ? 0 : 1 }

	private static func key(_ place: PlaceLabel) -> String { "\(place.pane.rawValue)|\(place.inside)|\(place.title)" }

	@ViewBuilder
	private func label(_ shown: PlaceLabel) -> some View {
		HStack(spacing: 8) {
			if shown.inside {
				// The page it's in, quieter, and a way back to it.
				Button(action: back) {
					HStack(spacing: 8) {
						PaneArtwork(pane: shown.pane, dark: colorScheme == .dark)
						Text(shown.pane.title).foregroundStyle(.secondary)
					}
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.help(tr("Back to \(shown.pane.title)", "返回\(shown.pane.title)"))
				Image(systemName: "chevron.forward")
					.font(.system(size: 11, weight: .semibold))
					.foregroundStyle(.tertiary)
				if let icon = shown.icon {
					LookIcon(icon: icon)
						.aspectRatio(contentMode: .fill)
						.frame(width: 22, height: 22)
						.clipShape(.rect(cornerRadius: 6.4, style: .continuous))
				}
				Text(shown.title)
			} else {
				PaneArtwork(pane: shown.pane, dark: colorScheme == .dark)
				Text(shown.title)
			}
		}
		.font(.system(size: 15, weight: .semibold))
		.lineLimit(1)
		// Whole names: the strip's own fade takes a long one at its end rather than "App L…".
		.fixedSize()
		.padding(.leading, leading)
		.accessibilityElement(children: .contain)
		.accessibilityAddTraits(.isHeader)
	}
}


/// One page's place while the pages move: grown out of an icon, its card, how far across, and
/// how soft. Reads the swipe itself, so following the fingers redraws this and not the page.
private struct SwipePlacement: ViewModifier {
	let swipe: PageSwipe
	let isCurrent: Bool
	let isStage: Bool
	let size: CGSize
	let radius: CGFloat
	let reduceMotion: Bool

	func body(content: Content) -> some View {
		let growing = swipe.genieFrom != nil
		content
			.modifier(GenieGrow(active: (swipe.genieClosing ? isCurrent : !isCurrent) && growing,
				from: swipe.genieFrom ?? .zero, in: size, progress: swipe.genie, radius: radius))
			// Each page its own card, rounded as the panel is, so side by side under a swipe they
			// hug with the window's rim between them, as the sidebar and the page do.
			.background { if !isStage { SettingsPanelGround() } }
			.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
			.offset(x: growing ? 0 : CGFloat(isCurrent ? 0 : swipe.side) * (size.width + SettingsView.pageGap) + swipe.drag)
			.blur(radius: reduceMotion || swipe.neighbour == nil ? 0
				// Growing out of an icon it clears as it grows; the page under it stays as it is.
				: growing ? (isCurrent ? 0 : 6 * (1 - min(1, swipe.genie)))
				: swipe.blur(leaving: isCurrent))
	}
}


/// A page growing out of a frame on the page under it, as a window comes out of the Dock: tall
/// and narrow first, widening as it rises, its corners settling to the page's own.
private struct GenieGrow: ViewModifier, Animatable {
	let active: Bool
	let from: CGRect
	let `in`: CGSize
	var progress: CGFloat
	let radius: CGFloat

	/// Animated through every frame, so the narrow-then-wide shape follows the spring rather than
	/// SwiftUI blending only its first and last sizes.
	var animatableData: CGFloat {
		get { progress }
		set { progress = newValue }
	}

	func body(content: Content) -> some View {
		if active {
			// The page leaves the icon going up, as a window comes out of the Dock: its foot travels
			// from the icon to its place while it rises, it grows taller before it grows wide, and a
			// tilt keeps it narrow where it leaves the icon and wide where it's headed, straightening
			// as it opens. Closing runs the same path backwards, down into the icon.
			let p = max(0, min(1, progress))
			let rise = 1 - pow(1 - p, 2.2)
			let widen = pow(p, 1.5)
			let w = max(1, self.in.width), h = max(1, self.in.height)
			let tall = max(from.height / h, rise)
			let wide = max(from.width / w, widen)
			content
				.clipShape(RoundedRectangle(cornerRadius: radius + (1 - p) * 40, style: .continuous))
				.rotation3DEffect(.degrees(Double(1 - p) * 38), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.55)
				.scaleEffect(x: wide, y: tall, anchor: .bottom)
				.offset(x: (from.midX - w / 2) * (1 - widen), y: (from.midY - h) * (1 - rise))
				.opacity(min(1, Double(p) * 3))
		} else {
			content
		}
	}
}


/// Marks something that scrolls sideways, so a page swipe never starts over it.
private struct SidewaysScrollZone: ViewModifier {
	@State private var id = UUID()
	@State private var zone = PageSwipe.SidewaysZone()
	func body(content: Content) -> some View {
		content
			.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
				zone.frame = $0
				PageSwipe.sidewaysZones[id] = zone
			}
			.onScrollGeometryChange(for: [Bool].self) { geometry in
				[geometry.contentOffset.x > 1,
					geometry.contentOffset.x + geometry.containerSize.width < geometry.contentSize.width - 1]
			} action: { _, more in
				zone.moreBefore = more[0]
				zone.moreAfter = more[1]
				PageSwipe.sidewaysZones[id] = zone
			}
			.onDisappear { PageSwipe.sidewaysZones[id] = nil }
	}
}


/// A frame remembered without redrawing anything when it changes.
private final class IconPlace {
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
private struct AppLockTourSpotlight: View {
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
private struct AppLockTourNote: View {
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


/// Which events start a scan on their own, each one on or off.
private struct ScanTriggerChoices: View {
	@Binding var selection: Set<Preferences.AutoScanTrigger>

	var body: some View {
		HStack(spacing: 16) {
			ForEach(Preferences.AutoScanTrigger.allCases, id: \.self) { trigger in
				let isOn = selection.contains(trigger)
				Button {
					if isOn { selection.remove(trigger) } else { selection.insert(trigger) }
				} label: {
					HStack(spacing: 5) {
						// Ticks, not radio dots: any of them can be on together.
						Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
							.font(.system(size: 12, weight: .semibold))
							.foregroundStyle(isOn ? Color.accentColor : Theme.secondaryLabel)
						Text(trigger.title)
							.font(Typography.control)
							.foregroundStyle(isOn ? Theme.label : Theme.secondaryLabel)
					}
					.padding(.vertical, 4)
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.help(trigger.detail)
				.accessibilityLabel(trigger.title)
				.accessibilityValue(isOn ? tr("On", "开") : tr("Off", "关"))
				.accessibilityAddTraits(isOn ? .isSelected : [])
			}
		}
		.fixedSize()
	}
}
