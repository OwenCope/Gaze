import AppKit
import AVFoundation
import Darwin
import SwiftUI
import os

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
