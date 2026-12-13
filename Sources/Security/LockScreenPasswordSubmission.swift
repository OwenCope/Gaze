import AppKit
import CoreGraphics

enum PasswordReplaySafety {
	private static let consentKey = "passwordReplayOptInV1"
	static var isEnabled: Bool { isEnabled(in: .standard) }
	static var explanation: String {
		tr(
			"Automatic Mac unlocking is off. Enable Unlock my Mac in Gaze Settings to use face verification. Your Mac password and Touch ID remain available.",
			"Mac 自动解锁已关闭。请在 Gaze 设置中启用“解锁我的 Mac”以使用面容验证。你的 Mac 密码和 Touch ID 仍然可用。")
	}

	static func isEnabled(in defaults: UserDefaults) -> Bool {
		defaults.object(forKey: consentKey) as? Bool == true
	}

	static func setEnabled(_ enabled: Bool, in defaults: UserDefaults = .standard) {
		defaults.set(enabled, forKey: consentKey)
	}

	static func requireEnabled(in defaults: UserDefaults = .standard) throws {
		guard isEnabled(in: defaults) else { throw SafetyError.disabled }
	}

	private enum SafetyError: LocalizedError {
		case disabled
		var errorDescription: String? { PasswordReplaySafety.explanation }
	}
}

struct LockScreenSubmissionBudget {
	private(set) var maySubmit = true

	mutating func reserve() -> Bool {
		guard maySubmit else { return false }
		maySubmit = false
		return true
	}

	mutating func resetAfterVerifiedUnlock() {
		maySubmit = true
	}
}

struct LockedConsoleSession: Equatable {
	let userID: UInt32
	let identifier: String

	static func current() -> Self? {
		validated(CGSessionCopyCurrentDictionary() as? [String: Any], owner: geteuid())
	}

	static func validated(_ values: [String: Any]?, owner: UInt32) -> Self? {
		guard let values,
			values["CGSSessionScreenIsLocked"] as? Bool == true,
			values[kCGSessionOnConsoleKey as String] as? Bool == true,
			values[kCGSessionLoginDoneKey as String] as? Bool == true,
			let userID = values[kCGSessionUserIDKey as String] as? UInt32,
			userID == owner,
			let identifier = values["CGSSessionUniqueSessionUUID"] as? String,
			UUID(uuidString: identifier) != nil
		else { return nil }
		return Self(userID: userID, identifier: identifier)
	}
}

@MainActor
enum LockScreenPasswordSubmission {
	enum SubmissionError: LocalizedError {
		case unsafeSession, disabled, permissionDenied, noPassword, verificationExpired

		var errorDescription: String? {
			switch self {
			case .unsafeSession:
				tr("The locked console session changed or could not be verified. Password submission stopped.",
					"锁定的控制台会话已更改或无法验证，已停止提交密码。")
			case .disabled: tr("Gaze is paused or password unlocking is disabled.", "Gaze 已暂停或密码解锁已禁用。")
			case .permissionDenied: tr("Keyboard posting is not authorized. Check Gaze's Accessibility permission.", "未获准发送键盘事件。请检查 Gaze 的辅助功能权限。")
			case .noPassword: tr("No account password is stored. Save it in Settings or use macOS authentication.", "未存储账户密码。请在设置中保存，或使用 macOS 身份验证。")
			case .verificationExpired: tr("The face verification expired before password submission finished. Use macOS authentication.", "面容验证在密码提交完成前已过期。请使用 macOS 身份验证。")
			}
		}
	}

	static func submit(
		readPassword: () throws -> String?,
		currentSession: () -> LockedConsoleSession?,
		isEnabled: () -> Bool,
		canPost: () -> Bool,
		isVerified: () -> Bool,
		executionPolicy: UnlockExecutionPolicy = .current,
		prepare: (String) throws -> [CGEvent] = { try Keystrokes.passwordEvents($0) },
		post: (CGEvent) -> Void
	) throws {
		try Task.checkCancellation()
		guard executionPolicy.permitsPasswordSubmission else { throw SubmissionError.disabled }
		guard let session = currentSession() else { throw SubmissionError.unsafeSession }

		func checkPermissionAndSession() throws {
			try Task.checkCancellation()
			guard isEnabled() else { throw SubmissionError.disabled }
			guard canPost() else { throw SubmissionError.permissionDenied }
			guard currentSession() == session else { throw SubmissionError.unsafeSession }
			guard isVerified() else { throw SubmissionError.verificationExpired }
		}

		try checkPermissionAndSession()
		guard let password = try readPassword() else { throw SubmissionError.noPassword }
		try checkPermissionAndSession()
		let events = try prepare(password)
		for event in events {
			try checkPermissionAndSession()
			post(event)
		}
	}
}
