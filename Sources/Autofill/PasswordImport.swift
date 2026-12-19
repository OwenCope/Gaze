import Foundation

/// One login read from another app's export, before it is saved.
struct ImportedLogin: Equatable, Sendable {
	var title: String
	var site: String?
	var username: String
	var password: String
	var code: OneTimeCode?
	var notes: String

	var secret: AutofillSecret { AutofillSecret(password: password, code: code, notes: notes) }
}

/// Reads the password exports other apps make: Apple Passwords, Chrome and the browsers
/// built on it, Firefox, 1Password, Bitwarden, LastPass, Dashlane, or any CSV with
/// recognisable column names.
///
/// Every one of them writes a CSV with a header row, so the reader goes by the header's
/// names rather than by position, and says which app the file came from.
enum PasswordImport {

	enum Source: String, Sendable {
		case applePasswords, chrome, firefox, onePassword, bitwarden, lastPass, dashlane, other

		var name: String {
			switch self {
			case .applePasswords: tr("Apple Passwords", "Apple 密码")
			case .chrome: tr("Chrome", "Chrome")
			case .firefox: tr("Firefox", "Firefox")
			case .onePassword: "1Password"
			case .bitwarden: "Bitwarden"
			case .lastPass: "LastPass"
			case .dashlane: "Dashlane"
			case .other: tr("a CSV file", "CSV 文件")
			}
		}
	}

	struct Result: Sendable {
		var source: Source
		var logins: [ImportedLogin]
		/// Rows that held no password and no code (cards, notes, empty lines).
		var skipped: Int
	}

	enum Failure: LocalizedError, Equatable {
		case unreadable, tooLarge, noColumns, empty

		var errorDescription: String? {
			switch self {
			case .unreadable: tr("Gaze couldn’t read this file. Export your passwords as a CSV file and try again.", "Gaze 无法读取此文件。请将密码导出为 CSV 文件后重试。")
			case .tooLarge: tr("This file is too large to be a password export.", "此文件太大，不像是密码导出文件。")
			case .noColumns: tr("This CSV file has no username and password columns.", "此 CSV 文件没有用户名和密码列。")
			case .empty: tr("This file has no passwords in it.", "此文件中没有密码。")
			}
		}
	}

	static let maximumBytes = 32 * 1024 * 1024
	static let maximumRows = 100_000

	static func parse(_ data: Data) throws -> Result {
		guard data.count <= maximumBytes else { throw Failure.tooLarge }
		guard var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { throw Failure.unreadable }
		if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
		let table = rows(text)
		guard let header = table.first else { throw Failure.empty }
		let names = header.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
		func column(_ candidates: [String]) -> Int? {
			for candidate in candidates { if let index = names.firstIndex(of: candidate) { return index } }
			return nil
		}
		let title = column(["title", "name"])
		let url = column(["url", "login_uri", "website", "web site", "uri", "login url", "urls"])
		let username = column(["username", "login_username", "user name", "login", "email", "user", "e-mail", "username1"])
		let password = column(["password", "login_password", "pass"])
		let notes = column(["notes", "note", "extra", "comments", "comment"])
		let code = column(["otpauth", "login_totp", "totp", "otp", "otpurl", "otpsecret", "one-time password", "otp url", "2fa"])
		let type = column(["type"])
		guard password != nil || code != nil, username != nil || url != nil || title != nil else { throw Failure.noColumns }

		let source: Source = {
			let set = Set(names)
			if set.contains("login_password") { return .bitwarden }
			if set.contains("httprealm") || set.contains("formactionorigin") { return .firefox }
			if set.contains("grouping") { return .lastPass }
			if set.contains("username2") || set.contains("otpurl") { return .dashlane }
			if set.contains("archived") || set.contains("tags") { return .onePassword }
			if set.contains("otpauth") && set.contains("title") { return .applePasswords }
			if set == ["name", "url", "username", "password", "note"] { return .chrome }
			return .other
		}()

		var logins: [ImportedLogin] = []
		var skipped = 0
		for row in table.dropFirst().prefix(maximumRows) {
			func value(_ index: Int?) -> String {
				guard let index, index < row.count else { return "" }
				return row[index].trimmingCharacters(in: .whitespacesAndNewlines)
			}
			if row.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
			// Bitwarden exports cards, notes and identities in the same file.
			if source == .bitwarden, let type, value(type).lowercased() != "login" { skipped += 1; continue }
			let secretPassword = row.indices.contains(password ?? -1) ? row[password!] : ""
			let parsedCode = value(code).isEmpty ? nil : OneTimeCode(value(code))
			guard !secretPassword.isEmpty || parsedCode != nil else { skipped += 1; continue }
			// Some apps put several addresses in one cell, separated by commas or new lines.
			let firstURL = value(url).split(whereSeparator: { $0 == "," || $0 == "\n" }).first.map(String.init) ?? ""
			logins.append(ImportedLogin(
				title: value(title), site: AutofillSite.host(from: firstURL), username: value(username),
				password: secretPassword, code: parsedCode, notes: value(notes)))
		}
		guard !logins.isEmpty else { throw Failure.empty }
		return Result(source: source, logins: logins, skipped: skipped)
	}

	/// Splits CSV text into rows of fields (RFC 4180: quoted fields may hold commas, new
	/// lines and doubled quotes).
	static func rows(_ text: String) -> [[String]] {
		var rows: [[String]] = []
		var row: [String] = []
		var field = ""
		var quoted = false
		var iterator = text.unicodeScalars.makeIterator()
		var pending: Unicode.Scalar?
		func next() -> Unicode.Scalar? {
			if let scalar = pending { pending = nil; return scalar }
			return iterator.next()
		}
		while let scalar = next() {
			if quoted {
				if scalar == "\"" {
					if let following = next() {
						if following == "\"" { field.unicodeScalars.append("\"") } else { quoted = false; pending = following }
					} else { quoted = false }
				} else {
					field.unicodeScalars.append(scalar)
				}
				continue
			}
			switch scalar {
			case "\"" where field.isEmpty: quoted = true
			case ",": row.append(field); field = ""
			case "\r":
				if let following = next(), following != "\n" { pending = following }
				row.append(field); field = ""; rows.append(row); row = []
			case "\n": row.append(field); field = ""; rows.append(row); row = []
			default: field.unicodeScalars.append(scalar)
			}
		}
		if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
		return rows
	}
}
