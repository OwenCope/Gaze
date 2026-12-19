import AppKit
import SwiftUI
import os

/// Owns the lock screen capsule window.
///
/// The window is created when the screen locks and destroyed when it unlocks, rather than
/// kept around hidden. That matches how the space adoption works — a window has to exist
/// and be on screen before it can be moved into the lock screen space, since SkyLight
/// addresses it by window number.
@MainActor
final class NotchCapsuleController {

	private static let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "NotchCapsule")
	private static let horizontalInset: CGFloat = 20

	/// Asked of the window server rather than remembered, for the diagnostic line below.
	private static func screenIsLocked() -> Bool {
		guard
			let session = CGSessionCopyCurrentDictionary() as? [String: Any],
			let locked = session["CGSSessionScreenIsLocked"] as? Bool
		else { return false }
		return locked
	}

	/// One screen's panel. Every display gets its own, with its own model: each screen can
	/// have a different notch, wallpaper and brightness behind it.
	@MainActor
	private final class HostedPanel {
		let screenID: CGDirectDisplayID
		/// One model for the panel's whole lifetime. Mutating it animates; replacing the
		/// hosting view's root would reset the view's state and animate nothing.
		let model = NotchCapsuleModel()
		var window: NSWindow?
		var host: NSHostingView<AnyView>?
		var contentSize: CGSize = .zero
		var builtChallengeRoom: CGFloat = 0
		var builtCutoutWidth: CGFloat = 0
		var builtHasNotch = false
		/// Height of the region hidden behind the physical cutout, so the glyph can be
		/// centred in the visible part rather than in the whole window.
		var notchInset: CGFloat = 0
		/// Which wallpaper and window frame the current backdrop was cut for.

		init(screenID: CGDirectDisplayID) { self.screenID = screenID }
	}

	private var panels: [HostedPanel] = []
	private var expansionTask: Task<Void, Never>?
	private var dismissalTask: Task<Void, Never>?
	private var frontTask: Task<Void, Never>?
	private var screenObserver: NSObjectProtocol?
	/// Last VoiceOver announcement, so the same challenge prompt is not read twice.
	private var lastAnnouncedText: String?

	private static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
		(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
	}

	/// Each mounted panel with the screen it belongs to, for the screens still attached.
	private var mounted: [(panel: HostedPanel, screen: NSScreen)] {
		let screens = NSScreen.screens
		return panels.compactMap { panel in
			screens.first { Self.displayID(of: $0) == panel.screenID }.map { (panel, $0) }
		}
	}

	/// True when the panels no longer match the screens: one was plugged in or taken away.
	private var screensChanged: Bool {
		Set(panels.map(\.screenID)) != Set(NSScreen.screens.map(Self.displayID(of:)))
	}

	/// False for the panel shown on an unlocked desktop (admin prompts): there is no
	/// lock-screen space to move it into, and it should sit with ordinary windows.
	private let usesLockScreenSpace: Bool

	init(usesLockScreenSpace: Bool = true) {
		self.usesLockScreenSpace = usesLockScreenSpace
	}

	/// Last build outcome, so the missing-space state is readable from Settings diagnostics rather than the log alone.
	private(set) static var lastBuildOutcome: (message: String, at: Date)?

	/// Non-activating floating panel, so it never takes focus or enters the
	/// lock screen's input path. Follows the approval-panel prototype:
	/// borderless + nonactivating, floating, key only if needed (which, with
	/// `canBecomeKey == false` below, is never).
	private final class UnfocusableWindow: NSPanel {
		override var canBecomeKey: Bool { false }
		override var canBecomeMain: Bool { false }
	}

	// MARK: - Presentation

	func show(phase: NotchCapsuleModel.Phase = .scanning) {
		dismissalTask?.cancel()
		Self.broadcast(phase)
		announce(phase: phase)
		present(phase: phase)
		syncLookTarget(for: phase)
		keepInFront()
	}

	/// Notch apps that also draw on the lock screen move their own windows when the pointer comes
	/// to the notch: Droppy's notch landed in front of the panel and cut into it. A scan started by
	/// hovering is exactly that moment, so the panel comes back to the front a few times over the
	/// next second and a half, after they have reacted.
	private func keepInFront() {
		frontTask?.cancel()
		frontTask = Task { [weak self] in
			var waited = 0.0
			for moment in [0.15, 0.4, 0.8, 1.5] {
				do { try await Task.sleep(for: .seconds(moment - waited)) } catch { return }
				waited = moment
				guard let self else { return }
				for (panel, _) in self.mounted {
					guard let window = panel.window, window.isVisible else { continue }
					window.orderFrontRegardless()
					if self.usesLockScreenSpace { LockScreenSpace.shared.adopt(window) }
				}
			}
		}
	}

	/// Puts a panel on every screen, building the ones that are missing, and grows them out.
	private func present(phase: NotchCapsuleModel.Phase) {
		let needsMount = panels.isEmpty || screensChanged || panels.contains { $0.window == nil }
		if needsMount {
			expansionTask?.cancel()
			expansionTask = nil
			tearDownPanels()
			for screen in NSScreen.screens {
				let panel = HostedPanel(screenID: Self.displayID(of: screen))
				configure(panel.model, on: screen, phase: phase)
				panel.model.isExpanded = false
				build(panel, on: screen)
				panels.append(panel)
			}
			observeScreenChanges()
			if !LockScreenSpace.shared.isAvailable {
				Self.lastBuildOutcome = (
					tr("No lock screen space; capsule will only show when unlocked.",
						"没有可用的锁屏空间；胶囊只会在解锁后显示。"), Date())
				Self.logger.notice("No lock screen space; capsule will only show when unlocked.")
			} else {
				Self.lastBuildOutcome = nil
			}
		} else {
			for (panel, screen) in mounted {
				configure(panel.model, on: screen, phase: phase)
				refit(panel, on: screen)
			}
		}

		for (panel, screen) in mounted {
			guard let window = panel.window else { continue }
			window.alphaValue = 1
			window.orderFrontRegardless()
			Self.logger.notice(
				"show: window \(window.windowNumber) display \(panel.screenID) level \(window.level.rawValue) visible \(window.isVisible) locked \(Self.screenIsLocked())"
			)
			// After ordering in, never before: the window number does not exist until then.
			if usesLockScreenSpace { LockScreenSpace.shared.adopt(window) }
		}
		guard !panels.isEmpty else { return }

		// The window itself does not fade — the panel grows out of the notch instead.
		// Fading the window would make the part behind the cutout briefly visible as a
		// ghost over the menu bar.
		// Expanded on a short delay, not on the next runloop turn.
		//
		// `DispatchQueue.main.async` fired before the hosting view had mounted, so the
		// change landed with nothing observing it and the panel stayed collapsed. The view
		// needs to exist and be on screen first; a frame or two is enough.
		if needsMount {
			let built = panels.map(ObjectIdentifier.init)
			expansionTask = Task { [weak self] in
				do {
					try await Task.sleep(for: .milliseconds(60))
				} catch { return }
				guard let self, self.panels.map(ObjectIdentifier.init) == built else { return }
				for panel in self.panels { panel.model.isExpanded = true }
				self.expansionTask = nil
			}
		} else if expansionTask == nil {
			for panel in panels { panel.model.isExpanded = true }
		}
	}

	/// Everything the panel reads from settings and the screen it sits on.
	private func configure(_ model: NotchCapsuleModel, on screen: NSScreen, phase: NotchCapsuleModel.Phase) {
		model.phase = phase
		// The window server's glass, drawn from what is really behind the panel: the lock screen
		// while the Mac is locked, then the desktop coming in as it unlocks. The same glass
		// throughout, so the unlock has nothing to swap.
		model.isLiveWindow = true
		model.lightBehind = WallpaperBrightness.isLight(on: screen)
		model.style = Preferences.shared.notchStyle
		model.shape = NotchMetrics.panelShape(for: screen)
		model.glyphPlacement = Preferences.shared.glyphPlacement
		model.usesNativeAnimation = Preferences.shared.nativeUnlockAnimation
		model.animationColour = Preferences.shared.unlockAnimationColour
		model.transparency = Preferences.shared.notchTransparency
		model.tint = Preferences.shared.notchTint
		model.tintStrength = Preferences.shared.notchTintStrength
		model.blackReach = Preferences.shared.notchBlackReach
		model.showsCaptions = Preferences.shared.showNotchCaptions
	}

	func update(phase: NotchCapsuleModel.Phase) {
		guard let first = panels.first else { return }
		let previous = first.model.phase
		for panel in panels {
			panel.model.phase = phase
			panel.model.showsCaptions = Preferences.shared.showNotchCaptions
			// Re-read here as well as on show: the mark is what the animation setting
			// changes, and a setting that only applied to the next lock screen would be
			// one you had to lock twice to see.
			panel.model.usesNativeAnimation = Preferences.shared.nativeUnlockAnimation
			panel.model.animationColour = Preferences.shared.unlockAnimationColour
		}
		if phase != previous {
			announce(phase: phase)
		}
		Self.broadcast(phase)
		syncLookTarget(for: phase)
	}

	/// Mirrors the panel on the public status feed. The movement is read back from the
	/// prompt's symbol and hint because the phase carries no other record of it.
	private static func broadcast(_ phase: NotchCapsuleModel.Phase) {
		switch phase {
		case .locked:
			// Back at rest: the scan has stopped even when nobody was found, so other islands
			// showing it (DynamicLake, Atoll) close too.
			GazeStatusBroadcast.scanStopped()
		case .unlocked:
			break
		case .scanning:
			GazeStatusBroadcast.scanStarted()
		case .challenge(_, let symbol, let hintX, _, _, let isReturningToRest):
			let movement: GazeStatusBroadcast.Movement? = switch symbol {
			case _ where isReturningToRest: nil
			case "arrowshape.left.fill": .turnLeft
			case "arrowshape.right.fill": .turnRight
			case "arrowshape.down.fill": .nod
			case "mouth.fill": .openMouth
			case "eye.fill": hintX == 0 ? .blink : .followLight
			default: nil
			}
			if let movement { GazeStatusBroadcast.challenge(movement) } else { GazeStatusBroadcast.scanStarted() }
		case .pending, .success:
			GazeStatusBroadcast.recognised()
		case .notRecognised:
			GazeStatusBroadcast.notRecognised()
		case .spoofRejected:
			GazeStatusBroadcast.spoofRejected()
		case .unavailable(let message):
			// Codes, not the sentence: the sentences are copy and may change.
			let reason: GazeStatusBroadcast.Reason =
				if message.contains("paused") { .paused }
				else if message.contains("Too many") { .lockedOut }
				else if message.contains("password changed") { .passwordChanged }
				else if message.contains("camera") { .cameraNotResponding }
				else if message.contains("check faces") { .recognitionUnavailable }
				else if message.contains("type your password") { .passwordEntryFailed }
				else { .other }
			GazeStatusBroadcast.unavailable(reason)
		}
	}

	/// The edge light follows the look prompts and nothing else: up while an
	/// outward look is asked for, down for every other phase. Blink shares the
	/// look symbol but has no sideways hint, so the hint check keeps it out.
	private func syncLookTarget(for phase: NotchCapsuleModel.Phase) {
		if case .challenge(_, let symbol, let hintX, _, _, let isReturningToRest) = phase,
			symbol == "eye.fill", !isReturningToRest, hintX != 0 {
			LookTargetOverlay.shared.show(side: hintX < 0 ? .leading : .trailing)
		} else {
			LookTargetOverlay.shared.hide()
		}
	}

	/// Reads the new phase for VoiceOver, if it has anything worth saying.
	private func announce(phase: NotchCapsuleModel.Phase) {
		let text: String?
		switch phase {
		case .locked:
			text = nil
		case .scanning:
			text = tr("Looking for your face", "正在寻找你的面部")
		case .notRecognised:
			text = tr("Face not recognised", "未识别到面部")
		case .spoofRejected:
			text = tr("That looked like a photo or a screen", "看起来像是照片或屏幕")
		case .unavailable(let message):
			text = message
		case .challenge(_, _, _, _, _, let isReturningToRest) where isReturningToRest:
			text = tr("Now look back at the screen", "现在请重新看向屏幕")
		case .challenge(let prompt, _, _, _, _, _):
			text = prompt.isEmpty ? nil : prompt
		case .pending:
			text = tr("Waiting for macOS", "正在等待 macOS")
		case .success, .unlocked:
			text = tr("Unlocked", "已解锁")
		}
		guard let text else { return }
		// The prompt is the announcement for challenges, so the same words twice in
		// a row mean nothing new happened — other phases always read on change.
		if case .challenge = phase, text == lastAnnouncedText { return }
		lastAnnouncedText = text
		announceForVoiceOver(text)
	}

	var canPresentGuidance: Bool {
		guard !panels.isEmpty, LockScreenSpace.shared.isAvailable else { return false }
		return panels.allSatisfy { $0.window?.isVisible == true && $0.model.isExpanded }
	}

	/// Whether the pointer is on the panel at rest on the lock screen: the padlock in the
	/// menu bar beside the notch, or the square under the notch or round the camera. The
	/// window lets clicks through, so this reads where the pointer is rather than events.
	func isPointerOverLockedIsland() -> Bool {
		let pointer = NSEvent.mouseLocation
		for (panel, screen) in mounted where panel.model.phase == .locked && panel.window?.isVisible == true {
			let frame = screen.frame
			let cutout = NotchMetrics.cutout(on: screen)
			let band = NotchMetrics.height(on: screen)
			let area: CGRect
			switch panel.model.shape {
			case .attached, .notch:
				// The resting bar: the notch and the padlock beside it, in the menu bar.
				let width = (cutout?.size.width ?? 180) + 2 * 70
				area = CGRect(x: frame.midX - width / 2, y: frame.maxY - band - 6, width: width, height: band + 6)
			case .island, .dynamicIsland:
				// The square, from the top of the screen down past its foot.
				let side = DynamicIslandMetrics.cameraSquare + 16
				let depth = band + DynamicIslandMetrics.topGap + DynamicIslandMetrics.cameraSquare + 8
				area = CGRect(x: frame.midX - side / 2, y: frame.maxY - depth, width: side, height: depth)
			}
			if area.contains(pointer) { return true }
		}
		return false
	}

	func hide(after delay: TimeInterval = 0) {
		LookTargetOverlay.shared.hide()
		GazeStatusBroadcast.scanStopped()
		dismissalTask?.cancel()
		guard !panels.isEmpty else { return }
		let built = panels.map(ObjectIdentifier.init)
		dismissalTask = Task { [weak self] in
			do {
				try await Task.sleep(for: .seconds(max(0, delay)))
			} catch { return }
			guard let self, self.panels.map(ObjectIdentifier.init) == built else { return }

			self.expansionTask?.cancel()
			self.expansionTask = nil
			for panel in self.panels { panel.model.isExpanded = false }

			let teardownDelay = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
				? 0 : NotchAnimation.teardownDelay
			do {
				try await Task.sleep(for: .seconds(teardownDelay))
			} catch { return }
			guard self.panels.map(ObjectIdentifier.init) == built else { return }
			self.tearDownPanels()
			self.stopObservingScreenChanges()
			self.dismissalTask = nil
		}
	}

	/// Takes every panel off the screen at once, with no animation.
	private func tearDownPanels() {
		frontTask?.cancel()
		frontTask = nil
		for panel in panels {
			if let window = panel.window {
				LockScreenSpace.shared.release(window)
				// Cleared as well as ordered out: a window adopted into the lock-screen space
				// could linger on another display when ordering it out was all it was asked.
				window.alphaValue = 0
				window.orderOut(nil)
			}
			panel.window = nil
			panel.host = nil
		}
		panels.removeAll()
	}


	// MARK: - Construction

	private func geometry(on screen: NSScreen) -> (
		windowFrame: NSRect, contentSize: CGSize, notchInset: CGFloat, challengeRoom: CGFloat
	) {
		// Match the cutout exactly and hang directly off its bottom edge, so the panel
		// reads as the notch extending rather than a pill floating beneath it.
		// Falls back to a sensible pill on a screen with no notch.
		let notchHeight = NotchMetrics.height(on: screen)

		// Wider than the physical cutout on purpose.
		//
		// Matching the cutout exactly seemed right, but notch apps — Dynamic Lake among
		// them — draw a wider bar over that area, and a panel at the true cutout width
		// steps in narrower underneath it. The mismatch is what reads as wrong. This
		// matches the island those apps present rather than the hardware behind it.
		// Measured off Dynamic Lake's own panel: ~280pt across on a 179pt cutout.
		let notchWidth = (NotchMetrics.width(on: screen) ?? 180) * 1.56
			+ Preferences.shared.notchWidthAdjust

		// The window spans the notch as well as the area below it, so the black runs
		// continuously from the physical cutout into the panel.
		//
		// Sitting it directly *below* the notch left a seam along the top edge: the
		// cutout is true black, the wallpaper behind the menu bar usually is not, and the
		// join between them read as a border. Overlapping removes the join entirely — the
		// part behind the cutout is simply never seen.
		// Also measured: the panel hangs ~66pt below the menu bar, not the 38 I guessed.
		// The short drop was what made it read as a stub rather than a panel.
		// The island is a separate object below the housing, so the window has to carry the
		// gap and the island's own height on top of what an attached drop needs — plus room
		// underneath for its shadow.
		//
		// With the window ending exactly where the island ends, the shadow was clipped flat
		// against the bottom edge and drew a straight line across the wallpaper. That line is
		// precisely how you can tell a floating object is really a window. The card has
		// a fixed size, so the extra height stays empty margin.
		let hasNotch = NotchMetrics.hasNotch(on: screen)
		// This screen's own shape: with a notch, or without one.
		let shape = NotchMetrics.panelShape(for: screen)
		let isIsland = shape == .dynamicIsland
		let isDynamicIsland = shape == .island
		let isEarFlank =
			shape == .attached
			&& Preferences.shared.glyphPlacement == .ear && hasNotch
		let cutout = NotchMetrics.width(on: screen) ?? 180
		// Notch: a tab exactly as wide as the housing and nearly square with it, as
		// Benteltje drew it, rather than the wider slab.
		let isNotchTab = shape == .notch
		let tabSide = cutout + Preferences.shared.notchWidthAdjust
		// Always reserved, captions or not. Tying this to the captions toggle made the
		// panel a third shorter for anyone who turned captions off, and the owner's
		// call is that the panel keeps its size — the toggle hides words, it does not
		// shrink the thing. Do not make this conditional again.
		//
		// The island, the dynamic island and the ear flank carry their captions inline,
		// so none reserves room below.
		let challengeRoom: CGFloat = (isIsland || isDynamicIsland || isEarFlank) ? 0 : 30
		let dropHeight =
			(isIsland ? IslandMetrics.dropHeight + challengeRoom
				// Floating with no notch sits high and is bigger: room for all of it and its shadow.
				: isDynamicIsland ? (NotchMetrics.cutout(on: screen)?.isIsland == true
					? DynamicIslandMetrics.dropHeight
					: hasNotch
					? max(DynamicIslandMetrics.dropHeight, DynamicIslandMetrics.topGap
						+ DynamicIslandMetrics.notchedSquare(cutout) + DynamicIslandMetrics.shadowRoom)
					: max(DynamicIslandMetrics.dropHeight, DynamicIslandMetrics.notchlessTop
						+ DynamicIslandMetrics.notchlessSquare + DynamicIslandMetrics.shadowRoom - notchHeight)) + challengeRoom
				: isEarFlank ? 8 + challengeRoom
				: isNotchTab ? max(66 + challengeRoom, tabSide - notchHeight)
				: 66 + challengeRoom)
			+ Preferences.shared.notchHeightAdjust
		// The ear flank widens its face side to fit a caption (EarFlankMetrics in
		// NotchCapsule: 54pt flank, 6pt gap, up to 170pt of words, 4pt padding) and
		// stays centred on the cutout, so the window holds that on both sides. The
		// card and the dynamic island both grow to fit their words, up to a limit.
		let contentWidth =
			isDynamicIsland ? max(notchWidth, DynamicIslandMetrics.maxWidth + 8)
			: isIsland ? max(notchWidth, IslandMetrics.windowWidth)
			: isEarFlank ? max(notchWidth, cutout + 2 * (54 + 6 + 170 + 4))
			: isNotchTab ? tabSide : notchWidth
		let panelFrame = NotchMetrics.panelFrame(
			size: CGSize(width: contentWidth, height: notchHeight + dropHeight),
			screenFrame: screen.frame,
			scale: screen.backingScaleFactor)
		let size = panelFrame.size
		// The Notch tab's resting bar reaches 36 points past the housing either side, with its
		// flares, beyond the tab's own width.
		let sideRoom = isNotchTab ? max(Self.horizontalInset, 36 + 12) : Self.horizontalInset
		let frame = panelFrame.insetBy(dx: -sideRoom, dy: 0)
		return (frame, size, notchHeight, challengeRoom)
	}

	private func build(_ panel: HostedPanel, on screen: NSScreen) {
		let next = geometry(on: screen)
		let notchHeight = next.notchInset
		let size = next.contentSize
		let frame = next.windowFrame
		let windowSize = frame.size
		panel.contentSize = size
		panel.notchInset = notchHeight
		panel.builtChallengeRoom = next.challengeRoom
		panel.builtCutoutWidth = NotchMetrics.width(on: screen) ?? 180
		panel.builtHasNotch = NotchMetrics.hasNotch(on: screen)

		let window = UnfocusableWindow(
			contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
		window.isFloatingPanel = true
		window.becomesKeyOnlyIfNeeded = true
		window.isOpaque = false
		window.backgroundColor = .clear
		window.hasShadow = false
		window.ignoresMouseEvents = true
		// Above the fullscreen staging window (LockScreenShoot at .screenSaver)
		// and above other notch apps, not below them.
		//
		// This was `.mainMenu + 2` — level 26 — while Dynamic Lake draws its bar at 104. On
		// the lock screen that put their bar over ours, which was survivable for the attached
		// panel and the island because both hang *below* the band and the part underneath
		// still showed. In ear mode nothing hangs below: the padlock and the mark both live
		// inside the menu bar band, so the whole indicator disappeared under their bar and
		// selecting "on the ear" looked like it did nothing at all.
		//
		// This window only exists while the screen is locked, and for those few seconds its
		// status is the thing worth seeing.
		window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 4)
		window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
		window.hidesOnDeactivate = false

		let host = NSHostingView(rootView: capsuleView(
			panel.model, on: screen, size: size, windowSize: windowSize, notchHeight: notchHeight))
		host.frame = NSRect(origin: .zero, size: windowSize)
		window.contentView = host

		panel.window = window
		panel.host = host
	}

	/// Moves and resizes a mounted panel to its screen's current geometry.
	private func refit(_ panel: HostedPanel, on screen: NSScreen) {
		guard let window = panel.window else { return }
		let next = geometry(on: screen)
		guard next.windowFrame != window.frame || next.contentSize != panel.contentSize
			|| next.notchInset != panel.notchInset || next.challengeRoom != panel.builtChallengeRoom
			|| (NotchMetrics.width(on: screen) ?? 180) != panel.builtCutoutWidth
			|| NotchMetrics.hasNotch(on: screen) != panel.builtHasNotch
		else { return }
		// Resizing the window alone leaves the capsule using the dimensions captured
		// by its original root view. Refresh both, keeping the observable model.
		panel.host?.rootView = capsuleView(
			panel.model, on: screen, size: next.contentSize,
			windowSize: next.windowFrame.size, notchHeight: next.notchInset)
		window.setFrame(next.windowFrame, display: true)
		panel.host?.frame = NSRect(origin: .zero, size: next.windowFrame.size)
		panel.contentSize = next.contentSize
		panel.notchInset = next.notchInset
		panel.builtChallengeRoom = next.challengeRoom
		panel.builtCutoutWidth = NotchMetrics.width(on: screen) ?? 180
		panel.builtHasNotch = NotchMetrics.hasNotch(on: screen)
	}

	/// The panel is built when the screen locks, often while the display is asleep. On
	/// wake the display can report new geometry (scaled resolutions such as More Space
	/// change the point size of the screen), and a panel placed for the old geometry sits
	/// off-centre under the notch (#112). Re-fit whenever macOS says the screens changed.
	private func observeScreenChanges() {
		guard screenObserver == nil else { return }
		screenObserver = NotificationCenter.default.addObserver(
			forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
		) { [weak self] _ in
			MainActor.assumeIsolated { self?.screenParametersChanged() }
		}
	}

	private func stopObservingScreenChanges() {
		if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
		screenObserver = nil
	}

	/// A display plugged in or taken away while locked gets its panel, or loses it, at once;
	/// otherwise each panel is refitted where it is.
	private func screenParametersChanged() {
		guard let first = panels.first, dismissalTask == nil else { return }
		if screensChanged {
			present(phase: first.model.phase)
			return
		}
		for (panel, screen) in mounted {
			refit(panel, on: screen)
		}
	}

	private func capsuleView(_ model: NotchCapsuleModel, on screen: NSScreen, size: CGSize, windowSize: CGSize,
		notchHeight: CGFloat) -> AnyView {
		AnyView(
			NotchCapsule(
				model: model, width: size.width, height: size.height,
				notchInset: notchHeight,
				cutoutWidth: NotchMetrics.width(on: screen) ?? 180,
				hasNotch: NotchMetrics.hasNotch(on: screen),
				islandCutout: NotchMetrics.cutout(on: screen).flatMap { $0.isIsland ? $0 : nil })
				.frame(width: windowSize.width, height: windowSize.height, alignment: .top))
	}

	// No render(): the model drives the view, so there is nothing to rebuild.
}

/// Posts a VoiceOver announcement, and does nothing when VoiceOver is off.
fileprivate func announceForVoiceOver(_ text: String) {
	guard !text.isEmpty, NSWorkspace.shared.isVoiceOverEnabled else { return }
	NSAccessibility.post(
		element: NSApp as Any,
		notification: .announcementRequested,
		userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
}
