import AppKit
import Foundation
import os

enum UnlockBackendKind: String, CaseIterable, Sendable {
	/// Recognition runs, but nothing is unlocked. The safe default and a usable way to
	/// test enrolment without touching system authentication at all.
	case none
	/// Kept only so an existing installation can read its saved preference and keep the
	/// recovery path alive. This backend is deliberately absent from `selectableCases`:
	/// routing the lock screen through it can leave the user with no way back in.
	case authPlugin
	/// The stored password is replayed into the login window as keystrokes.
	case keystroke

	/// Backends that are safe to offer in Settings.
	static let selectableCases: [UnlockBackendKind] = [.none, .keystroke]

	var title: String {
		switch self {
		case .none: return tr("Recognition only", "仅识别")
		case .authPlugin: return tr("Authorization plugin", "授权插件")
		case .keystroke: return tr("Unlock my Mac", "解锁我的 Mac")
		}
	}

	/// Icon for the choice row.
	var symbol: String {
		switch self {
		case .none: return "eye.fill"
		case .keystroke: return "lock.open.fill"
		// Not selectable, but a saved preference can still be this — the row exists only
		// to tell the user how to get their lock screen back.
		case .authPlugin: return "exclamationmark.triangle.fill"
		}
	}

	var detail: String {
		switch self {
		case .none:
			return tr(
				"See recognition working without wiring it to anything.",
				"只查看识别效果，不接入任何解锁流程。")
		case .authPlugin:
			return tr(
				"Legacy face-only authorization is disabled. An old installed plugin must be reviewed separately; this app does not change your Mac's login policy.",
				"旧版仅面容授权已停用。此前安装的插件需要单独检查；本应用不会更改你 Mac 的登录策略。")
		case .keystroke:
			return tr(
				"Enters your password for you when you're recognised. Touch ID keeps working. Your password is stored on this Mac in recoverable form, which is what makes this possible.",
				"识别到你后自动输入密码。Touch ID 仍可正常使用。密码以可恢复的形式存储在这台 Mac 上，这正是该功能得以实现的原因。")
		}
	}
}

protocol UnlockBackend: Sendable {
	var kind: UnlockBackendKind { get }
	/// Whether this backend can actually run right now.
	@MainActor func readiness() -> BackendReadiness
	/// Unlock the Mac. Only called after a match, a liveness pass and a lockout check.
	@MainActor func unlock() async throws
}

/// Refuses to let an embedder that cannot tell people apart drive real authentication.
///
/// Added after measurement, not theory: the first landmark embedder scored a completely
/// different person at 1.000, meaning it would have unlocked the Mac for anyone. A
/// recognition system that cannot reject is worse than no recognition system, because it
/// looks like security while providing none. Any embedder that hasn't demonstrated it can
/// discriminate is confined to recognition-only mode.
enum UnlockGuard {

	/// Embedders trusted to gate a real unlock.
	///
	/// Deliberately an allow-list. A new embedder is untrusted until someone has actually
	/// measured its false-accept behaviour on this machine and added it here.
	private static let trustedPrefixes = ["coreml:"]

	@MainActor
	static func embedderBlocker() -> BackendReadiness? {
		let identifier = Embedders.best().identifier
		guard !trustedPrefixes.contains(where: identifier.hasPrefix) else { return nil }
		return .unavailable(tr(
			"The installed face matcher can't reliably tell people apart, so it isn't allowed to unlock your Mac. Install a recognition model at Resources/FaceEmbedding.mlpackage.",
			"已安装的面容匹配器无法可靠区分不同的人，因此不允许用于解锁你的 Mac。请在 Resources/FaceEmbedding.mlpackage 安装识别模型。"))
	}
}

enum BackendReadiness: Equatable {
	case ready
	/// Usable once the user does something — grant a permission, set a password.
	case needsSetup(String)
	/// Cannot work on this machine or is not built yet.
	case unavailable(String)
}

// MARK: - No-op

struct NoUnlockBackend: UnlockBackend {
	let kind = UnlockBackendKind.none
	@MainActor func readiness() -> BackendReadiness { .ready }
	@MainActor func unlock() async throws {}
}

// MARK: - Password replay

/// Types the stored account password into the login window.
///
/// This is what Sapphire does, and it is the weaker of the two paths: the password must
/// be recoverable by this process to be typed, so anything that can run as this user and
/// read the vault can recover it. It is here because it works without modifying system
/// authentication, and because it keeps Touch ID intact.
struct KeystrokeUnlockBackend: UnlockBackend {
	let kind = UnlockBackendKind.keystroke

	private static let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "Keystroke")

	@MainActor func readiness() -> BackendReadiness {
		#if PRODUCT_CAPTURE
		if ProductCaptureDemo.isOn { return .ready }
		#endif
		guard PasswordReplaySafety.isEnabled else { return .unavailable(PasswordReplaySafety.explanation) }
		if let blocker = UnlockGuard.embedderBlocker() { return blocker }
		if !SpoofDetector.isAvailable {
			return .unavailable(tr(
				"Anti-spoof protection is enabled, but its model is unavailable. Use macOS authentication until the model is restored.",
				"防伪造保护已启用，但模型不可用。在模型恢复前请使用 macOS 身份验证。"))
		}
		do {
			guard try PasswordVault.containsPassword() else {
				return .needsSetup(tr(
					"Gaze needs your account password to unlock the Mac.",
					"Gaze 需要你的账户密码才能解锁 Mac。"))
			}
			guard !PasswordVault.isStale else {
				return .needsSetup(tr(
					"Your Mac password changed. Choose Change to save the new one, and Gaze will unlock again.",
					"你的 Mac 密码已更改。请选择“更改”保存新密码，Gaze 即可重新解锁。"))
			}
		} catch {
			return .unavailable(tr(
				"The saved account password could not be accessed. Check Keychain access and try again.",
				"无法读取已保存的账户密码。请检查钥匙串访问权限后重试。"))
		}
		guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else {
			return .needsSetup(tr(
				"Gaze needs Accessibility access to type your password.",
				"Gaze 需要辅助功能权限才能输入密码。"))
		}
		return .ready
	}

	@MainActor func unlock() async throws {
		throw UnlockError.verificationRequired
	}

	@MainActor func submitPassword(if stillVerified: () -> Bool, evidenceIsCurrent: () -> Bool) throws {
		try PasswordReplaySafety.requireEnabled()
		guard !PasswordVault.isStale else { throw UnlockError.noPassword }
		guard stillVerified() else { throw UnlockError.verificationRequired }
		try LockScreenPasswordSubmission.submit(
			readPassword: PasswordVault.password,
			currentSession: LockedConsoleSession.current,
			isEnabled: { PasswordReplaySafety.isEnabled && !Preferences.shared.isPaused && Preferences.shared.unlockBackend == .keystroke },
			canPost: { AXIsProcessTrusted() && CGPreflightPostEventAccess() },
			isVerified: evidenceIsCurrent,
			prepare: {
				guard stillVerified() else { throw UnlockError.verificationRequired }
				// A Space pressed to retry sits in the password field; clear it first
				// so it isn't prepended to the password.
				return try Keystrokes.clearFieldEvents() + Keystrokes.passwordEvents($0)
			},
			post: { $0.post(tap: .cghidEventTap) })
		Self.logger.notice("Password events posted; awaiting macOS screen-unlock confirmation.")
	}
}

// MARK: - Authorization plugin

/// Authorises the unlock through a SecurityAgent plugin.
///
/// The plugin is a bundle in `/Library/Security/SecurityAgentPlugins/` that macOS loads
/// into the SecurityAgent process at the lock screen. It is the only sanctioned way to
/// put our own UI there and to have the *system* perform the unlock rather than us
/// replaying a password.
///
/// Installing it requires rewriting the `system.login.screensaver` authorization rule
/// from `use-login-window-ui` to `authenticate-session-owner-or-admin`, which drops the
/// lock screen onto the legacy code path. That is what costs Touch ID and Apple Watch
/// unlock — Apple's modern path does not load third-party plugins.
struct AuthPluginUnlockBackend: UnlockBackend {
	let kind = UnlockBackendKind.authPlugin

	static let pluginPath = "/Library/Security/SecurityAgentPlugins/Gaze.bundle"

	@MainActor func readiness() -> BackendReadiness {
		.unavailable(tr(
			"Legacy face-only authorization is disabled. Use macOS authentication and review any previously installed plugin separately.",
			"旧版仅面容授权已停用。请使用 macOS 身份验证，并单独检查此前安装的插件。"))
	}

	@MainActor func unlock() async throws {
		throw UnlockError.pluginNotBuilt
	}
}

enum UnlockError: LocalizedError {
	case verificationRequired
	case noPassword
	case eventSourceUnavailable
	case pluginNotBuilt

	var errorDescription: String? {
		switch self {
		case .verificationRequired:
			return tr(
				"A fresh, uninterrupted face check and movement response are required. Use macOS authentication.",
				"需要一次全新且不中断的面容检查与动作响应。请使用 macOS 身份验证。")
		case .noPassword:
			return tr("No account password is stored.", "未存储账户密码。")
		case .eventSourceUnavailable:
			return tr(
				"Could not post keyboard events. Check Accessibility access.",
				"无法发送键盘事件。请检查辅助功能权限。")
		case .pluginNotBuilt:
			return tr(
				"The authorization plugin isn't built yet — see Plugin/README.md.",
				"授权插件尚未构建——请参阅 Plugin/README.md。")
		}
	}
}

// MARK: - Authorization database

enum AuthorizationRules {
	/// True when the lock screen still uses Apple's built-in UI, which excludes
	/// third-party plugins.
	static func screensaverUsesPlugins() -> Bool {
		var rights: CFDictionary?
		let status = "system.login.screensaver".withCString { name in
			AuthorizationRightGet(name, &rights)
		}
		guard status == errAuthorizationSuccess, let dict = rights as? [String: Any] else {
			return false
		}

		if let rule = dict["rule"] as? [String] {
			return !rule.contains("use-login-window-ui")
		}
		return false
	}
}
