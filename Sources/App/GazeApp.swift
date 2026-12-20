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
enum StartupTiming {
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
		// Gaze's own panel, in its glass and colour (tiles for where things stand, grouped rows
		// with their symbols). The window it lives in is hidden at alpha 0 between uses; the
		// invisible-window sweep makes it click-through then, and hands its clicks back the
		// moment it opens (see AppDelegate.clearInvisibleWindows).
		.menuBarExtraStyle(.window)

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
		// Back in the Dock, where macOS shows the bundle's icon: the coloured one goes back on.
		AppIconColour.reshow()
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

/// Stores the Settings-opening closure wherever a live view holds `openWindow`.
///
/// On both the menu bar label and the Settings window itself: with the icon hidden
/// there is no label, and reopening Gaze (Spotlight, Finder, Dock) must still open
/// Settings rather than silently doing nothing.
struct SettingsOpenerSetup: View {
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
