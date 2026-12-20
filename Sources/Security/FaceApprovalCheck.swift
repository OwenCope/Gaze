import AppKit
import SwiftUI
import os

/// One face check for approving something while the Mac is unlocked: an admin
/// prompt, `sudo`, a Shortcut. Shared so every one of them has the same rules.
///
/// The rules: an enrolled face held unbroken for two seconds, anti-spoof, and the same
/// movements the lock screen asks for, as many as it asks for. The movement is asked for
/// early in the hold and done during it; all of them have to pass. The panel names
/// what is being approved under each movement, so doing it is the consent. With
/// movements turned off for the lock screen, the face held and the photo check are the
/// whole approval here too.
///
/// The check is shown in the notch panel, the same one as the lock screen.
@MainActor
final class FaceApprovalCheck {
	enum Outcome: Equatable {
		case approved
		/// Nothing was checked: Gaze isn't set up for it, it's paused, or it's locked out.
		case unavailable
		/// The request went away or the user stopped it. Not counted as a failure.
		case cancelled
		/// Ran out of time without a matching face and its movements. Counts toward lockout.
		case failed
	}

	private let store: FaceEnrollmentStore
	private let lockout: LockoutManager
	/// Kept here so its fold-away animation can finish after `run` returns.
	private var panel: NotchCapsuleController?
	private var busy = false
	private var detailsPanel: ApprovalDetailsPanel?
	private static let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "FaceApproval")

	/// What the person is consenting to, shown in full beside the notch while the
	/// check runs. The notch headline has room for one short line; this does not.
	struct Details {
		/// The requester in full, never truncated.
		let name: String
		/// What it asks for, e.g. "wants to make changes".
		let action: String
		/// Labelled facts, e.g. ("Location", "~/Applications/Foo.app").
		let rows: [(label: String, value: String)]
	}

	init(store: FaceEnrollmentStore, lockout: LockoutManager) {
		self.store = store
		self.lockout = lockout
	}

	var isBusy: Bool { busy }

	/// The cameras to try, with the faces allowed on each. Same rules as the
	/// lock screen: grouped by enrolment camera when external cameras are on.
	private func cameraChoices() -> [UnlockCamera] {
		let allowExternal = Preferences.shared.allowExternalCamera
		let available = CameraDevice.candidates(allowExternal: allowExternal).map(\.uniqueID)
		return store.unlockCameras(allowExternal: allowExternal, available: available)
	}

	/// Whether a check could run now, without starting one.
	var isReady: Bool {
		!busy && store.isEnrolled && !store.isCorrupted && UnlockGuard.embedderBlocker() == nil
			&& !cameraChoices().isEmpty && lockout.mayAttempt()
			&& !Preferences.shared.isPaused && SpoofDetector.isAvailable
			&& AutofillConsoleSession.current() != nil
	}

	private struct CameraCandidate {
		let choice: UnlockCamera
		let camera: CameraController
		let started: Task<Void, Never>
	}

	/// Runs the check.
	///
	/// - Parameters:
	///   - subject: what is being approved, as the user should read it, e.g.
	///     "Installer wants to make changes". Shown in the panel under each movement.
	///   - details: shown in full in a panel under the notch while the check runs,
	///     with a Don't Allow button. Dismissing it ends the check as cancelled.
	///   - isStillWanted: polled about twice a second; return false when the request
	///     went away (prompt closed, process exited) and the check stops as cancelled.
	///   - onApproved: runs once, while the panel still shows the check, after the
	///     face and its movements passed. Return false if acting on it failed; the panel then
	///     closes without a tick.
	func run(subject: String, details: Details? = nil, isStillWanted: @escaping @MainActor () -> Bool,
		onApproved: @MainActor () async -> Bool) async -> Outcome {
		guard isReady else { return .unavailable }
		let allowExternal = Preferences.shared.allowExternalCamera
		let available = CameraDevice.candidates(allowExternal: allowExternal).map(\.uniqueID)
		let choices = store.unlockCameras(allowExternal: allowExternal, available: available)
		guard let firstChoice = choices.first else { return .unavailable }
		let detector = AntiSpoofGate(spoof: SpoofDetector.shared)
		guard detector.isActive else { return .unavailable }
		let session = AutofillSessionLease()
		guard session.isValid else { return .unavailable }
		busy = true
		defer { busy = false; session.invalidate() }

		let faceIDs = store.faces.filter(\.isEnabled).map(\.id)
		let panel = self.panel ?? NotchCapsuleController(usesLockScreenSpace: false)
		self.panel = panel
		var finished = false
		var dismissed = false
		if let details {
			let sheet = detailsPanel ?? ApprovalDetailsPanel()
			detailsPanel = sheet
			sheet.show(details, onDismiss: { dismissed = true })
		}
		let sheet = detailsPanel
		let candidates: [CameraCandidate] = choices.map { choice in
			let camera = CameraController()
			let started = Task { await camera.start(pinnedDeviceID: choice.cameraID) }
			return CameraCandidate(choice: choice, camera: camera, started: started)
		}
		func stopCameras() {
			for candidate in candidates { candidate.camera.stop() }
		}
		session.onInvalidation = { stopCameras(); panel.hide(); sheet?.hide() }
		defer { session.onInvalidation = nil; stopCameras(); sheet?.hide(); if !finished { panel.hide() } }

		var pinnedCamera = firstChoice.cameraID
		var enrolledFaces = firstChoice.faceIDs
		var lastWantedCheck = ContinuousClock.now
		var wanted = true
		func current() -> Bool {
			guard !dismissed, !Task.isCancelled, session.isValid, !store.isCorrupted, !Preferences.shared.isPaused,
				store.faces.filter(\.isEnabled).map(\.id) == faceIDs,
				Preferences.shared.allowExternalCamera == allowExternal,
				let activeChoice = store.unlockCameras(allowExternal: allowExternal, available: available)
					.first(where: { $0.cameraID == pinnedCamera }),
				activeChoice.faceIDs == enrolledFaces,
				!lockout.isLockedOut else { return false }
			// Checked twice a second, not per frame: a slow check here starves the camera.
			if lastWantedCheck.duration(to: .now) > .milliseconds(500) {
				lastWantedCheck = .now
				wanted = isStillWanted()
			}
			return wanted
		}
		guard current() else { return .cancelled }
		panel.show(phase: .scanning)
		Self.logger.notice("Face approval started.")
		var selectedIndex: Int?
		let selectionDeadline = ContinuousClock.now.advanced(by: .seconds(5))
		var allSettledAt: ContinuousClock.Instant?
		while current(), ContinuousClock.now < selectionDeadline {
			if let index = candidates.firstIndex(where: { candidate in
				candidate.camera.state == .running
					&& candidate.camera.boundDeviceID == candidate.choice.cameraID
					&& candidate.camera.sample != nil
			}) {
				selectedIndex = index
				break
			}
			let allSettled = candidates.allSatisfy { candidate in
				if case .idle = candidate.camera.state { return false }
				return true
			}
			if allSettled {
				let now = ContinuousClock.now
				let since = allSettledAt ?? now
				allSettledAt = since
				// With several cameras, give their first frames a brief moment so a
				// face on a camera that is not first in line wins without a fallback.
				let grace: Duration = candidates.count > 1 ? .milliseconds(350) : .zero
				if since.duration(to: now) >= grace {
					selectedIndex = candidates.firstIndex(where: {
						$0.camera.state == .running && $0.camera.boundDeviceID == $0.choice.cameraID
					})
					break
				}
			} else {
				allSettledAt = nil
			}
			try? await Task.sleep(for: .milliseconds(30))
		}
		guard let initialIndex = selectedIndex, current() else {
			Self.logger.notice("Face approval stopped before scanning: camera unavailable")
			return .cancelled
		}
		var choiceIndex = initialIndex
		let active = candidates[choiceIndex]
		pinnedCamera = active.choice.cameraID
		enrolledFaces = active.choice.faceIDs
		var camera = active.camera
		await active.started.value
		guard current(), camera.state == .running, camera.boundDeviceID == pinnedCamera else {
			Self.logger.notice("Face approval stopped before scanning: camera=\(String(describing: camera.state), privacy: .public)")
			return .cancelled
		}

		var evaluator = UnlockFrameEvaluator(embedder: store.embedder,
			faces: store.faces.filter { $0.isEnabled && enrolledFaces.contains($0.id) }, antiSpoof: detector)
		// As many movements as the lock screen asks for, from the movements it offers (Follow
		// the light aside: there is no light here). With none, the face held and the photo
		// check are the whole approval, as they are at the lock screen.
		let challenge = LivenessChallenge(allowsLook: false)
		var gate = UnlockChallengeGate(requiredActions: Preferences.shared.unlockMovementCount.rawValue)
		var frames = RecognitionFrameGate()
		var hold = RecognitionMatchHold()
		// A photo tilted to fake a turn or nod carries its background with it.
		let photoCheck = MovementPhotoCheck()
		var lastContinuity: UInt64?
		var lastFaceAt = ContinuousClock.now
		/// Stop looking when nobody is in front of the camera for this long.
		let absenceTimeout: Duration = .seconds(10)
		let deadline = ContinuousClock.now.advanced(by: .seconds(30))
		var returning = false
		/// Whether a stalled camera has already been started again in this check.
		var restartedStalledCamera = false
		/// The movement asked for, with what it approves under it.
		func consentPrompt() -> String { "\(challenge.guidancePrompt) · \(subject)" }
		func restart() {
			hold.reset(); challenge.reset(); gate.reset()
			if returning || gate.isPresented { panel.update(phase: .scanning) }
			returning = false
		}
		while ContinuousClock.now < deadline {
			try? await Task.sleep(for: .milliseconds(40))
			guard current(), camera.state == .running, camera.boundDeviceID == pinnedCamera else {
				Self.logger.notice("Face approval cancelled: the request went away or Gaze's state changed.")
				return .cancelled
			}
			switch frames.observe(id: camera.frameID, capturedAt: camera.lastFrameCapturedAt, now: .now) {
			case .stalled:
				// Once, a camera that stopped is started again and the check begins afresh: the
				// match, the movements and the frame continuity all start over. Apple's prompt
				// appearing can hold the camera up for a moment, and that ended the whole check.
				guard !restartedStalledCamera else {
					Self.logger.notice("Face approval stopped: the camera stopped sending frames again.")
					return .cancelled
				}
				restartedStalledCamera = true
				Self.logger.notice("Face approval: the camera stopped sending frames; starting it again once.")
				camera.stop()
				await camera.start(pinnedDeviceID: pinnedCamera)
				guard current(), camera.state == .running, camera.boundDeviceID == pinnedCamera else {
					Self.logger.notice("Face approval stopped: the camera didn't come back.")
					return .cancelled
				}
				frames = RecognitionFrameGate()
				restart()
				continue
			case .waiting: continue
			case .fresh(let continuous): if !continuous { restart() }
			}
			guard !gate.expired(at: .now) else {
				Self.logger.notice("Face approval failed: no movement in time.")
				lockout.recordFailure()
				return .failed
			}
			// A wrong camera sees nobody when the user sits in front of another
			// enrolled camera. Try the next one instead of waiting out the check.
			if camera.faceMissing || camera.sample == nil {
				if lastFaceAt.duration(to: .now) >= absenceTimeout {
					Self.logger.notice("Face approval stopped: nobody in front of the camera.")
					return .cancelled
				}
				if lastFaceAt.duration(to: .now) >= .seconds(2), choiceIndex + 1 < candidates.count {
					var switched = false
					while choiceIndex + 1 < candidates.count {
						let nextIndex = choiceIndex + 1
						let nextCandidate = candidates[nextIndex]
						let next = nextCandidate.choice
						await nextCandidate.started.value
						guard current() else { return .cancelled }
						choiceIndex = nextIndex
						guard nextCandidate.camera.state == .running,
							nextCandidate.camera.boundDeviceID == next.cameraID else { continue }
						camera.stop()
						camera = nextCandidate.camera
						pinnedCamera = next.cameraID
						enrolledFaces = next.faceIDs
						evaluator = UnlockFrameEvaluator(embedder: store.embedder,
							faces: store.faces.filter { $0.isEnabled && enrolledFaces.contains($0.id) },
							antiSpoof: detector)
						frames = RecognitionFrameGate()
						hold = RecognitionMatchHold()
						challenge.reset()
						gate.reset()
						returning = false
						lastContinuity = nil
						panel.update(phase: .scanning)
						Self.logger.notice("No face on this camera; using the next camera: \(next.cameraID, privacy: .public).")
						switched = true
						break
					}
					if switched { continue }
				}
			}
			if camera.sample != nil { lastFaceAt = .now }
			guard let sample = camera.sample, FrameQuality.rejection(sample) == nil,
				let capturedAt = camera.lastFrameCapturedAt else { restart(); continue }
			let frameID = camera.frameID
			let continuity = camera.evidenceContinuity.revision
			if lastContinuity != continuity { restart() }
			lastContinuity = continuity
			let result = await evaluator.evaluate(sample)
			guard current(), camera.evidenceContinuity.permits(continuity, at: .now),
				capturedAt <= .now, capturedAt.duration(to: .now) <= CameraFrameLease.maximumAge else { restart(); continue }
			// A frame the photo classifier doubts is skipped, not held against the hold.
			if case .suspect = result.spoofDecision { continue }
			guard result.permitsMatchHold(requiresAntiSpoof: true), let face = result.face else { restart(); continue }
			if hold.faceID != face.id { challenge.reset(); gate.reset() }
			let held = hold.consume(faceID: face.id, now: capturedAt, required: .seconds(2))
			// The movement is asked for once the face has matched briefly, as at the lock screen,
			// and the hold keeps counting while the person moves. Nothing is easier to pass: the
			// end still needs the whole unbroken hold, the photo check and every movement; the two
			// waits overlap instead of adding up. With no movements, the hold alone is the wait.
			let readyToAsk = gate.requiredActions > 0
				&& hold.consume(faceID: face.id, now: capturedAt, required: LockWatcher.challengeLead)
			if !gate.isPresented && !gate.isVerified { challenge.prepareBaseline(sample) }
			guard held || readyToAsk || gate.isPresented else { continue }
			if !gate.isVerified {
				if !gate.isPresented {
					guard challenge.isBaselineReady else { continue }
					gate.present(at: .now, frameID: frameID)
					photoCheck.start(challenge.action, from: sample)
					let hint = challenge.guidanceHint
					panel.update(phase: .challenge(prompt: consentPrompt(),
						symbol: challenge.guidanceSymbol, hintX: hint.x, hintY: hint.y, pulses: hint.pulses))
					continue
				}
				guard gate.admits(frameID: frameID, capturedAt: capturedAt, now: .now) else { continue }
				let wasReturning = challenge.isReturningToRest
				let consumption = challenge.consume(sample)
				if consumption.poseSourceInvalidated { restart(); continue }
				if challenge.isReturningToRest && !wasReturning {
					if case .picture(let ratio)? = await photoCheck.verdict(at: sample) {
						Self.logger.notice("Face approval refused: the background moved with the face (ratio \(String(format: "%.2f", ratio), privacy: .public)).")
						lockout.recordFailure()
						return .failed
					}
					returning = true
					let hint = challenge.guidanceHint
					panel.update(phase: .challenge(prompt: challenge.guidancePrompt,
						symbol: challenge.guidanceSymbol, hintX: hint.x, hintY: hint.y, pulses: hint.pulses,
						isReturningToRest: true))
				}
				guard challenge.isComplete else { continue }
				gate.completeAction()
				if !gate.isVerified {
					// The next one is a different movement, asked for as the lock screen asks.
					challenge.next()
					returning = false
					let hint = challenge.guidanceHint
					panel.update(phase: .challenge(prompt: consentPrompt(),
						symbol: challenge.guidanceSymbol, hintX: hint.x, hintY: hint.y, pulses: hint.pulses))
					continue
				}
			}
			// The movements can be done before the hold is: keep looking until it is whole.
			guard held else { continue }
			guard gate.isVerified, current(),
				camera.evidenceContinuity.permits(continuity, at: .now),
				capturedAt.duration(to: .now) <= CameraFrameLease.maximumAge else {
				Self.logger.notice("Face approval cancelled: the last frame went stale.")
				return .cancelled
			}
			camera.stop()
			sheet?.hide()
			guard await onApproved() else { return .cancelled }
			lockout.recordSuccess()
			finished = true
			panel.update(phase: .unlocked)
			panel.hide(after: LockWatcher.unlockAnimationDuration)
			Self.logger.notice("Face approval approved.")
			return .approved
		}
		Self.logger.notice("Face approval failed: timed out after 30 seconds.")
		lockout.recordFailure()
		return .failed
	}
}

/// The full consent details under the notch: who is asking, what for, where the
/// app lives and who signed it. Non-activating, so the prompt underneath keeps
/// its focus.
@MainActor
private final class ApprovalDetailsPanel {
	private var window: NSPanel?

	func show(_ details: FaceApprovalCheck.Details, onDismiss: @escaping @MainActor () -> Void) {
		let content = ApprovalDetailsView(details: details, onDismiss: { [weak self] in
			onDismiss()
			self?.hide()
		})
		let host = NSHostingView(rootView: content)
		let size = host.fittingSize
		let panel = window ?? NSPanel(contentRect: NSRect(origin: .zero, size: size),
			styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
		panel.isFloatingPanel = true
		panel.becomesKeyOnlyIfNeeded = true
		panel.level = .statusBar
		panel.backgroundColor = .clear
		panel.isOpaque = false
		panel.hasShadow = true
		panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
		panel.contentView = host
		if let screen = NSScreen.main {
			let frame = screen.frame
			// Below the notch panel's open height, centred like it.
			let origin = NSPoint(x: frame.midX - size.width / 2, y: frame.maxY - 110 - size.height)
			panel.setFrame(NSRect(origin: origin, size: size), display: true)
		}
		window = panel
		panel.orderFrontRegardless()
	}

	func hide() {
		window?.orderOut(nil)
	}
}

private struct ApprovalDetailsView: View {
	let details: FaceApprovalCheck.Details
	let onDismiss: @MainActor () -> Void

	var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			VStack(alignment: .leading, spacing: 2) {
				Text(details.name)
					.font(.system(size: 13, weight: .semibold))
					.lineLimit(2)
					.fixedSize(horizontal: false, vertical: true)
				Text(details.action)
					.font(.system(size: 12, weight: .medium))
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			ForEach(Array(details.rows.enumerated()), id: \.offset) { _, row in
				VStack(alignment: .leading, spacing: 1) {
					Text(row.label)
						.font(.system(size: 10, weight: .medium))
						.foregroundStyle(.secondary)
					Text(row.value)
						.font(.system(size: 11, weight: .medium))
						.lineLimit(2)
						.truncationMode(.middle)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
			HStack {
				Text(tr("Approve with your face", "用面容批准"))
					.font(.system(size: 11, weight: .medium))
					.foregroundStyle(.secondary)
				Spacer(minLength: 12)
				Button(tr("Don't Allow", "不允许"), action: onDismiss)
					.buttonStyle(.borderless)
					.font(.system(size: 12, weight: .semibold))
					.foregroundStyle(.primary)
					.padding(.horizontal, 12)
					.padding(.vertical, 5)
					.background(Capsule().fill(Color.primary.opacity(0.1)))
			}
		}
		.foregroundStyle(.primary)
		.padding(16)
		.frame(width: 300, alignment: .leading)
		.gazeGlassPanel(cornerRadius: 22, castsShadow: false)
	}
}
