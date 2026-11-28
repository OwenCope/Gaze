import Foundation
import Security

/// Minimal generic-password storage, scoped to this app.
///
/// Everything written here is already encrypted by `SecureVault`; the Keychain is used
/// for its access control and because it survives app reinstalls being deleted, not as
/// the confidentiality boundary.
enum Keychain {

	static let service = Bundle.main.object(forInfoDictionaryKey: "GazeKeychainService") as? String
		?? "com.gazeunlock.Gaze"
	private static let dataAccess = NSLock()

	static func read(_ account: String) -> Data? {
		try? load(account)
	}

	enum ReadError: Error {
		case status(OSStatus)
		case unexpectedData

		var needsAuthorization: Bool {
			switch self {
			case .status(errSecInteractionNotAllowed), .status(errSecAuthFailed), .status(errSecUserCanceled): true
			default: false
			}
		}
	}

	static func loadForSetup(_ account: String, canAuthorize: () -> Bool) throws -> Data? {
		try loadForSetup(read: { try load(account, allowingInteraction: $0) }, canAuthorize: canAuthorize)
	}

	static func loadForSetup(read: (Bool) throws -> Data?, canAuthorize: () -> Bool) throws -> Data? {
		do {
			return try read(false)
		} catch let error as ReadError where error.needsAuthorization && canAuthorize() {
			guard let authorized = try read(true), canAuthorize(), try read(false) == authorized else { throw error }
			return authorized
		}
	}

	static func load(_ account: String, allowingInteraction: Bool = true) throws -> Data? {
		let query: [String: Any] = [
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: service,
			kSecAttrAccount as String: account,
			kSecReturnData as String: true,
			kSecMatchLimit as String: kSecMatchLimitOne,
		]
		return try loadMatching(query, allowingInteraction: allowingInteraction)
	}

	static func loadMatching(_ attributes: [String: Any], allowingInteraction: Bool) throws -> Data? {
		if allowingInteraction {
			return try dataAccess.withLock { try copyData(matching: attributes) }
		}
		guard dataAccess.try() else { throw ReadError.status(errSecInteractionNotAllowed) }
		defer { dataAccess.unlock() }
		var query = attributes
		query.removeValue(forKey: kSecReturnData as String)
		query[kSecReturnRef as String] = true
		return try withLegacyInteractionDisabled { try copyUnlockedLegacyData(matching: query) }
	}

	private static func copyUnlockedLegacyData(matching query: [String: Any]) throws -> Data? {
		var reference: CFTypeRef?
		let lookup = SecItemCopyMatching(query as CFDictionary, &reference)
		if lookup == errSecItemNotFound { return nil }
		guard lookup == errSecSuccess else { throw ReadError.status(lookup) }
		guard let reference, CFGetTypeID(reference) == SecKeychainItemGetTypeID() else { throw ReadError.unexpectedData }
		let item = reference as! SecKeychainItem
		var keychain: SecKeychain?
		let keychainStatus = SecKeychainItemCopyKeychain(item, &keychain)
		guard keychainStatus == errSecSuccess, let keychain else { throw ReadError.status(keychainStatus) }
		var state: SecKeychainStatus = 0
		let status = SecKeychainGetStatus(keychain, &state)
		guard status == errSecSuccess else { throw ReadError.status(status) }
		guard state & kSecUnlockStateStatus != 0 else { throw ReadError.status(errSecInteractionNotAllowed) }
		var length: UInt32 = 0
		var bytes: UnsafeMutableRawPointer?
		let read = SecKeychainItemCopyContent(item, nil, nil, &length, &bytes)
		guard read == errSecSuccess else { throw ReadError.status(read) }
		guard let bytes else { throw ReadError.unexpectedData }
		defer { _ = SecKeychainItemFreeContent(nil, bytes) }
		return Data(bytes: bytes, count: Int(length))
	}

	private static func copyData(matching query: [String: Any]) throws -> Data? {
		var item: CFTypeRef?
		let status = SecItemCopyMatching(query as CFDictionary, &item)
		if status == errSecItemNotFound { return nil }
		guard status == errSecSuccess else { throw ReadError.status(status) }
		guard let data = item as? Data else { throw ReadError.unexpectedData }
		return data
	}

	private static func withLegacyInteractionDisabled<Value>(_ operation: () throws -> Value) throws -> Value {
		var previous = DarwinBoolean(false)
		let readStatus = SecKeychainGetUserInteractionAllowed(&previous)
		guard readStatus == errSecSuccess else { throw ReadError.status(readStatus) }
		let setStatus = SecKeychainSetUserInteractionAllowed(false)
		guard setStatus == errSecSuccess else { throw ReadError.status(setStatus) }
		let result = Result { try operation() }
		let restoreStatus = SecKeychainSetUserInteractionAllowed(previous.boolValue)
		guard restoreStatus == errSecSuccess else { throw ReadError.status(restoreStatus) }
		return try result.get()
	}

	/// Whether an item exists, without reading its data. Attribute-only queries never
	/// trigger the "wants to use your confidential information" prompt, so status checks
	/// that SwiftUI re-evaluates freely can call this as often as they like.
	static func exists(_ account: String) throws -> Bool {
		let query: [String: Any] = [
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: service,
			kSecAttrAccount as String: account,
			kSecReturnAttributes as String: true,
			kSecMatchLimit as String: kSecMatchLimitOne,
		]
		var item: CFTypeRef?
		let status = SecItemCopyMatching(query as CFDictionary, &item)
		if status == errSecItemNotFound { return false }
		guard status == errSecSuccess else { throw ReadError.status(status) }
		return true
	}

	@discardableResult
	static func write(_ data: Data, to account: String) -> Bool {
		let query: [String: Any] = [
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: service,
			kSecAttrAccount as String: account,
		]
		let attributes: [String: Any] = [
			kSecValueData as String: data,
			// The lock screen runs while the device is unlocked-since-boot at most, and
			// the helper needs to read this without a user present.
			//
			// `ThisDeviceOnly` rather than the plain variant: it also keeps the item out of
			// encrypted backups and off any restore to another Mac. The app tells people
			// their password is "never synced, never sent anywhere", and that sentence
			// should be enforced by the flag rather than by a promise.
			kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
			// Stated rather than assumed. An unset `kSecAttrSynchronizable` already defaults
			// to non-syncing, so this changes nothing today — but "we never sync your
			// password" resting on an unwritten default is a claim one careless edit away
			// from being false, and the edit would be silent.
			kSecAttrSynchronizable as String: false,
		]

		guard dataAccess.try() else { return false }
		defer { dataAccess.unlock() }
		return (try? withLegacyInteractionDisabled {
			let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
			if status == errSecSuccess { return true }

			guard status == errSecItemNotFound else { return false }
			return SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil) == errSecSuccess
		}) == true
	}

	@discardableResult
	static func delete(_ account: String) -> Bool {
		let query: [String: Any] = [
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: service,
			kSecAttrAccount as String: account,
		]
		return dataAccess.withLock {
			let status = SecItemDelete(query as CFDictionary)
			guard status == errSecSuccess || status == errSecItemNotFound else { return false }
			var remaining: CFTypeRef?
			return SecItemCopyMatching(query as CFDictionary, &remaining) == errSecItemNotFound
		}
	}
}
