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

	/// One screen's panel, with its own model because each screen can have a
	/// different shape, notch, wallpaper brightness and backdrop.
	@MainActor
	private final class HostedPanel {
		let screenID: CGDirectDisplayID
		let model = NotchCapsuleModel()
		var window: NSWindow?
		var host: NSHostingView<AnyView>?
		var contentSize: CGSize = .zero
		var builtChallengeRoom: CGFloat = 0
		/// Height of the region hidden behind the physical cutout, so the glyph can be
		/// centred in the visible part rather than in the whole window.
		var notchInset: CGFloat = 0
		var backdropKey: String?

		init(screenID: CGDirectDisplayID) {
			self.screenID = screenID
		}
	}

	private var panels: [HostedPanel] = []
	private var expansionTask: Task<Void, Never>?
	private var dismissalTask: Task<Void, Never>?
	/// Last VoiceOver announcement, so the same challenge prompt is not read twice.
	private var lastAnnouncedText: String?

	private static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
		(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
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

		let screens = NSScreen.screens
		let screenIDs = screens.map { Self.displayID(of: $0) }
		let needsMount = panels.isEmpty
			|| Set(panels.map(\.screenID)) != Set(screenIDs)
			|| panels.contains(where: { $0.window == nil })
		if needsMount {
			expansionTask?.cancel()
			expansionTask = nil
			tearDownPanelsImmediately()
			for screen in screens {
				let panel = HostedPanel(screenID: Self.displayID(of: screen))
				configure(panel.model, on: screen, phase: phase)
				panel.model.isExpanded = false
				build(panel, on: screen)
				panels.append(panel)
			}
		} else {
			for panel in panels {
				guard let screen = screens.first(where: { Self.displayID(of: $0) == panel.screenID }) else { continue }
				configure(panel.model, on: screen, phase: phase)
				let next = geometry(on: screen)
				if next.challengeRoom != panel.builtChallengeRoom {
					panel.window?.setFrame(next.windowFrame, display: true)
					panel.host?.frame = NSRect(origin: .zero, size: next.windowFrame.size)
					panel.contentSize = next.contentSize
					panel.notchInset = next.notchInset
					panel.builtChallengeRoom = next.challengeRoom
				}
			}
		}

		for panel in panels {
			guard let window = panel.window else { continue }
			if let screen = screens.first(where: { Self.displayID(of: $0) == panel.screenID }) {
				syncBackdrop(for: panel, on: screen)
			}
			window.alphaValue = 1
			window.orderFrontRegardless()
			Self.logger.notice(
				"show: window \(window.windowNumber) display \(panel.screenID) level \(window.level.rawValue) visible \(window.isVisible) locked \(Self.screenIsLocked())"
			)
			// After ordering in, never before: the window number does not exist until then.
			if usesLockScreenSpace { LockScreenSpace.shared.adopt(window) }
		}
		syncLookTarget(for: phase)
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
			expansionTask = Task { [weak self] in
				do {
					try await Task.sleep(for: .milliseconds(60))
				} catch { return }
				guard let self else { return }
				for panel in self.panels { panel.model.isExpanded = true }
				self.expansionTask = nil
			}
		} else if expansionTask == nil {
			for panel in panels { panel.model.isExpanded = true }
		}
	}

	private func configure(_ model: NotchCapsuleModel, on screen: NSScreen, phase: NotchCapsuleModel.Phase) {
		if Preferences.shared.nativeUnlockAnimation {
			// Open and buffer the clips while the camera and face scan run, so the
			// success animation is ready the moment macOS confirms the unlock.
			NativeClipCache.shared.prepare(colour: Preferences.shared.unlockAnimationColour)
		}
		model.isClosing = false
		model.isFadingOut = false
		model.phase = phase
		model.lightBehind = WallpaperBrightness.isLight(on: screen)
		model.style = Preferences.shared.notchStyle
		model.isMinimalized = Preferences.shared.minimalized
		model.shape = NotchMetrics.panelShape(on: screen, minimalized: Preferences.shared.minimalized)
		model.glyphPlacement = Preferences.shared.glyphPlacement
		model.usesNativeAnimation = Preferences.shared.nativeUnlockAnimation
		model.animationColour = Preferences.shared.unlockAnimationColour
		model.transparency = Preferences.shared.notchTransparency
		model.showsCaptions = Preferences.shared.showNotchCaptions
	}

	func update(phase: NotchCapsuleModel.Phase) {
		guard !panels.isEmpty else { return }
		let previous = panels[0].model.phase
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

	/// Whether the pointer is inside the idle lock-screen pill. The capsule window is
	/// click-through, so hover is read from the pointer's screen position rather than
	/// from mouse events on the window.
	func isPointerOverLockedIsland() -> Bool {
		guard !panels.isEmpty else { return false }
		let pointer = NSEvent.mouseLocation
		let width = IslandMetrics.lockedIslandWidth
		let height = IslandMetrics.dynamicIslandHeight
		let top = IslandMetrics.dynamicIslandTopInset
		for panel in panels where panel.model.phase == .locked && panel.window?.isVisible == true {
			guard let screen = NSScreen.screens.first(where: { Self.displayID(of: $0) == panel.screenID })
			else { continue }
			if NotchMetrics.hasNotch(on: screen) {
				let cutout = NotchMetrics.width(on: screen) ?? 180
				let barWidth = min(screen.frame.width, NotchBarMetrics.outerWidth(cutoutWidth: cutout))
				let barHeight = NotchMetrics.height(on: screen) + 1
				let bar = CGRect(
					x: screen.frame.midX - barWidth / 2,
					y: screen.frame.maxY - barHeight,
					width: barWidth, height: barHeight)
				if bar.contains(pointer) { return true }
				continue
			}
			let pill = CGRect(
				x: screen.frame.midX - width / 2,
				y: screen.frame.maxY - top - height,
				width: width, height: height)
			if pill.contains(pointer) { return true }
		}
		return false
	}

	/// Mirrors the panel on the public status feed. The movement is read back from the
	/// prompt's symbol and hint because the phase carries no other record of it.
	private static func broadcast(_ phase: NotchCapsuleModel.Phase) {
		switch phase {
		case .locked:
			// Back to the resting padlock: the scan has stopped even when nobody
			// was found, so other islands (DynamicLake, Atoll) close too.
			GazeStatusBroadcast.scanStopped()
		case .unlocked, .opening:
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
			text = "Looking for your face"
		case .notRecognised:
			text = "Face not recognised"
		case .spoofRejected:
			text = "That looked like a photo or a screen"
		case .unavailable(let message):
			text = message
		case .challenge(_, _, _, _, _, let isReturningToRest) where isReturningToRest:
			text = "Now look back at the screen"
		case .challenge(let prompt, _, _, _, _, _):
			text = prompt.isEmpty ? nil : prompt
		case .pending:
			text = nil
		case .success, .unlocked, .opening:
			text = "Unlocked"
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

	func hide(after delay: TimeInterval = 0) {
		LookTargetOverlay.shared.hide()
		GazeStatusBroadcast.scanStopped()
		dismissalTask?.cancel()
		guard !panels.isEmpty else { return }
		dismissalTask = Task { [weak self] in
			do {
				try await Task.sleep(for: .seconds(max(0, delay)))
			} catch { return }
			guard let self else { return }

			self.expansionTask?.cancel()
			self.expansionTask = nil
			let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
			let isPill = { (model: NotchCapsuleModel) in
				if model.phase == .locked || model.phase == .opening { return true }
				let minimal = model.shape == .dynamicIsland
					|| (model.shape == .attached && model.isMinimalized)
				return minimal && model.phase == .unlocked
			}
			let collapses = { (model: NotchCapsuleModel) in
				model.shape == .island || (model.shape == .attached && model.isMinimalized)
			}
			let needsCollapse = !reduceMotion && self.panels.contains {
				collapses($0.model) && !isPill($0.model)
			}
			for panel in self.panels {
				panel.model.isClosing = true
				panel.model.isExpanded = false
				// A pill that is already formed fades straight away.
				if reduceMotion || !collapses(panel.model) || isPill(panel.model) {
					panel.model.isFadingOut = true
				}
			}

			let collapseDelay = needsCollapse && !reduceMotion ? NotchAnimation.islandCollapseDuration : 0
			if collapseDelay > 0 {
				do { try await Task.sleep(for: .seconds(collapseDelay)) } catch { return }
				for panel in self.panels where collapses(panel.model) && !isPill(panel.model) {
					panel.model.isFadingOut = true
				}
			}
			let totalDelay = reduceMotion ? 0 : max(
				NotchAnimation.teardownDelay,
				needsCollapse ? NotchAnimation.islandCollapseDuration
					+ NotchAnimation.islandFadeDuration + 0.04 : 0)
			let remaining = max(0, totalDelay - collapseDelay)
			if remaining > 0 {
				do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
			}
			self.tearDownPanelsImmediately()
			self.dismissalTask = nil
		}
	}

	private func tearDownPanelsImmediately() {
		let count = panels.count
		for panel in panels {
			if let window = panel.window {
				// Clear the window as well as ordering it out: a window adopted into the
				// lock-screen space can linger on another display if ordering it out is the
				// only thing asked for.
				window.alphaValue = 0
				LockScreenSpace.shared.release(window)
				window.orderOut(nil)
			}
			panel.window = nil
			panel.host = nil
			panel.backdropKey = nil
			panel.model.backdrop = nil
		}
		panels.removeAll()
		Self.logger.notice("Tore down \(count) panel(s)")
	}

	/// Cuts the wallpaper behind the window for hand-drawn Liquid Glass, once per wallpaper,
	/// screen and window frame rather than per show or per frame. Decoded off the main
	/// thread: a 6K HEIC takes long enough to hold up the panel appearing.
	private func syncBackdrop(for panel: HostedPanel, on screen: NSScreen) {
		guard panel.model.style == .liquidGlass, let window = panel.window else {
			panel.model.backdrop = nil
			panel.backdropKey = nil
			return
		}
		let frame = window.frame
		let url = NSWorkspace.shared.desktopImageURL(for: screen)
		let key = "\(url?.path ?? "")|\(NSStringFromRect(frame))|\(NSStringFromRect(screen.frame))"
		guard key != panel.backdropKey else { return }
		panel.backdropKey = key
		panel.model.backdrop = nil
		let screenFrame = screen.frame
		let screenID = panel.screenID
		Task.detached(priority: .userInitiated) { [weak self] in
			guard let url, let image = GlassBackdrop.loadImage(url) else { return }
			let rect = CGRect(
				x: frame.minX - screenFrame.minX, y: screenFrame.maxY - frame.maxY,
				width: frame.width, height: frame.height)
			let backdrop = GlassBackdrop.make(from: image, canvas: screenFrame.size, rect: rect)
			await self?.apply(backdrop, key: key, screenID: screenID)
		}
	}

	private func apply(_ backdrop: GlassBackdrop?, key: String, screenID: CGDirectDisplayID) {
		guard let panel = panels.first(where: { $0.screenID == screenID }), panel.backdropKey == key else { return }
		panel.model.backdrop = backdrop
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
		// precisely how you can tell a floating object is really a window. `islandSide` is
		// capped on width, so the extra height stays empty margin rather than making the
		// island taller.
		let hasNotch = NotchMetrics.hasNotch(on: screen)
		let shape = NotchMetrics.panelShape(on: screen, minimalized: Preferences.shared.minimalized)
		let isIsland = shape == .island
		let isDynamicIsland = shape == .dynamicIsland
		let isMinimalized = shape == .attached && Preferences.shared.minimalized
		let isEarFlank =
			shape == .attached && !isMinimalized
			&& Preferences.shared.glyphPlacement == .ear && hasNotch
		let cutout = NotchMetrics.width(on: screen) ?? 180
		// The attached panel is a tall rounded tab, almost square, like Apple's
		// expanded Face ID panel — not a wide slab.
		let attachedSide = cutout + Preferences.shared.notchWidthAdjust
		// Always reserved, captions or not. Tying this to the captions toggle made the
		// panel a third shorter for anyone who turned captions off, and the owner's
		// call is that the panel keeps its size — the toggle hides words, it does not
		// shrink the thing. Do not make this conditional again.
		//
		// The island, the dynamic island and the ear flank carry their captions inline,
		// so none reserves room below.
		let challengeRoom: CGFloat = (isIsland || isDynamicIsland || isMinimalized || isEarFlank) ? 0 : 30
		// The dynamic island is 29.27pt tall, 6.5pt below the top edge, plus shadow
		// room underneath. The window already includes notchHeight, so only the
		// part beyond it is added here.
		let dynamicIslandHeight = IslandMetrics.dynamicIslandHeight
		let dynamicIslandDrop = max(0, IslandMetrics.dynamicIslandTopInset + dynamicIslandHeight
			+ IslandMetrics.shadowRoom - notchHeight)
		let dropHeight: CGFloat =
			(isIsland ? IslandMetrics.dropHeight(cutoutWidth: cutout)
				: isDynamicIsland ? dynamicIslandDrop
				: isMinimalized ? dynamicIslandHeight
				: isEarFlank ? 8
				: max(66 + challengeRoom, attachedSide - notchHeight))
			+ Preferences.shared.notchHeightAdjust
		// The ear flank widens its face side to fit a caption (EarFlankMetrics in
		// NotchCapsule: 54pt flank, 6pt gap, up to 170pt of words, 4pt padding) and
		// stays centred on the cutout, so the window holds that on both sides. The
		// dynamic island morphs to a fixed 340pt when open.
		let contentWidth =
			isDynamicIsland ? max(notchWidth, 340)
			: isMinimalized ? max(notchWidth, 360)
			: isEarFlank ? max(notchWidth, cutout + 2 * (54 + 6 + 170 + 4))
			: attachedSide
		let panelFrame = NotchMetrics.panelFrame(
			size: CGSize(width: contentWidth, height: notchHeight + dropHeight),
			screenFrame: screen.frame,
			scale: screen.backingScaleFactor)
		let size = panelFrame.size
		// Leave enough transparent margin for the resting notch bar's wings and top
		// flares, even when the attached drop itself is only as wide as the cutout.
		let notchBarWidth = NotchBarMetrics.outerWidth(cutoutWidth: cutout)
		let horizontalRoom = max(Self.horizontalInset, (notchBarWidth - size.width) / 2 + 2)
		let frame = panelFrame.insetBy(dx: -horizontalRoom, dy: 0)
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

		let host = NSHostingView(
			rootView: AnyView(
				NotchCapsule(
					model: panel.model, width: size.width, height: size.height,
					notchInset: notchHeight,
					cutoutWidth: NotchMetrics.width(on: screen) ?? 180,
					hasNotch: NotchMetrics.hasNotch(on: screen))
					.frame(width: windowSize.width, height: windowSize.height, alignment: .top)))
		host.frame = NSRect(origin: .zero, size: windowSize)
		window.contentView = host

		panel.window = window
		panel.host = host

		if !LockScreenSpace.shared.isAvailable {
			Self.lastBuildOutcome = ("No lock screen space; capsule will only show when unlocked.", Date())
			Self.logger.notice("No lock screen space; capsule will only show when unlocked.")
		} else {
			Self.lastBuildOutcome = nil
		}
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
