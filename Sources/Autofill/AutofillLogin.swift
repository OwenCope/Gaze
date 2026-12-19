import Foundation

/// One saved login, as the list shows it: the name, the sites and the account.
///
/// Nothing here is secret on its own. The password, the verification code's key and the
/// notes are sealed separately in `AutofillSecret`, one sealed record per login, and read
/// only after the owner has been verified, so filling one site never opens the others.
struct AutofillLogin: Codable, Identifiable, Hashable, Sendable {
	var id: UUID
	var title: String
	var sites: [String]
	var username: String
	var hasPassword: Bool
	var hasCode: Bool
	var hasNotes: Bool
	var created: Date
	var modified: Date
	var lastFilled: Date?
	var importedFrom: String?

	init(id: UUID = UUID(), title: String, sites: [String], username: String, secret: AutofillSecret,
		created: Date = Date(), importedFrom: String? = nil) {
		self.id = id
		self.title = title
		self.sites = sites
		self.username = username
		hasPassword = !secret.password.isEmpty
		hasCode = secret.code != nil
		hasNotes = !secret.notes.isEmpty
		self.created = created
		modified = created
		self.importedFrom = importedFrom
	}

	/// The name to show: the one given, else the first site, else the account.
	var displayTitle: String {
		let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
		if !trimmed.isEmpty { return trimmed }
		if let site = sites.first { return Self.friendlyName(of: site) }
		return username.isEmpty ? tr("Untitled", "未命名") : username
	}

	/// `github.com` reads as "GitHub"-ish: the main label, capitalised.
	static func friendlyName(of site: String) -> String {
		let host = site.split(separator: ":").first.map(String.init) ?? site
		let labels = host.split(separator: ".").map(String.init)
		guard labels.count >= 2 else { return host }
		var main = labels[labels.count - 2]
		if main.count <= 3, labels.count >= 3, ["co", "com", "net", "org", "ac", "gov"].contains(main) {
			main = labels[labels.count - 3]
		}
		if let known = brandNames[main] { return known }
		return main.prefix(1).uppercased() + main.dropFirst()
	}

	/// Names that aren't just the address capitalised.
	static let brandNames: [String: String] = [
		"github": "GitHub", "gitlab": "GitLab", "linkedin": "LinkedIn", "paypal": "PayPal", "youtube": "YouTube",
		"icloud": "iCloud", "openai": "OpenAI", "chatgpt": "ChatGPT", "whatsapp": "WhatsApp", "tiktok": "TikTok",
		"dropbox": "Dropbox", "ebay": "eBay", "airbnb": "Airbnb", "doordash": "DoorDash", "playstation": "PlayStation",
		"duckduckgo": "DuckDuckGo", "wordpress": "WordPress", "stackoverflow": "Stack Overflow", "x": "X",
		"bitbucket": "Bitbucket", "digitalocean": "DigitalOcean", "cloudflare": "Cloudflare", "hubspot": "HubSpot",
		"mailchimp": "Mailchimp", "soundcloud": "SoundCloud", "deviantart": "DeviantArt", "onedrive": "OneDrive",
	]

	/// The letter on the login's tile.
	var monogram: String {
		String(displayTitle.first.map { String($0) }?.uppercased() ?? "?")
	}

	/// How well the search text matches, best first: 3 the name starts with it, 2 the name
	/// contains it, 1 the account or a site does, 0 no match. Blank text matches everything at 1.
	func relevance(_ query: String) -> Int {
		let text = query.trimmingCharacters(in: .whitespaces).lowercased()
		guard !text.isEmpty else { return 1 }
		guard matches(text) else { return 0 }
		let name = displayTitle.lowercased()
		if name.hasPrefix(text) { return 3 }
		if name.contains(text) { return 2 }
		return 1
	}

	/// Whether the search text matches this login.
	func matches(_ query: String) -> Bool {
		let words = query.lowercased().split(separator: " ")
		guard !words.isEmpty else { return true }
		let haystack = ([displayTitle, username] + sites).joined(separator: " ").lowercased()
		return words.allSatisfy { haystack.contains($0) }
	}

	mutating func refresh(from secret: AutofillSecret) {
		hasPassword = !secret.password.isEmpty
		hasCode = secret.code != nil
		hasNotes = !secret.notes.isEmpty
	}
}

/// The sealed half of a login.
struct AutofillSecret: Codable, Equatable, Sendable {
	var password: String
	var code: OneTimeCode?
	var notes: String

	init(password: String, code: OneTimeCode? = nil, notes: String = "") {
		self.password = password
		self.code = code
		self.notes = notes
	}
}
