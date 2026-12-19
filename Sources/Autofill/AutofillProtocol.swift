import Foundation

/// What Gaze's browser extension may ask Gaze, and what it gets back.
///
/// Every request names the website it is for, as the browser saw it, never as the page says.
/// Nothing secret comes back without a fresh face check, and then only the one login the
/// person chose for that website.
struct AutofillRequest: Codable, Sendable {
	enum Operation: String, Codable, Sendable {
		/// Whether Gaze can fill here, and how many logins it has for the site. No names.
		case status
		/// A face check, then the chosen login's account and password.
		case fill
		/// A face check, then the site's current verification code.
		case code
		/// Asks the person, in Gaze's own panel, whether to save a login the browser saw used.
		case save
	}

	var version = 1
	var operation: Operation
	var requestID: UUID
	/// The website, as `https://host[:port]`. Anything else is refused.
	var origin: String
	/// The login to fill, when the caller already knows which.
	var loginID: UUID?
	var username: String?
	var password: String?

	init(operation: Operation, requestID: UUID = UUID(), origin: String, loginID: UUID? = nil,
		username: String? = nil, password: String? = nil) {
		self.operation = operation
		self.requestID = requestID
		self.origin = origin
		self.loginID = loginID
		self.username = username
		self.password = password
	}

	/// The site the request is for, or nil when the request is malformed. Checked before any
	/// work is done, so a bad request costs nothing and reveals nothing.
	func validatedHost() -> String? {
		guard version == 1, let origin = try? BrowserOrigin(origin), let host = AutofillSite.host(of: origin) else { return nil }
		switch operation {
		case .status, .code:
			guard loginID == nil, username == nil, password == nil else { return nil }
		case .fill:
			guard username == nil, password == nil else { return nil }
		case .save:
			guard loginID == nil, let username, username.utf8.count <= 4096,
				let password, !password.isEmpty, password.utf8.count <= 16384 else { return nil }
		}
		return host
	}
}

struct AutofillResponse: Codable, Sendable {
	var version = 1
	var requestID: UUID
	var ok: Bool
	/// `status`: how many logins fill here by themselves.
	var count: Int?
	/// `status`: whether the site has a verification code saved.
	var hasCode: Bool?
	var username: String?
	var password: String?
	var code: String?
	/// A sentence for the person, when it didn't work.
	var error: String?

	static func failure(_ request: UUID, _ message: String) -> Self {
		Self(requestID: request, ok: false, error: message)
	}
}
