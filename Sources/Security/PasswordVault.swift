import Foundation
import OpenDirectory
import os

/// Stores the account password for the keystroke unlock backend.
///
enum PasswordVault {

	private static let account = "account-password"
	private static let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "PasswordVault")

	private struct Record: Codable {
		var password: String
	}

	enum Verification: Equatable {
		case valid, invalid, unavailable
	}

	enum AccessError: LocalizedError {
		case notReady
		case verificationUnavailable
		case desktopRequired

		var errorDescription: String? {
			switch self {
			case .notReady:
				return String(localized: "Gaze can’t read the saved password without asking. Check Unlock in Gaze Settings and choose Always Allow if macOS asks.")
			case .verificationUnavailable:
				return String(localized: "macOS could not verify the account password. Try again from the desktop.")
			case .desktopRequired:
				return String(localized: "Check unlock from your unlocked Mac desktop.")
			}
		}
	}

	static var hasPassword: Bool {
		(try? Keychain.exists(account)) ?? false
	}

	/// Set when the saved password stopped matching the account (changed elsewhere).
	/// Gaze stops typing it until a new one is saved: a wrong password typed at every
	/// lock only spends the user's failed-login attempts.
	private static let staleKey = "storedPasswordStale"
	private static let unconfirmedSubmissionKey = "storedPasswordUnconfirmedSubmission"
	private static let statusLock = NSLock()
	static var isStale: Bool {
		UserDefaults.standard.bool(forKey: staleKey)
	}

	static var unconfirmedSubmission: String? {
		UserDefaults.standard.string(forKey: unconfirmedSubmissionKey)
	}

	static var requiresUnlockCheck: Bool { requiresUnlockCheck(in: .standard) }

	static func requiresUnlockCheck(in defaults: UserDefaults) -> Bool {
		statusLock.withLock {
			defaults.bool(forKey: staleKey) || defaults.string(forKey: unconfirmedSubmissionKey) != nil
		}
	}

	@discardableResult
	static func markSubmissionUnconfirmed(in defaults: UserDefaults = .standard) -> String {
		let token = UUID().uuidString
		statusLock.withLock { defaults.set(token, forKey: unconfirmedSubmissionKey) }
		return token
	}

	static func resolveUnconfirmedSubmission(_ token: String, as verification: Verification,
		in defaults: UserDefaults = .standard) -> Bool {
		statusLock.withLock {
			guard defaults.string(forKey: unconfirmedSubmissionKey) == token else { return false }
			if verification != .unavailable { updateCheckStatus(stale: verification == .invalid, in: defaults) }
			return true
		}
	}

	private static func updateCheckStatus(stale: Bool, in defaults: UserDefaults) {
		defaults.set(stale, forKey: staleKey)
		defaults.removeObject(forKey: unconfirmedSubmissionKey)
	}

	static func containsPassword() throws -> Bool {
		try Keychain.exists(account)
	}

	/// Checks the password against the local directory before storing it, so a typo
	/// isn't discovered at the lock screen where it cannot be fixed.
	@discardableResult
	static func store(_ password: String, forUser user: String = NSUserName()) throws -> Bool {
		guard let session = AutofillConsoleSession.current() else { throw AccessError.desktopRequired }
		switch verification(of: password, user: user) {
		case .invalid: return false
		case .unavailable: throw AccessError.verificationUnavailable
		case .valid: break
		}
		guard AutofillConsoleSession.current() == session else { throw AccessError.desktopRequired }
		try SecureVault.store(Record(password: password), as: account, access: .setup)
		guard try self.password() == password else { throw AccessError.notReady }
		statusLock.withLock { updateCheckStatus(stale: false, in: .standard) }
		logger.notice("Stored account password for keystroke unlock.")
		return true
	}

	static func password() throws -> String? {
		do {
			return try loadPassword(access: .noninteractive)
		} catch {
			logger.error("Noninteractive saved password read failed: \(error)")
			throw AccessError.notReady
		}
	}

	static var isReady: Bool {
		!requiresUnlockCheck && (try? password()) != nil
	}

	static func checkUnlock() throws -> Bool {
		guard let session = AutofillConsoleSession.current() else { throw AccessError.desktopRequired }
		let saved = try prepareAccess()
		guard AutofillConsoleSession.current() == session else { throw AccessError.desktopRequired }
		switch verification(of: saved) {
		case .valid:
			statusLock.withLock { updateCheckStatus(stale: false, in: .standard) }
			return true
		case .invalid:
			statusLock.withLock { updateCheckStatus(stale: true, in: .standard) }
			return false
		case .unavailable:
			throw AccessError.verificationUnavailable
		}
	}

	private static func prepareAccess() throws -> String {
		do {
			guard let saved = try loadPassword(access: .setup) else { throw AccessError.notReady }
			return saved
		} catch {
			throw AccessError.notReady
		}
	}

	private static func loadPassword(access: SecureVault.Access) throws -> String? {
		try SecureVault.load(Record.self, from: account, access: access)?.password
	}

	static func remove() throws {
		try SecureVault.remove(account)
		statusLock.withLock { updateCheckStatus(stale: false, in: .standard) }
	}

	/// Checks a password against the local directory, without unlocking anything.
	///
	/// This used to shell out to `dscl . -authonly <user> <password>`, which put the
	/// password in the argument vector of a subprocess — and `argv` is readable from the
	/// process list by anything else running as this user for as long as the call takes.
	/// The window was short and the audience was limited to your own uid, but it meant the
	/// one moment the app handles a plaintext password was also the one moment it published
	/// it, which is not a trade worth making for a check the system exposes directly.
	///
	/// `ODRecord.verifyPassword` is the API `dscl` itself is a wrapper around. It stays
	/// in-process, avoiding a subprocess argument containing the password.
	static func verify(_ password: String, user: String = NSUserName()) -> Bool {
		verification(of: password, user: user) == .valid
	}

	static func verification(of password: String, user: String = NSUserName()) -> Verification {
		let record: ODRecord
		do {
			let node = try ODNode(
				session: ODSession.default(), type: ODNodeType(kODNodeTypeAuthentication))
			record = try node.record(
				withRecordType: kODRecordTypeUsers, name: user, attributes: nil)
		} catch {
			logger.error("Could not look up the local account to verify its password.")
			return .unavailable
		}
		do {
			try record.verifyPassword(password)
			return .valid
		} catch let error as NSError {
			let result = verificationFailure(error)
			if result == .invalid {
				logger.notice("Password did not verify against the local directory.")
			} else {
				logger.error("The local directory could not verify the saved password.")
			}
			return result
		}
	}

	static func verificationFailure(_ error: NSError) -> Verification {
		error.domain == "com.apple.OpenDirectory" && error.code == Int(kODErrorCredentialsInvalid.rawValue)
			? .invalid : .unavailable
	}
}
