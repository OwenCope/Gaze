import AppKit
import Foundation
import os

/// Gaze in Atoll, for people who run it: live activities in its notch while Gaze scans, a
/// line under the clock on the lock screen, and a Gaze tab in the open notch.
///
/// Atoll draws its own Dynamic Island, so rather than a second panel beside it, Gaze speaks
/// Atoll's JSON-RPC server on ws://localhost:9020 (the protocol AtollExtensionKit's descriptors
/// describe; the shapes are in `AtollDescriptor`). Spoken directly instead of linking the kit:
/// the build has no package manager, and the handful of calls here don't need one.
///
/// Fed by `GazeStatusBroadcast`, so the notch and the lock screen say only what the public feed
/// says: never names, faces, scores or passwords. The tab adds whether Gaze is paused and this
/// week's counts. Off unless "Show in Atoll" is on, and it only connects while Atoll is
/// running, so nothing else that happens to listen on that port hears from Gaze.
@MainActor
final class AtollBridge {

	static let shared = AtollBridge()

	private static let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "Atoll")
	private static let serverURL = URL(string: "ws://localhost:9020")!
	/// Atoll's release and development bundle identifiers, as AtollExtensionKit lists them.
	static let atollBundleIDs = [
		"com.ebullioscopic.Atoll", "com.Ebullioscopic.Atoll",
		"com.ebullioscopic.Atoll.dev", "com.Ebullioscopic.Atoll.dev",
	]
	private static let unlockID = "gaze.unlock"
	private static let widgetID = "gaze.lockscreen"
	private static let tabID = "gaze.tab"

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
	/// What the lock screen line says now; nil while it isn't up.
	private var widgetLine: AtollDescriptor.Line?
	private var screenLocked = false
	/// What the tab last showed, so an unchanged refresh sends nothing; nil while it isn't up.
	private var tabFingerprint: String?
	/// Brings the tab back to "on" when a pause runs out.
	private var pauseEnds: Task<Void, Never>?
	private var observers: [NSObjectProtocol] = []

	private init() {}

	private var preferences: Preferences { Preferences.shared }

	/// Starts listening to the status feed and for Atoll opening. Called once at launch.
	func start() {
		GazeStatusBroadcast.onTransition = { [weak self] event, info in
			self?.handle(event, info)
		}
		observers.append(NSWorkspace.shared.notificationCenter.addObserver(
			forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
		) { note in
			let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
			guard let id = app?.bundleIdentifier, Self.atollBundleIDs.contains(id) else { return }
			MainActor.assumeIsolated { AtollBridge.shared.atollDidLaunch() }
		})
		observers.append(NotificationCenter.default.addObserver(
			forName: Preferences.pauseChanged, object: nil, queue: .main
		) { _ in
			MainActor.assumeIsolated { AtollBridge.shared.refreshTab() }
		})
		refreshTab()
	}

	/// Asks Atoll to let Gaze show things. Atoll puts up its own prompt, so this is only called
	/// when the switch is turned on in Settings, never from the lock screen.
	func requestAuthorization() {
		call("atoll.requestAuthorization", ["bundleIdentifier": bundleIdentifier], onResult: { [weak self] result in
			let allowed = result["authorized"] as? Bool ?? false
			Self.logger.notice("Atoll \(allowed ? "allowed" : "did not allow", privacy: .public) Gaze to show activities.")
			if allowed { self?.refreshTab() }
		})
	}

	/// Follows the switches in Settings › External apps: takes down what was turned off and
	/// puts the tab up or away.
	func settingsChanged() {
		guard preferences.showInAtoll else {
			dismissAll()
			return
		}
		if !preferences.atollActivities { dismissActivities() }
		if !preferences.atollLockScreen { dismissWidget() }
		refreshTab()
	}

	/// Clears everything Gaze put in Atoll, for when the switch goes off.
	func dismissAll() {
		dismissActivities()
		dismissWidget()
		dismissTab()
	}

	/// Whether Atoll is open now, for Settings to say so.
	static var isRunning: Bool {
		atollBundleIDs.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
	}

	/// Where Atoll is installed, if it is.
	static var installedURL: URL? {
		for id in atollBundleIDs {
			if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
		}
		return nil
	}

	private func atollDidLaunch() {
		// Its server takes a moment to listen after the app opens.
		Task { [weak self] in
			try? await Task.sleep(for: .seconds(3))
			self?.refreshTab()
		}
	}

	// MARK: - Gaze feed

	/// The same choices as the DynamicLake plugin, so the two islands tell the same story.
	private func handle(_ event: GazeStatusBroadcast.Event, _ info: [String: Any]) {
		switch event {
		case .screenLocked: screenLocked = true
		case .screenUnlocked: screenLocked = false
		default: break
		}
		guard preferences.showInAtoll else { return }
		switch event {
		case .screenLocked:
			showWidget(preferences.isPaused ? AtollDescriptor.unavailable("paused") : AtollDescriptor.ready)
		case .scanStarted:
			activity(Self.unlockID, AtollDescriptor.looking, peek: false)
			showWidget(AtollDescriptor.looking)
		case .challenge:
			let line = AtollDescriptor.movement(info["movement"] as? String)
			activity(Self.unlockID, line, priority: "high")
			// Off the lock screen while a movement is asked for: Atoll draws the line in the
			// middle, where Follow the light's dot travels, and it covered the dot.
			dismissWidget()
		case .recognised:
			showResult(AtollDescriptor.unlocked, for: 1.5)
			showWidget(AtollDescriptor.unlocking)
		case .notRecognised:
			showResult(AtollDescriptor.notRecognised, for: 2.5)
			showWidget(AtollDescriptor.notRecognised)
		case .spoofRejected:
			showResult(AtollDescriptor.rejected, for: 2.5)
			showWidget(AtollDescriptor.rejected)
		case .unavailable:
			let line = AtollDescriptor.unavailable(info["reason"] as? String)
			showResult(line, for: 3)
			showWidget(line)
		case .screenUnlocked:
			dismissWidget()
			if info["by"] as? String == "gaze" {
				// "recognised" usually came first and already shows Unlocked; keep its timer.
				if pendingDismiss == nil { showResult(AtollDescriptor.unlocked, for: 1.5) }
			} else {
				dismiss(Self.unlockID)
			}
			refreshTab()
		case .scanStopped:
			// Let a result (Unlocked, Not recognised) finish showing.
			if pendingDismiss == nil { dismiss(Self.unlockID) }
			// A scan that ended without a result puts the lock screen line back where it
			// started; a miss or a reason stays, since that's what to act on.
			if let widgetLine, widgetLine == AtollDescriptor.looking || widgetLine.tint == .blue {
				showWidget(AtollDescriptor.ready)
			}
		case .appLockShown:
			guard let bundleID = info["bundleID"] as? String else { return }
			let name = Self.appName(bundleID)
			activity(Self.appLockID(bundleID),
				AtollDescriptor.Line(symbol: "lock.fill", tint: .accent, words: tr("\(name) is locked", "\(name) 已锁定")),
				priority: "low", peek: false)
		case .appLockUnlocked:
			guard let bundleID = info["bundleID"] as? String else { return }
			dismiss(Self.appLockID(bundleID))
		default:
			break // hello and state need nothing here.
		}
	}

	private func showResult(_ line: AtollDescriptor.Line, for seconds: Double) {
		guard preferences.atollActivities else { return }
		activity(Self.unlockID, line, result: true)
		pendingDismiss?.cancel()
		pendingDismiss = Task { [weak self] in
			try? await Task.sleep(for: .seconds(seconds))
			guard !Task.isCancelled, let self else { return }
			self.pendingDismiss = nil
			self.dismiss(Self.unlockID)
		}
	}

	// MARK: - Live activities

	private func activity(_ id: String, _ line: AtollDescriptor.Line, result: Bool = false,
		priority: String = "normal", peek: Bool = true) {
		guard preferences.atollActivities else { return }
		if id == Self.unlockID {
			pendingDismiss?.cancel()
			pendingDismiss = nil
		}
		let descriptor = AtollDescriptor.liveActivity(id: id, bundleIdentifier: bundleIdentifier, line: line,
			result: result, priority: priority, peek: peek)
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

	private func dismissActivities() {
		pendingDismiss?.cancel()
		pendingDismiss = nil
		for id in shown {
			call("atoll.dismissLiveActivity", ["activityID": id, "bundleIdentifier": bundleIdentifier])
		}
		shown.removeAll()
	}

	// MARK: - Lock screen

	/// Puts a line under the clock, or changes it. Only while the screen is locked: Atoll takes
	/// it down itself on unlock, and so does Gaze.
	private func showWidget(_ line: AtollDescriptor.Line) {
		guard preferences.atollLockScreen, screenLocked, line != widgetLine else { return }
		let descriptor = AtollDescriptor.lockScreenWidget(id: Self.widgetID, bundleIdentifier: bundleIdentifier, line: line)
		let method = widgetLine == nil ? "atoll.presentLockScreenWidget" : "atoll.updateLockScreenWidget"
		widgetLine = line
		call(method, ["descriptor": descriptor], onError: { [weak self] in
			// Present failed because Atoll still had it, or update failed because it was gone:
			// try the other once.
			let other = method == "atoll.presentLockScreenWidget" ? "atoll.updateLockScreenWidget" : "atoll.presentLockScreenWidget"
			self?.call(other, ["descriptor": descriptor], onError: { self?.widgetLine = nil })
		})
	}

	private func dismissWidget() {
		guard widgetLine != nil else { return }
		widgetLine = nil
		call("atoll.dismissLockScreenWidget", ["widgetID": Self.widgetID, "bundleIdentifier": bundleIdentifier])
	}

	// MARK: - Tab

	/// Puts Gaze's tab up, brings it up to date, or takes it away, as the switches say.
	func refreshTab() {
		guard preferences.showInAtoll, preferences.atollNotchTab, Self.isRunning else {
			dismissTab()
			return
		}
		let status: AtollDescriptor.Line
		let detail: String
		if preferences.isPaused, let until = preferences.pausedUntil {
			status = AtollDescriptor.Line(symbol: "pause.circle.fill", tint: .grey, words: tr("Gaze is paused", "Gaze 已暂停"))
			let time = until.formatted(date: .omitted, time: .shortened)
			detail = tr("Until \(time). Your password unlocks the Mac", "暂停至 \(time)。请用密码解锁 Mac")
			schedulePauseEnd(until)
		} else {
			status = AtollDescriptor.Line(symbol: "faceid", tint: .accent, words: tr("Gaze is on", "Gaze 已开启"))
			detail = tr("Ready at the lock screen", "在锁屏时就绪")
		}
		let summary = UnlockAttemptSummary(attempts: UnlockAttemptLog.shared.attempts, now: Date())
		let week = AtollDescriptor.Week(unlocks: summary.gazeUnlocked, attempts: summary.total, typical: summary.medianGazeDuration)
		let fingerprint = "\(status.words)|\(detail)|\(week.unlocks)|\(week.attempts)|\(week.typical ?? -1)"
		guard fingerprint != tabFingerprint else { return }
		let descriptor = AtollDescriptor.notchTab(id: Self.tabID, bundleIdentifier: bundleIdentifier,
			status: status, detail: detail, week: week)
		let method = tabFingerprint == nil ? "atoll.presentNotchExperience" : "atoll.updateNotchExperience"
		tabFingerprint = fingerprint
		call(method, ["descriptor": descriptor], onError: { [weak self] in
			let other = method == "atoll.presentNotchExperience" ? "atoll.updateNotchExperience" : "atoll.presentNotchExperience"
			// Atoll's tabs may be switched off, or full: try again at the next change, not now.
			self?.call(other, ["descriptor": descriptor], onError: { self?.tabFingerprint = nil })
		})
	}

	private func dismissTab() {
		pauseEnds?.cancel()
		pauseEnds = nil
		guard tabFingerprint != nil else { return }
		tabFingerprint = nil
		call("atoll.dismissNotchExperience", ["experienceID": Self.tabID, "bundleIdentifier": bundleIdentifier])
	}

	private func schedulePauseEnd(_ until: Date) {
		pauseEnds?.cancel()
		pauseEnds = Task { [weak self] in
			try? await Task.sleep(for: .seconds(max(1, until.timeIntervalSinceNow + 1)))
			guard !Task.isCancelled else { return }
			self?.refreshTab()
		}
	}

	// MARK: - Names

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
		return tr("This app", "此应用")
	}

	// MARK: - Connection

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
		guard Self.isRunning else { return nil }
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
			return
		}
		let params = object["params"] as? [String: Any]
		switch object["method"] as? String {
		case "atoll.activityDidDismiss":
			// Closed by hand in Atoll: present it again next time rather than updating nothing.
			guard let id = params?["activityID"] as? String else { return }
			shown.remove(id)
			if id == Self.unlockID {
				pendingDismiss?.cancel()
				pendingDismiss = nil
			}
		case "atoll.widgetDidDismiss":
			widgetLine = nil
		case "atoll.notchExperienceDidDismiss":
			// Closed from Atoll: present it again at the next change.
			tabFingerprint = nil
		default:
			break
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
		widgetLine = nil
		tabFingerprint = nil
	}
}
