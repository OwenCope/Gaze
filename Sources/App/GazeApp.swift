import AppKit
import AVFoundation
import Darwin
import SwiftUI
import os

// MARK: - Startup diagnostics

/// Opt-in per-phase startup timing. Enabled only with `--startup-diagnostics`.
///
/// Measures startup phases without reordering or deferring any startup work.
/// Logs only fixed phase labels and numeric durations — never names, paths,
/// enrollment contents, identifiers, passwords, or camera data. Never logs on
/// repeating timers; startup only.
@MainActor
fileprivate enum StartupTiming {
	private static let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "Startup")

	static var isEnabled: Bool {
		CommandLine.arguments.contains("--startup-diagnostics")
	}

	static func start() -> TimeInterval? {
		isEnabled ? ProcessInfo.processInfo.systemUptime : nil
	}

	static func finish(label: String, start: TimeInterval?) {
		guard let start, isEnabled else { return }
		let elapsedMs = (ProcessInfo.processInfo.systemUptime - start) * 1000
		logger.notice("\(label, privacy: .public): \(Int(elapsedMs), privacy: .public)ms")
	}

	/// Runs `operation` directly with no timing or logging when disabled; otherwise
	/// logs the elapsed milliseconds under the fixed `label` after completion.
	static func measure<T>(label: String, operation: () -> T) -> T {
		guard isEnabled else { return operation() }
		let start = ProcessInfo.processInfo.systemUptime
		let result = operation()
		let elapsedMs = (ProcessInfo.processInfo.systemUptime - start) * 1000
		logger.notice("\(label, privacy: .public): \(Int(elapsedMs), privacy: .public)ms")
		return result
	}
}

@main
struct GazeApp: App {

	@NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

	private var store: FaceEnrollmentStore { AppServices.shared.store }
	private var lockout: LockoutManager { AppServices.shared.lockout }
	private let presentsSettingsAtLaunch: Bool
	@StateObject private var menuBarVisibility = MenuBarVisibility.shared

	init() {
		// Same-bundle foreground handoff: a `--settings` (or bare) launch while this
		// bundle is already running presents the running app and exits here, before
		// StartupTiming/AppServices/OnboardingHistory or any service starts. Flagged
		// launches (notably `--agent`) never take this exit, so KeepAlive relaunches
		// cannot loop on it.
		// Renders and exits when asked; no services start.
		LockPanelPreview.runIfRequested()
		if SettingsLaunchHandoff.redirectIfNeeded() { Darwin.exit(0) }
		let totalStart = StartupTiming.start()
		// Read synchronously: SwiftUI evaluates `defaultLaunchBehavior` once, at launch, so
		// a value that arrives later from a Task never reaches the window.
		let enrolled = StartupTiming.measure(label: "services") { AppServices.shared.store.isEnrolled }
		if enrolled { OnboardingHistory.markPresented() }
		presentsSettingsAtLaunch = !AppActivation.isBackgroundLaunch
			&& !OnboardingHistory.presentsSetup(isEnrolled: enrolled, arguments: CommandLine.arguments)
		StartupTiming.finish(label: "gazeapp-init-total", start: totalStart)
	}

	var body: some Scene {
		// Only while the setting says so: flipping "Show in menu bar" removes or
		// re-adds the icon without relaunching, via MenuBarVisibility below.
		MenuBarExtra(isInserted: $menuBarVisibility.isVisible) {
			MenuBarContent(store: store, lockout: lockout)
		} label: {
			GazeStatusItemLabel()
		}
		// A real menu, not a window.
		//
		// Left to `.automatic`, SwiftUI backed this with a panel — and that panel stayed
		// alive at alpha 0, layer 101, parked under the menu bar item in the top-right of the
		// screen. An invisible window above normal windows eats every click inside its
		// rectangle, so clicks near the top-right corner intermittently did nothing *in other
		// applications*. The content here is a list of buttons; it wants an NSMenu.
		.menuBarExtraStyle(.menu)

		Window("Gaze", id: "settings") {
			SettingsView(store: store, lockout: lockout)
				.scrollIndicators(.never)
				.safeAreaInset(edge: .bottom, spacing: 0) {
					if AppServices.isUIReview {
						Label(AppServices.safetyNotice, systemImage: "lock.shield")
							.font(.caption).foregroundStyle(.secondary)
							.padding(10).frame(maxWidth: .infinity).background(.bar)
					}
				}
				// Registers the Settings opener outside the menu bar label, so
				// reopening Gaze still opens Settings while the icon is hidden.
				.background(SettingsOpenerSetup())
		}
		.defaultLaunchBehavior(presentsSettingsAtLaunch ? .presented : .suppressed)
		// `.contentMinSize`, not `.contentSize`: the view states a floor and an ideal, and
		// the user is allowed to go bigger. A settings window that cannot be resized has no
		// answer for someone who finds the text small.
		.windowResizability(.contentMinSize)
		// Opens at the size the view asks for rather than at whatever it was last dragged
		// to. Without this the frame AppKit had saved won — including a frame left behind
		// by resizing it once during development — so the window could open enormous and
		// mostly empty and stay that way for good.
		.defaultSize(width: 720, height: 600)
		// A real title bar, carrying a real `NSToolbar`.
		//
		// This was `.hiddenTitleBar`, and that one line is what forced everything above the
		// content to be hand-made. With no title bar there is nowhere for a toolbar to live,
		// so the pane switcher became a control floating in the content area, and the
		// content then needed `.padding(.top, 30)` to duck under the traffic lights that
		// were now sitting on top of it. The result read as a web page's tab strip: a bar of
		// words across the top of a window, which is the shape of the *system* menu bar.
		//
		// The window's own toolbar is the thing macOS puts a pane switcher in, and on
		// macOS 26 it is Liquid Glass without being asked — the real material, with the
		// scroll-edge effect and the traffic-light spacing handled by AppKit. None of that
		// can be reproduced by drawing a capsule in the content view, which is why the
		// previous two attempts at drawing it both ended up looking like a drawing of it.
		.windowToolbarStyle(.unified(showsTitle: false))

		Window(tr("Test Recognition", "测试识别"), id: "test") {
			RecognitionTestView(store: store)
		}
		// No title: the camera is the window, with its buttons floating on the picture. A toolbar
		// all the same, as Settings has, so the window's buttons sit in from its big corners and
		// the details button lines up with them.
		.windowStyle(.hiddenTitleBar)
		.windowToolbarStyle(.unified(showsTitle: false))
		.windowResizability(.contentMinSize)
		.defaultSize(width: 560, height: 640)

		// Behind a launch flag, and deliberately not in any menu. Collecting an
		// anti-spoof dataset is a job for whoever is building the model, not a
		// feature — but the crops have to come from this pipeline, so the tool has
		// to live in this app.
		Window(tr("Capture Dataset", "采集数据集"), id: "dataset") {
			DatasetCaptureView()
				.scrollIndicators(.never)
		}
		.windowResizability(.contentSize)

		Window(tr("Set Up Gaze", "设置 Gaze"), id: "enrollment") {
			EnrollmentWindow(store: store)
				.scrollIndicators(.never)
				.containerBackground(.clear, for: .window)
				.background(KeyablePlainWindow())
		}
		.windowResizability(.contentSize)
		.defaultSize(width: 760, height: 680)
		.restorationBehavior(.disabled)
		.windowStyle(.plain)
		.defaultLaunchBehavior(!AppActivation.isBackgroundLaunch && !presentsSettingsAtLaunch ? .presented : .suppressed)

		// The camera-free movement guide. Suppressed at launch: it only ever opens
		// from the guide entries in Settings and Notch settings, never on its own.
		Window(tr("Movement guide", "动作指南"), id: "movement-guide") {
			GazeMovementGuideWindow()
				.background(KeyablePlainWindow())
		}
		.windowResizability(.contentSize)
		.defaultSize(width: 760, height: 680)
		.restorationBehavior(.disabled)
		.windowStyle(.plain)
		.defaultLaunchBehavior(.suppressed)
	}

}

/// Thin host around `GazeMovementTour`; the window owns presentation, the tour
/// only owns its pages.
///
/// Mirrors `SetupWelcomeStep`: an invisible drag strip along the top edge (a `.plain`
/// window has no title bar to grab) and a return to accessory activation once the
/// window is gone. The child identity resets on every appearance so reopening the
/// guide starts on page one. No camera, no permissions, no enrollment — the tour
/// never starts any of them.
private struct GazeMovementGuideWindow: View {

	@Environment(\.dismissWindow) private var dismissWindow
	@State private var tourRevision = 0

	var body: some View {
		GazeMovementTour(
			onClose: { dismissWindow(id: "movement-guide") },
			movementCount: Preferences.shared.unlockMovementCount.rawValue
		)
		.ignoresSafeArea()
		.containerBackground(.clear, for: .window)
		// Recreated on reopening so the tour starts on page one.
		.id(tourRevision)
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
		.overlay(alignment: .top) {
			Color.clear
				.frame(height: 10)
				.contentShape(Rectangle())
				.gesture(WindowDragGesture())
				.allowsWindowActivationEvents(true)
				.accessibilityHidden(true)
		}
		.onAppear { tourRevision += 1 }
		.onDisappear { AppActivation.returnToBackgroundIfIdle() }
	}
}

// MARK: - Activation

/// Brings the app forward when it shows a window.
///
/// Gaze runs as an accessory app so it owns a menu bar item rather than a Dock tile.
/// The cost is that its windows open behind whatever the user was doing, and — worse —
/// system prompts it raises, like Touch ID, can't come to the front either. Both are
/// fixed by switching to a regular app for as long as a window is on screen.
@MainActor
enum AppActivation {
	static var openSettings: (() -> Void)?

	/// True when launchd started us rather than the user.
	///
	/// A background launch must never take focus. Pairing an unconditional `activate()`
	/// with a `KeepAlive` LaunchAgent produced a process that grabbed focus every few
	/// seconds and was resurrected each time it exited — which makes the machine
	/// effectively unusable. Focus is only ever appropriate when the user asked for a
	/// window.
	static var isBackgroundLaunch: Bool {
		CommandLine.arguments.contains("--agent")
	}

	static func bringToFront(userInitiated: Bool = false) {
		guard userInitiated || !isBackgroundLaunch else { return }
		NSApp.setActivationPolicy(.regular)
		NSApp.activate()
		// `activate()` alone can lose the race against a window that is still being
		// created, so order it up explicitly once it exists.
		//
		// Only windows already on screen, and only the key-capable ones.
		//
		// SwiftUI does not destroy a `Window` scene when it is dismissed — it orders it out
		// and keeps it — so `NSApp.windows` holds every window the app has ever shown.
		// Raising all of them meant opening any one window dragged every previously-closed
		// window back up with it: open Settings and the setup flow you finished last week
		// reappears on top of it.
		//
		// This filter was removed once already, on the theory that the loop is what presents
		// a freshly-created window and so must not skip invisible ones. That was wrong twice
		// over: SwiftUI's `openWindow` and `.defaultLaunchBehavior(.presented)` do the
		// presenting, this loop only wins a race against them; and the evidence for the
		// theory was a test harness that had stopped activating the app before listing
		// windows, so it reported every window as missing whatever the code did.
		for window in NSApp.windows where window.canBecomeKey && window.isVisible {
			window.orderFrontRegardless()
		}
	}

	/// Drops back to a menu bar-only app once no windows remain.
	///
	/// Deferred, and deliberately.
	///
	/// unxnown reported the Dock icon appearing and then, on clicking it, "shows something
	/// then vanishes instantly". This was why. Windows close and open in the same runloop
	/// turn — the enrolment window dismisses itself at launch, Settings opens from the menu
	/// while another window is still tearing down — and `onDisappear` fires in the gap where
	/// the closing window is gone and the opening one is not yet on screen. Seeing no
	/// windows, this dropped the app to `.accessory`, and switching activation policy while
	/// a window is coming up orders it straight back out.
	///
	/// Waiting a beat and asking again means the question is answered once the runloop has
	/// settled, rather than in the middle of a handover.
	static func returnToBackgroundIfIdle() {
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
			MainActor.assumeIsolated {
				// `canBecomeKey` excludes the lock screen panel, which must never hold the
				// app in `.regular` — it is on screen for most of the time the Mac is locked.
				let hasWindow = NSApp.windows.contains { $0.isVisible && $0.canBecomeKey }
				guard !hasWindow else { return }
				NSApp.setActivationPolicy(.accessory)
			}
		}
	}
}

// MARK: - Services

/// The long-lived objects, owned outside the view tree.
///
/// They used to be `@State` on the App with startup hung off a `.task` on the menu bar
/// content — which only runs when the menu is *opened*. That meant the lock watcher, the
/// thing responsible for noticing your screen lock, never started unless you happened to
/// click the menu bar first.
@MainActor
final class AppServices {

	static let shared = AppServices()
	static let executionPolicy = UnlockExecutionPolicy.current
	static var isUIReview: Bool { executionPolicy != .normal }
	static var safetyNotice: String {
		if executionPolicy == .browserOnly {
			return tr(
				"Browser approvals only · Mac locking and password entry are off for this run",
				"仅浏览器审批 · 本次运行关闭 Mac 锁定与密码输入")
		}
		return executionPolicy == .scanOnly
			? tr(
				"Scanning enabled on lock and wake · No password entry or automatic locking",
				"锁屏和唤醒时启用扫描 · 不输入密码、不自动锁定")
			: tr(
				"UI review · Automatic locking and unlocking are off for this run",
				"UI 审阅 · 本次运行关闭自动锁定与解锁")
	}

	let store: FaceEnrollmentStore = {
		let store = FaceEnrollmentStore()
		#if PRODUCT_CAPTURE
		// Screenshots show a stand-in face, never the owner's photo or name.
		if ProductCaptureDemo.isOn { store.loadProductCaptureDemoFace() }
		#endif
		return store
	}()
	let lockout = LockoutManager()
	/// App Lock's persisted list. The state machine below holds the only
	/// in-memory unlock state; Settings and the URL handler keep their own
	/// store instances, which agree through UserDefaults.
	let appLockStore = AppLockStore()

	/// Stub until the global fill shortcut is wired up; always false for now.
	var isAutofillShortcutRegistered = false

	private var unlockService: UnlockService?
	private var lockWatcher: LockWatcher?
	private var presenceWatcher: PresenceWatcher?
	private var lockScreenShoot: LockScreenShoot?
	private var appLockPreview: AppLockShield?
	private var browserApprovals: GazeBrowserApproval?
	private var autofillBridge: AutofillBridge?
	private var adminPrompts: AdminPromptApproval?
	private var autoFillPrompts: AutoFillPromptApproval?
	private var sudoApprovals: SudoApproval?
	/// One face check for admin prompts, sudo and Shortcuts, so two can never overlap.
	private var faceApprovals: FaceApprovalCheck?
	private var appLockMachine: AppLockStateMachine?

	private var pendingAppLockLinks: [URL] = []
	private var pendingAppLockTask: Task<Void, Never>?

	/// Finder's "Lock with Gaze" links, gathered so a whole selection is one request.
	func queueAppLockLinks(_ urls: [URL]) {
		pendingAppLockLinks += urls
		pendingAppLockTask?.cancel()
		pendingAppLockTask = Task { @MainActor in
			try? await Task.sleep(for: .milliseconds(350))
			guard !Task.isCancelled else { return }
			let links = pendingAppLockLinks
			pendingAppLockLinks = []
			pendingAppLockTask = nil
			let store = AppLockStore()
			let ids = Set(links.compactMap(AppLockURLAction.bundleID(from:))).filter { !AppLockStore.isNeverLockable($0) }
			if ids.count == 1, let link = links.first(where: { AppLockURLAction.bundleID(from: $0) != nil }) {
				_ = await AppLockURLAction.perform(url: link, store: store)
				return
			}
			guard !ids.isEmpty, await BiometricGate.require(.toggleAppLock), !Task.isCancelled else { return }
			for id in ids where !store.isLocked(id) { _ = store.add(id) }
		}
	}

	/// Drops Finder requests not yet acted on: turning App Lock off or removing every app must
	/// not be undone a moment later by a selection still on its way.
	func cancelAppLockLinks() {
		pendingAppLockTask?.cancel()
		pendingAppLockTask = nil
		pendingAppLockLinks = []
	}

	/// Whether an app App Lock guards is open right now, for its page in Settings.
	func isAppUnlocked(_ bundleID: String) -> Bool { appLockMachine?.isUnlocked(bundleID) ?? false }

	/// Locks an open app again now: the next time it comes forward it asks for the face.
	func lockAppNow(_ bundleID: String) { appLockMachine?.appDidQuit(bundleID) }
	private var appLockWatcher: AppLockWatcher?
	private var appLockShield: AppLockShield?
	private var appLockRecognizer: AppLockRecognizer?

	private init() {}

	/// Puts a stand-in lock screen on the display, for screenshots.
	///
	/// Launch with `--shoot-lockscreen`. Separate from the developer preview, which cycles
	/// the panel's phases over the desktop and then hides it: that is for watching the
	/// animation, this is for framing one picture, and it holds until Escape.
	/// `--ui-review --app-lock-preview=<bundle id>` shows the App Lock shield over that
	/// running app with no camera, for looking at the design. `--app-lock-preview-success`
	/// plays the unlock after two seconds.
	func runAppLockPreviewIfRequested() {
		guard Self.isUIReview,
			let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--app-lock-preview=") })
		else { return }
		let bundleID = String(argument.dropFirst("--app-lock-preview=".count))
		let shield = AppLockShield(machine: AppLockStateMachine(store: AppLockStore()))
		appLockPreview = shield
		shield.show(for: bundleID)
		if CommandLine.arguments.contains("--app-lock-preview-success") {
			Task { @MainActor in
				try? await Task.sleep(for: .seconds(2))
				shield.unlockSucceeded()
			}
		}
	}

	func runLockScreenShootIfRequested() {
		guard !Self.isUIReview else { return }
		guard CommandLine.arguments.contains("--shoot-lockscreen") else { return }
		let shoot = LockScreenShoot()
		lockScreenShoot = shoot
		shoot.run()
	}

	/// Starts or stops walk-away locking to match the launch policy and the setting.
	///
	/// Deliberately independent of the unlock backend: automatic locking needs
	/// neither password storage nor replay, so backend `none` with replay
	/// disabled still locks when the setting is on. Only the normal launch
	/// policy permits it — scan-only, UI review, browser-only and any other
	/// prohibited policy stop and clear the watcher instead.
	///
	/// Idempotent: calling it when the watcher already matches the desired
	/// state neither starts a second watcher nor disturbs the running one. It
	/// touches only the presence watcher, so flipping the walk-away toggle
	/// never restarts an unlock attempt.
	func syncPresenceWatcher() {
		let shouldRun =
			Self.executionPolicy.permitsAutomaticLocking && Preferences.shared.walkAwayLock
		if shouldRun {
			guard presenceWatcher == nil else { return }
			let presence = PresenceWatcher(store: store)
			presence.start()
			presenceWatcher = presence
		} else {
			presenceWatcher?.stop()
			presenceWatcher = nil
		}
	}

	/// Starts or stops App Lock to match the launch policy and the setting.
	///
	/// The watcher, shield and recognizer share one state machine, so an
	/// unlock lasts across shield shows until the "Lock again" option says
	/// otherwise. Only the normal launch policy runs it: review, scan-only
	/// and browser-only modes never cover other apps with a shield.
	///
	/// Idempotent like `syncPresenceWatcher`: a running stack is left alone,
	/// and stopping drops the in-memory unlocks with it — turning App Lock
	/// off removes every shield, so nothing may stay unlocked behind it.
	func syncAppLock() {
		let shouldRun = Self.executionPolicy == .normal && appLockStore.isEnabled
		if shouldRun {
			guard appLockWatcher == nil else { return }
			let machine = AppLockStateMachine(store: appLockStore)
			let watcher = AppLockWatcher(store: appLockStore, machine: machine)
			let shield = AppLockShield(machine: machine)
			shield.attach(to: watcher)
			let recognizer = AppLockRecognizer(store: store, machine: machine)
			recognizer.attach(to: shield)
			watcher.start()
			appLockMachine = machine
			appLockWatcher = watcher
			appLockShield = shield
			appLockRecognizer = recognizer
		} else {
			appLockWatcher?.stop()
			appLockWatcher = nil
			// A shield up when App Lock goes off would otherwise stay, covering the app with nothing
			// behind it to take it down.
			appLockShield?.dismiss(hidingApp: false)
			appLockShield = nil
			appLockRecognizer = nil
			appLockMachine = nil
		}
	}

	/// Lets browsers and the Mac's AutoFill ask for saved passwords while Autofill is on, and
	/// takes every way in away again when it is turned off.
	func syncAutofill() {
		let shouldRun = Self.executionPolicy == .normal && Preferences.shared.autofillEnabled
		if shouldRun {
			AutofillBrowserSetup.installHosts()
			guard autofillBridge == nil else { return }
			// The same face check as every browser approval: one instance, so two can never run
			// at once. Its own listener is started elsewhere, or not at all.
			let approvals = browserApprovals ?? GazeBrowserApproval(store: store, lockout: lockout)
			browserApprovals = approvals
			let bridge = AutofillBridge(vault: AutofillVault.shared, approvals: approvals)
			bridge.start()
			autofillBridge = bridge
		} else {
			autofillBridge?.stop()
			autofillBridge = nil
			AutofillBrowserSetup.removeHosts()
		}
	}

	/// Starts whichever trigger the selected backend needs, stopping the other.
	///
	/// Safe to call repeatedly, and it must be — changing the backend in Settings used to
	/// do nothing until the app was relaunched, which left the user on a setting that
	/// looked active while nothing was watching for the lock. Selecting the plugin without
	/// installing it was the worst case: neither path running, and no indication why.
	func startUnlockTrigger() {
		// Walk-away locking first, before any early return below: prohibited
		// policies must stop a watcher left over from a mode switch, and an
		// enabled setting must start one even with backend none / replay off.
		syncPresenceWatcher()
		if Self.executionPolicy.permitsBrowserApproval(passwordReplayEnabled: PasswordReplaySafety.isEnabled), browserApprovals == nil {
			let service = GazeBrowserApproval(store: store, lockout: lockout)
			service.start()
			browserApprovals = service
		}
		// Polls only while the setting is on; it checks the setting on every tick.
		let check = faceApprovals ?? FaceApprovalCheck(store: store, lockout: lockout)
		faceApprovals = check
		FaceApprovalCenter.check = check
		syncAutoFillPromptApproval(check: check)
		if adminPrompts == nil {
			let service = AdminPromptApproval(store: store, lockout: lockout, check: check)
			service.start()
			adminPrompts = service
		}
		// Always listening, so the Settings switch works without a restart. Only
		// /usr/bin/sudo running as root can connect, and it only does once installed.
		if sudoApprovals == nil {
			let service = SudoApproval(check: check)
			service.start()
			sudoApprovals = service
		}
		// Tear down whatever was running before switching.
		lockWatcher?.stop()
		lockWatcher = nil
		if Self.executionPolicy == .scanOnly {
			_ = LockScreenSpace.shared
			let watcher = LockWatcher(store: store, lockout: lockout)
			lockWatcher = watcher
			watcher.start()
			return
		}
		guard !Self.isUIReview else { return }

		// The lock screen space, built now rather than when the screen first locks.
		//
		// `LockScreenSpace.shared` is a lazy static, and the only thing that touched it was
		// `adopt(window)` inside the capsule's `show()`. So on the first lock after launch
		// the space was created, levelled and shown *after* the window had already been
		// ordered in — all in one runloop turn, racing the window server. Measured at 407ms
		// after "Screen locked", which is the wrong side of the moment it is needed.
		//
		// Touching it at startup costs one space that sits empty until something is put in
		// it, and removes the race entirely.
		_ = LockScreenSpace.shared

		// The answering service runs whatever the backend is.
		//
		// It was started only for `.authPlugin`, on the reasoning that the plugin was the
		// only thing that would ever ask. That is no longer true: the PAM module that
		// authorises `sudo` is a second client of the same service, and it is useful with
		// the keystroke backend — which is the one most people are on, because the plugin
		// costs Touch ID and Apple Watch unlock to install.
		//
		// Starting it costs an idle XPC listener. It answers questions; it does not open a
		// camera until something asks one.
		if unlockService == nil {
			let service = UnlockService(store: store, lockout: lockout)
			service.start()
			unlockService = service
		}

		switch Preferences.shared.unlockBackend {
		case .authPlugin:
			// The plugin calls us; the listener above is all that is needed.
			break

		case .keystroke:
			guard PasswordReplaySafety.isEnabled else { return }
			// Nothing calls us here — we have to notice the lock ourselves.
			guard lockWatcher == nil else { return }
			let watcher = LockWatcher(store: store, lockout: lockout)
			watcher.start()
			lockWatcher = watcher

		case .none:
			break
		}
	}

	/// Starts or stops the Apple password prompt watcher.
	///
	/// Only the normal launch policy runs it. It checks `approveAutoFillPrompts` on each
	/// tick, so turning the setting on or off needs no restart.
	private func syncAutoFillPromptApproval(check: FaceApprovalCheck) {
		guard Self.executionPolicy == .normal else {
			autoFillPrompts?.stop()
			autoFillPrompts = nil
			return
		}
		if autoFillPrompts == nil {
			let service = AutoFillPromptApproval(store: store, lockout: lockout, check: check)
			service.start()
			autoFillPrompts = service
		}
	}
}

// MARK: - Lifecycle

final class AppDelegate: NSObject, NSApplicationDelegate {

	private var invisibleWindowSweep: Timer?

	/// The Finder extension's `gaze://app-lock/toggle` link. Each URL still goes
	/// through face or password authorisation inside AppLockURLAction; the
	/// click alone changes nothing.
	func application(_ application: NSApplication, open urls: [URL]) {
		MainActor.assumeIsolated {
			guard urls.contains(where: { AppLockURLAction.bundleID(from: $0) != nil }) else { return }
			AppActivation.bringToFront(userInitiated: true)
			// One app is the Finder's toggle, as before. A selection (Select All in Applications sends
			// one link per app, sometimes in several deliveries) is gathered for a moment, asks once,
			// and locks every app in it; it never toggles some of them back off.
			AppServices.shared.queueAppLockLinks(urls)
		}
	}

	func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {		MainActor.assumeIsolated {
			if let openSettings = AppActivation.openSettings {
				openSettings()
				return false
			}
			// No live view holds `openWindow`: the menu bar icon is hidden and no
			// window has been shown since launch. Restore the icon — the person
			// asked for the app, and an app that cannot be opened is worse than
			// an icon back in the menu bar — then open Settings once its label
			// has registered the opener.
			Preferences.shared.showsMenuBarIcon = true
			AppActivation.bringToFront(userInitiated: true)
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
				MainActor.assumeIsolated {
					AppActivation.openSettings?()
				}
			}
			return false
		}
	}

	func applicationDidFinishLaunching(_ notification: Notification) {
		MainActor.assumeIsolated {
			let totalStart = StartupTiming.start()
			// The icons wear Gaze's own colour when one is picked (never the sidebar's wash of
			// it), read as they draw, so a new colour shows at once.
			DockIconStyle.shared.appTintSource = {
				let colour = Preferences.shared.appColour
				return colour.isEmpty ? nil : AppColour.color(for: colour)
			}
			// The intro takes the same colour, so it matches the window it opens in.
			WallpaperTint.accentSource = DockIconStyle.shared.appTintSource
			// The walkthrough's App Lock scene draws icons in the Mac's own style, as App Lock does.
			TourAppsScene.iconStyle = { icon, dark in MainActor.assumeIsolated { DockIconStyle.shared.styled(icon, dark: dark) } }
			// One anonymous heartbeat a day, if Settings › General allows it.
			Telemetry.start()
			// Places: face unlock only where you trust, when it is on.
			PlacesGuard.shared.start()
			LockWatcher.placesAllowUnlock = { PlacesGuard.shared.allowsUnlock }
			// Created now rather than at the first dark scan, so a brightness boost left
			// behind by a quit mid-scan is put back as soon as Gaze opens again.
			_ = LockScreenLight.shared
			// Load the face and anti-spoof models once, in the background, so the first
			// scan after launch (lock screen or App Lock) doesn't stop to load them.
			let embedder = AppServices.shared.store.embedder
			Task.detached(priority: .utility) {
				embedder.warmUp()
				SpoofDetector.shared?.warmUp()
				IrisLocator.warmUp()
			}
			StartupTiming.measure(label: "tamper-guard") { TamperGuard.shared.start() }
			StartupTiming.measure(label: "unlock-triggers") { AppServices.shared.startUnlockTrigger() }
			StartupTiming.measure(label: "app-lock") { AppServices.shared.syncAppLock() }
			StartupTiming.measure(label: "autofill") { AppServices.shared.syncAutofill() }
			GazeStatusBroadcast.start { Preferences.shared.broadcastStatus }
			AtollBridge.shared.start()
			// Looks for a new release shortly after launch, then daily. See
			// `startScheduledChecks` for why this is not left to the button in Settings.
			StartupTiming.measure(label: "update-scheduling") { ReleaseUpdateChecker.shared.startScheduledChecks() }
			StartupTiming.measure(label: "screenshot-mode") { AppServices.shared.runLockScreenShootIfRequested() }
			AppServices.shared.runAppLockPreviewIfRequested()
			StartupTiming.measure(label: "invisible-window-sweep") { self.startInvisibleWindowSweep() }
			// Native TipKit guidance, normal launches only: review, scan-only and
			// browser-only modes neither configure TipKit nor mutate tip history.
			if AppServices.executionPolicy == .normal {
				StartupTiming.measure(label: "tips") { GazeTips.configure() }
			}
			StartupTiming.finish(label: "did-finish-launching-total", start: totalStart)
		}
	}

	/// Makes any invisible window of ours click-through, for as long as the app runs.
	///
	/// SwiftUI's `MenuBarExtra` leaves a window behind at alpha 0, layer 101, parked under
	/// the menu bar item — 191×128 of dead screen in the top-right corner. Layer 101 is above
	/// every ordinary window and an invisible window still swallows clicks, so that rectangle
	/// stops working *in other applications* until this app quits.
	///
	/// Two earlier attempts did not hold. `.menuBarExtraStyle(.menu)` removed the panel that
	/// was there permanently but not this one, which arrives when the menu is used; and
	/// hanging the cleanup off `NSMenu.didEndTrackingNotification` assumed a notification that
	/// evidently does not always arrive. Guessing at *when* it appears has been wrong twice,
	/// so this stops guessing and simply checks.
	///
	/// It does not order the window out — SwiftUI owns that window and closing something it
	/// thinks is open invites a different bug. Making it click-through fixes precisely the
	/// reported problem and changes nothing anyone can see, since the window is invisible.
	///
	/// The window is found through the window server rather than `NSApp.windows`, because it
	/// is not reliably in that list, then matched back to an `NSWindow` by number.
	/// Fast sweep while the stray window might be around, backing off when it isn't.
	private static let invisibleSweepFastInterval: TimeInterval = 2.0
	private static let invisibleSweepSlowInterval: TimeInterval = 60.0
	private static let invisibleSweepCleanThreshold = 10

	private var invisibleCleanSweeps = 0
	private var invisibleSweepIsSlow = false

	@MainActor
	private func startInvisibleWindowSweep() {
		Self.clearInvisibleWindows()
		invisibleCleanSweeps = 0
		scheduleInvisibleSweep(interval: Self.invisibleSweepFastInterval, slow: false)
		// The window arrives when the menu is used, so menu tracking re-arms the fast
		// sweep. Only a hint, not the cleanup itself: if the notification does not
		// arrive, the slow sweep still catches it.
		NotificationCenter.default.addObserver(
			forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main
		) { [weak self] _ in
			MainActor.assumeIsolated { self?.rearmInvisibleSweep() }
		}
	}

	@MainActor
	private func scheduleInvisibleSweep(interval: TimeInterval, slow: Bool) {
		invisibleWindowSweep?.invalidate()
		invisibleSweepIsSlow = slow
		let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
			MainActor.assumeIsolated {
				self?.invisibleSweepTick()
			}
		}
		// Common modes, or it stops firing while a menu is open — which is exactly when the
		// window in question appears.
		RunLoop.main.add(timer, forMode: .common)
		invisibleWindowSweep = timer
	}

	@MainActor
	private func invisibleSweepTick() {
		let fixed = Self.clearInvisibleWindows()
		if CommandLine.arguments.contains("--debug-windows") {
			Self.logAppWindows("tick")
		}
		guard fixed == 0 else {
			invisibleCleanSweeps = 0
			return
		}
		invisibleCleanSweeps += 1
		if invisibleCleanSweeps >= Self.invisibleSweepCleanThreshold && !invisibleSweepIsSlow {
			scheduleInvisibleSweep(interval: Self.invisibleSweepSlowInterval, slow: true)
		}
	}

	/// Back to the fast sweep: the stray window arrives when the menu is used.
	@MainActor
	private func rearmInvisibleSweep() {
		invisibleCleanSweeps = 0
		if invisibleSweepIsSlow {
			scheduleInvisibleSweep(interval: Self.invisibleSweepFastInterval, slow: false)
		}
	}

	/// Dumps what `NSApp.windows` actually contains, for diagnosing windows we cannot reach.
	@MainActor
	static func logAppWindows(_ note: String) {
		let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "Windows")
		logger.notice("--- NSApp.windows (\(note, privacy: .public)) ---")
		for w in NSApp.windows {
			logger.notice(
				"num=\(w.windowNumber) level=\(w.level.rawValue) alpha=\(w.alphaValue) visible=\(w.isVisible) ignoresMouse=\(w.ignoresMouseEvents) class=\(String(describing: type(of: w)), privacy: .public) frame=\(NSStringFromRect(w.frame), privacy: .public)"
			)
		}
	}

	/// Makes our invisible windows click-through. Returns how many were fixed.
	@MainActor
	@discardableResult
	static func clearInvisibleWindows() -> Int {
		let pid = ProcessInfo.processInfo.processIdentifier
		guard
			let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
				as? [[String: Any]]
		else { return 0 }

		var fixed = 0
		for entry in list {
			guard
				(entry[kCGWindowOwnerPID as String] as? Int32) == pid,
				let alpha = entry[kCGWindowAlpha as String] as? Double, alpha < 0.01,
				let number = entry[kCGWindowNumber as String] as? Int,
				let window = NSApp.window(withWindowNumber: number),
				!window.ignoresMouseEvents
			else { continue }

			window.ignoresMouseEvents = true
			fixed += 1
			Logger(subsystem: "com.gazeunlock.Gaze", category: "Windows")
				.notice("Made an invisible window click-through: \(number)")
		}
		return fixed
	}

	func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
		MainActor.assumeIsolated {
			TamperGuard.shared.authorizeQuit() ? .terminateNow : .terminateCancel
		}
	}
}

// MARK: - Menu bar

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

/// Stores the Settings-opening closure wherever a live view holds `openWindow`.
///
/// On both the menu bar label and the Settings window itself: with the icon hidden
/// there is no label, and reopening Gaze (Spotlight, Finder, Dock) must still open
/// Settings rather than silently doing nothing.
private struct SettingsOpenerSetup: View {
	@Environment(\.openWindow) private var openWindow

	var body: some View {
		Color.clear
			.frame(width: 0, height: 0)
			.accessibilityHidden(true)
			.onAppear {
				AppActivation.openSettings = {
					AppActivation.bringToFront(userInitiated: true)
					openWindow(id: "settings")
				}
				SettingsNavigator.shared.presentSettings = AppActivation.openSettings
			}
	}
}

private struct GazeStatusItemLabel: View {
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

	var body: some View {
		// Problem states open Settings; informational states stay text. The row
		// never toggles, enrolls, or unlocks — it only presents Settings.
		if menuStatusOpensSettings {
			Button {
				AppActivation.bringToFront(userInitiated: true)
				openWindow(id: "settings")
			} label: {
				Label(menuStatus, systemImage: "exclamationmark.triangle")
			}
		} else {
			Label(menuStatus, systemImage: preferences.isPaused ? "pause.circle" : "faceid")
		}

		Divider()

		// Quick actions, above the windows that open. Locking is the thing you came here
		// to do; the rest is configuration.
		if store.isEnrolled {
			if preferences.isPaused {
				Button(tr("Resume Gaze", "恢复 Gaze"), systemImage: "play.circle") { preferences.resume() }
			} else {
				Menu(tr("Pause Gaze", "暂停 Gaze"), systemImage: "pause.circle") {
					ForEach(Preferences.PauseSpan.allCases) { span in
						Button(span.title) { preferences.pause(for: span.seconds) }
					}
				}
			}
			Button(tr("Lock Screen Now", "立即锁定屏幕"), systemImage: "lock") { ScreenLock.now() }
				.keyboardShortcut("l")

			Divider()
		}

		// Shown whether or not a face is enrolled — there can be more than one now,
		// and the menu was the only way in for anyone who never opens Settings.
		if store.canAddFace {
			Button(store.isEnrolled ? tr("Add a Face…", "添加面容…") : tr("Set Up Gaze…", "设置 Gaze…"),
				systemImage: store.isEnrolled ? "person.crop.circle.badge.plus" : "faceid") {
				if store.isEnrolled { SetupRequest.begin() } else { SetupRequest.beginOnboarding() }
				AppActivation.bringToFront()
				openWindow(id: "enrollment")
			}
		}
		if store.isEnrolled {
			Button(tr("Test Recognition…", "测试识别…"), systemImage: "viewfinder") {
				AppActivation.bringToFront()
				openWindow(id: "test")
			}
		}
		Button(tr("Settings…", "设置…"), systemImage: "gearshape") {
			AppActivation.bringToFront(userInitiated: true)
			openWindow(id: "settings")
		}

		Divider()

		LanguageMenu()

		Divider()

		Button(tr("Quit Gaze", "退出 Gaze"), systemImage: "power") { NSApp.terminate(nil) }
			.keyboardShortcut("q")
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
		Menu(tr("Language", "语言"), systemImage: "globe") {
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
		}
	}
}

/// Wraps the enrolment flow so it can dismiss its own window.
struct EnrollmentWindow: View {

	let store: FaceEnrollmentStore

	@Environment(\.dismissWindow) private var dismissWindow
	@Environment(\.openWindow) private var openWindow

	var body: some View {
		// One setup flow, whether or not FaceIDKit is linked.
		//
		// It used to branch here, so a checkout without the framework got a
		// completely different setup screen — the first thing every user sees being
		// the one part no contributor could look at. `SetupMark` absorbs the
		// difference now: same flow, plainer animations.
		SetupFlow(store: store) {
			dismissWindow(id: "enrollment")
		}
		// The walkthrough on its own: Settings steps out while it is open and comes back after.
		.onAppear { SettingsWindowStash.hide() }
		.onDisappear { SettingsWindowStash.restore() }
		.task {
			// Settings has no way in but the menu bar, which makes it the one window that
			// cannot be opened from a script — so checking a change to it meant clicking
			// through the menu by hand every rebuild. `--settings` opens it straight from
			// the command line.
			//
			// It lives here because this window is the only scene guaranteed to exist at
			// launch, so it is the only savedApp holding an `openWindow` this early.
			// Same trick as `--settings`: this window is the only scene guaranteed to
			// exist at launch, so it is the only savedApp holding an `openWindow` early
			// enough to hand off to another one.
			//
			// Launch flags apply to the presentation launch made, not to every one.
			//
			// `CommandLine.arguments` never changes, and this `task` runs each time the
			// window is presented — so reading the flags unguarded let a debug argument
			// hijack every later opening for the life of the process. Under `--settings`,
			// pressing "Add a Face" opened this window, whose task found `--settings` still
			// set, dismissed itself and re-opened Settings: the flow vanished the instant it
			// appeared. `SetupFlow.consumeLaunchStep` carries the same fix for
			// `--setup-step`, for the same reason.
			//
			// Asked as "did somebody ask for this window", not as "is this the first time it
			// has appeared". Counting presentations was the obvious version and it broke the
			// flags outright: the task runs more than once at launch, so the first run spent
			// the one permitted use and was then torn down before it could act, leaving the
			// second run with nothing to do. A deliberate open always announces itself
			// through `SetupRequest.begin()`, which is a fact about intent rather than about
			// ordering, and cannot be raced.
			let isLaunchPresentation = !SetupRequest.isDeliberateOpen

			if isLaunchPresentation, CommandLine.arguments.contains("--capture-dataset") {
				try? await Task.sleep(for: .milliseconds(200))
				AppActivation.bringToFront()
				openWindow(id: "dataset")
				dismissWindow(id: "enrollment")
				return
			}

			if isLaunchPresentation, CommandLine.arguments.contains("--settings") {
				// One runloop turn before opening. `openWindow` called while the scene graph
				// is still being set up is dropped silently — the flag looked ignored.
				//
				// Open first, dismiss second, too: dismissing this window tears down the
				// view running this very task, so anything after it never runs.
				try? await Task.sleep(for: .milliseconds(200))
				AppActivation.bringToFront()
				openWindow(id: "settings")
				dismissWindow(id: "enrollment")
				return
			}

			// `--setup` keeps this window open even when a face is already enrolled.
			// Without it, working on the setup flow means clicking the menu bar item
			// after every rebuild, because launch dismisses the window for anyone who is
			// already set up — which, once you have tested it once, is you.
			if isLaunchPresentation, CommandLine.arguments.contains("--setup") {
				AppActivation.bringToFront()
				return
			}

			AppActivation.bringToFront(userInitiated: SetupRequest.isDeliberateOpen)
		}
		.onDisappear { AppActivation.returnToBackgroundIfIdle() }
	}
}

/// Settings, put away while the walkthrough is open, so the walkthrough is the only thing on
/// screen, then brought back where it was when the walkthrough closes.
@MainActor enum SettingsWindowStash {
	private static var hidden: [NSWindow] = []

	static func hide() {
		let windows = NSApp.windows.filter { $0.isVisible && $0.identifier?.rawValue.hasPrefix("settings") == true }
		guard !windows.isEmpty else { return }
		hidden = windows
		NSAnimationContext.runAnimationGroup({ context in
			context.duration = 0.2
			for window in windows { window.animator().alphaValue = 0 }
		}, completionHandler: {
			MainActor.assumeIsolated {
				for window in windows where hidden.contains(window) {
					window.orderOut(nil)
					window.alphaValue = 1
				}
			}
		})
	}

	static func restore() {
		let windows = hidden
		hidden = []
		for window in windows {
			window.alphaValue = 0
			window.orderFront(nil)
		}
		windows.last?.makeKey()
		NSAnimationContext.runAnimationGroup { context in
			context.duration = 0.25
			for window in windows { window.animator().alphaValue = 1 }
		}
	}
}
