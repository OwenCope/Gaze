//
//  GazeDroplet.swift
//  Gaze
//
//  Shows what Gaze, the face unlock app, is doing while you are at your Mac:
//  a check in the notch after Gaze unlocks it, the app App Lock is holding,
//  the movement Gaze asks for, and Gaze's state on the shelf.
//
//  Everything comes from Gaze's public status feed, which is off until the
//  user turns on Share status with other apps in Gaze. The droplet only
//  listens and opens Gaze's own Settings. It never changes a Gaze setting.
//

import AppKit
import Combine
import DroppyKit
import SwiftUI

/// The class Droppy's loader instantiates, named in the bundle's
/// `NSPrincipalClass`. Kept empty: it runs before the host is ready.
@objc(GazePrincipal)
public final class GazePrincipal: NSObject, DropletPrincipal {
    public override init() { super.init() }

    @MainActor public func makeDroplet() -> AnyObject { GazeDroplet() }
}

@MainActor
public final class GazeDroplet: NSObject, ObservableObject, Droplet {
    public nonisolated static let id: DropletID = "gaze"

    /// The shelf widget's id.
    static let widgetID = "status"

    private var host: DropletHost?
    private let feed: GazeFeedSource

    // MARK: What the feed has said

    @Published private(set) var link: GazeLink = .checking
    @Published private(set) var phase: GazePhase = .idle
    /// A reason Gaze could not check that still holds after the unlock that
    /// followed it, such as a pause at an untrusted place.
    @Published private(set) var carriedReason: GazeUnavailableReason?
    @Published private(set) var isScreenLocked = false
    /// The app App Lock is covering, while its prompt is up.
    @Published private(set) var lockedApp: GazeLockedApp?
    /// The movement Gaze asked for while the Mac is unlocked.
    @Published private(set) var movement: GazeMovement?
    /// True for a moment after App Lock lets you in, for the check.
    @Published private(set) var appLockJustOpened = false
    @Published private(set) var gazeVersion: String?
    @Published private(set) var lastUnlock: GazeLastUnlock?
    @Published private(set) var unlockTally = GazeUnlockTally()
    /// What the notch row last showed. Kept after the row is withdrawn, so
    /// the row leaves with its content on rather than blank.
    @Published var rowContent: GazeActivity?

    /// The reason in force when the current lock started, for the note on
    /// how it ended.
    private var reasonThisLock: GazeUnavailableReason?

    // MARK: What the user chose

    @Published var showsUnlockCheck = true {
        didSet { if !isLoading { save(showsUnlockCheck, Key.showsUnlockCheck) } }
    }
    @Published var showsAppLock = true {
        didSet { if !isLoading { save(showsAppLock, Key.showsAppLock); publishActivity() } }
    }
    @Published var showsMovements = true {
        didSet { if !isLoading { save(showsMovements, Key.showsMovements); publishActivity() } }
    }
    /// True while activate(host:) reads the saved choices, so reading them
    /// back does not write them again.
    private var isLoading = false

    // MARK: Work started in activate(host:), stopped in deactivate()

    let activitySubject = CurrentValueSubject<LiveActivityState?, Never>(nil)
    private var replyDeadline: Task<Void, Never>?
    private var unlockCheck: Task<Void, Never>?
    private var appLockEnd: Task<Void, Never>?
    private var appLockWatch: [NSObjectProtocol] = []
    private var dayRollover: AnyCancellable?

    /// Droppy's droplet, listening to Gaze's distributed notifications.
    public override convenience init() {
        self.init(feed: DistributedGazeFeed())
    }

    /// A droplet with its own source of events, which is how the harness
    /// shows each surface with sample events and posts nothing.
    public init(feed: GazeFeedSource) {
        self.feed = feed
        super.init()
    }

    public func activate(host: DropletHost) throws {
        self.host = host
        isLoading = true
        showsUnlockCheck = host.preferences.value(forKey: Key.showsUnlockCheck, default: true)
        showsAppLock = host.preferences.value(forKey: Key.showsAppLock, default: true)
        showsMovements = host.preferences.value(forKey: Key.showsMovements, default: true)
        isLoading = false
        lastUnlock = host.preferences.value(forKey: Key.lastUnlock, as: GazeLastUnlock.self)
        unlockTally = host.preferences.value(forKey: Key.unlockTally, as: GazeUnlockTally.self) ?? GazeUnlockTally()
        gazeVersion = feed.installedVersion

        // A new day starts the count again, also while the shelf is open.
        dayRollover = NotificationCenter.default
            .publisher(for: .NSCalendarDayChanged)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.objectWillChange.send() } }

        feed.start(
            onEvent: { [weak self] event in self?.handle(event) },
            onAppChange: { [weak self] in self?.gazeLaunchedOrQuit() }
        )
        checkLink()
    }

    public func deactivate() {
        // Swift cannot unload code: whatever is left running keeps running
        // until Droppy relaunches, so everything activate(host:) began ends here.
        feed.stop()
        replyDeadline?.cancel()
        replyDeadline = nil
        unlockCheck?.cancel()
        unlockCheck = nil
        endAppLock()
        dayRollover = nil
        movement = nil
        rowContent = nil
        activitySubject.send(nil)
        host = nil
    }

    // MARK: - Is Gaze there?

    /// Asks Gaze for its state, and decides it is not sharing if no answer
    /// comes. Cheap, so it runs whenever the widget or the settings page opens.
    func checkLink() {
        guard feed.isInstalled else { return setLink(.notInstalled) }
        guard feed.isRunning else { return setLink(.notRunning) }
        // Keep showing what is known while asking again: the shelf opening
        // should not flicker through Checking every time.
        if link == .notInstalled { setLink(.checking) }
        feed.requestState()
        // One deadline for every ask inside it: each widget mount asks, and
        // asking again must not push the answer back.
        guard replyDeadline == nil else { return }
        replyDeadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            self.replyDeadline = nil
            self.setLink(self.feed.isRunning ? .notSharing : .notRunning)
        }
    }

    private func gazeLaunchedOrQuit() {
        gazeVersion = feed.installedVersion ?? gazeVersion
        if feed.isRunning {
            // A Gaze that just started says hello when its feed is on; give it
            // a moment to, then ask.
            setLink(.checking)
            replyDeadline?.cancel()
            replyDeadline = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                self?.replyDeadline = nil
                self?.checkLink()
            }
        } else {
            replyDeadline?.cancel()
            replyDeadline = nil
            setLink(feed.isInstalled ? .notRunning : .notInstalled)
            phase = .idle
            movement = nil
            endAppLock()
        }
    }

    private func setLink(_ new: GazeLink) {
        if link != new { link = new }
    }

    // MARK: - Events

    func handle(_ event: GazeEvent) {
        // Any event at all means the feed is on.
        replyDeadline?.cancel()
        replyDeadline = nil
        setLink(.connected)

        switch event {
        case .hello(let version):
            if let version { gazeVersion = version }
            feed.requestState()

        case .state(let reported):
            apply(reported)

        case .screenLocked:
            isScreenLocked = true
            phase = .locked
            reasonThisLock = carriedReason
            movement = nil
            unlockCheck?.cancel()
            endAppLock()

        case .screenUnlocked(let byGaze):
            isScreenLocked = false
            phase = .idle
            movement = nil
            recordUnlock(byGaze: byGaze)
            if byGaze == true { presentUnlockCheck() }

        case .scanStarted:
            phase = .scanning
            carriedReason = nil

        case .scanStopped:
            phase = restingPhase
            movement = nil

        case .challenge(let asked):
            phase = .challenge(asked)
            carriedReason = nil
            if !isScreenLocked { movement = asked }

        case .recognised:
            phase = .recognised
            carriedReason = nil
            movement = nil

        case .notRecognised:
            phase = .notRecognised
            movement = nil

        case .spoofRejected:
            phase = .spoofRejected
            movement = nil

        case .unavailable(let reason):
            phase = .unavailable(reason)
            carriedReason = reason
            if isScreenLocked { reasonThisLock = reason }
            movement = nil

        case .appLockShown(let bundleID):
            phase = .appLocked(bundleID: bundleID)
            beginAppLock(bundleID)

        case .appLockUnlocked(let bundleID):
            phase = isScreenLocked ? .locked : .idle
            movement = nil
            if lockedApp?.bundleID == bundleID { openAppLock() }
        }
        publishActivity()
    }

    /// A `state` reply: what Gaze is doing now, for a droplet that just
    /// started or a widget that just opened.
    private func apply(_ reported: GazePhase) {
        phase = reported
        switch reported {
        case .locked:
            isScreenLocked = true
        case .idle:
            // Not the end of an App Lock prompt: Gaze reads idle between two
            // scans while one is up. The prompt ends on its own events.
            isScreenLocked = false
            movement = nil
        case .unavailable(let reason):
            carriedReason = reason
        case .appLocked(let bundleID):
            isScreenLocked = false
            if lockedApp?.bundleID != bundleID { beginAppLock(bundleID) }
        case .challenge(let asked):
            if !isScreenLocked { movement = asked }
        default:
            break
        }
    }

    private var restingPhase: GazePhase {
        if isScreenLocked { return .locked }
        if let lockedApp { return .appLocked(bundleID: lockedApp.bundleID) }
        return .idle
    }


    // MARK: - Unlocks

    /// `byGaze` is nil when Gaze could not tell how the Mac was unlocked.
    private func recordUnlock(byGaze: Bool?) {
        let way: GazeLastUnlock.Way
        if byGaze == nil {
            way = .unknown
        } else if byGaze == true {
            way = .gaze
            carriedReason = nil
            unlockTally.add(on: Date())
            save(unlockTally, Key.unlockTally)
        } else {
            switch reasonThisLock ?? carriedReason {
            case .paused: way = .whilePaused
            case .lockedOut: way = .afterTooManyTries
            default: way = .another
            }
            if let reason = carriedReason, !reason.outlastsUnlock { carriedReason = nil }
        }
        reasonThisLock = nil
        lastUnlock = GazeLastUnlock(date: Date(), way: way)
        save(lastUnlock, Key.lastUnlock)
    }

    /// The check in the notch, a moment after the lock screen has gone so it
    /// is not drawn under Gaze's own unlock animation.
    private func presentUnlockCheck() {
        guard showsUnlockCheck, host != nil else { return }
        unlockCheck?.cancel()
        unlockCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self, let host = self.host else { return }
            self.unlockCheck = nil
            // Refused is fine: the moment has passed, and it is not retried.
            _ = host.hud.present(GazeUnlockHUD.request())
        }
    }

    // MARK: - App Lock

    private func beginAppLock(_ bundleID: String) {
        endAppLock()
        lockedApp = GazeLockedApp.resolve(bundleID)
        watchLockedApp(bundleID)
        // App Lock's prompt can close without letting anyone in, and then the
        // feed says nothing more. Never hold the notch for a prompt that went.
        appLockEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled else { return }
            self?.closeAppLock()
        }
    }

    /// The check, then the row goes.
    private func openAppLock() {
        appLockEnd?.cancel()
        appLockJustOpened = true
        publishActivity()
        appLockEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.closeAppLock()
        }
    }

    private func closeAppLock() {
        endAppLock()
        if case .appLocked = phase { phase = isScreenLocked ? .locked : .idle }
        publishActivity()
    }

    private func endAppLock() {
        appLockEnd?.cancel()
        appLockEnd = nil
        let workspace = NSWorkspace.shared.notificationCenter
        appLockWatch.forEach { workspace.removeObserver($0) }
        appLockWatch = []
        lockedApp = nil
        appLockJustOpened = false
    }

    /// Escape on App Lock's prompt hides the app and closes the prompt with
    /// no event, so the app hiding or quitting ends the row too.
    private func watchLockedApp(_ bundleID: String) {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didHideApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            let observer = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == bundleID else { return }
                MainActor.assumeIsolated { self?.closeAppLock() }
            }
            appLockWatch.append(observer)
        }
    }

    // MARK: - Opening Gaze

    /// Opens Gaze's Settings on a pane. A running Gaze is handed the request
    /// by the copy this starts, which then quits (Gaze's SettingsLaunchHandoff),
    /// so no second Gaze ever runs.
    func openGazeSettings(pane: String = GazeApp.sharingPane) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: GazeApp.bundleID) else {
            getGaze()
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--settings", "--settings-pane=\(pane)"]
        configuration.createsNewApplicationInstance = feed.isRunning
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] _, error in
            guard let error else { return }
            let message = error.localizedDescription
            Task { @MainActor in self?.host?.log.error("Could not open Gaze: \(message)") }
        }
    }

    func getGaze() {
        host?.workspace.open(GazeApp.website)
    }

    func openDropletSettings() {
        host?.workspace.openSettings()
    }

    // MARK: - Saved values

    enum Key {
        static let showsUnlockCheck = "showsUnlockCheck"
        static let showsAppLock = "showsAppLock"
        static let showsMovements = "showsMovements"
        static let lastUnlock = "lastUnlock"
        static let unlockTally = "unlockTally"
    }

    private func save<Value: Codable>(_ value: Value?, _ key: String) {
        host?.preferences.setValue(value, forKey: key)
    }
}

// MARK: - Values

/// The app App Lock is covering, named and drawn the way the Mac shows it.
struct GazeLockedApp: Equatable {
    let bundleID: String
    let name: String
    let icon: NSImage?

    static func == (lhs: GazeLockedApp, rhs: GazeLockedApp) -> Bool { lhs.bundleID == rhs.bundleID }

    @MainActor
    static func resolve(_ bundleID: String) -> GazeLockedApp {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let name = running.localizedName {
            return GazeLockedApp(bundleID: bundleID, name: name, icon: running.icon)
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let name = FileManager.default.displayName(atPath: url.path)
            let trimmed = name.hasSuffix(".app") ? String(name.dropLast(4)) : name
            return GazeLockedApp(bundleID: bundleID, name: trimmed, icon: NSWorkspace.shared.icon(forFile: url.path))
        }
        return GazeLockedApp(bundleID: bundleID, name: L("This app"), icon: nil)
    }
}

/// When the Mac was last unlocked, and whether Gaze did it.
struct GazeLastUnlock: Codable, Equatable {
    enum Way: String, Codable {
        case gaze, whilePaused, afterTooManyTries, another, unknown
    }

    var date: Date
    var way: Way

    var text: String {
        let time = date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
        return switch way {
        case .gaze: L("%@ with Gaze", time)
        case .whilePaused: L("%@ while paused", time)
        case .afterTooManyTries: L("%@ after too many tries", time)
        case .another: L("%@ another way", time)
        case .unknown: time
        }
    }
}

/// How many times Gaze unlocked the Mac today. A count, nothing else.
struct GazeUnlockTally: Codable, Equatable {
    var day = ""
    var count = 0

    static func key(for date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    mutating func add(on date: Date) {
        let today = Self.key(for: date)
        if day != today { day = today; count = 0 }
        count += 1
    }

    func count(on date: Date) -> Int {
        day == Self.key(for: date) ? count : 0
    }
}
