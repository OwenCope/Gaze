import Foundation

enum ReleaseURLPolicy {
	/// Version 2 of the feed, for Gaze 1.0 and later. The first feed stays for 0.1.x, whose
	/// updater can't install a Developer ID build: for those it offers the release without a
	/// download, so their button opens gazeunlock.com/releases and its one-time download.
	static let feed = URL(string: "https://gazeunlock.com/api/v2/latest")!
	static let releases = URL(string: "https://gazeunlock.com/releases")!
	static let maximumFeedBytes = 512 * 1024

	static func isTrusted(_ url: URL) -> Bool {
		guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
			components.scheme?.lowercased() == "https",
			components.host?.lowercased() == "gazeunlock.com",
			components.user == nil, components.password == nil,
			components.port == nil || components.port == 443,
			components.fragment == nil else { return false }
		return true
	}

	/// Whether a download redirect hop is safe to follow. Wider than `isTrusted`:
	/// the download starts on gazeunlock.com but the bytes come from GitHub.
	static func isTrustedDownloadHop(_ url: URL) -> Bool {
		guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
			components.scheme?.lowercased() == "https",
			components.user == nil, components.password == nil,
			components.port == nil || components.port == 443,
			components.fragment == nil,
			let host = components.host?.lowercased()
		else { return false }
		if host == "gazeunlock.com" { return true }
		// Release assets only — never a login page, blob view or other path.
		if host == "github.com" {
			return components.path.hasPrefix("/OwenCope/Gaze/releases/download/")
		}
		return host == "release-assets.githubusercontent.com"
			|| host == "objects.githubusercontent.com"
	}

	static func download(_ value: String?) -> URL? {
		guard let value, value.utf8.count <= 4096, let url = URL(string: value), isTrusted(url) else { return nil }
		return url
	}

	static func sessionConfiguration() -> URLSessionConfiguration {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.httpShouldSetCookies = false
		configuration.httpCookieStorage = nil
		configuration.urlCredentialStorage = nil
		configuration.urlCache = nil
		configuration.timeoutIntervalForRequest = 15
		configuration.timeoutIntervalForResource = 20
		return configuration
	}
}

final class ReleaseFeedRedirectPolicy: NSObject, URLSessionTaskDelegate {
	func urlSession(_ session: URLSession, task: URLSessionTask,
		willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
		completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
		guard let url = request.url, ReleaseURLPolicy.isTrusted(url) else {
			completionHandler(nil)
			return
		}
		completionHandler(request)
	}
}
