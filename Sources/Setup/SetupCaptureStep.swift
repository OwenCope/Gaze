import SwiftUI
import AVFoundation
import AppKit

struct SetupCameraChoice: Equatable, Identifiable {
	let id: String
	let name: String
	let isUSB: Bool
}

/// One screen for camera permission and the guided face capture.
///
/// Split into a "position your face" screen and a "scanning" screen, this needed
/// a Continue button between them — which is a button asking the user to confirm
/// something the app can already see. `EnrollmentModel` treats positioning and
/// capturing as two phases of one job, and the screen follows it: the ring is
/// hollow while it waits for a face and fills as the angles land, with no
/// transition and nothing to press.
///
/// The result is that this screen has no button at all once the camera is running.
/// It is the middle of the flow and the only part that is genuinely waiting on the
/// person rather than on a decision.
struct SetupCaptureStep: View {

	var position: SetupPosition?
	let camera: CameraController
	/// Nil until permission is granted — there is nothing to enroll into yet.
	let model: EnrollmentModel?
	var availableCameras: () -> [SetupCameraChoice] = { [] }
	var onStart: (SetupCameraChoice) -> Void
	var onBack: (() -> Void)?
	var onClose: (() -> Void)? = nil
	var onRetry: (() -> Void)? = nil

	@State private var authorization = AVCaptureDevice.authorizationStatus(for: .video)
	@State private var isRequesting = false
	@State private var devices: [SetupCameraChoice] = []
	@State private var selectedID: String?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	private var isAuthorized: Bool { authorization == .authorized }

	private let ringSide: CGFloat = 300
	private let previewSide: CGFloat = 224

	var body: some View {
		Group {
			if isAuthorized {
				if model == nil { selection } else { capture }
			} else {
				SetupCameraAccessContent(position: position, authorization: authorization,
					isRequesting: isRequesting, onRequest: requestAccess, onBack: onBack, onClose: onClose)
			}
		}
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
			refresh()
		}
		.onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)) { _ in refresh() }
		.onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification)) { _ in refresh() }
		.onAppear { refresh() }
	}

	private var selected: SetupCameraChoice? { devices.first { $0.id == selectedID } }

	private var selection: some View {
		let description: LocalizedStringKey = devices.isEmpty
			? "No supported camera found. Connect a USB webcam or open your Mac’s lid."
			: selected?.isUSB == true
				? "Choose a USB webcam you trust. A USB device can imitate a camera; this face will be tied to the selected webcam."
				: "Choose the camera to use for face recognition."
		return TourSlideshowView(
			pages: [TourPage(imageName: "Art/tour-backdrop.png", imageBundle: .main,
				title: "Choose a camera", description: description)],
			width: GazeTourSizing.panelWidth,
			finishButtonTitle: "Start Enrollment",
			onFinish: { if let selected { onStart(selected) } },
			onClose: onClose,
			pageMedia: { _ in AnyView(VStack(spacing: 20) {
				Image(systemName: devices.isEmpty ? "video.slash" : "video")
					.font(.system(size: 44)).foregroundStyle(Theme.setupTertiary)
				if !devices.isEmpty {
					Picker("Camera", selection: $selectedID) {
						ForEach(devices) { device in
							let label: LocalizedStringKey = device.isUSB ? "USB: \(device.name)" : "Built-in: \(device.name)"
							Text(label).tag(Optional(device.id))
						}
					}
					.pickerStyle(.menu)
					.frame(maxWidth: 400)
				}
			}) },
			primaryEnabled: selected != nil,
			footer: position.map { AnyView(SetupProgress(position: $0)) },
			onBack: onBack
		)
		.frame(width: GazeTourSizing.panelWidth, height: GazeTourSizing.panelHeight)
	}

	private var capture: some View {
		let isFailedRetry: Bool = {
			if case .failed = camera.state, onRetry != nil, model?.phase != .complete { return true }
			return false
		}()
		let page = TourPage(
			imageName: "Art/tour-backdrop.png",
			imageBundle: .main,
			title: LocalizedStringKey(title),
			description: LocalizedStringKey(caption)
		)
		return TourSlideshowView(
			pages: [page],
			width: GazeTourSizing.panelWidth,
			continueButtonTitle: "Try Again",
			finishButtonTitle: "Try Again",
			onFinish: isFailedRetry ? { onRetry?() } : {},
			onClose: onClose,
			pageMedia: { _ in AnyView(scanFigure) },
			mediaHeight: ringSide + 76,
			pageAccessory: { _ in
				guard !isFailedRetry else { return nil }
				return AnyView(
					Text(model.map { "\(Int($0.progress * 100))%" } ?? "")
						.font(Typography.setupBody.weight(.semibold).monospacedDigit())
						.foregroundStyle(Theme.setupTertiary)
						.opacity(showsPercentage ? 1 : 0)
						.animation(reduceMotion ? nil : Theme.Motion.quick, value: showsPercentage)
						.frame(height: 28)
				)
			},
			showsPrimaryButton: isFailedRetry,
			secondaryButtonTitle: !isFailedRetry && model?.phase != .complete && onRetry != nil ? "Change Camera" : nil,
			onSecondary: onRetry,
			footer: position.map { AnyView(SetupProgress(position: $0)) },
			onBack: onBack
		)
		.frame(width: GazeTourSizing.panelWidth, height: GazeTourSizing.panelHeight)
	}

	private var scanFigure: some View {
		ZStack {
				if let model {
					EnrollmentRing(
						covered: model.covered,
						currentAngle: model.currentAngle,
						isEngaged: model.isEngaged
					)
					.frame(width: ringSide, height: ringSide)
				} else {
					Circle()
						.strokeBorder(Theme.tickEmpty, lineWidth: 2)
						.frame(width: ringSide, height: ringSide)
				}

				if isAuthorized {
					CameraPreview(controller: camera)
						.frame(width: previewSide, height: previewSide)
						.clipShape(Circle())
						.overlay {
							// Dimmed while nobody is in frame. Looking away should be
							// visible without a line of text appearing and vanishing
							// each time someone glances at the trackpad.
							Circle()
								.fill(.black.opacity(camera.faceMissing ? 0.5 : 0))
								.animation(reduceMotion ? nil : Theme.Motion.quick, value: camera.faceMissing)
						}
				} else {
					Circle()
						.fill(.white.opacity(0.06))
						.frame(width: previewSide, height: previewSide)
						.overlay {
							Image(systemName: "video.slash.fill")
								.font(.system(size: 38, weight: .medium))
								.foregroundStyle(Theme.setupTertiary)
						}
				}
		}
	}

	// MARK: - Words

	private var title: String {
		if case .failed = camera.state { return "The camera couldn’t start" }
		if camera.state == .idle { return "Starting the camera…" }
		guard isAuthorized else { return "Gaze needs the camera" }
		if camera.faceMissing {
			switch camera.absence {
			case .multipleFaces: return "Only one face in view, please"
			case .analysisFailed: return "Hold still for a moment"
			case .detectionFailed: return "The camera frame couldn’t be read"
			default: return "Center your face"
			}
		}
		return model?.captureTitle ?? "Center your face"
	}

	private var caption: String {
		if camera.state == .idle { return "" }
		if case .failed = camera.state {
			if onRetry != nil, model?.phase != .complete {
				return "Check that your camera is available, then choose Try Again. Your face hasn’t been saved."
			}
			if onBack != nil {
				return "Check that your camera is available. Go back and try again. Your face hasn’t been saved."
			}
			return "Check that your camera is available and the lens is unobstructed. Your face hasn’t been saved."
		}
		guard isAuthorized else {
			return "Nothing is recorded until you enrol, and no images ever leave this Mac."
		}
		guard let model else { return "Starting the camera…" }
		if camera.faceMissing {
			switch camera.absence {
			case .multipleFaces: return "Gaze found more than one face. Only the person being enrolled should be in view."
			case .analysisFailed: return "Your face was found, but its details couldn’t be measured. Face the camera in even light."
			case .detectionFailed:
				if onBack != nil { return "Face analysis is unavailable for this frame. If it persists, go back and reopen capture." }
				return "Face analysis is unavailable for this frame. Check the camera and lighting, then continue."
			default: return "Look straight at the camera."
			}
		}
		return model.instruction
	}

	/// Only while there is progress to report. At 0% it reads as stuck.
	private var showsPercentage: Bool {
		guard let model, case .capturing = model.phase else { return false }
		return model.progress > 0
	}

	// MARK: - Permission

	private func refresh() {
		authorization = AVCaptureDevice.authorizationStatus(for: .video)
		guard isAuthorized, model == nil else { return }
		devices = availableCameras()
		if selected == nil { selectedID = devices.first?.id }
	}

	private func requestAccess() {
		guard !isRequesting else { return }

		switch AVCaptureDevice.authorizationStatus(for: .video) {
		case .authorized:
			refresh()
		case .notDetermined:
			isRequesting = true
			AVCaptureDevice.requestAccess(for: .video) { _ in
				Task { @MainActor in
					isRequesting = false
					refresh()
				}
			}
		case .denied:
			// Refused once already: the system will never ask again, so the only way
			// forward is Settings. Sending them there beats a button that does nothing.
			openCameraSettings()
		case .restricted:
			// A policy block the app cannot clear itself, but Settings is still where
			// an administrator allows it — same destination as the denied state.
			openCameraSettings()
		@unknown default:
			openCameraSettings()
		}
	}

	/// System Settings > Privacy & Security > Camera, shared by every state whose
	/// only way forward is the user (or their administrator) allowing it there.
	private func openCameraSettings() {
		if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
			NSWorkspace.shared.open(url)
		}
	}
}

struct SetupCameraAccessContent: View {
	var position: SetupPosition?
	let authorization: AVAuthorizationStatus
	var isRequesting = false
	var onRequest: () -> Void
	var onBack: (() -> Void)?
	var onClose: (() -> Void)?

	static func actionTitle(for status: AVAuthorizationStatus) -> String? {
		switch status {
		case .notDetermined: "Allow Camera Access"
		case .denied: "Open Camera Settings"
		// Restricted is set by an administrator or Screen Time and can't be changed in
		// System Settings, so a button would lead nowhere; authorized needs none.
		case .restricted, .authorized: nil
		@unknown default: "Open Camera Settings"
		}
	}

	private var page: TourPage {
		TourPage(
			imageName: "Art/tour-backdrop.png",
			imageBundle: .main,
			title: authorization == .restricted ? "Camera access is restricted" : "Let Gaze see you",
			description: LocalizedStringKey(message)
		)
	}

	var body: some View {
		let actionTitle = Self.actionTitle(for: authorization)
		let primaryTitle = actionTitle.map { isRequesting ? "Waiting for Permission…" : $0 } ?? "Close"
		return TourSlideshowView(
			pages: [page],
			width: GazeTourSizing.panelWidth,
			continueButtonTitle: LocalizedStringKey(primaryTitle),
			finishButtonTitle: LocalizedStringKey(primaryTitle),
			onFinish: actionTitle != nil ? onRequest : onClose,
			onClose: onClose,
			pageMedia: { _ in AnyView(SetupShot(source: .image("setup-camera-prompt"), aspectRatio: 516.0 / 562.0, cornerRadius: 26)) },
			primaryEnabled: actionTitle != nil ? !isRequesting : true,
			showsPrimaryButton: true,
			footer: position.map { AnyView(SetupProgress(position: $0)) },
			onBack: onBack
		)
		.frame(width: GazeTourSizing.panelWidth, height: GazeTourSizing.panelHeight)
	}

	private var message: String {
		switch authorization {
		case .notDetermined:
			"Gaze uses your camera to recognise you. Nothing is recorded."
		case .denied:
			"Camera access is off. Enable Gaze in Privacy & Security → Camera, then return here to continue."
		case .restricted:
			"A system policy is blocking the camera. Close setup, ask your administrator to allow camera access, then try again."
		default:
			"Camera access is unavailable. Close setup and try again."
		}
	}
}
