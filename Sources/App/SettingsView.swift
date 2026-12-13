import AVFoundation
import AppKit
import ApplicationServices
import FinderSync
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SettingsPane: String, CaseIterable, Hashable, Identifiable {
	case face, movements, security, attempts, apps, notch, general, about, credits

	static let toolbarPanes: [Self] = [.face, .security, .apps, .notch, .general, .about]

	var id: String { rawValue }

	var title: String {
		switch self {
		case .general: return tr("General", "通用")
		case .notch: return tr("Notch", "刘海")
		case .face: return tr("Unlock", "解锁")
		case .movements: return tr("Movements", "动作")
		case .security: return tr("Security", "安全")
		case .attempts: return tr("Unlock Attempts", "解锁记录")
		case .apps: return tr("App Lock", "应用锁定")
		case .credits: return tr("Credits", "致谢")
		case .about: return tr("About", "关于")
		}
	}

	var symbol: String {
		switch self {
		case .general: return "gearshape"
		case .notch: return "macbook"
		case .face: return "faceid"
		case .movements: return "figure.run"
		case .security: return "lock.shield"
		case .attempts: return "clock.arrow.circlepath"
		case .apps: return "lock.app.dashed"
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
			return tr("How the panel under the notch looks", "刘海下方的面板外观")
		case .face:
			return tr(
				"Unlock your Mac by looking at it — and what that's allowed to do",
				"看一眼就能解锁 Mac，以及允许它做什么")
		case .movements:
			return tr(
				"What Gaze asks you to do to prove you're there",
				"Gaze 要求你做什么来证明你在场")
		case .security:
			return tr("Permissions, and how hard Gaze is to fool", "权限，以及 Gaze 有多难被欺骗")
		case .attempts:
			return tr(
				"Recent unlocks, and photos of people who couldn't unlock",
				"最近的解锁记录，以及未能解锁者的照片")
		case .apps:
			return tr("Apps that ask for your face before they open", "打开前需要验证面容的应用")
		case .credits:
			return tr("The people whose work this is built on", "这个应用所基于的各位作者的工作")
		case .about:
			return tr("What this app is, and what it isn't", "这个应用是什么，以及它不是什么")
		}
	}

	/// About sits apart from the panes you actually configure things in.
	var isPrecededBySeparator: Bool { self == .about }
}

struct SettingsView: View {

	/// The width of the settings column, matching System Settings' own detail measure.
	/// Wider than this and a row's label and its control stop reading as one row.
	private static let contentWidth: CGFloat = 620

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

	@Environment(\.openWindow) private var openWindow
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		let _ = pauseExpiryRevision
		Group {
			// A search replaces the panes while it is nonempty, rather than filtering
			// rows in the panes: the panes are per-subject groups, and a filtered
			// subset of rows would orphan controls from the footers that explain them.
			if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				detail
			} else {
				searchResults
			}
		}
			.searchable(text: $searchQuery, placement: .toolbar, prompt: tr("Find a setting", "查找设置"))
			// AppKit hands first focus to the first text field, which was the enrolled
			// face's name: opening Settings selected it, one keystroke from renaming.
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
				searchQuery = ""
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
			.onSubmit(of: .search) {
				if let first = SettingsSearchItem.results(for: searchQuery).first {
					selectSearchResult(first)
				}
			}
			// The pane switcher lives in the window's toolbar, which is where macOS puts
			// one. `.principal` centres it between the traffic lights and the trailing
			// edge — the same slot Finder's view switcher and Xcode's segmented controls
			// use — and AppKit owns the glass, the height and the scroll-edge behaviour.
		.toolbar {
			ToolbarItem(placement: .principal) {
				GazeSettingsPicker(selection: $pane)
					.fixedSize()
			}
			ToolbarItem(placement: .navigation) {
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
								Label(tr("Update available", "有可用更新"), systemImage: "square.and.arrow.down")
									.labelStyle(.iconOnly)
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
		// A floor, not a fixed size.
		//
		// The window was pinned at exactly 700×540 and non-resizable, which meant a user who
		// found the text small had no recourse, and a long string — a localised footer, a
		// camera driver's error message — had nowhere to go but the clip. System Settings
		// resizes; so does this now.
		//
		// `maxWidth: .infinity`, and it has to be — a `maxWidth: 920` here was a real bug.
		//
		// This view *is* the window's content, and `WindowGlass` is its background. Capping
		// the view's width did not cap the window's: dragging past 920 left the view at 920
		// inside a wider window, and the strips either side of it had no view in them at
		// all. `VibrantBackground` sets `window.isOpaque = false` so the material can sample
		// the desktop, so those strips were not merely unpainted, they were see-through —
		// the window's left and right edges became holes onto the wallpaper.
		//
		// The reasonable thing the cap was reaching for — that a 620pt column of settings
		// gains nothing from a 1400pt window — is a limit on the *window*, not on its
		// content. Until it is one, filling is correct: whatever size the window is, the
		// glass reaches its edges.
		.frame(
			minWidth: 660, idealWidth: 720, maxWidth: .infinity,
			minHeight: 480, idealHeight: 600, maxHeight: .infinity)
		// One sheet of glass, dense at the top and thinning as it falls.
		//
		// No divider between panes and no separate scrim on each: a hairline with two
		// different fills either side is what cut the window into a "web app with a
		// sidebar". On one unbroken sheet the chrome is just the edge of the glass — the way
		// the Siri panel and Spotlight treat theirs.
		.background {
			// No `WallpaperBackdrop` here any more.
			//
			// It drew its own copy of the desktop picture inside the window, scaled to the
			// window rather than to the screen — so the wallpaper indoors never lined up
			// with the wallpaper outdoors. Move the window and the picture inside it stayed
			// put; the highlight sweeping across your desktop stopped dead at the window's
			// edge and a different, unrelated gradient carried on inside. That mismatch is
			// what read as fake, and no amount of tuning the scrims above it could fix it,
			// because the thing being tuned was a painting of a wallpaper rather than the
			// wallpaper.
			//
			// A window is made of glass by sampling what is actually behind it, which is
			// `.behindWindow` blending and nothing else. It costs the wallpaper being
			// visible when the window sits over other windows — over a dark app the glass
			// goes dark — but that is what glass does, and it is what every system window
			// on macOS does.
			//
			// `keepsTitle` because the window has a title bar again: `WindowGlass` reaches
			// into the host `NSWindow` and hides it, which was correct while the switcher
			// was drawn in the content view, and would now take the toolbar down with it.
			WindowGlass(keepsTitle: true, extraTranslucent: settings.appTheme == .glass)
		}
		// Nil for "follow system", which is what following the system means — forcing a
		// scheme is the thing this setting exists to make optional.
		.preferredColorScheme(settings.appTheme.colorScheme)
		.environment(\.settingsGroupFill, settings.appTheme == .glass ? Theme.settingsGlassGroupFill : Theme.settingsGroupFill)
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

	private var detail: some View {
		ScrollViewReader { proxy in
			ScrollView {
			VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
				// No page header here any more.
				//
				// It was a 44pt tinted glyph, the pane's name, and a sentence describing it,
				// stacked above every pane. The name duplicated the toolbar segment that was
				// already lit to say the same word, and the glyph duplicated the symbol on
				// that segment — so two thirds of it restated the control the user had just
				// clicked. System Settings has no such header for the same reason.
				//
				// The sentence was the one part carrying information, and it has moved to
				// where it applies: a `footer` on the first group of each pane, which is
				// where macOS puts explanatory prose.
				switch pane {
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
					if lockout.isLockedOut { lockoutSection }
					hero.id("hero").modifier(searchDestination("hero"))
					if store.isEnrolled { manageSection }
					unlockSection.id("unlockSection").modifier(searchDestination("unlockSection"))
					UnlockAttemptsSection().id("unlockAttemptsSection").modifier(searchDestination("unlockAttemptsSection"))
				// Movements and the security checks share a tab: both decide how hard Gaze
				// is to fool. `movements` and `attempts` stay as `--settings-pane` aliases.
				case .security, .movements:
					movementsSection.id("movementsSection").modifier(searchDestination("movementsSection"))
					securitySection.id("securitySection").modifier(searchDestination("securitySection"))
					permissionsSection.id("permissionsSection").modifier(searchDestination("permissionsSection"))
				case .attempts:
					UnlockAttemptsSection().id("unlockAttemptsSection").modifier(searchDestination("unlockAttemptsSection"))
				// Its own pane, like Screen Time or Passwords in System Settings: a switch,
				// the list it governs, then its options. As a group at the bottom of Unlock
				// it was hard to find, and its list sat above its own heading.
				case .apps:
					appLockSection.id("appLockSection").modifier(searchDestination("appLockSection"))
					appLockListSection.id("appLockListSection").modifier(searchDestination("appLockListSection"))
					appLockOptionsSection.id("appLockOptionsSection").modifier(searchDestination("appLockOptionsSection"))
				case .general:
					// Updates first, so a waiting update is the first thing General shows.
					updatesSection.id("updatesSection").modifier(searchDestination("updatesSection"))
					behaviourSection.id("behaviourSection").modifier(searchDestination("behaviourSection"))
					appearanceSection.id("appearanceSection").modifier(searchDestination("appearanceSection"))
					onboardingSection.id("onboardingSection").modifier(searchDestination("onboardingSection"))
				case .notch:
					NotchSettingsSection(settings: settings).id("NotchSettingsSection").modifier(searchDestination("NotchSettingsSection"))
				case .credits:
					SettingsCreditsPane().id("creditsSection").modifier(searchDestination("creditsSection"))
				case .about:
					SettingsAboutPane(store: store, updates: updates).id("aboutSection").modifier(searchDestination("aboutSection"))
					DisclosureGroup {
						SettingsCreditsPane()
					} label: {
						Theme.disclosureLabel(tr("Credits & Acknowledgements", "致谢与鸣谢"))
					}
					.settingsDisclosureRow()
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
			// The toolbar owns the traffic-light clearance now, so this is just the gap
			// under the glass rather than a hand-measured dodge around the buttons.
			.padding(.top, 20)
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
			.padding(.top, 20)
			.padding(.bottom, 24)
		}
		.scrollIndicators(.never)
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

	/// The glyph, the state, and the two things you can do about it.
	private var hero: some View {
		SettingsSection {
			// Laid out sideways, not as a centred stack.
			//
			// Centred, the glyph and its two buttons left a column of empty card either
			// side and the pane opened on a mostly blank box. A status row reads as part of
			// the settings rather than as a splash screen.
			HStack(spacing: 14) {
				Image(nsImage: Self.appIcon)
					.resizable()
					.interpolation(.high)
					.frame(width: 42, height: 42)
					.accessibilityHidden(true)

				VStack(alignment: .leading, spacing: 3) {
					Text(heroTitle)
						.font(Typography.heroTitle)
						.foregroundStyle(Theme.label)
					Text(heroDetail)
						.font(Typography.detail)
						.foregroundStyle(Theme.secondaryLabel)
						.fixedSize(horizontal: false, vertical: true)
				}

				Spacer(minLength: 8)

				// Equal widths.
				//
				// Two right-aligned buttons whose labels differ in length — "Set Up Again"
				// over "Test Recognition" — left a ragged left edge between them. Matching
				// their widths is what makes them read as a pair.
				VStack(alignment: .trailing, spacing: 6) {
					if settings.isPaused {
						Button { settings.resume() } label: {
							Text(tr("Resume Gaze", "恢复 Gaze")).frame(maxWidth: .infinity)
						}
						.gazeButton(.primary, size: .large)
					}
					if store.isEnrolled, !cameraGranted {
						Button { revealSettingsSection("permissionsSection") } label: {
							Text(tr("Review Permissions", "检查权限")).frame(maxWidth: .infinity)
						}
						.gazeButton(.primary, size: .large)
					} else if store.isEnrolled, !settings.isPaused, PasswordReplaySafety.isEnabled,
						settings.unlockBackend != .none, readinessProblem != nil {
						Button {
							revealSettingsSection(accessibilityGranted ? "unlockSection" : "permissionsSection")
						} label: {
							Text(tr("Review Setup", "检查设置")).frame(maxWidth: .infinity)
						}
						.gazeButton(.primary, size: .large)
					} else if !store.isEnrolled {
						Button {
							SetupRequest.beginOnboarding()
							AppActivation.bringToFront()
							openWindow(id: "enrollment")
						} label: {
							Text(tr("Set Up Gaze", "设置 Gaze"))
								.frame(maxWidth: .infinity)
						}
						.gazeButton(.primary, size: .large)
						.disabled(!store.canAddFace)
						.help(
							store.canAddFace
								? tr("Add your face to unlock this Mac", "添加你的面容以解锁这台 Mac")
								: tr("Remove an enrolled face before adding another", "请先移除一个已录入的面容，再添加新的面容"))
					}

					if store.isEnrolled {
						Button {
							AppActivation.bringToFront()
							openWindow(id: "test")
						} label: {
							Text(tr("Test Recognition", "测试识别")).frame(maxWidth: .infinity)
						}
						.gazeButton(size: .large)
					}
				}
				.frame(width: 168)
			}
			.padding(.horizontal, Theme.rowInset)
			.padding(.vertical, 14)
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
		if !store.isEnrolled { return tr("Add your face to get started.", "添加你的面容即可开始。") }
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
	/// be several now. The footer is the important part: every face here opens
	/// *this* account with *this* password, so a second face is not a second user —
	/// it is giving somebody your login. That has to be said where faces are added,
	/// not buried in a document nobody opens.
	private var manageSection: some View {
		VStack(alignment: .leading, spacing: 8) {
			Text(
				store.faces.count == 1
					? tr("Enrolled face", "已录入的面容")
					: tr("Enrolled faces", "已录入的面容"))
				.font(Typography.groupTitle)
				.foregroundStyle(Theme.secondaryLabel)
				.padding(.horizontal, 4)
			if !store.faces.isEmpty, !store.anyEnabled {
				Text(FaceEnrollmentStore.allFacesOffMessage)
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
					.fixedSize(horizontal: false, vertical: true)
					.padding(.horizontal, 4)
			}
			// Tiles in a row, the way Touch ID & Password lists fingerprints.
			//
			// Apple has already answered this exact question — several enrolments of
			// the same biometric, each named, added and removed — and the answer is
			// not a list of rows. A tile is the size of the thing it represents, the
			// name sits under it where a name belongs, and adding one is a tile in the
			// same row rather than a button somewhere else in the pane.
			HStack(alignment: .top, spacing: 12) {
				ForEach(store.faces) { face in
					// Touched so the tile redraws when a picture is chosen.
					//
					// Portraits live on disk rather than on `face`, and `portrait(for:)` is
					// a method, so calling it observes nothing — without this read the tile
					// would keep its initials until something else invalidated the body.
					// It was written as `portraitRevision >= 0 ? … : nil`, which did perform
					// the read but is unsigned and therefore always true, leaving a dead
					// branch the compiler rightly complained about.
					let _ = store.portraitRevision
					FaceTile(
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
						})
				}

				if store.canAddFace {
					AddFaceTile {
						SetupRequest.begin()
						AppActivation.bringToFront()
						openWindow(id: "enrollment")
					}
				}

				Spacer(minLength: 0)
			}
			.frame(maxWidth: .infinity)
			.padding(.horizontal, Theme.rowInset)
			.padding(.vertical, 8)
			if !manageFooter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				Text(manageFooter)
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
					.fixedSize(horizontal: false, vertical: true)
					.padding(.horizontal, 4)
			}
		}
	}

	private var manageFooter: String {
		var lines: [String] = []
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
					? tr("Off — your Mac stays locked", "关闭 — 你的 Mac 会保持锁定")
					: settings.unlockBackend == .keystroke
						? tr("Use face recognition on the lock screen", "在锁屏上使用面容识别")
						: tr("Off — your Mac stays locked", "关闭 — 你的 Mac 会保持锁定"),
				portrait: GazeBrand.toolbarIcon(dark: (settings.appTheme.colorScheme ?? colorScheme) == .dark),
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
		SettingToggle(
			title: tr("Light up the screen when it’s dark", "在暗处点亮屏幕"),
			detail: tr("Turns up the brightness so the camera can see you", "提高屏幕亮度，让相机能看清你"),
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
			SettingsStepSlider(title: tr("Detection distance", "检测距离"),
				values: DetectionDistance.allCases,
				selection: $settings.detectionDistance,
				label: \.title)
		}

			if let problem = readinessProblem, PasswordReplaySafety.isEnabled || settings.unlockBackend == .authPlugin {
				RowDivider(inset: 0)
				StatusLine(kind: problem.kind, message: problem.message)
			}
		}
	}

	// MARK: - App Lock

	/// Apps that need your face to open, modelled on iOS 18's "Require Face ID".
	private var appLockSection: some View {
		SettingsSection(
			footer: tr(
				"App Lock keeps apps private from people using your Mac. It doesn’t encrypt them. Turning it off or removing an app asks for Touch ID or your password.",
				"应用锁定可防止使用你这台 Mac 的其他人查看这些应用，但它不会加密它们。关闭应用锁定或移除应用时，需要 Touch ID 或你的密码。")) {
			// The same header card the Unlock pane opens with: Gaze's icon, where things
			// stand in one line, and the one control that matters.
			HStack(spacing: 14) {
				Image(nsImage: Self.appIcon)
					.resizable()
					.interpolation(.high)
					.frame(width: 42, height: 42)
					.overlay(alignment: .bottomTrailing) {
						Image(systemName: "lock.fill")
							.font(.system(size: 10, weight: .bold))
							.foregroundStyle(.white)
							.frame(width: 20, height: 20)
							.background(Circle().fill(appLockEnabled ? Color.accentColor : Theme.grey))
							.overlay(Circle().strokeBorder(.black.opacity(0.25), lineWidth: 0.5))
							.offset(x: 4, y: 4)
					}
					.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: 3) {
					Text(
						appLockEnabled
							? tr("App Lock is on", "应用锁定已开启")
							: tr("App Lock is off", "应用锁定已关闭"))
						.font(Typography.heroTitle)
						.foregroundStyle(Theme.label)
						.contentTransition(.opacity)
					Text(appLockSummary)
						.font(Typography.detail)
						.foregroundStyle(Theme.secondaryLabel)
						.fixedSize(horizontal: false, vertical: true)
				}
				Spacer(minLength: 8)
				Toggle(tr("App Lock", "应用锁定"), isOn: Binding(get: { appLockEnabled },
					set: { newValue in
						// Turning it on only adds protection; turning it off asks first.
						guard !newValue else { setAppLockEnabled(true); return }
						Task {
							guard await BiometricGate.require(.changeAppLock) else { return }
							setAppLockEnabled(false)
						}
					}))
					.toggleStyle(.switch)
					.labelsHidden()
					.accessibilityLabel(tr("App Lock", "应用锁定"))
			}
			.padding(.horizontal, Theme.rowInset)
			.padding(.vertical, 16)
			.animation(reduceMotion ? nil : .smooth(duration: 0.3), value: appLockEnabled)
		}
	}

	private func setAppLockEnabled(_ enabled: Bool) {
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
		return candidates.filter { id in
			!lockedApps.contains(id) && NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
		}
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
			return tr("Turn on to have apps ask for your face before they open", "开启后，应用会在打开前要求验证你的面容")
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

	/// The locked apps, as a list with its own heading and one way to add to it.
	private var appLockListSection: some View {
		SettingsSection(title: tr("Locked Apps", "已锁定的应用")) {
			if lockedApps.isEmpty {
				VStack(spacing: 10) {
					Image(systemName: "lock.app.dashed")
						.font(.system(size: 30, weight: .light))
						.foregroundStyle(Theme.secondaryLabel)
						.accessibilityHidden(true)
					Text(tr("No locked apps", "没有已锁定的应用"))
						.font(.system(size: 15, weight: .semibold))
						.foregroundStyle(Theme.label)
					Text(
						tr(
							"Add an app, like Messages or Photos, to ask for your face before it opens.",
							"添加一个应用（例如“信息”或“照片”），让它在打开前要求验证你的面容。")
					)
						.font(Typography.detail)
						.foregroundStyle(Theme.secondaryLabel)
						.multilineTextAlignment(.center)
						.frame(maxWidth: 320)
					Button(tr("Add App…", "添加应用…")) { addLockedApp() }
						.gazeButton()
						.padding(.top, 4)
						.accessibilityLabel(tr("Add an app to lock", "添加要锁定的应用"))
				}
				.frame(maxWidth: .infinity)
				.padding(.vertical, 22)
			} else {
				ForEach(Array(lockedApps.enumerated()), id: \.element) { index, bundleID in
					if index > 0 { RowDivider() }
					TrackpadSwipeToRemove(onRemove: { removeLockedApp(bundleID) }) {
						SettingRow(title: Self.appName(for: bundleID), portrait: Self.appIcon(for: bundleID)) {
							Button {
								removeLockedApp(bundleID)
							} label: {
								Label(tr("Remove", "移除"), systemImage: "minus.circle.fill")
									.labelStyle(.iconOnly)
									.font(.system(size: 16))
									.foregroundStyle(Theme.secondaryLabel)
									.contentShape(Circle())
							}
							.buttonStyle(.plain)
							.help(
								tr(
									"Remove \(Self.appName(for: bundleID))",
									"移除 \(Self.appName(for: bundleID))"))
							.accessibilityLabel(
								tr(
									"Remove \(Self.appName(for: bundleID))",
									"移除 \(Self.appName(for: bundleID))"))
						}
					}
					.contextMenu {
						Button(
							tr(
								"Remove \(Self.appName(for: bundleID))",
								"移除 \(Self.appName(for: bundleID))"),
							role: .destructive
						) { removeLockedApp(bundleID) }
					}
				}
				RowDivider()
				Button { addLockedApp() } label: {
					Label(tr("Add App…", "添加应用…"), systemImage: "plus")
						.font(.body)
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(.horizontal, Theme.rowInset)
						.padding(.vertical, 12)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.foregroundStyle(Color.accentColor)
				.accessibilityLabel(tr("Add an app to lock", "添加要锁定的应用"))
			}
			appLockSuggestions
		}
		.disabled(!appLockEnabled)
		.opacity(appLockEnabled ? 1 : 0.5)
	}

	/// One click to lock the apps people most often want private.
	@ViewBuilder private var appLockSuggestions: some View {
		if !suggestedApps.isEmpty {
			RowDivider(inset: 0)
			VStack(alignment: .leading, spacing: 10) {
				Text(tr("Suggested", "推荐"))
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
				HStack(spacing: 8) {
					ForEach(suggestedApps, id: \.self) { bundleID in
						Button { lockSuggestedApp(bundleID) } label: {
							HStack(spacing: 6) {
								if let icon = Self.appIcon(for: bundleID) {
									Image(nsImage: icon).resizable().interpolation(.high).frame(width: 18, height: 18)
								}
								Text(Self.appName(for: bundleID)).font(.system(size: 12, weight: .medium))
								Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
									.foregroundStyle(Theme.secondaryLabel)
							}
							.padding(.leading, 6).padding(.trailing, 10).frame(height: 28)
							.background(Capsule().fill(Theme.surfaceRaised))
							.contentShape(Capsule())
						}
						.buttonStyle(.plain)
						.help(tr("Lock \(Self.appName(for: bundleID))", "锁定 \(Self.appName(for: bundleID))"))
						.accessibilityLabel(
							tr("Lock \(Self.appName(for: bundleID))", "锁定 \(Self.appName(for: bundleID))"))
					}
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(.horizontal, Theme.rowInset)
			.padding(.vertical, 12)
		}
	}

	private var appLockOptionsSection: some View {
		SettingsSection(title: tr("Options", "选项")) {
			SettingRow(title: tr("Lock again", "再次锁定"), symbol: "timer") {
				SettingsChoiceMenu(title: tr("Lock again", "再次锁定"),
					valueLabel: Self.relockTitle(for: relockPolicy),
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
								guard await BiometricGate.require(.changeAppLock) else { return }
								apply()
							}
						})) {
					ForEach(AppLockRelockPolicy.allCases, id: \.self) { policy in
						Text(Self.relockTitle(for: policy)).tag(policy)
					}
				}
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
		}
		.disabled(!appLockEnabled)
		.opacity(appLockEnabled ? 1 : 0.5)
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
			guard await BiometricGate.require(.changeAppLock) else { return }
			appLock.remove(bundleID)
			withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
				lockedApps = appLock.lockedBundleIDs.sorted()
			}
		}
	}

	private static func appName(for bundleID: String) -> String {
		guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
		let stripped = (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
		return stripped.isEmpty ? bundleID : stripped
	}

	private static func appIcon(for bundleID: String) -> NSImage? {
		guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
		return NSWorkspace.shared.icon(forFile: url.path)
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
				HStack(spacing: 6) {
					Label(tr("Stored", "已存储"), systemImage: "checkmark.circle.fill")
						.font(.system(.callout, weight: .medium))
						.foregroundStyle(Theme.faceID)
					Button(tr("Change", "更改")) { openSetup(at: .password) }
						.gazeButton()
						.fixedSize()
					Button(tr("Revoke", "撤销"), role: .destructive) { revokePassword() }
						.gazeButton()
						.fixedSize()
				}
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
					? tr("Encrypted with a key from this Mac's Secure Enclave", "使用这台 Mac 安全隔区中的密钥加密")
					: tr("Checked against your account before it's stored", "存储前会与你的账户进行核对"),
				symbol: "key.fill"
			) {
				HStack(spacing: 6) {
					// Once it's stored there's nothing to type — the field goes away and a
					// Revoke replaces Store. Leaving an editable field sitting there after
					// the password is saved was the confusing part (Jis' note): it looked
					// unsaved. Revoke clears it and brings the field back.
					if hasStoredPassword {
						Label(tr("Stored", "已存储"), systemImage: "checkmark.circle.fill")
							.font(.system(.callout, weight: .medium))
							.foregroundStyle(Theme.faceID)
						// Change, not just Revoke.
						//
						// Revoke was the only way to a stored password, so changing one meant
						// deleting it first and typing the new one into a settings row with no
						// verification screen around it — and leaving the Mac with no stored
						// password in between. This opens the setup screen built for the job,
						// which checks the password against the account before saving it.
						Button(tr("Change", "更改")) { openSetup(at: .password) }
							.gazeButton()
							.fixedSize()
						Button(tr("Revoke", "撤销"), role: .destructive) { revokePassword() }
							.gazeButton()
							.fixedSize()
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
								"It is not hashed. The app has to reproduce your exact password in order to type it, so it keeps something it can decrypt — and anything running as your user account could decrypt it too. Your face decides when it gets typed; it isn't part of the encryption.",
								"它没有经过哈希处理。应用必须还原出你的完整密码才能代为输入，因此它保存的是可以解密的内容 — 以你的用户账户身份运行的任何程序同样可以解密它。你的面容只决定何时输入，并不参与加密。")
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
					? tr("Allowed", "已允许") : tr("Not allowed — Gaze can't see you", "未允许 — Gaze 看不到你"),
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
				detail: inputMonitoringGranted
					? tr("Allowed. Press Space on the lock screen to try again.", "已允许。在锁屏上按空格键即可重试。")
					: tr("Optional. Lets you press Space on the lock screen to try again.", "可选。让你可以在锁屏上按空格键重试。"),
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
					title: tr("Movements to unlock this Mac", "解锁这台 Mac 所需的动作"),
					detail: tr("Two is recommended. One is quicker.", "推荐两个。一个更快。"),
					symbol: "figure.walk.motion"
				) {
					SettingsStepSlider(title: tr("Movements to unlock this Mac", "解锁这台 Mac 所需的动作"),
						values: Preferences.UnlockMovementCount.allCases,
						selection: $settings.unlockMovementCount,
						label: \.shortTitle)
				}
				if settings.unlockMovementCount != .none {
					RowDivider()
					// The choices sit on their own line under the title, lined up with the
					// row text: five of them beside a title crowded both.
					VStack(alignment: .leading, spacing: 0) {
						SettingRow(title: tr("Movements Gaze can ask for", "Gaze 可以要求的动作"),
							detail: tr("Picked at random each time", "每次随机选取"),
							symbol: "shuffle"
						) { EmptyView() }
						MovementChoices(disabled: $settings.disabledMovements)
							.padding(.leading, Theme.rowInset + 26 + 12)
							.padding(.bottom, 14)
					}
				}
				RowDivider()
				SettingRow(title: tr("Unlock on first match", "首次匹配即解锁"),
					detail: tr("Skip the short steady look. Choose for each movement setting.", "跳过短暂的稳定注视。可为每个动作设置单独选择。"),
					symbol: "bolt"
				) {
					InstantUnlockChoices(settings: settings)
				}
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
				title: tr("Recognition sensitivity", "识别灵敏度"),
				detail: tr("Relaxed helps in dim rooms. Strict is harder to fool.", "宽松在昏暗环境中更有帮助。严格更难被欺骗。"),
				symbol: "slider.horizontal.3"
			) {
				SettingsStepSlider(title: tr("Recognition sensitivity", "识别灵敏度"),
					values: Preferences.RecognitionSensitivity.allCases,
					selection: $settings.recognitionSensitivity,
					label: \.shortTitle)
			}
		}
	}

	private var securitySection: some View {
		SettingsSection(title: tr("Security checks", "安全检查"), footer: securityFooter,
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


			RowDivider()
			SettingRow(
				title: tr("Lock when I walk away", "当我离开时锁定"),
				detail: tr("Checks for absence after 20 seconds without input", "在 20 秒无输入后检查你是否不在"),
				symbol: "figure.walk.departure"
			) {
				HStack(spacing: 8) {
					InfoButton(title: tr("How walk-away lock checks", "离开锁定如何检查")) {
						Text(
							tr(
								"Opens the camera briefly after 20 seconds without keyboard or pointer input. Any face found counts as someone there, and the check ends.",
								"在键盘或指针输入停止 20 秒后短暂打开相机。只要发现任何面容，就视为有人在，检查随即结束。")
						)
						Text(
							tr(
								"While input stays idle, it checks again no more often than every 30 seconds. Any input restarts the 20-second wait.",
								"在输入持续空闲时，最多每 30 秒再检查一次。任何输入都会重新开始 20 秒的等待。")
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
						.accessibilityHint(tr("Checks for absence after 20 seconds without input", "在 20 秒无输入后检查你是否不在"))
						.toggleStyle(.switch)
						.controlSize(.small)
						.tint(Theme.accent)
				}
			}
			if settings.walkAwayLock && walkAwayNeedsAttention {
				RowDivider(inset: 0)
				walkAwayNotice
			}

		if BiometricGate.isAvailable {
			RowDivider()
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
		}

			RowDivider()
			SettingToggle(
				title: tr("Approve admin prompts with your face", "用面容批准管理员提示"),
				detail: tr(
					"When macOS asks for your password to make a change, Gaze fills it in after a face check.\nNodding gives that app full control of your Mac. Gaze never fills prompts for scripts or Terminal.",
					"当 macOS 要求输入密码以进行更改时，Gaze 会在面容验证后代为填入。\n点头即表示授予该应用对这台 Mac 的完全控制权。Gaze 从不为脚本或终端填入提示。"),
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
					? tr("In Terminal, Gaze shows the command and asks you to nod.", "在终端中，Gaze 会显示该命令并请你点头确认。")
					: tr("In Terminal, Gaze shows the command and asks you to nod. Needs your password once to install.", "在终端中，Gaze 会显示该命令并请你点头确认。安装时需要输入一次你的密码。"),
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

	// MARK: - Behaviour

	private var behaviourSection: some View {
		SettingsSection(title: tr("This Mac", "这台 Mac"),
			footer: behaviourFooter,
			info: behaviourFooter) {
			SettingRow(
				title: tr("Language", "语言"),
				detail: tr("Switches the whole interface immediately.", "立即切换整个界面语言。"),
				symbol: "globe"
			) {
				Picker("", selection: Binding(
					get: { localization.language },
					set: { localization.language = $0 })) {
					ForEach(AppLanguage.allCases) { language in
						Text(language.title).tag(language)
					}
				}
				.labelsHidden()
				.pickerStyle(.menu)
				.fixedSize()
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
				title: tr("Share status with other apps", "与其他应用共享状态"),
				detail: tr(
					"Lets apps like DynamicLake show when Gaze is scanning or unlocking. Never shares your face or password.",
					"允许 DynamicLake 等应用显示 Gaze 正在扫描或解锁。绝不会共享你的面容或密码。"),
				symbol: "dot.radiowaves.left.and.right",
				isOn: $settings.broadcastStatus)

			RowDivider()
			SettingToggle(
				title: "Show in Atoll",
				detail: "Shows scanning, movement prompts and unlocks in Atoll’s notch. Atoll asks you to allow Gaze the first time.",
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

	/// Only the caveats. Rows that work as expected need no sentence explaining that they do.
	///
	/// Nil rather than empty when there is nothing to say — an empty footer still reserved
	/// its leading and its line height, which left an unexplained gap under the group.
	private var securityFooter: String? {
		var notes: [String] = []
		if !SpoofDetector.isAvailable {
			notes.append(
				tr(
					"The anti-spoof model is missing, so Gaze won't unlock this Mac. Reinstall Gaze to restore it.",
					"缺少防欺骗模型，因此 Gaze 不会解锁这台 Mac。请重新安装 Gaze 以恢复该模型。"))
		}
		if !BiometricGate.isAvailable { notes.append(tr("This Mac has no Touch ID sensor.", "这台 Mac 没有 Touch ID 传感器。")) }
		return notes.isEmpty ? nil : notes.joined(separator: " ")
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
			title: tr("Appearance", "外观"),
			info: settings.appTheme == .glass
				? tr(
					"Semi Liquid Glass uses a dark, translucent surface. Onboarding follows this appearance too. The notch has its own style in Notch settings.",
					"半透明 Liquid Glass 使用深色的半透明表面。引导流程也遵循此外观。刘海的样式在刘海设置中单独配置。")
				: tr(
					"Applies to Settings and onboarding. The recognition test keeps a neutral camera surround. The notch has its own style in Notch settings.",
					"适用于设置和引导流程。识别测试保留中性的相机取景边框。刘海的样式在刘海设置中单独配置。")
		) {
			VStack(alignment: .leading, spacing: 12) {
				Text(tr("Theme", "主题")).font(Typography.row).foregroundStyle(Theme.label)
				ThemePreviewPicker(selection: $settings.appTheme)
			}
			.padding(.horizontal, Theme.rowInset)
			.padding(.vertical, 14)
		}
	}

	// MARK: - Updates

	private var updatesSection: some View {
		SettingsSection(
			title: tr("Updates", "更新"),
			footer: tr("Gaze installs the update and restarts. Your faces and settings stay.", "Gaze 会安装更新并重新启动。你的面容和设置都会保留。")
		) {
			SettingRow(
				title: releaseRowTitle,
				detail: releaseRowDetail,
				symbol: "arrow.trianglehead.2.clockwise"
			) {
				HStack(spacing: 8) {
					switch releases.installer.state {
					// Progress lives in the release card, in place of its Install button.
					case .downloading, .installing:
						EmptyView()
					default:
						// An installable update is installed from the release card below; the
						// row only keeps Download as the fallback when installing failed.
						if isInstallOffered {
							if case .failed = releases.installer.state {
								Button(releaseButtonTitle) { releaseAction() }
									.gazeButton()
									.disabled(releases.state == .checking)
							} else {
								// A newer build may have shipped since this one was found.
								Button(releases.isRechecking ? tr("Checking…", "正在检查…") : tr("Check Again", "重新检查")) {
									Task { await releases.check() }
								}
								.gazeButton()
								.disabled(releases.isRechecking)
							}
						} else {
							Button(releaseButtonTitle) { releaseAction() }
								.gazeButton()
								.disabled(releases.state == .checking)
						}
					}
				}
			}

			if case .available(let release) = releases.state,
				!release.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			{
				RowDivider(inset: 0)
				releaseCard(release)
			}
		}
	}

	/// The release as it reads on GitHub: title, summary, one Install button where the
	/// download button would be, then the pictures and notes.
	private func releaseCard(_ release: ReleaseUpdateChecker.Release) -> some View {
		VStack(spacing: 14) {
			VStack(spacing: 4) {
				// The app icon heads the card, as it heads the release on GitHub.
				Image(nsImage: NSApplication.shared.applicationIconImage ?? NSImage())
					.resizable()
					.interpolation(.high)
					.frame(width: 72, height: 72)
					.accessibilityHidden(true)
					.padding(.bottom, 6)
				Text("Gaze \(release.tag.hasPrefix("v") ? String(release.tag.dropFirst()) : release.tag)")
					.font(.title2.weight(.bold))
					.foregroundStyle(Theme.label)
				if !release.name.isEmpty, release.name != "Gaze \(release.tag.dropFirst())" {
					Text(release.name)
						.font(Typography.detail)
						.foregroundStyle(Theme.secondaryLabel)
				}
			}
			if isInstallOffered {
				ZStack {
					if isInstallerBusy {
						installProgressBar
							.transition(.opacity.combined(with: .scale(scale: 0.96)))
					} else {
						InstallMorphLabel(isEnabled: canInstall) { releases.install() }
						.transition(.opacity.combined(with: .scale(scale: 0.96)))
					}
				}
				.frame(height: 36)
				.animation(reduceMotion ? nil : .smooth(duration: 0.35), value: isInstallerBusy)
			}
			ReleaseNotesView(markdown: release.notes)
				.frame(maxWidth: .infinity, alignment: .leading)
				.fixedSize(horizontal: false, vertical: true)
				.textSelection(.enabled)
		}
		.frame(maxWidth: .infinity)
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 18)
	}

	/// Where the Install button was: a bar with the percentage beside it, then an
	/// indeterminate bar while the new version is checked and swapped in.
	private var installProgressBar: some View {
		HStack(spacing: 10) {
			if case .downloading(let fraction) = releases.installer.state, fraction < 0.99 {
				ProgressView(value: fraction)
					.progressViewStyle(.linear)
					.animation(reduceMotion ? nil : .smooth(duration: 0.25), value: fraction)
				Text("\(Int((fraction * 100).rounded()))%")
					.font(Typography.detail.monospacedDigit())
					.foregroundStyle(Theme.secondaryLabel)
					.frame(width: 40, alignment: .trailing)
					.contentTransition(.numericText())
			} else {
				ProgressView()
					.progressViewStyle(.linear)
				Text(tr("Installing…", "正在安装…"))
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
					.fixedSize()
			}
		}
		.frame(width: 260)
	}

	private var installerBusyLabel: String {
		if case .downloading(let fraction) = releases.installer.state, fraction < 0.99 {
			return tr("Downloading…", "正在下载…")
		}
		return tr("Installing…", "正在安装…")
	}

	private var releaseRowTitle: String {
		tr("Version \(updates.currentVersion)", "版本 \(updates.currentVersion)")
	}

	private var releaseRowDetail: String? {
		switch releases.state {
		case .idle: return tr("Check gazeunlock.com for a new build.", "到 gazeunlock.com 检查是否有新版本。")
		case .checking: return tr("Checking gazeunlock.com…", "正在检查 gazeunlock.com…")
		case .upToDate: return tr("Gaze is up to date", "Gaze 已是最新版本")
		case .available(let release):
			if case .failed(let message) = releases.installer.state { return message }
			// The tag names the build; the release's own title, when it has one
			// worth showing, says what changed.
			let version = release.tag.hasPrefix("v") ? String(release.tag.dropFirst()) : release.tag
			return release.name.isEmpty || release.name == "Gaze \(version)"
				? tr("Gaze \(version) is available.", "Gaze \(version) 已可用。")
				: tr("Gaze \(version) is available — \(release.name)", "Gaze \(version) 已可用 — \(release.name)")
		// Concise on purpose: the raw HTTP status stays in the log, not on screen.
		case .failed: return tr("Couldn’t check for updates. Try again.", "无法检查更新。请重试。")
		}
	}

	private var releaseButtonTitle: String {
		switch releases.state {
		case .available(let release):
			return release.downloadURL != nil ? tr("Download", "下载") : tr("View Release", "查看发布说明")
		case .checking: return tr("Checking…", "正在检查…")
		case .failed: return tr("Retry", "重试")
		default: return tr("Check for Updates", "检查更新")
		}
	}

	private func releaseAction() {
		if case .available = releases.state {
			releases.openDownload()
		} else {
			Task { await releases.check() }
		}
	}

	private var isInstallOffered: Bool {
		guard case .available(let release) = releases.state else { return false }
		return release.downloadURL != nil
	}

	private var canInstall: Bool {
		switch releases.installer.state {
		case .idle, .failed: return releases.state != .checking
		case .downloading, .installing: return false
		}
	}

	private var installButtonTitle: String {
		tr("Install Update", "安装更新")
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
				title: tr("Who helped", "帮助过的人"),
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
					detail: tr("The Space-to-retry approach, from Glance (MIT)", "来自 Glance（MIT）的空格键重试方案"),
					symbol: "keyboard",
					link: "https://github.com/jonnyoo/glance",
					linkName: tr("Glance on GitHub", "Glance 的 GitHub 主页"),
					app: .init(
						name: "Glance", what: nil,
						icon: "app-glance", href: "https://github.com/jonnyoo/glance"))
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

	/// One credited person, and their app underneath them if they have one.
	///
	/// The person is the credit; the app is a fact about the person. Flattening the two into
	/// one row — "cshariq — Sapphire — the recognition model…" — made the app read as the
	/// thing being thanked, which is how DanFQ ended up credited as *Atoll* for work he did
	/// himself. Two rows keep the distinction the site's data already draws: a `name` is
	/// always someone, an `app` is always a product.
	///
	/// Indented and quieter than the person above it, because it is a note attached to that
	/// row rather than a sibling of it.
	private func creditRow(
		name: String, detail: String, symbol: String,
		link: String?, linkName: String?, app: CreditApp?
	) -> some View {
		VStack(spacing: 0) {
			SettingRow(title: name, detail: detail, symbol: symbol, portrait: creditPortrait(name)) {
				if let link, let linkName {
					linkGlyph(linkName) { Self.open(link) }
				}
			}

			if let app {
				HStack(spacing: 10) {
					if let icon = creditPortrait(app.icon) {
						Image(nsImage: icon)
							.resizable()
							.interpolation(.high)
							.aspectRatio(contentMode: .fill)
							.frame(width: 20, height: 20)
							.clipShape(.rect(cornerRadius: 5, style: .continuous))
							.accessibilityHidden(true)
					}

					VStack(alignment: .leading, spacing: 0) {
						// Labelled, so the row cannot be misread as a second person.
						Text(tr("\(app.name) — app", "\(app.name) — 应用"))
							.font(Typography.detail)
							.foregroundStyle(Theme.label)
						if let what = app.what {
							Text(what)
								.font(Typography.detail)
								.foregroundStyle(Theme.tertiaryLabel)
						}
					}

					Spacer(minLength: 8)
					linkGlyph(app.name) { Self.open(app.href) }
				}
				// Indented past the portrait column above, so it hangs off the person.
				.padding(.leading, Theme.rowInset + 26 + 12)
				.padding(.trailing, Theme.rowInset)
				.padding(.bottom, 11)
			}
		}
	}

	/// The one link control this pane uses, so every row's is the same width.
	private func linkGlyph(_ name: String, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Image(systemName: "arrow.up.forward")
		}
		.gazeButton(.standard, size: .small)
		.help(tr("Open \(name)", "打开 \(name)"))
		.accessibilityLabel(tr("Open \(name)", "打开 \(name)"))
	}

	private static func open(_ address: String) {
		guard let url = URL(string: address) else { return }
		NSWorkspace.shared.open(url)
	}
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

	var body: some View {
		VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
			// No second identity block.
			//
			// This pane used to open with a centred glyph, the app's name and its version in
			// a card of its own — directly beneath a header carrying the same glyph and the
			// same name. Two of them stacked, and the card was mostly empty space. The facts
			// are facts; they belong in rows.
			SettingsSection(title: tr("This app", "这个应用")) {
				SettingRow(title: tr("Version", "版本")) {
					Text(updates.currentVersion)
						.font(Typography.control)
						.foregroundStyle(Theme.secondaryLabel)
				}
				RowDivider(inset: Theme.rowInset)
				SettingRow(title: tr("Recognition model", "识别模型")) {
					Text(tr("ArcFace, on this Mac", "ArcFace，在这台 Mac 上运行"))
						.font(Typography.control)
						.foregroundStyle(Theme.secondaryLabel)
				}
				RowDivider(inset: Theme.rowInset)
				SettingRow(
					title: tr("Diagnostics", "诊断"),
					detail: tr(
						"Saves a report to your Desktop to send when something isn’t working. It never includes your password or photos.",
						"将一份报告保存到你的桌面，以便在出现问题时发送。报告绝不会包含你的密码或照片。")
				) {
					Button(savingDiagnostics ? tr("Saving…", "正在保存…") : tr("Save Diagnostics", "保存诊断")) {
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

			// Where to go next.
			//
			// This pane had two read-only rows and a paragraph, and every route out of the
			// app — the site, the release notes for the version named directly above, the
			// savedApp to report that something is broken — existed only in a README. An About
			// pane is exactly where somebody looks for those, and "Gaze isn't working" with
			// nowhere in the app to say so is how a bug becomes a person quietly giving up.
			SettingsSection(
				title: tr("Gaze on the web", "Gaze 的网页"),
				footer: tr("Release notes list what changed in each version, including this one.", "发布说明列出了每个版本（包括这一版）的改动。")
			) {
				linkRow(
					title: tr("Website", "网站"),
					detail: "gazeunlock.com",
					symbol: "safari",
					url: "https://gazeunlock.com")
				RowDivider(inset: 0)
				linkRow(
					title: tr("Release notes", "发布说明"),
					detail: tr("What changed, version by version", "逐个版本的改动内容"),
					symbol: "list.bullet.rectangle",
					url: "https://gazeunlock.com/releases")
				RowDivider(inset: 0)
				// The Discord, not the issue tracker: the repository is private until launch,
				// and a support link that lands on a 404 is worse than none.
				linkRow(
					title: tr("Report a problem", "报告问题"),
					detail: tr("Ask in the Discord", "在 Discord 中提问"),
					symbol: "exclamationmark.bubble",
					url: "https://discord.gg/BFgKT5YJH")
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
			VStack(alignment: .leading, spacing: 6) {
				// Headed by what this *is*, not by whose trademark it is not.
				//
				// It read "Not Apple's Face ID", which made a registered mark the largest
				// words in the pane and defined the app by a comparison to something it was
				// never trying to be. Leading with the plain description is both more useful
				// to a reader and a smaller target: the honest sentence is "a facial
				// recognition app for Mac", and the Face ID paragraph stays because the
				// difference is worth knowing — as the second thing said, not the first.
				Text(tr("What this is", "这是什么"))
					.font(Typography.groupTitle)
					.foregroundStyle(Theme.label)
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
			.padding(.horizontal, 4)

		}
	}

	/// A row whose whole job is to open a link.
	///
	/// Same shape as the credits rows: one glyph button per row rather than the destination's
	/// name on a capsule, so three of them stack without three different widths.
	private func linkRow(
		title: String, detail: String, symbol: String, url: String
	) -> some View {
		SettingRow(title: title, detail: detail, symbol: symbol) {
			Button {
				guard let link = URL(string: url) else { return }
				NSWorkspace.shared.open(link)
			} label: {
				Image(systemName: "arrow.up.forward")
			}
			.gazeButton(.standard, size: .small)
			.help(tr("Open \(title)", "打开 \(title)"))
			.accessibilityLabel(tr("Open \(title)", "打开 \(title)"))
		}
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

/// One enrolled face, as a tile.
///
/// Modelled on the fingerprint tiles in Touch ID & Password: the glyph is the
/// object, the name is under it and editable in savedApp, and removal appears on
/// approach rather than sitting there as a permanent invitation to destroy
/// something.
private struct FaceTile: View {

	let face: FaceEnrollment
	/// The picture somebody chose for this person, if they chose one.
	var portrait: NSImage?
	/// Whether this face can unlock. Reads through to the store so the switch
	/// settles back when enabling is cancelled at the confirmation prompt.
	var isEnabled: Binding<Bool>
	var rename: (String) -> Void
	var setPortrait: (NSImage?) -> Void
	var remove: () -> Void

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovering = false
	/// Keep actions in the focus/accessibility tree even before the pointer arrives.
	@FocusState private var portraitFocused: Bool
	@FocusState private var removeFocused: Bool
	/// The name being typed, committed on Return or when focus leaves.
	///
	/// Bound straight through, every keystroke rewrote the vault and re-encrypted
	/// the whole record — and deleting the last character wrote an empty name that
	/// the store then rejected, so the field could not be cleared to retype.
	@State private var draft: String
	@FocusState private var isEditing: Bool

	init(
		face: FaceEnrollment,
		portrait: NSImage?,
		isEnabled: Binding<Bool>,
		rename: @escaping (String) -> Void,
		setPortrait: @escaping (NSImage?) -> Void,
		remove: @escaping () -> Void
	) {
		self.face = face
		self.portrait = portrait
		self.isEnabled = isEnabled
		self.rename = rename
		self.setPortrait = setPortrait
		self.remove = remove
		_draft = State(initialValue: face.name)
	}

	var body: some View {
		VStack(spacing: 6) {
			ZStack(alignment: .topTrailing) {
				// A circle with initials in it — the way macOS draws a person.
				//
				// This was a green squircle with the app's own eye glyph in it, and it was
				// wrong twice over.
				//
				// Wrong shape: every savedApp macOS shows a *person* — Users & Groups, the
				// login window, Contacts, Photos' People album — shows a circle. A rounded
				// square is what it uses for apps and files. This row is people.
				//
				// Wrong content, and worse: the glyph was identical on every tile, so a Mac
				// with four enrolled faces showed four indistinguishable green squares and
				// the name underneath did all the work. Initials are what macOS itself falls
				// back to when a person has no picture, and they make the row scannable —
				// which is the entire job of a tile.
				//
				// Wrong colour, too. Green means *recognised* everywhere in this app; a tile
				// that merely carries somebody's name is not a recognition event, and
				// spending the colour here is the same dilution the sidebar tint note warns
				// about. The tile is neutral; the green stays where it means something.
				// A portrait when there is one, initials when there is not.
				//
				// Initials are macOS's own fallback for a person with no picture, and they
				// were the whole improvement over four identical glyphs. A real face is
				// better still: on a Mac with several people enrolled it is the fastest
				// possible way to tell one row from another, and it is the thing every other
				// list of people on this system shows.
				Circle()
					.fill(Theme.surface)
					.frame(width: 52, height: 52)
					.overlay {
						if let portrait {
							Image(nsImage: portrait)
								.resizable()
								.interpolation(.high)
								.aspectRatio(contentMode: .fill)
								.clipShape(.circle)
						} else {
							Text(initials)
								.font(.system(size: 21, weight: .medium, design: .rounded))
								.foregroundStyle(Theme.secondaryLabel)
						}
					}
					.overlay { Circle().strokeBorder(Theme.separator, lineWidth: 1) }

			// A camera badge on hover or keyboard focus, because a context menu nobody
			// right-clicks is a feature nobody finds. Bottom-leading so it cannot
			// collide with the remove button in the opposite corner.
			Group {
				Button(action: choosePortrait) {
					Image(systemName: "camera.fill")
						.font(.system(size: 10, weight: .semibold))
						.foregroundStyle(.white)
						.padding(5)
						.background(Circle().fill(.black.opacity(0.55)))
				}
				.buttonStyle(.plain)
				.help(tr("Choose a photo for \(face.name)", "为 \(face.name) 选择照片"))
				.accessibilityLabel(tr("Choose a photo for \(face.name)", "为 \(face.name) 选择照片"))
				.focused($portraitFocused)
				.opacity(controlsVisible ? 1 : 0)
				.allowsHitTesting(controlsVisible)
				.accessibilityHidden(false)
				.offset(x: -30, y: 30)
				.transition(reduceMotion ? .identity : .opacity)
			}

			// On hover *or* keyboard focus: a control that only exists `if hovering`
			// is in no accessibility tree and unreachable by Tab. Pointer visuals
			// are unchanged; focus joins the same reveal condition.
			Group {
				Button(action: remove) {
					Image(systemName: "minus.circle.fill")
						.font(.system(size: 17))
						.symbolRenderingMode(.palette)
						.foregroundStyle(.white, Theme.danger)
				}
				.buttonStyle(.plain)
				.help(tr("Remove \(face.name)", "移除 \(face.name)"))
				.accessibilityLabel(tr("Remove \(face.name)", "移除 \(face.name)"))
				.focused($removeFocused)
				.opacity(controlsVisible ? 1 : 0)
				.allowsHitTesting(controlsVisible)
				.accessibilityHidden(false)
				.offset(x: 7, y: -7)
				.transition(reduceMotion ? .identity : .opacity)
			}
		}
		.animation(
			reduceMotion || portraitFocused || removeFocused || isEditing
				? nil : .easeOut(duration: 0.12),
			value: controlsVisible)

			TextField(tr("Name", "名称"), text: $draft)
				.textFieldStyle(.plain)
				.font(Typography.detail)
				.foregroundStyle(face.isEnabled ? Theme.label : Theme.secondaryLabel)
				.multilineTextAlignment(.center)
				.lineLimit(1)
				.frame(minWidth: 84)
				.focused($isEditing)
				.onSubmit(commit)
				.onExitCommand {
					draft = face.name
					isEditing = false
				}
				.accessibilityLabel(tr("Name for \(face.name)", "\(face.name) 的名称"))
				.help(face.name)
				.onChange(of: isEditing) { _, editing in if !editing { commit() } }
				// Someone else's edit — a rename from another window, or the record
				// reloading — should show here rather than being overwritten by a
				// draft the user never touched.
				.onChange(of: face.name) { _, name in if !isEditing { draft = name } }

			if !face.isEnabled {
				Text(tr("Off, can't unlock", "已关闭，无法解锁"))
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
					.multilineTextAlignment(.center)
					.lineLimit(2)
					.fixedSize(horizontal: false, vertical: true)
					.frame(minWidth: 84)
			}

			Toggle(tr("Use \(face.name) to unlock", "使用 \(face.name) 解锁"), isOn: isEnabled)
				.labelsHidden()
				.accessibilityLabel(tr("Use \(face.name) to unlock", "使用 \(face.name) 解锁"))
				.toggleStyle(.switch)
				.controlSize(.small)
				.tint(Theme.accent)
		}
		.contentShape(Rectangle())
		.contextMenu {
			Button(tr("Choose Photo…", "选择照片…")) { choosePortrait() }
			if portrait != nil {
				Button(tr("Remove Photo", "移除照片"), role: .destructive) { setPortrait(nil) }
			}
		}
		.onHover { hovering = $0 }
		.accessibilityElement(children: .contain)
		.accessibilityLabel(tr("Enrolled face, \(face.name)", "已录入的面容：\(face.name)"))
		.accessibilityAction(named: Text(tr("Remove \(face.name)", "移除 \(face.name)")), remove)
		.accessibilityAction(named: Text(tr("Choose a photo for \(face.name)", "为 \(face.name) 选择照片")), choosePortrait)
	}

	/// When the overlay actions exist at all.
	///
	/// Hover *or* keyboard focus — including focus on the name field, so Tabbing
	/// into the tile reveals the actions Tab will reach next. Pointer behaviour
	/// is exactly as before.
	private var controlsVisible: Bool {
		hovering || isEditing || portraitFocused || removeFocused
	}

	/// One letter, or two when the name has a surname to take one from.
	///
	/// Taken from the committed `face.name` rather than the draft, so the tile does not
	/// flicker through partial initials while somebody is retyping the name under it.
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

	private var initials: String {
		let words = face.name.split(separator: " ").filter { !$0.isEmpty }
		let letters = words.prefix(2).compactMap(\.first)
		guard !letters.isEmpty else { return "?" }
		return String(letters).uppercased()
	}

	private func commit() {
		let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
		// An empty name is a slip, not an instruction. Put the old one back rather
		// than leaving a tile with no label under it.
		guard !trimmed.isEmpty else {
			draft = face.name
			return
		}
		guard trimmed != face.name else { return }
		rename(trimmed)
	}
}

/// The tile that starts another enrolment.
///
/// In the row with the faces, not off in a corner of the pane: adding one is the
/// same kind of act as removing one, and Touch ID puts its "Add Fingerprint" in
/// exactly this position.
private struct AddFaceTile: View {

	var action: () -> Void

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var hovering = false

	var body: some View {
		Button(action: action) {
			VStack(spacing: 6) {
				// A filled tile that lightens on hover, not a dashed outline.
				//
				// The dashed rectangle is a drop-zone convention borrowed from the web, and
				// it is the one shape on this pane that has no counterpart anywhere in
				// macOS — Photos, Users & Groups and Touch ID all add with a filled well.
				// It also read as a placeholder rather than a control: a dashed box is what
				// an interface draws where something is *missing*, so the tile looked like
				// a gap in the row instead of the way to fill it.
				//
				// Lightening on hover rather than darkening, because a darker chip reads as
				// a hole punched in the surface.
				// A circle, matching the faces it stands beside. A squircle next to a row of
				// round avatars reads as a different kind of thing rather than as the next
				// slot in the same row.
				Circle()
					.fill(Theme.surface.opacity(hovering ? 1.6 : 1))
					.overlay { Circle().strokeBorder(Theme.separator, lineWidth: 1) }
					.frame(width: 52, height: 52)
					.overlay {
						Image(systemName: "plus")
							.font(.system(size: 22, weight: .medium))
							.foregroundStyle(Theme.secondaryLabel)
					}

				Text(tr("Add a Face", "添加面容"))
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
					.lineLimit(1)
					.frame(width: 84)
			}
		}
		.buttonStyle(.plain)
		.onHover { hovering = $0 }

		.animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
	}
}

/// The Install button. "Install" blurs into a download arrow while the pointer is anywhere
/// over the button, like the website's buttons.
private struct InstallMorphLabel: View {
	var isEnabled: Bool
	var action: () -> Void
	@State private var hovered = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		let morphed = hovered && isEnabled && !reduceMotion
		Button(action: action) {
			ZStack {
				Text(tr("Install", "安装"))
					.font(.system(size: 14, weight: .semibold))
					.opacity(morphed ? 0 : 1)
					.blur(radius: morphed ? 8 : 0)
				Image(systemName: "arrow.down")
					.font(.system(size: 15, weight: .semibold))
					.opacity(morphed ? 1 : 0)
					.blur(radius: morphed ? 0 : 8)
					.accessibilityHidden(true)
			}
			.frame(width: 160, height: 22)
			.animation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.34), value: morphed)
		}
		.buttonStyle(.glassProminent)
		.buttonBorderShape(.capsule)
		.tint(.blue)
		.controlSize(.large)
		.disabled(!isEnabled)
		// On the whole button, glass padding included, not just the word.
		.contentShape(Capsule())
		.onHover { hovered = $0 }
		.accessibilityLabel(tr("Install", "安装"))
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
				hovering = inside
				if !inside, !tracking, offset != 0 { settle(to: 0) }
			}
			.onAppear { install() }
			.onDisappear { uninstall() }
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

/// The movements Gaze may ask for, as plain checkboxes on one line. The last one on
/// cannot be turned off, so there is always something to ask for.
private struct MovementChoices: View {
	@Binding var disabled: Set<String>

	/// Computed rather than stored: `tr` reads the current language, so a stored
	/// array would keep the labels of whichever language was active first.
	private static var choices: [(id: String, title: String, detail: String)] {
		[
			("turn", tr("Turn", "转头"), tr("Turn your head left or right", "向左或向右转头")),
			("nod", tr("Nod", "点头"), tr("Nod your head", "点头")),
			("blink", tr("Blink", "眨眼"), tr("Blink", "眨眼")),
			("openMouth", tr("Open mouth", "张嘴"), tr("Open your mouth", "张嘴")),
			(
				"followLight", tr("Follow the light", "跟随光点"),
				tr(
					"Follow a light on the screen with your eyes. Works best close to the screen.",
					"用眼睛跟随屏幕上移动的光点。靠近屏幕时效果最好。")
			),
		]
	}

	var body: some View {
		HStack(spacing: 18) {
			ForEach(Self.choices, id: \.id) { choice in
				let isOn = !disabled.contains(choice.id)
				let isLast = isOn && Self.choices.count - disabled.count == 1
				Toggle(choice.title, isOn: Binding(
					get: { isOn },
					set: { on in
						if on { disabled.remove(choice.id) }
						else if !isLast { disabled.insert(choice.id) }
					}))
				.toggleStyle(.checkbox)
				// Not disabled: a greyed tick reads as "off". Unticking the last one just
				// doesn't take.
				.help(isLast ? tr("At least one movement stays on", "至少会保留一个动作") : choice.detail)
			}
		}
		.font(Typography.row)
	}
}

/// Unlock on first match, chosen separately for each movement setting.
private struct InstantUnlockChoices: View {
	@Bindable var settings: Preferences

	var body: some View {
		HStack(spacing: 6) {
			ForEach(Preferences.UnlockMovementCount.allCases, id: \.self) { count in
				let _ = settings.instantUnlockRevision
				Toggle(count.shortTitle, isOn: Binding(
					get: { settings.instantUnlock(for: count) },
					set: { settings.setInstantUnlock($0, for: count) }))
					.toggleStyle(.button)
					.buttonBorderShape(.capsule)
					.controlSize(.small)
					.help(
						tr(
							"Unlock on first match when movements are set to \(count.shortTitle)",
							"当动作设置为 \(count.shortTitle) 时，首次匹配即解锁"))
			}
		}
		.fixedSize()
	}
}
