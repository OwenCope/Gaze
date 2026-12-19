import CryptoKit
import Foundation

/// One anonymous heartbeat a day, so Gaze's maker can see whether anyone still uses it.
///
/// Sent straight to TelemetryDeck's ingest API (no SDK). What goes: that Gaze is running, its
/// version and build, the macOS version, and which features are switched on (never what is in
/// them). What never goes: anything about a face, an unlock, a password, an app, a place or a
/// login. The install is a random identifier made on this Mac and hashed before it leaves, so
/// the same Mac counts once without being anyone. Off in Settings › General stops it at once.
@MainActor
enum Telemetry {
	/// The TelemetryDeck app's ID. Empty sends nothing.
	static let appID = ""

	private static let endpoint = URL(string: "https://nom.telemetrydeck.com/v2/")!
	private static let lastSentKey = "telemetryLastSent"
	private static let installKey = "telemetryInstallID"
	private static var timer: Timer?

	/// At launch, and every few hours after, sends today's heartbeat if it hasn't gone yet.
	static func start() {
		DispatchQueue.main.asyncAfter(deadline: .now() + 30) { sendIfDue() }
		timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in
			MainActor.assumeIsolated { sendIfDue() }
		}
	}

	static func sendIfDue() {
		guard !appID.isEmpty, Preferences.shared.shareUsage else { return }
		let defaults = UserDefaults.standard
		if let last = defaults.object(forKey: lastSentKey) as? Date, Date().timeIntervalSince(last) < 20 * 3600 { return }
		let install = defaults.string(forKey: installKey) ?? {
			let made = UUID().uuidString
			defaults.set(made, forKey: installKey)
			return made
		}()
		let user = SHA256.hash(data: Data(install.utf8)).map { String(format: "%02x", $0) }.joined()
		let info = Bundle.main.infoDictionary ?? [:]
		let os = ProcessInfo.processInfo.operatingSystemVersion
		let preferences = Preferences.shared
		let payload: [String: String] = [
			"appVersion": info["CFBundleShortVersionString"] as? String ?? "",
			"build": info["CFBundleVersion"] as? String ?? "",
			"macOS": "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
			// Which features are on; never what is in them.
			"panelShape": preferences.panelShape.rawValue,
			"notchStyle": preferences.notchStyle.rawValue,
			"approveAdminPrompts": "\(preferences.approveAdminPrompts)",
			"approveAppleAutoFill": "\(preferences.approveAutoFillPrompts)",
			"concentricCorners": "\(preferences.concentricCorners)",
			"appColour": preferences.appColour.isEmpty ? "mac" : (preferences.appColour == "auto" ? "auto" : "picked"),
			"menuBarIcon": "\(preferences.showsMenuBarIcon)",
		]
		let signal: [String: Any] = [
			"appID": appID,
			"clientUser": user,
			"sessionID": UUID().uuidString,
			"type": "alive",
			"payload": payload,
			"isTestMode": "\(Bundle.main.bundlePath.contains("/build/"))",
		]
		guard let body = try? JSONSerialization.data(withJSONObject: [signal]) else { return }
		var request = URLRequest(url: endpoint)
		request.httpMethod = "POST"
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		request.httpBody = body
		URLSession.shared.dataTask(with: request) { _, response, _ in
			guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else { return }
			Task { @MainActor in UserDefaults.standard.set(Date(), forKey: lastSentKey) }
		}.resume()
	}
}
