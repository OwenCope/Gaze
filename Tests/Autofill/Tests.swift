import AppKit

// The real SecureVault needs the Secure Enclave and the Keychain. The vault under test is
// always handed an in-memory storage, so this stub only satisfies the default argument.
enum SecureVault {
	enum VaultError: Error { case deleteFailed }
	static func store<T: Encodable>(_ value: T, as account: String) throws { fatalError("real storage used in a test") }
	static func load<T: Decodable>(_ type: T.Type, from account: String) throws -> T? { fatalError("real storage used in a test") }
	static func remove(_ account: String) throws { fatalError("real storage used in a test") }
}

final class MemoryStorage: @unchecked Sendable {
	var records: [String: Data] = [:]
	var failWrites = false
	var storage: AutofillStorage {
		AutofillStorage(
			load: { [unowned self] in self.records[$0] },
			store: { [unowned self] data, account in
				if self.failWrites { throw SecureVault.VaultError.deleteFailed }
				self.records[account] = data
			},
			remove: { [unowned self] in self.records[$0] = nil })
	}
}

@main
enum AutofillTests {
	static var checks = 0

	static func check(_ condition: @autoclosure () -> Bool, _ description: String) {
		guard condition() else { print("FAIL: \(description)"); exit(1) }
		checks += 1
	}

	@MainActor
	static func main() throws {
		codes()
		sites()
		try importing()
		try vault()
		requests()
		icons()
		print("PASS \(checks) autofill checks")
	}

	// MARK: - Verification codes

	static func codes() {
		// RFC 6238 appendix B, eight digits.
		let seeds: [(OneTimeCode.Algorithm, String)] = [
			(.sha1, "12345678901234567890"),
			(.sha256, "12345678901234567890123456789012"),
			(.sha512, "1234567890123456789012345678901234567890123456789012345678901234"),
		]
		let vectors: [(TimeInterval, [String])] = [
			(59, ["94287082", "46119246", "90693936"]),
			(1111111109, ["07081804", "68084774", "25091201"]),
			(1111111111, ["14050471", "67062674", "99943326"]),
			(1234567890, ["89005924", "91819424", "93441116"]),
			(2000000000, ["69279037", "90698825", "38618901"]),
			(20000000000, ["65353130", "77737706", "47863826"]),
		]
		for (index, (algorithm, seed)) in seeds.enumerated() {
			let code = OneTimeCode(secret: Data(seed.utf8), digits: 8, algorithm: algorithm)!
			for (time, expected) in vectors {
				check(code.code(at: Date(timeIntervalSince1970: time)) == expected[index], "RFC 6238 \(algorithm) at \(time)")
			}
		}
		let six = OneTimeCode(secret: Data("12345678901234567890".utf8))!
		check(six.code(at: Date(timeIntervalSince1970: 59)) == "287082", "six digits keep the last six")
		check(six.secondsLeft(at: Date(timeIntervalSince1970: 59)) == 1, "one second left at 59")
		check(six.secondsLeft(at: Date(timeIntervalSince1970: 60)) == 30, "a full period at 60")

		// base32 round trip and the forms people paste.
		check(OneTimeCode.base32("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ") == Data("12345678901234567890".utf8), "base32 decodes the RFC seed")
		check(OneTimeCode.base32("gezd gnbv gy3t qojq gezd gnbv gy3t qojq") == Data("12345678901234567890".utf8), "lowercase and spaces are fine")
		check(OneTimeCode.base32Encoded(Data("12345678901234567890".utf8)) == "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", "base32 encodes")
		check(OneTimeCode.base32("not a key!") == nil, "punctuation is not a key")
		check(OneTimeCode("JBSWY3DP") == nil, "a five-byte key is too short")

		let link = "otpauth://totp/GitHub:owen?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=GitHub&algorithm=SHA256&digits=8&period=60"
		let parsed = OneTimeCode(link)
		check(parsed?.issuer == "GitHub" && parsed?.account == "owen", "otpauth label and issuer")
		check(parsed?.algorithm == .sha256 && parsed?.digits == 8 && parsed?.period == 60, "otpauth parameters")
		check(OneTimeCode(parsed!.link) == parsed, "the link round-trips")
		check(OneTimeCode("otpauth://hotp/x?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&counter=1") == nil, "counter codes are refused")
		check(OneTimeCode("otpauth://totp/x?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&digits=4") == nil, "four digits are refused")
		check(OneTimeCode("otpauth://totp/x?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&algorithm=MD5") == nil, "unknown algorithms are refused")
		check(OneTimeCode("otpauth://totp/x?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&secret=AAAAAAAAAAAAAAAA") == nil, "a repeated secret is refused")
	}

	// MARK: - Sites

	static func sites() {
		check(AutofillSite.host(from: "https://www.GitHub.com/login?next=1") == "github.com", "path, query, www and case go")
		check(AutofillSite.host(from: "github.com") == "github.com", "a bare host is a site")
		check(AutofillSite.host(from: "http://example.com:8080/") == "example.com:8080", "a non-default port stays")
		check(AutofillSite.host(from: "https://example.com:443") == "example.com", "the default port goes")
		check(AutofillSite.host(from: "android://abc@com.example.app/") == nil, "Android app links are not sites")
		check(AutofillSite.host(from: "hello") == nil, "a bare word is not a site")
		check(AutofillSite.host(from: "https://www.com") == "www.com", "www alone stays")
		check(AutofillSite.host(from: "https://exa mple.com") == nil, "spaces are not hosts")
		check(AutofillSite.host(from: "https://xn--pple-43d.com") == "xn--pple-43d.com", "punycode stays as written, never decoded into a lookalike")

		check(AutofillSite.isExact("github.com", "github.com"), "same site fills")
		check(!AutofillSite.isExact("github.com", "github.com.evil.io"), "a longer lookalike does not fill")
		check(!AutofillSite.isExact("github.com", "gihtub.com"), "a misspelling does not fill")
		check(AutofillSite.isRelated("google.com", "accounts.google.com"), "a subdomain is related")
		check(AutofillSite.isRelated("accounts.google.com", "google.com"), "related works both ways")
		check(!AutofillSite.isRelated("owen.github.io", "evil.github.io"), "siblings on shared hosting are not related")
		check(!AutofillSite.isRelated("github.io", "evil.github.io"), "shared hosting parents are not related")
		check(!AutofillSite.isRelated("co.uk", "bank.co.uk"), "a registry is not related")
		check(!AutofillSite.isRelated("bank.co.uk", "evil.co.uk"), "neighbours under a registry are not related")
		check(AutofillSite.isRelated("bank.co.uk", "login.bank.co.uk"), "a subdomain under a registry is related")
		check(!AutofillSite.isRelated("google.com", "google.com.evil.io"), "a suffix lookalike is not related")
		check(!AutofillSite.isRelated("google.com", "notgoogle.com"), "a longer name is not a subdomain")

		check(AutofillLogin.friendlyName(of: "github.com") == "GitHub", "known brands keep their own capitals")
		check(AutofillLogin.friendlyName(of: "figma.com") == "Figma", "friendly name from the main label")
		check(AutofillSite.host(from: "https://\u{0430}pple.com") == "xn--pple-43d.com", "a Cyrillic lookalike becomes punycode, never apple.com")
		check(AutofillLogin.friendlyName(of: "bank.co.uk") == "Bank", "friendly name skips the registry")
	}

	// MARK: - Import

	static func importing() throws {
		let chrome = "name,url,username,password,note\ngithub.com,https://github.com/login,owen,\"pa,ss\"\"word\",\n,android://x@com.app/,me,secret,\n"
		let fromChrome = try PasswordImport.parse(Data(chrome.utf8))
		check(fromChrome.source == .chrome, "Chrome's header is recognised")
		check(fromChrome.logins.count == 2, "both Chrome rows read")
		check(fromChrome.logins[0].password == "pa,ss\"word", "quoted commas and doubled quotes")
		check(fromChrome.logins[0].site == "github.com", "Chrome URL becomes a site")
		check(fromChrome.logins[1].site == nil, "an Android row keeps its password without a site")

		let apple = "\u{FEFF}Title,URL,Username,Password,Notes,OTPAuth\r\nGitHub,https://github.com/,owen,hunter2,\"two\r\nlines\",otpauth://totp/GitHub:owen?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=GitHub\r\n"
		let fromApple = try PasswordImport.parse(Data(apple.utf8))
		check(fromApple.source == .applePasswords, "Apple Passwords' header is recognised, BOM and all")
		check(fromApple.logins.first?.notes == "two\r\nlines", "notes keep their line breaks")
		check(fromApple.logins.first?.code?.issuer == "GitHub", "Apple's codes come along")

		let bitwarden = "folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp\n,,login,Site,,,,https://a.example.com,me,pw,GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ\n,,note,Secret note,hello,,,,,,\n,,card,Visa,,,,,,,\n"
		let fromBitwarden = try PasswordImport.parse(Data(bitwarden.utf8))
		check(fromBitwarden.source == .bitwarden, "Bitwarden's header is recognised")
		check(fromBitwarden.logins.count == 1 && fromBitwarden.skipped == 2, "Bitwarden notes and cards are skipped")
		check(fromBitwarden.logins[0].code != nil, "a bare TOTP key imports")

		let firefox = "\"url\",\"username\",\"password\",\"httpRealm\",\"formActionOrigin\",\"guid\",\"timeCreated\",\"timeLastUsed\",\"timePasswordChanged\"\n\"https://www.mozilla.org\",\"me\",\"pw\",,\"https://www.mozilla.org\",\"{x}\",\"1\",\"1\",\"1\"\n"
		let fromFirefox = try PasswordImport.parse(Data(firefox.utf8))
		check(fromFirefox.source == .firefox && fromFirefox.logins[0].site == "mozilla.org", "Firefox exports read")

		let onePassword = "Title,Url,Username,Password,OTPAuth,Favorite,Archived,Tags,Notes\nMail,mail.example.com,me,pw,,false,false,,\n"
		check((try? PasswordImport.parse(Data(onePassword.utf8)))?.source == .onePassword, "1Password's header is recognised")

		let blank = "name,url,username,password,note\n,,,,\n"
		check((try? PasswordImport.parse(Data(blank.utf8))) == nil, "a file with no passwords is refused")
		check((try? PasswordImport.parse(Data("a,b,c\n1,2,3\n".utf8))) == nil, "a CSV without password columns is refused")
		check(PasswordImport.rows("a,\"b\nc\",d\ne") == [["a", "b\nc", "d"], ["e"]], "rows split outside quotes only")
	}

	// MARK: - Vault

	@MainActor
	static func vault() throws {
		let memory = MemoryStorage()
		let vault = AutofillVault(storage: memory.storage)
		check(vault.logins.isEmpty && vault.loadFailure == nil, "an empty vault opens")

		let code = OneTimeCode(secret: Data("12345678901234567890".utf8))!
		let secret = AutofillSecret(password: "hunter2", code: code, notes: "note")
		let login = AutofillLogin(title: "", sites: ["https://www.github.com/login", "github.com", "nonsense"], username: "owen", secret: secret)
		let saved = try vault.save(login, secret: secret)
		check(saved.sites == ["github.com"], "sites are cleaned and de-duplicated")
		check(saved.hasPassword && saved.hasCode && saved.hasNotes, "flags follow the secret")
		check(memory.records.keys.contains(AutofillVault.secretAccount(saved.id)), "the secret has its own record")
		let index = String(decoding: memory.records["autofill-index"]!, as: UTF8.self)
		check(!index.contains("hunter2") && !index.contains("note\""), "the index never holds the password or notes")
		check((try? vault.secret(for: saved.id)) == secret, "the secret reads back")

		check(vault.logins(forHost: "github.com").map(\.id) == [saved.id], "exact host fills")
		check(vault.logins(forHost: "gist.github.com").isEmpty, "a subdomain does not fill by itself")
		check(vault.logins(relatedTo: "gist.github.com").map(\.id) == [saved.id], "but is offered")
		check(vault.logins(forHost: "github.com.evil.io").isEmpty && vault.logins(relatedTo: "github.com.evil.io").isEmpty, "a lookalike gets nothing at all")

		let reopened = AutofillVault(storage: memory.storage)
		check(reopened.logins == vault.logins, "the vault reopens the same")

		let summary = try vault.add([
			ImportedLogin(title: "GitHub", site: "github.com", username: "OWEN", password: "hunter2", code: nil, notes: ""),
			ImportedLogin(title: "GitHub", site: "github.com", username: "owen", password: "changed", code: nil, notes: ""),
			ImportedLogin(title: "Mail", site: "mail.example.com", username: "me", password: "pw", code: nil, notes: ""),
			ImportedLogin(title: "Mail", site: "mail.example.com", username: "me", password: "pw", code: nil, notes: ""),
		], from: "Chrome")
		check(summary == AutofillVault.ImportSummary(added: 2, alreadySaved: 2), "duplicates are skipped, a changed password is kept beside")
		check(vault.logins.count == 3, "three logins after import")
		check(vault.logins.last?.importedFrom == "Chrome", "the source is remembered")

		try vault.delete(saved.id)
		check(!vault.logins.contains { $0.id == saved.id }, "a deleted login leaves the list")
		check(memory.records[AutofillVault.secretAccount(saved.id)] == nil, "and its secret is removed")
		check((try? vault.secret(for: saved.id)) == nil, "a deleted secret can't be read")

		memory.failWrites = true
		let before = vault.logins
		check((try? vault.save(login, secret: secret)) == nil, "a failed write throws")
		check(vault.logins == before, "and leaves the list as it was")
		memory.failWrites = false

		try vault.deleteAll()
		check(vault.logins.isEmpty, "delete all empties the list")
		check(memory.records.keys.allSatisfy { $0 == "autofill-index" }, "and removes every secret")

		memory.records["autofill-index"] = Data("not json".utf8)
		let broken = AutofillVault(storage: memory.storage)
		check(broken.loadFailure != nil, "a vault that won't open says so")
		check((try? broken.save(login, secret: secret)) == nil, "and refuses to save over itself")
		check(memory.records["autofill-index"] == Data("not json".utf8), "the unreadable index is untouched")
	}

	// MARK: - Requests

	static func requests() {
		func host(_ request: AutofillRequest) -> String? { request.validatedHost() }
		check(host(AutofillRequest(operation: .status, origin: "https://www.github.com")) == "github.com", "a status request names its site")
		check(host(AutofillRequest(operation: .fill, origin: "http://github.com")) == nil, "plain http is refused")
		check(host(AutofillRequest(operation: .fill, origin: "https://github.com/login")) == nil, "an origin with a path is refused")
		check(host(AutofillRequest(operation: .fill, origin: "https://user:pw@github.com")) == nil, "an origin with credentials is refused")
		check(host(AutofillRequest(operation: .status, origin: "https://github.com", password: "x")) == nil, "a status request carrying a password is refused")
		check(host(AutofillRequest(operation: .fill, origin: "https://github.com", username: "me")) == nil, "a fill request carrying an account is refused")
		check(host(AutofillRequest(operation: .save, origin: "https://github.com", username: "me")) == nil, "a save without a password is refused")
		check(host(AutofillRequest(operation: .save, origin: "https://github.com", username: "me", password: "pw")) == "github.com", "a save names its site")
		var old = AutofillRequest(operation: .status, origin: "https://github.com")
		old.version = 2
		check(host(old) == nil, "an unknown version is refused")
	}

	// MARK: - Icons

	@MainActor
	static func icons() {
		let base = URL(string: "https://example.com/")!
		let html = """
		<head><link rel="icon" href="/favicon-32.png" sizes="32x32"><link rel='apple-touch-icon' href='https://cdn.example.com/touch.png'>
		<link rel="mask-icon" href="/mask.svg"><link rel="icon" href="/logo.svg"><link rel="icon" href="/big.png" sizes="192x192"></head>
		"""
		let found = AutofillIcons.iconLinks(in: html, base: base)
		let links = found.icons.map(\.url.absoluteString)
		check(links.first == "https://example.com/logo.svg", "a vector icon comes first")
		check(links.dropFirst().first == "https://example.com/big.png", "then the largest picture")
		check(!links.contains { $0.hasSuffix("mask.svg") }, "a pinned-tab silhouette is skipped")
		check(found.manifest == nil, "no manifest named, none found")
		let manifest = Data(#"{"icons":[{"src":"/i-512.png","sizes":"512x512"},{"src":"/m.png","sizes":"1024x1024","purpose":"maskable"}]}"#.utf8)
		let fromManifest = AutofillIcons.manifestIcons(in: manifest, base: URL(string: "https://example.com/app.webmanifest")!)
		check(fromManifest.map(\.url.absoluteString) == ["https://example.com/i-512.png"], "a manifest's icons are read, maskable ones left out")
		check(AutofillIcons.isFetchable(URL(string: "https://cdn.example.com/a.png")!), "a public https address may be fetched")
		check(!AutofillIcons.isFetchable(URL(string: "http://example.com/a.png")!), "plain http is never fetched")
		check(!AutofillIcons.isFetchable(URL(string: "https://192.168.1.1/a.png")!), "the local network is never fetched")
		check(!AutofillIcons.isFetchable(URL(string: "https://localhost/a.png")!), "this Mac is never fetched")
		check(!AutofillIcons.isFetchable(URL(string: "https://printer.local/a.png")!), "Bonjour names are never fetched")

		// A logo on transparency stands on white; an icon that fills its square keeps its colour to the edge.
		let logo = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
			NSColor(srgbRed: 0.2, green: 0.4, blue: 0.95, alpha: 1).setFill()
			NSBezierPath(ovalIn: rect.insetBy(dx: 12, dy: 12)).fill()
			return true
		}
		let square = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
			NSColor(srgbRed: 0.9, green: 0.2, blue: 0.2, alpha: 1).setFill()
			rect.fill()
			return true
		}
		func colour(_ image: NSImage, _ x: Int, _ y: Int) -> NSColor? {
			var rect = NSRect(x: 0, y: 0, width: 128, height: 128)
			guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
			let rep = NSBitmapImageRep(cgImage: cg)
			let scale = rep.pixelsHigh / 128
			return rep.colorAt(x: x * scale, y: y * scale)?.usingColorSpace(.sRGB)
		}
		let logoTile = AutofillIcons.tile(favicon: logo)
		check(colour(logoTile, 30, 64).map { $0.redComponent > 0.95 && $0.blueComponent > 0.95 } == true, "a transparent logo stands on white")
		check(colour(logoTile, 64, 64).map { $0.blueComponent > $0.redComponent + 0.3 } == true, "in its own colour")
		check(colour(AutofillIcons.tile(favicon: square), 64, 120).map { $0.redComponent > 0.75 && $0.greenComponent < 0.45 } == true, "a full square fills the tile")
	}
}
