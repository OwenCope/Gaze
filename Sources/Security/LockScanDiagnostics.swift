import Foundation
import Observation

@MainActor
@Observable
final class LockScanDiagnostics {
	static let shared = LockScanDiagnostics()

	enum Outcome: CaseIterable {
		case starting, scanning, movement, manualInput, cameraUnavailable, firstFrameTimeout, cameraStalled
		case verificationUnavailable, notRecognized, challengeExpired, spoofRejected, ended, scanOnlyPassed
		case submissionStopped, submissionPending, submissionUnconfirmed, unlocked, cancelled

		var isScanning: Bool { self == .starting || self == .scanning || self == .movement }

		var message: String {
			switch self {
			case .starting: tr("Waiting for the camera's first fresh frame.", "正在等待摄像头的第一帧画面。")
			case .scanning: tr("Looking for your enrolled face.", "正在寻找已录入的面容。")
			case .movement: tr("Follow the blob, then return to your starting position.", "跟随光点，然后回到起始位置。")
			case .manualInput: tr("Gaze stopped when keyboard or mouse input was detected. Use your password or Touch ID for this lock.", "检测到键盘或鼠标输入后 Gaze 已停止。本次锁定请使用密码或 Touch ID。")
			case .cameraUnavailable: tr("The enrolled camera could not start. Unlock manually, then check Test Recognition.", "已录入的摄像头无法启动。请手动解锁，然后检查“测试识别”。")
			case .firstFrameTimeout: tr("The camera did not deliver a fresh frame in time. No password was sent. Unlock manually, then check Test Recognition.", "摄像头未能及时提供新画面，未发送密码。请手动解锁，然后检查“测试识别”。")
			case .cameraStalled: tr("The camera stopped delivering fresh frames. No password was sent. Use your password or Touch ID.", "摄像头停止提供新画面，未发送密码。请使用密码或 Touch ID。")
			case .verificationUnavailable: tr("A required verification check was unavailable. No password was sent. Use your password or Touch ID.", "所需的验证检查不可用，未发送密码。请使用密码或 Touch ID。")
			case .notRecognized: tr("Face verification or a movement did not complete. No password was sent. Face the camera and return to rest between movements.", "面容验证或动作未完成，未发送密码。请面向摄像头，并在动作之间回到静止状态。")
			case .challengeExpired: tr("The movement was not answered in time. No password was sent. Watch for the prompt and follow it before it times out.", "未能及时完成动作，未发送密码。请注意提示并在超时前完成。")
			case .spoofRejected: tr("The anti-spoof check rejected the attempt. No password was sent. Use your password or Touch ID.", "防伪造检查拒绝了本次尝试，未发送密码。请使用密码或 Touch ID。")
			case .ended: tr("The scan ended without complete verification. No password was sent. Try Test Recognition to check framing and movement.", "扫描结束但未完成验证，未发送密码。可使用“测试识别”检查取景和动作。")
			case .scanOnlyPassed: tr("Recognition and the selected movement checks passed in scan-only mode. That mode does not enter a password or unlock your Mac.", "识别和所选动作检查已在仅扫描模式下通过。该模式不会输入密码或解锁 Mac。")
			case .submissionStopped: tr("Password delivery stopped before Gaze could confirm an unlock. It will not retry during this lock. Use your password or Touch ID.", "在 Gaze 确认解锁前密码发送已停止。本次锁定不会重试。请使用密码或 Touch ID。")
			case .submissionPending: tr("Password input was sent; waiting for macOS to confirm that the screen unlocked.", "已发送密码输入，正在等待 macOS 确认屏幕已解锁。")
			case .submissionUnconfirmed: tr("macOS did not confirm an unlock after password input. Gaze will not retry during this lock. Use your password or Touch ID.", "输入密码后 macOS 未确认解锁。本次锁定不会重试。请使用密码或 Touch ID。")
			case .unlocked: tr("macOS reported that the screen unlocked after Gaze sent password input.", "Gaze 发送密码输入后，macOS 报告屏幕已解锁。")
			case .cancelled: tr("The scan was cancelled or the Mac was unlocked another way.", "扫描已取消，或 Mac 已通过其他方式解锁。")
			}
		}
	}

	private var attemptID: UUID?
	private(set) var outcome: Outcome?
	private(set) var movementFailure: MovementFailure?
	var summary: String {
		let outcomeMessage = outcome?.message ?? tr("No lock-screen attempt in this app session.", "本次应用会话中尚未进行锁屏尝试。")
		guard let movementFailure else { return outcomeMessage }
		return outcomeMessage + "\n\n" + movementFailure.message
	}

	struct MovementFailure {
		let action: String
		let returning: Bool
		let comparedIdentity: Bool
		let score: Float
		let threshold: Float
		let poseOffset: Double?
		let poseTarget: Double?
		let returnTolerance: Double?

		var message: String {
			let phase = returning
				? tr("returning to the starting pose", "正在回到起始姿态")
				: tr("making the requested movement", "正在执行要求的动作")
			let comparison = comparedIdentity
				? String(format: tr("Face match %.3f was below %.2f.", "面容匹配度 %.3f 低于 %.2f。"), score, threshold)
				: tr("The face comparison could not complete.", "面容比对未能完成。")
			var text = tr(
				"Last movement stopped: \(action), while \(phase). \(comparison)",
				"上一个动作已停止：\(action)，当时\(phase)。\(comparison)")
			if let poseOffset, let poseTarget, let returnTolerance {
				text += String(format: tr(
					" Movement from start: %+.2f rad; requested: %+.2f rad; return range: ±%.2f rad.",
					" 相对起始的位移：%+.2f 弧度；要求：%+.2f 弧度；返回范围：±%.2f 弧度。"),
					poseOffset, poseTarget, returnTolerance)
			}
			return text
		}
	}

	func begin(_ identifier: UUID) {
		attemptID = identifier
		outcome = .starting
		movementFailure = nil
	}

	func recordMovementFailure(_ failure: MovementFailure, for identifier: UUID) {
		guard attemptID == identifier else { return }
		movementFailure = failure
	}

	func record(_ outcome: Outcome, for identifier: UUID) {
		guard attemptID == identifier else { return }
		self.outcome = outcome
	}

	func finishScanning(for identifier: UUID) {
		guard outcome?.isScanning == true else { return }
		record(.cancelled, for: identifier)
	}

	func cancel(for identifier: UUID) {
		guard outcome?.isScanning == true || outcome == .submissionPending else { return }
		record(.cancelled, for: identifier)
	}
}
