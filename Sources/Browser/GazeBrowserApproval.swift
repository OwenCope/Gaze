import AppKit
import SwiftUI
import os

@MainActor
final class GazeBrowserApproval {
	private let store: FaceEnrollmentStore
	private let lockout: LockoutManager
	private var listener: BrowserSocketListener?
	private var busy = false
	/// Request IDs already approved, so the same request can't be approved twice by
	/// reconnecting within the lease window.
	private var approvedIDs: [UUID: ContinuousClock.Instant] = [:]
	private static let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "BrowserApproval")

	init(store: FaceEnrollmentStore, lockout: LockoutManager) { self.store = store; self.lockout = lockout }

	func start() {
		guard policyPermitsApproval, listener == nil else { return }
		do {
			listener = try BrowserSocketListener(name: "gaze.sock", peer: "com.gazeunlock.Passwords") { [weak self] request in
				guard let self else { throw BrowserBridgeError.unavailable }
				return try await self.verify(request)
			}
		} catch { Self.logger.error("Browser approval listener unavailable; no fallback authorization is enabled.") }
	}

	private func verify(_ request: BrowserMessage) async throws -> BrowserMessage {
		if request.operation == "status" {
			try request.validateRequest(operation: "status")
			let session = AutofillSessionLease()
			defer { session.invalidate() }
			guard policyPermitsApproval, session.isValid else { throw BrowserBridgeError.unavailable }
			return request.response(operation: "status", error: readinessIssue)
		}
		try request.validateRequest(operation: "verify")
		approvedIDs = approvedIDs.filter { $0.value.duration(to: .now) < BrowserRequestLease.lifetime }
		guard approvedIDs[request.requestID] == nil else { throw BrowserBridgeError.cancelled }
		var requestLease = BrowserRequestLease(request)
		_ = try await faceCheck(origin: request.origin, title: tr("Approve with Gaze", "使用 Gaze 批准"),
			stillWanted: { requestLease.permits(request) },
			commit: {
				guard requestLease.consume(request) else { return false }
				approvedIDs[request.requestID] = .now
				return true
			})
		return request.response(operation: "verified", approved: true)
	}

	/// The whole face check behind every browser request: the enrolled face held for two
	/// seconds on the pinned camera, the photo check on every frame, then a movement. Any
	/// gap, a changed face list, a lockout or a closed panel starts it over or ends it.
	///
	/// With `choices`, the person first picks which one (an account, for a site with several)
	/// in Gaze's own panel; the index comes back. `commit` runs on success, before the lockout
	/// is told: returning false refuses at the last moment.
	func faceCheck(origin: BrowserOrigin, title: String, choices: [String] = [], alwaysAsk: Bool = false,
		stillWanted: () -> Bool = { true }, commit: () -> Bool = { true }) async throws -> Int? {
		guard !busy else { throw BrowserBridgeError.unavailable }
		guard readinessIssue == nil, policyPermitsApproval,
			UnlockGuard.embedderBlocker() == nil, store.isEnrolled, !store.isCorrupted,
			let pinnedCamera = store.pinnedCameraID, !pinnedCamera.isEmpty,
			lockout.mayAttempt() else { throw BrowserBridgeError.unavailable }
		let session = AutofillSessionLease()
		guard session.isValid else { throw BrowserBridgeError.cancelled }
		let detector = AntiSpoofGate(spoof: SpoofDetector.shared)
		guard detector.isActive else { throw BrowserBridgeError.unavailable }
		busy = true
		defer { busy = false; session.invalidate() }
		let faceIDs = store.faces.filter(\.isEnabled).map(\.id)
		let camera = CameraController()
		let panel = BrowserGuidancePanel(origin: origin, title: title, choices: choices)
		session.onInvalidation = { camera.stop(); panel.close() }
		defer { session.onInvalidation = nil; camera.stop(); panel.close() }
		func current() -> Bool {
			!Task.isCancelled && policyPermitsApproval && !Preferences.shared.isPaused && !captureWindowIsOpen && session.isValid && stillWanted()
				&& !store.isCorrupted && store.faces.filter(\.isEnabled).map(\.id) == faceIDs && store.pinnedCameraID == pinnedCamera
				&& !lockout.isLockedOut
		}
		guard current() else { throw BrowserBridgeError.cancelled }
		panel.show()
		// Several accounts for the site: the person picks one in Gaze's panel, out of the page's
		// reach, before the camera starts. No names ever go back to the page.
		if choices.count > 1 || (alwaysAsk && !choices.isEmpty) {
			panel.asks = true
			let pickBy = ContinuousClock.now.advanced(by: .seconds(60))
			while panel.chosen == nil {
				try await Task.sleep(for: .milliseconds(50))
				guard current(), !panel.cancelled, panel.isVisible, ContinuousClock.now < pickBy else { throw BrowserBridgeError.cancelled }
			}
		} else if !choices.isEmpty {
			panel.chosen = 0
		}
		// Charged before the camera starts and paid back only on success, so walking away from
		// a check part-way can never be a free try. Picking an account is not a try.
		lockout.recordFailure()
		guard !lockout.isLockedOut else { throw BrowserBridgeError.unavailable }
		await camera.start(pinnedDeviceID: pinnedCamera)
		guard current(), camera.state == .running, camera.boundDeviceID == pinnedCamera else { throw BrowserBridgeError.unavailable }
		let evaluator = UnlockFrameEvaluator(embedder: store.embedder, faces: store.faces.filter(\.isEnabled), antiSpoof: detector)
		let challenge = LivenessChallenge(allowsLook: false)
		var gate = UnlockChallengeGate()
		var frames = RecognitionFrameGate()
		var hold = RecognitionMatchHold()
		var lastContinuity: UInt64?
		let deadline = ContinuousClock.now.advanced(by: .seconds(30))
		while ContinuousClock.now < deadline {
			try await Task.sleep(for: .milliseconds(40))
			guard current(), !panel.cancelled, panel.isVisible, camera.state == .running,
				camera.boundDeviceID == pinnedCamera else { throw BrowserBridgeError.cancelled }
			switch frames.observe(id: camera.frameID, capturedAt: camera.lastFrameCapturedAt, now: .now) {
			case .stalled: throw BrowserBridgeError.unavailable
			case .waiting: continue
			case .fresh(let continuous):
				if !continuous { hold.reset(); challenge.reset(); gate.reset(); panel.motion = .scanning }
			}
			guard !gate.expired(at: .now) else { throw BrowserBridgeError.cancelled }
			guard let sample = camera.sample, FrameQuality.rejection(sample) == nil,
				let capturedAt = camera.lastFrameCapturedAt else {
				hold.reset(); challenge.reset(); gate.reset(); panel.motion = .scanning
				continue
			}
			let frameID = camera.frameID
			let continuity = camera.evidenceContinuity.revision
			if lastContinuity != continuity { hold.reset(); challenge.reset(); gate.reset(); panel.motion = .scanning }
			lastContinuity = continuity
			let result = await evaluator.evaluate(sample)
			guard current(), camera.state == .running, camera.boundDeviceID == pinnedCamera,
				camera.evidenceContinuity.permits(continuity, at: .now),
				capturedAt <= .now, capturedAt.duration(to: .now) <= CameraFrameLease.maximumAge else {
				hold.reset(); challenge.reset(); gate.reset(); panel.motion = .scanning
				continue
			}
			// A frame the photo classifier doubts is skipped, not held against the hold.
			if case .suspect = result.spoofDecision { continue }
			guard result.permitsMatchHold(requiresAntiSpoof: true), let face = result.face else {
				hold.reset(); challenge.reset(); gate.reset(); panel.motion = .scanning
				continue
			}
			if hold.faceID != face.id { challenge.reset(); gate.reset() }
			let held = hold.consume(faceID: face.id, now: capturedAt, required: .seconds(2))
			if !gate.isPresented && !gate.isVerified { challenge.prepareBaseline(sample) }
			guard held || gate.isPresented else { continue }
			if !gate.isVerified {
				if !gate.isPresented {
					guard challenge.isBaselineReady else { continue }
					gate.present(at: .now, frameID: frameID)
					let hint = challenge.action.hint
					panel.motion = GazeFaceMotion(phase: .challenge(prompt: challenge.action.prompt,
						symbol: challenge.action.symbol, hintX: hint.x, hintY: hint.y, pulses: hint.pulses))
					continue
				}
				guard gate.admits(frameID: frameID, capturedAt: capturedAt, now: .now) else { continue }
				let consumption = challenge.consume(sample)
				if consumption.poseSourceInvalidated {
					hold.reset(); challenge.reset(); gate.reset(); panel.motion = .scanning
					continue
				}
				guard challenge.isComplete else { continue }
				gate.completeAction()
				if !gate.isVerified { challenge.next(); continue }
			}
			guard held, gate.isVerified, current(), panel.isVisible, !panel.cancelled,
				camera.evidenceContinuity.permits(continuity, at: .now),
				capturedAt.duration(to: .now) <= CameraFrameLease.maximumAge else { throw BrowserBridgeError.cancelled }
			guard commit() else { throw BrowserBridgeError.cancelled }
			lockout.recordSuccess()
			guard !lockout.isLockedOut else { throw BrowserBridgeError.unavailable }
			return panel.chosen
		}
		throw BrowserBridgeError.cancelled
	}

	private var policyPermitsApproval: Bool {
		UnlockExecutionPolicy.current.permitsBrowserApproval(passwordReplayEnabled: PasswordReplaySafety.isEnabled)
	}

	private var captureWindowIsOpen: Bool {
		NSApp.windows.contains { $0.isVisible && (["enrollment", "test", "dataset"].contains($0.identifier?.rawValue ?? "") || [tr("Set Up Gaze", "设置 Gaze"), tr("Test Recognition", "测试识别"), tr("Capture Dataset", "采集数据集")].contains($0.title)) }
	}

	private var readinessIssue: String? {
		if busy { return tr("Gaze is already verifying another request.", "Gaze 正在验证另一个请求。") }
		if Preferences.shared.isPaused { return tr("Resume Gaze before approving a browser request.", "请先恢复 Gaze，再批准浏览器请求。") }
		if captureWindowIsOpen { return tr("Close face enrollment or Test Recognition before using browser approval.", "请先关闭面容录入或“测试识别”，再使用浏览器批准。") }
		if store.isCorrupted { return tr("Gaze cannot read the enrolled face. Open Gaze to review enrollment.", "Gaze 无法读取已录入的面容。请打开 Gaze 检查录入。") }
		if !store.isEnrolled || store.pinnedCameraID?.isEmpty != false { return tr("Add a face in Gaze before using browser approval.", "请先在 Gaze 中添加面容，再使用浏览器批准。") }
		if UnlockGuard.embedderBlocker() != nil { return tr("Gaze’s recognition model is unavailable.", "Gaze 的识别模型不可用。") }
		if !SpoofDetector.isAvailable { return tr("Gaze’s anti-spoof model is unavailable. Approval remains blocked.", "Gaze 的防伪造模型不可用，批准仍被阻止。") }
		if lockout.isLockedOut { return tr("Gaze is locked out. Review Gaze’s authentication settings.", "Gaze 已被锁定。请检查 Gaze 的身份验证设置。") }
		return nil
	}
}

@MainActor
private final class BrowserGuidancePanel: ObservableObject {
	@Published var motion: GazeFaceMotion = .scanning
	@Published var cancelled = false
	@Published var chosen: Int?
	/// Shows the choices even when there is only one: a login saved for a related address is
	/// never used without the person saying so.
	var asks = false
	let origin: BrowserOrigin
	let title: String
	let choices: [String]
	private var window: NSPanel?
	var isVisible: Bool { window?.isVisible == true && window?.occlusionState.contains(.visible) == true }
	var height: CGFloat { choices.count > 1 || asks ? min(250 + CGFloat(choices.count) * 34, 430) : 250 }
	init(origin: BrowserOrigin, title: String, choices: [String]) {
		self.origin = origin
		self.title = title
		self.choices = choices
	}
	func show() {
		let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 330, height: height),
			styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
		panel.isOpaque = false
		panel.backgroundColor = .clear
		panel.level = .floating
		panel.hidesOnDeactivate = false
		panel.hasShadow = true
		panel.contentView = NSHostingView(rootView: BrowserGuidanceView(model: self))
		if let screen = NSScreen.main {
			panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - 165, y: screen.visibleFrame.maxY - height - 14))
		}
		window = panel
		panel.orderFrontRegardless()
	}
	func close() { window?.orderOut(nil); window = nil }
}

private struct BrowserGuidanceView: View {
	@ObservedObject var model: BrowserGuidancePanel
	var body: some View {
		VStack(spacing: 12) {
			Text(model.title).font(.headline)
			Text(model.origin.value).font(.caption).lineLimit(2).textSelection(.enabled)
			if (model.choices.count > 1 || model.asks) && model.chosen == nil {
				// Which account: picked here, in Gaze's own window, never in the page.
				VStack(spacing: 6) {
					ForEach(Array(model.choices.enumerated()), id: \.offset) { index, name in
						Button { model.chosen = index } label: {
							Text(name).lineLimit(1).frame(maxWidth: .infinity)
						}
						.gazeButton()
					}
				}
				.frame(maxHeight: .infinity)
			} else {
				if let chosen = model.chosen, model.choices.indices.contains(chosen) {
					Text(model.choices[chosen]).font(.callout.weight(.medium)).lineLimit(1)
				}
				UnlockMark(motion: model.motion).frame(width: 96, height: 96)
				Text(model.motion == .scanning ? tr("Look at Gaze", "看向 Gaze") : tr("Follow this movement", "跟随这个动作")).font(.callout).foregroundStyle(.secondary)
			}
			Button(tr("Cancel", "取消")) { model.cancelled = true }.gazeButton().keyboardShortcut(.cancelAction)
		}.padding(20).frame(width: 330, height: model.height).gazeGlassPanel(cornerRadius: 28, castsShadow: false)
	}
}
