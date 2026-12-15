import SwiftUI
import AVFoundation
import AppKit

/// A camera the setup capture screen can offer when USB cameras are allowed.
struct SetupCameraOption: Identifiable, Equatable {
	let id: String
	let name: String
}

/// One screen for the whole capture: permission, framing, and the two passes.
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
	var onAuthorized: () -> Void
	var onBack: (() -> Void)?
	var onClose: (() -> Void)? = nil
	var onRetry: (() -> Void)? = nil
	/// Shown only when the Settings toggle for USB cameras is on.
	var showsCameraPicker = false
	var cameras: [SetupCameraOption] = []
	var selectedCameraID: String? = nil
	var onSelectCamera: ((String) -> Void)? = nil

	@State private var authorization = AVCaptureDevice.authorizationStatus(for: .video)
	@State private var isRequesting = false
	@State private var isCameraPickerHovered = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	private var isAuthorized: Bool { authorization == .authorized }

	private let ringSide: CGFloat = 300
	private let previewSide: CGFloat = 224

	var body: some View {
		Group {
			if isAuthorized {
				capture
			} else {
				SetupCameraAccessContent(position: position, authorization: authorization,
					isRequesting: isRequesting, onRequest: requestAccess, onBack: onBack, onClose: onClose)
			}
		}
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
			refresh()
		}
		.onAppear { refresh() }
	}

	private var capture: some View {
		let isFailedRetry: Bool = {
			if case .failed = camera.state, onRetry != nil, model?.phase != .complete { return true }
			return false
		}()
		let page = TourPage(
			imageName: "Art/tour-backdrop.png",
			imageBundle: .main,
			title: "\(title)",
			description: "\(caption)"
		)
		return TourSlideshowView(
			pages: [page],
			width: GazeTourSizing.panelWidth,
			continueButtonTitle: LocalizedStringKey(tr("Try Again", "重试")),
			finishButtonTitle: LocalizedStringKey(tr("Try Again", "重试")),
			onFinish: isFailedRetry ? { onRetry?() } : {},
			onClose: onClose,
			pageMedia: { _ in AnyView(scanFigure) },
			mediaHeight: ringSide + 76,
			pageAccessory: { _ in
				// Gone once the scan is complete: switching then would throw a finished scan away.
				let pickerVisible = showsCameraPicker && !cameras.isEmpty && model?.phase != .complete
				guard pickerVisible || !isFailedRetry else { return nil }
				return AnyView(
					HStack(spacing: 12) {
						if pickerVisible { cameraPicker }
						if !isFailedRetry {
							Text(model.map { "\(Int($0.overallProgress * 100))%" } ?? "")
								.font(Typography.setupBody.weight(.semibold).monospacedDigit())
								.foregroundStyle(Theme.setupTertiary)
								.opacity(showsPercentage ? 1 : 0)
								.animation(reduceMotion ? nil : Theme.Motion.quick, value: showsPercentage)
								.frame(height: 28)
						}
					}
				)
			},
			showsPrimaryButton: isFailedRetry,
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
						isEngaged: model.isEngaged,
						targetSegment: model.targetSegment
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

	private var cameraPicker: some View {
		Menu {
			ForEach(cameras) { option in
				Button {
					onSelectCamera?(option.id)
				} label: {
					if option.id == selectedCameraID {
						Label(option.name, systemImage: "checkmark")
					} else {
						Text(option.name)
					}
				}
			}
		} label: {
			HStack(spacing: 7) {
				Image(systemName: "video.fill")
					.font(.system(size: 12, weight: .semibold))
					.foregroundStyle(Theme.setupSecondary)
				Text(selectedCameraName ?? tr("Choose Camera", "选择摄像头"))
					.font(Typography.setupBody.weight(.semibold))
					.foregroundStyle(.primary)
					.lineLimit(1)
				Image(systemName: "chevron.down")
					.font(.system(size: 9, weight: .bold))
					.foregroundStyle(Theme.setupTertiary)
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 8)
			.contentShape(Capsule())
		}
		.menuStyle(.borderlessButton)
		.menuIndicator(.hidden)
		.fixedSize()
		.glassEffect(.regular, in: .capsule)
		.overlay {
			Capsule(style: .continuous)
				.strokeBorder(.white.opacity(isCameraPickerHovered ? 0.32 : 0.14), lineWidth: 1)
		}
		.scaleEffect(isCameraPickerHovered ? 1.02 : 1)
		.animation(reduceMotion ? nil : Theme.Motion.quick, value: isCameraPickerHovered)
		.onHover { isCameraPickerHovered = $0 }
		.accessibilityLabel(tr("Camera", "摄像头"))
		.accessibilityValue(selectedCameraName ?? tr("No camera selected", "未选择摄像头"))
		.help(tr("Choose the camera Gaze uses to add your face", "选择 Gaze 用来录入面容的摄像头"))
	}

	private var selectedCameraName: String? {
		(cameras.first { $0.id == selectedCameraID } ?? cameras.first)?.name
	}

	// MARK: - Words

	private var title: String {
		if case .failed = camera.state { return tr("The camera couldn’t start", "摄像头无法启动") }
		guard isAuthorized else { return tr("Gaze needs the camera", "Gaze 需要摄像头") }
		if camera.faceMissing {
			switch camera.absence {
			case .multipleFaces: return tr("Only one face in view, please", "画面中只能有一张脸")
			case .analysisFailed: return tr("Hold still for a moment", "请保持不动一下")
			case .detectionFailed: return tr("The camera frame couldn’t be read", "无法读取摄像头画面")
			default: return tr("Center your face", "把脸对准中央")
			}
		}
		return model?.captureTitle ?? tr("Center your face", "把脸对准中央")
	}

	private var caption: String {
		if case .failed = camera.state {
			let cameraName = showsCameraPicker ? tr("selected camera", "所选摄像头") : tr("built-in camera", "内置摄像头")
			if onRetry != nil, model?.phase != .complete {
				return tr("Make sure the \(cameraName) is available, then choose Try Again. Your face hasn’t been saved.",
					"请确认\(cameraName)可用，然后点“重试”。你的人脸还没有保存。")
			}
			if onBack != nil {
				return tr("Make sure the \(cameraName) is available. Go back and try again. Your face hasn’t been saved.",
					"请确认\(cameraName)可用。返回后重试，你的人脸还没有保存。")
			}
			return tr("Make sure the \(cameraName) is available and the lens is unobstructed. Your face hasn’t been saved.",
				"请确认\(cameraName)可用且镜头没有被遮挡。你的人脸还没有保存。")
		}
		guard isAuthorized else {
			return tr("Nothing is recorded until you enrol, and no images ever leave this Mac.",
				"在你录入之前不会录制任何内容，图像也绝不会离开这台 Mac。")
		}
		guard let model else { return tr("Starting the camera…", "正在启动摄像头…") }
		if camera.faceMissing {
			switch camera.absence {
			case .multipleFaces: return tr("Gaze found more than one face. Only the person being enrolled should be in view.",
				"Gaze 发现了不止一张脸。画面中只应有正在录入的人。")
			case .analysisFailed: return tr("Your face was found, but its details couldn’t be measured. Face the camera in even light.",
				"已经找到你的脸，但无法测量细节。请在光线均匀的地方正对摄像头。")
			case .detectionFailed:
				if onBack != nil { return tr("Face analysis is unavailable for this frame. If it persists, go back and reopen capture.",
					"这一帧无法进行人脸分析。如果一直如此，请返回并重新进入采集。") }
				return tr("Face analysis is unavailable for this frame. Check the camera and lighting, then continue.",
					"这一帧无法进行人脸分析。请检查摄像头和光线后继续。")
			default: return tr("Look at the camera and fill the circle.", "看着摄像头，把圆圈填满。")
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
		if isAuthorized { onAuthorized() }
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
		case .notDetermined: tr("Allow Camera Access", "允许访问摄像头")
		case .denied: tr("Open Camera Settings", "打开相机设置")
		// Restricted is set by an administrator or Screen Time and can't be changed in
		// System Settings, so a button would lead nowhere; authorized needs none.
		case .restricted, .authorized: nil
		@unknown default: tr("Open Camera Settings", "打开相机设置")
		}
	}

	private var page: TourPage {
		TourPage(
			imageName: "Art/tour-backdrop.png",
			imageBundle: .main,
			title: authorization == .restricted
				? LocalizedStringKey(tr("Camera access is restricted", "摄像头访问受限"))
				: LocalizedStringKey(tr("Let Gaze see you", "让 Gaze 看到你")),
			description: "\(message)"
		)
	}

	var body: some View {
		let actionTitle = Self.actionTitle(for: authorization)
		let primaryTitle = actionTitle.map {
			isRequesting ? tr("Waiting for Permission…", "正在等待授权…") : $0
		} ?? tr("Close", "关闭")
		return TourSlideshowView(
			pages: [page],
			width: GazeTourSizing.panelWidth,
			continueButtonTitle: "\(primaryTitle)",
			finishButtonTitle: "\(primaryTitle)",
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
			tr("Gaze uses your camera to recognise you. Nothing is recorded.",
				"Gaze 使用摄像头识别你，不会录制任何内容。")
		case .denied:
			tr("Camera access is off. Enable Gaze in Privacy & Security → Camera, then return here to continue.",
				"摄像头访问已关闭。请在“隐私与安全性”→“摄像头”中启用 Gaze，然后回到这里继续。")
		case .restricted:
			tr("A system policy is blocking the camera. Close setup, ask your administrator to allow camera access, then try again.",
				"系统策略阻止了摄像头。请关闭设置向导，请管理员允许摄像头访问，然后再试一次。")
		default:
			tr("Camera access is unavailable. Close setup and try again.",
				"摄像头访问不可用。请关闭设置向导后重试。")
		}
	}
}
