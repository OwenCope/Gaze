import Foundation
import os

/// Where the vault's sealed records go. The app uses `SecureVault` (AES-GCM under a
/// Secure Enclave key, kept in the Keychain); tests hand in a dictionary.
struct AutofillStorage: Sendable {
	var load: @Sendable (String) throws -> Data?
	var store: @Sendable (Data, String) throws -> Void
	var remove: @Sendable (String) throws -> Void

	static let secureVault = Self(
		load: { try SecureVault.load(Data.self, from: $0) },
		store: { try SecureVault.store($0, as: $1) },
		remove: { try SecureVault.remove($0) })
}

/// The saved passwords, verification codes and notes.
///
/// Two kinds of sealed record: one index listing every login (names, sites, accounts) and
/// one record per login holding its password, code key and notes. The list can be drawn
/// from the index alone; a password is read only for the one login being filled or shown.
@MainActor
final class AutofillVault: ObservableObject {

	static let shared = AutofillVault()

	@Published private(set) var logins: [AutofillLogin] = []
	/// Set when the index exists but would not open. Every change is refused while it is
	/// set: saving over it would replace the person's vault with an empty one.
	@Published private(set) var loadFailure: String?

	private let storage: AutofillStorage
	private static let indexAccount = "autofill-index"
	private static let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "Autofill")

	static func secretAccount(_ id: UUID) -> String { "autofill-item-" + id.uuidString }

	private struct Index: Codable {
		var version = 1
		var logins: [AutofillLogin]
	}

	enum VaultError: LocalizedError {
		case unreadable, missing

		var errorDescription: String? {
			switch self {
			case .unreadable: tr("Gaze couldn’t open your saved passwords, so it won’t change them.", "Gaze 无法打开已存储的密码，因此不会更改它们。")
			case .missing: tr("This login is no longer saved.", "此登录信息已不再存储。")
			}
		}
	}

	init(storage: AutofillStorage = .secureVault) {
		self.storage = storage
		reload()
	}

	func reload() {
		do {
			if let data = try storage.load(Self.indexAccount) {
				let index = try JSONDecoder().decode(Index.self, from: data)
				logins = index.logins
			} else {
				logins = []
			}
			loadFailure = nil
		} catch {
			loadFailure = VaultError.unreadable.localizedDescription
			Self.logger.error("Autofill index would not open; changes are refused until it does.")
		}
	}

	var sortedLogins: [AutofillLogin] {
		logins.sorted { $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending }
	}

	// MARK: - Reading

	/// The sealed half of one login. Callers verify the owner first.
	func secret(for id: UUID) throws -> AutofillSecret {
		guard loadFailure == nil else { throw VaultError.unreadable }
		guard logins.contains(where: { $0.id == id }) else { throw VaultError.missing }
		guard let data = try storage.load(Self.secretAccount(id)) else { throw VaultError.missing }
		return try JSONDecoder().decode(AutofillSecret.self, from: data)
	}

	/// Logins that fill on this site by themselves.
	func logins(forHost host: String) -> [AutofillLogin] {
		logins.filter { $0.sites.contains { AutofillSite.isExact($0, host) } }
			.sorted { ($0.lastFilled ?? .distantPast) > ($1.lastFilled ?? .distantPast) }
	}

	/// Logins for a closely related address, offered only when the person picks one.
	func logins(relatedTo host: String) -> [AutofillLogin] {
		logins.filter { login in
			!login.sites.contains { AutofillSite.isExact($0, host) } && login.sites.contains { AutofillSite.isRelated($0, host) }
		}
	}

	// MARK: - Changing

	/// Saves a new login or replaces an existing one with the same id.
	@discardableResult
	func save(_ login: AutofillLogin, secret: AutofillSecret, now: Date = Date()) throws -> AutofillLogin {
		guard loadFailure == nil else { throw VaultError.unreadable }
		var updated = login
		updated.refresh(from: secret)
		updated.sites = Self.cleanSites(login.sites)
		updated.modified = now
		// The secret first: an index entry whose secret failed to save would be a login
		// that shows up and can never fill.
		try storage.store(JSONEncoder().encode(secret), Self.secretAccount(updated.id))
		var next = logins
		if let index = next.firstIndex(where: { $0.id == updated.id }) { next[index] = updated } else { next.append(updated) }
		try writeIndex(next)
		return updated
	}

	func delete(_ id: UUID) throws {
		guard loadFailure == nil else { throw VaultError.unreadable }
		// The index first, so a login never lingers in the list without its secret; a secret
		// left behind by a failed removal is unreachable and is retried on the next delete.
		try writeIndex(logins.filter { $0.id != id })
		try storage.remove(Self.secretAccount(id))
	}

	func deleteAll() throws {
		guard loadFailure == nil else { throw VaultError.unreadable }
		let ids = logins.map(\.id)
		try writeIndex([])
		var failed = false
		for id in ids {
			do { try storage.remove(Self.secretAccount(id)) } catch { failed = true }
		}
		if failed { throw SecureVault.VaultError.deleteFailed }
	}

	func markFilled(_ id: UUID, now: Date = Date()) {
		guard loadFailure == nil, let index = logins.firstIndex(where: { $0.id == id }) else { return }
		var next = logins
		next[index].lastFilled = now
		try? writeIndex(next)
	}

	struct ImportSummary: Equatable {
		var added = 0
		var alreadySaved = 0
	}

	/// Adds imported logins. One already saved with the same site, account and password is
	/// left alone; one with a different password is added beside it, never over it.
	func add(_ imported: [ImportedLogin], from source: String, now: Date = Date()) throws -> ImportSummary {
		guard loadFailure == nil else { throw VaultError.unreadable }
		var summary = ImportSummary()
		var next = logins
		var known: Set<String> = []
		for login in logins {
			guard let secret = try? self.secret(for: login.id) else { continue }
			for site in login.sites { known.insert(Self.fingerprint(site, login.username, secret.password)) }
			if login.sites.isEmpty { known.insert(Self.fingerprint("", login.username, secret.password)) }
		}
		for item in imported {
			let fingerprint = Self.fingerprint(item.site ?? "", item.username, item.password)
			if known.contains(fingerprint) { summary.alreadySaved += 1; continue }
			known.insert(fingerprint)
			let login = AutofillLogin(title: item.title, sites: item.site.map { [$0] } ?? [], username: item.username,
				secret: item.secret, created: now, importedFrom: source)
			try storage.store(JSONEncoder().encode(item.secret), Self.secretAccount(login.id))
			next.append(login)
			summary.added += 1
		}
		try writeIndex(next)
		return summary
	}

	private static func fingerprint(_ site: String, _ username: String, _ password: String) -> String {
		[site, username.lowercased(), password].map { "\($0.utf8.count):\($0)" }.joined()
	}

	static func cleanSites(_ sites: [String]) -> [String] {
		var seen: Set<String> = []
		return sites.compactMap { AutofillSite.host(from: $0) }.filter { seen.insert($0).inserted }
	}

	private func writeIndex(_ next: [AutofillLogin]) throws {
		try storage.store(JSONEncoder().encode(Index(logins: next)), Self.indexAccount)
		logins = next
	}
}
