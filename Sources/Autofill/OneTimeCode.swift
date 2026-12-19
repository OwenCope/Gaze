import CryptoKit
import Foundation

/// A verification code generator (TOTP, RFC 6238), the six digits a site asks for after
/// the password. Holds the shared secret, so it is sealed with the login's password and
/// never sits in the index.
struct OneTimeCode: Codable, Equatable, Sendable {
	enum Algorithm: String, Codable, Sendable, CaseIterable {
		case sha1, sha256, sha512
	}

	var secret: Data
	var digits: Int
	var period: Int
	var algorithm: Algorithm
	var issuer: String?
	var account: String?

	init?(secret: Data, digits: Int = 6, period: Int = 30, algorithm: Algorithm = .sha1,
		issuer: String? = nil, account: String? = nil) {
		// Ten bytes is the shortest secret sites hand out (16 base32 letters); anything
		// shorter is a typo, not a key. The digit and period bounds are what every
		// authenticator app accepts.
		guard secret.count >= 10, secret.count <= 128, (6...8).contains(digits), (10...120).contains(period) else { return nil }
		self.secret = secret
		self.digits = digits
		self.period = period
		self.algorithm = algorithm
		self.issuer = issuer?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
		self.account = account?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
	}

	/// Reads what a site shows when you set up a code: an `otpauth://totp/` link (the text
	/// inside the QR code) or the setup key itself, spaces and dashes allowed.
	init?(_ text: String) {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty, trimmed.utf8.count <= 4096 else { return nil }
		if trimmed.lowercased().hasPrefix("otpauth://") {
			guard let parts = URLComponents(string: trimmed), parts.host?.lowercased() == "totp" else { return nil }
			var values: [String: String] = [:]
			for item in parts.queryItems ?? [] {
				let key = item.name.lowercased()
				// A repeated parameter is ambiguous; refuse rather than guess which one counts.
				guard values[key] == nil else { return nil }
				values[key] = item.value ?? ""
			}
			guard let encoded = values["secret"], let secret = Self.base32(encoded) else { return nil }
			let label = parts.path.hasPrefix("/") ? String(parts.path.dropFirst()) : parts.path
			let labelParts = label.split(separator: ":", maxSplits: 1).map(String.init)
			let account = labelParts.count == 2 ? labelParts[1] : labelParts.first
			let issuer = values["issuer"] ?? (labelParts.count == 2 ? labelParts[0] : nil)
			let algorithm: Algorithm
			switch values["algorithm"]?.lowercased() ?? "sha1" {
			case "sha1": algorithm = .sha1
			case "sha256": algorithm = .sha256
			case "sha512": algorithm = .sha512
			default: return nil
			}
			guard let digits = Int(values["digits"] ?? "6"), let period = Int(values["period"] ?? "30") else { return nil }
			self.init(secret: secret, digits: digits, period: period, algorithm: algorithm, issuer: issuer, account: account)
		} else {
			guard let secret = Self.base32(trimmed) else { return nil }
			self.init(secret: secret)
		}
	}

	/// The code for this moment.
	func code(at date: Date = Date()) -> String {
		let seconds = max(0, date.timeIntervalSince1970)
		let counter = UInt64(seconds) / UInt64(period)
		var bigEndian = counter.bigEndian
		let message = withUnsafeBytes(of: &bigEndian) { Data($0) }
		let key = SymmetricKey(data: secret)
		let mac: Data
		switch algorithm {
		case .sha1: mac = Data(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
		case .sha256: mac = Data(HMAC<SHA256>.authenticationCode(for: message, using: key))
		case .sha512: mac = Data(HMAC<SHA512>.authenticationCode(for: message, using: key))
		}
		let offset = Int(mac[mac.count - 1] & 0x0f)
		let truncated = (UInt32(mac[offset] & 0x7f) << 24) | (UInt32(mac[offset + 1]) << 16)
			| (UInt32(mac[offset + 2]) << 8) | UInt32(mac[offset + 3])
		var modulus: UInt32 = 1
		for _ in 0..<digits { modulus *= 10 }
		let value = String(truncated % modulus)
		return String(repeating: "0", count: digits - value.count) + value
	}

	/// Seconds until the code changes, 1 through `period`.
	func secondsLeft(at date: Date = Date()) -> Int {
		let seconds = Int(max(0, date.timeIntervalSince1970))
		return period - seconds % period
	}

	/// The link an authenticator app reads, for moving the code elsewhere.
	var link: String {
		var parts = URLComponents()
		parts.scheme = "otpauth"
		parts.host = "totp"
		let label = [issuer, account].compactMap { $0 }.joined(separator: ":")
		parts.path = "/" + label
		var items = [URLQueryItem(name: "secret", value: Self.base32Encoded(secret))]
		if let issuer { items.append(URLQueryItem(name: "issuer", value: issuer)) }
		if algorithm != .sha1 { items.append(URLQueryItem(name: "algorithm", value: algorithm.rawValue.uppercased())) }
		if digits != 6 { items.append(URLQueryItem(name: "digits", value: String(digits))) }
		if period != 30 { items.append(URLQueryItem(name: "period", value: String(period))) }
		parts.queryItems = items
		return parts.string ?? ""
	}

	private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

	/// Decodes a base32 setup key. Spaces, dashes and padding are ignored, letters may be
	/// lowercase; any other character means it was not a key.
	static func base32(_ text: String) -> Data? {
		var bits: UInt64 = 0
		var count = 0
		var output = Data()
		for character in text.uppercased() {
			if character == " " || character == "-" || character == "=" || character == "\t" { continue }
			guard let index = alphabet.firstIndex(of: character) else { return nil }
			bits = (bits << 5) | UInt64(index)
			count += 5
			if count >= 8 {
				count -= 8
				output.append(UInt8((bits >> UInt64(count)) & 0xff))
			}
		}
		return output.isEmpty ? nil : output
	}

	static func base32Encoded(_ data: Data) -> String {
		var bits: UInt64 = 0
		var count = 0
		var output = ""
		for byte in data {
			bits = (bits << 8) | UInt64(byte)
			count += 8
			while count >= 5 {
				count -= 5
				output.append(alphabet[Int((bits >> UInt64(count)) & 31)])
			}
		}
		if count > 0 { output.append(alphabet[Int((bits << UInt64(5 - count)) & 31)]) }
		return output
	}
}

extension String {
	var nilIfEmpty: String? { isEmpty ? nil : self }
}
