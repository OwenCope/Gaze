import Foundation

/// Which saved logins belong to which website.
///
/// A login fills by itself only on the exact site it was saved for (a leading `www.` aside).
/// A lookalike address gets nothing, because nothing about it is equal. Logins for a
/// closely related address (`accounts.example.com` for `example.com`) are only *offered*,
/// in Gaze's own panel, where the page's real address is shown and the person picks one.
enum AutofillSite {

	/// The site part of a web address, as Gaze stores it: `https://www.GitHub.com/login`
	/// becomes `github.com`. A port other than the scheme's default stays. Nil for anything
	/// that is not a web address (an Android app link, a file, a bare word).
	static func host(from text: String) -> String? {
		var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !value.isEmpty, value.utf8.count <= 2048 else { return nil }
		if !value.contains("://") { value = "https://" + value }
		guard let parts = URLComponents(string: value),
			let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
			var host = (parts.encodedHost ?? parts.host)?.lowercased(), !host.isEmpty else { return nil }
		if host.hasSuffix(".") { host.removeLast() }
		guard host.contains(".") || host == "localhost" || host.hasPrefix("[") else { return nil }
		guard host.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || ".-[]:".unicodeScalars.contains($0)) }),
			!host.hasPrefix("."), !host.contains("..") else { return nil }
		if host.hasPrefix("www."), host.dropFirst(4).contains(".") { host.removeFirst(4) }
		if let port = parts.port, !((scheme == "https" && port == 443) || (scheme == "http" && port == 80)) {
			guard (1...65535).contains(port) else { return nil }
			host += ":\(port)"
		}
		return host
	}

	/// The host of a browser origin (`https://www.github.com` → `github.com`).
	static func host(of origin: BrowserOrigin) -> String? {
		host(from: origin.value)
	}

	/// True when a login saved for `saved` fills on `page` without asking which one.
	static func isExact(_ saved: String, _ page: String) -> Bool {
		!saved.isEmpty && saved == page
	}

	/// True when the two are the same organisation's addresses, one inside the other, so
	/// the login is worth offering (never filling by itself) on the other.
	static func isRelated(_ saved: String, _ page: String) -> Bool {
		guard saved != page, !saved.contains(":"), !page.contains(":") else { return false }
		let (outer, inner) = saved.count < page.count ? (saved, page) : (page, saved)
		guard inner.hasSuffix("." + outer) else { return false }
		let labels = outer.split(separator: ".")
		guard labels.count >= 2, !sharedSuffixes.contains(outer) else { return false }
		// A two-letter country code under a short second level (`co.uk`, `com.au`) is a
		// registry, not an organisation.
		if labels.count == 2, labels[1].count == 2, ["co", "com", "net", "org", "ac", "gov", "edu", "ne", "or"].contains(String(labels[0])) {
			return false
		}
		return true
	}

	/// Hosts where everyone's sites sit side by side, so a parent match means nothing.
	static let sharedSuffixes: Set<String> = [
		"github.io", "gitlab.io", "vercel.app", "netlify.app", "pages.dev", "workers.dev", "web.app",
		"firebaseapp.com", "herokuapp.com", "azurewebsites.net", "cloudfront.net", "amazonaws.com",
		"blogspot.com", "wordpress.com", "tumblr.com", "glitch.me", "repl.co", "fly.dev", "onrender.com",
		"ngrok.io", "ngrok-free.app", "appspot.com", "googleusercontent.com", "substack.com", "notion.site",
		"framer.website", "webflow.io", "carrd.co", "wixsite.com", "squarespace.com", "myshopify.com",
	]
}
