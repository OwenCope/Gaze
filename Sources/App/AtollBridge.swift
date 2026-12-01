import AppKit
import Foundation
import os

/// Shows Gaze's status in Atoll's notch, for people who run Atoll.
///
/// Atoll draws its own Dynamic Island, so rather than a second panel beside it, Gaze sends
/// Atoll live activities over its JSON-RPC server on ws://localhost:9020, the protocol the
/// AtollRPC SDK speaks. Spoken directly instead of linking the SDK: the build has no package
/// manager, and the handful of calls here don't need one.
///
/// Fed by `GazeStatusBroadcast`, so it says only what the public feed says: never names,
/// faces, scores or passwords. Off unless "Show in Atoll" is on, and it only connects while
/// Atoll is running, so nothing else that happens to listen on that port hears from Gaze.
@MainActor
final class AtollBridge {

	static let shared = AtollBridge()

	private static let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "Atoll")
	private static let serverURL = URL(string: "ws://localhost:9020")!
	/// Atoll's release and development bundle identifiers, as AtollRPC lists them.
	private static let atollBundleIDs = [
		"com.ebullioscopic.Atoll", "com.Ebullioscopic.Atoll",
		"com.ebullioscopic.Atoll.dev", "com.Ebullioscopic.Atoll.dev",
	]
	private static let unlockID = "gaze.unlock"

	private let bundleIdentifier = Bundle.main.bundleIdentifier ?? "com.gazeunlock.Gaze"
	private var socket: URLSessionWebSocketTask?
	/// Replies Gaze is waiting for, by request id.
	private var replies: [String: ([String: Any]) -> Void] = [:]
	/// Sends run one after another, so an update can never overtake the present it follows.
	private var sending: Task<Void, Never>?
	/// Activities Atoll is showing for Gaze, so the next change is an update rather than a
	/// second present.
	private var shown = Set<String>()
	/// Clears a result (Unlocked, Not recognised) once it has been seen.
	private var pendingDismiss: Task<Void, Never>?

	private init() {}

	/// Starts listening to the status feed. Called once at launch.
	func start() {
		GazeStatusBroadcast.onTransition = { [weak self] event, info in
			self?.handle(event, info)
		}
	}

	/// Asks Atoll to let Gaze show activities. Atoll puts up its own prompt, so this is
	/// only called when the switch is turned on in Settings, never from the lock screen.
	func requestAuthorization() {
		call("atoll.requestAuthorization", ["bundleIdentifier": bundleIdentifier], onResult: { result in
			let allowed = result["authorized"] as? Bool ?? false
			Self.logger.notice("Atoll \(allowed ? "allowed" : "did not allow", privacy: .public) Gaze to show activities.")
		})
	}

	/// Clears everything Gaze put in Atoll, for when the switch goes off.
	func dismissAll() {
		pendingDismiss?.cancel()
		pendingDismiss = nil
		for id in shown {
			call("atoll.dismissLiveActivity", ["activityID": id, "bundleIdentifier": bundleIdentifier])
		}
		shown.removeAll()
	}

	// MARK: - Gaze feed

	/// The same choices as the DynamicLake plugin, so the two islands tell the same story.
	private func handle(_ event: GazeStatusBroadcast.Event, _ info: [String: Any]) {
		guard Preferences.shared.showInAtoll else { return }
		switch event {
		case .scanStarted:
			show(Self.unlockID, "Looking…", peek: false)
		case .challenge:
			show(Self.unlockID, Self.movementWords(info["movement"] as? String), tint: .blue, priority: "high")
		case .recognised:
			showResult("Unlocked", tint: .green, symbol: "checkmark.circle.fill", for: 1.5)
		case .notRecognised:
			showResult("Not recognised", tint: .orange, symbol: "xmark.circle.fill", for: 2.5)
		case .spoofRejected:
			showResult("Face rejected", tint: .red, symbol: "xmark.circle.fill", for: 2.5)
		case .unavailable:
			showResult("Gaze can’t check right now", tint: .yellow, symbol: "exclamationmark.triangle.fill", for: 3)
		case .screenUnlocked:
			if info["by"] as? String == "gaze" {
				// "recognised" usually came first and already shows Unlocked; keep its timer.
				if pendingDismiss == nil {
					showResult("Unlocked", tint: .green, symbol: "checkmark.circle.fill", for: 1.5)
				}
			} else {
				dismiss(Self.unlockID)
			}
		case .scanStopped:
			// Let a result (Unlocked, Not recognised) finish showing.
			if pendingDismiss == nil { dismiss(Self.unlockID) }
		case .appLockShown:
			guard let bundleID = info["bundleID"] as? String else { return }
			show(Self.appLockID(bundleID), "\(Self.appName(bundleID)) is locked", symbol: "lock.fill",
				priority: "low", peek: false)
		case .appLockUnlocked:
			guard let bundleID = info["bundleID"] as? String else { return }
			dismiss(Self.appLockID(bundleID))
		default:
			break // hello, state and screenLocked need nothing here.
		}
	}

	private func showResult(_ label: String, tint: Tint, symbol: String, for seconds: Double) {
		show(Self.unlockID, label, tint: tint, trailingSymbol: symbol)
		pendingDismiss?.cancel()
		pendingDismiss = Task { [weak self] in
			try? await Task.sleep(for: .seconds(seconds))
			guard !Task.isCancelled, let self else { return }
			self.pendingDismiss = nil
			self.dismiss(Self.unlockID)
		}
	}

	// MARK: - Activities

	private func show(_ id: String, _ label: String, symbol: String = "faceid", tint: Tint? = nil,
		trailingSymbol: String? = nil, priority: String = "normal", peek: Bool = true) {
		if id == Self.unlockID {
			pendingDismiss?.cancel()
			pendingDismiss = nil
		}
		var trailing: [String: Any] = ["none": [String: Any]()]
		if let trailingSymbol { trailing = ["icon": ["_0": Self.icon(trailingSymbol)]] }
		let sneakPeek: [String: Any] = ["enabled": true, "duration": 2.0, "style": "standard", "showOnUpdate": peek]
		// Field names and shapes follow AtollRPC's AtollLiveActivityDescriptor as Swift's
		// Codable writes it: enum cases become single-key objects, unlabelled values "_0".
		let descriptor: [String: Any] = [
			"id": id,
			"bundleIdentifier": bundleIdentifier,
			"priority": priority,
			"title": "Gaze",
			"subtitle": label,
			"leadingIcon": Self.icon(symbol),
			"trailingContent": trailing,
			"progress": 0,
			"accentColor": (tint ?? .accent).descriptor,
			"allowsMusicCoexistence": true,
			"metadata": [String: String](),
			"centerTextStyle": "inheritUser",
			"sneakPeekConfig": sneakPeek,
		]
		if shown.contains(id) {
			update(descriptor, id: id)
		} else {
			shown.insert(id)
			// Atoll may still hold this activity from before a reconnect; then it's an update.
			call("atoll.presentLiveActivity", ["descriptor": descriptor], onError: { [weak self] in
				self?.update(descriptor, id: id)
			})
		}
	}

	private func update(_ descriptor: [String: Any], id: String) {
		call("atoll.updateLiveActivity", ["descriptor": descriptor], onError: { [weak self] in
			// Gone from Atoll (closed by hand, or Atoll restarted): present it next time.
			self?.shown.remove(id)
		})
	}

	private func dismiss(_ id: String) {
		if id == Self.unlockID {
			pendingDismiss?.cancel()
			pendingDismiss = nil
		}
		guard shown.remove(id) != nil else { return }
		call("atoll.dismissLiveActivity", ["activityID": id, "bundleIdentifier": bundleIdentifier])
	}

	private enum Tint {
		case accent, blue, green, orange, red, yellow

		var descriptor: [String: Double] {
			let rgb: (Double, Double, Double) = switch self {
			case .accent: (-1, -1, -1) // Atoll's "use the accent colour"
			case .blue: (0.04, 0.52, 1)
			case .green: (0.2, 0.78, 0.35)
			case .orange: (1, 0.58, 0)
			case .red: (1, 0.23, 0.19)
			case .yellow: (1, 0.8, 0)
			}
			return ["red": rgb.0, "green": rgb.1, "blue": rgb.2, "alpha": 1]
		}
	}

	private static func icon(_ name: String) -> [String: Any] {
		let symbol: [String: Any] = ["name": name, "size": 16, "weight": "regular"]
		return ["symbol": symbol]
	}

	private static func movementWords(_ movement: String?) -> String {
		switch movement {
		case "nod": "Nod"
		case "turnLeft": "Turn left"
		case "turnRight": "Turn right"
		case "blink": "Blink"
		case "openMouth": "Open your mouth"
		case "followLight": "Follow the light"
		default: "Move your head"
		}
	}

	private static func appLockID(_ bundleID: String) -> String {
		let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:-")
		return "gaze.applock." + String(bundleID.filter { allowed.contains($0) }.prefix(100))
	}

	private static func appName(_ bundleID: String) -> String {
		if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
			let bundle = Bundle(url: url) {
			let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
				?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
			if let name, !name.isEmpty { return name }
			return url.deletingPathExtension().lastPathComponent
		}
		return "This app"
	}

	// MARK: - Connection

	private static var atollIsRunning: Bool {
		atollBundleIDs.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
	}

	private func call(_ method: String, _ params: [String: Any],
		onResult: (([String: Any]) -> Void)? = nil, onError: (() -> Void)? = nil) {
		guard let socket = connectIfNeeded() else {
			onError?()
			return
		}
		let id = UUID().uuidString
		let request: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params, "id": id]
		guard let data = try? JSONSerialization.data(withJSONObject: request) else {
			onError?()
			return
		}
		replies[id] = { reply in
			if let error = reply["error"] as? [String: Any] {
				Self.logger.notice("Atoll declined \(method, privacy: .public): \(error["message"] as? String ?? "no reason given", privacy: .public)")
				onError?()
			} else {
				onResult?(reply["result"] as? [String: Any] ?? [:])
			}
		}
		let previous = sending
		sending = Task { [weak self] in
			await previous?.value
			do {
				try await socket.send(.data(data))
			} catch {
				self?.connectionLost(socket, error)
			}
		}
		// Atoll answers in well under a second; a reply that never comes isn't kept.
		Task { [weak self] in
			try? await Task.sleep(for: .seconds(15))
			self?.replies.removeValue(forKey: id)
		}
	}

	private func connectIfNeeded() -> URLSessionWebSocketTask? {
		if let socket { return socket }
		guard Self.atollIsRunning else { return nil }
		let socket = URLSession.shared.webSocketTask(with: Self.serverURL)
		self.socket = socket
		socket.resume()
		Task { [weak self] in
			while true {
				let message: URLSessionWebSocketTask.Message
				do {
					message = try await socket.receive()
				} catch {
					self?.connectionLost(socket, error)
					return
				}
				guard let self else { return }
				self.received(message)
			}
		}
		return socket
	}

	private func received(_ message: URLSessionWebSocketTask.Message) {
		let data: Data
		switch message {
		case .data(let bytes): data = bytes
		case .string(let text): data = Data(text.utf8)
		@unknown default: return
		}
		guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
		if let id = object["id"] as? String, let reply = replies.removeValue(forKey: id) {
			reply(object)
		} else if object["method"] as? String == "atoll.activityDidDismiss",
			let id = (object["params"] as? [String: Any])?["activityID"] as? String {
			// Closed by hand in Atoll: present it again next time rather than updating nothing.
			shown.remove(id)
			if id == Self.unlockID {
				pendingDismiss?.cancel()
				pendingDismiss = nil
			}
		}
	}

	private func connectionLost(_ lost: URLSessionWebSocketTask, _ error: Error) {
		guard socket === lost else { return }
		Self.logger.notice("Atoll connection closed: \(error.localizedDescription, privacy: .public)")
		lost.cancel(with: .goingAway, reason: nil)
		socket = nil
		sending = nil
		replies.removeAll()
		// The next change presents afresh, and falls back to an update if Atoll kept it.
		shown.removeAll()
	}
}
