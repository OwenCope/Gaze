//
//  GazeFeed.swift
//  Gaze
//
//  Where the events come from. In Droppy it is the distributed notification
//  centre; the harness hands the droplet a scripted source instead, so a
//  preview never posts anything other apps on the Mac would hear.
//

import AppKit
import Foundation

/// A source of Gaze's status events.
@MainActor
public protocol GazeFeedSource: AnyObject {
    /// Starts listening. `onEvent` gets every event the feed posts;
    /// `onAppChange` is called when Gaze launches or quits.
    func start(onEvent: @escaping @MainActor (GazeEvent) -> Void, onAppChange: @escaping @MainActor () -> Void)
    /// Asks Gaze for its state. Gaze answers with `state` when the feed is on,
    /// and with nothing when it is off.
    func requestState()
    /// Stops listening. Everything `start` set up is gone after this.
    func stop()
    /// Whether Gaze is installed on this Mac.
    var isInstalled: Bool { get }
    /// Whether Gaze is running.
    var isRunning: Bool { get }
    /// Gaze's version, from its bundle, for when no `hello` has arrived.
    var installedVersion: String? { get }
}

/// Gaze's app, by bundle identifier.
enum GazeApp {
    static let bundleID = "com.gazeunlock.Gaze"
    static let website = URL(string: "https://gazeunlock.com")!

    /// The Settings pane that holds Share status with other apps: External
    /// Apps from Gaze 1.3. A Gaze without that pane opens Settings at the top.
    static let sharingPane = "external"
    static let appLockPane = "apps"
    static let unlockPane = "face"
}

/// The real feed: Gaze's distributed notifications, and the workspace's word
/// on when Gaze starts and stops.
@MainActor
public final class DistributedGazeFeed: GazeFeedSource {
    private static let prefix = "com.gazeunlock.Gaze.status."
    private static let events = [
        "hello", "state", "screenLocked", "screenUnlocked", "scanStarted", "scanStopped",
        "challenge", "recognised", "notRecognised", "spoofRejected", "unavailable",
        "appLockShown", "appLockUnlocked",
    ]

    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    public init() {}

    public var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: GazeApp.bundleID) != nil
    }

    public var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: GazeApp.bundleID)
            .filter { !$0.isTerminated }
            .isEmpty
    }

    public var installedVersion: String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: GazeApp.bundleID) else { return nil }
        return Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    public func start(onEvent: @escaping @MainActor (GazeEvent) -> Void, onAppChange: @escaping @MainActor () -> Void) {
        stop()
        let center = DistributedNotificationCenter.default()
        for name in Self.events {
            let observer = center.addObserver(forName: .init(Self.prefix + name), object: nil, queue: .main) { note in
                // Read the payload here, into plain values, before hopping.
                let payload = Payload(note.userInfo)
                MainActor.assumeIsolated {
                    if let event = Self.event(named: name, payload) { onEvent(event) }
                }
            }
            observers.append(observer)
        }

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            let observer = workspace.addObserver(forName: name, object: nil, queue: .main) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == GazeApp.bundleID else { return }
                MainActor.assumeIsolated { onAppChange() }
            }
            workspaceObservers.append(observer)
        }
    }

    public func requestState() {
        // Immediately, because Gaze is an agent app and is never the active one.
        DistributedNotificationCenter.default().postNotificationName(
            .init(Self.prefix + "request"), object: nil, userInfo: nil, deliverImmediately: true)
    }

    public func stop() {
        let center = DistributedNotificationCenter.default()
        observers.forEach { center.removeObserver($0) }
        observers = []
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspace.removeObserver($0) }
        workspaceObservers = []
    }

    // MARK: - Reading the payload

    /// The keys the feed may carry, copied out of `userInfo` as strings.
    struct Payload: Sendable {
        var phase: String?
        var by: String?
        var movement: String?
        var reason: String?
        var bundleID: String?
        var appVersion: String?

        init(_ info: [AnyHashable: Any]?) {
            func string(_ key: String) -> String? {
                guard let value = info?[key] as? String, !value.isEmpty, value.count <= 255 else { return nil }
                return value
            }
            phase = string("phase")
            by = string("by")
            movement = string("movement")
            reason = string("reason")
            bundleID = string("bundleID").flatMap(Self.cleanBundleID)
            appVersion = string("appVersion")
        }

        /// A bundle identifier is letters, digits, dots and hyphens; anything
        /// else is not one, and is not looked up.
        static func cleanBundleID(_ value: String) -> String? {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
            return value.unicodeScalars.allSatisfy(allowed.contains) ? value : nil
        }
    }

    static func event(named name: String, _ payload: Payload) -> GazeEvent? {
        let movement = payload.movement.flatMap(GazeMovement.init(rawValue:))
        let reason = payload.reason.map { GazeUnavailableReason(rawValue: $0) ?? .other } ?? .other
        switch name {
        case "hello": return .hello(appVersion: payload.appVersion)
        case "state": return phase(payload).map(GazeEvent.state)
        case "screenLocked": return .screenLocked
        case "screenUnlocked": return .screenUnlocked(byGaze: payload.by.map { $0 == "gaze" })
        case "scanStarted": return .scanStarted
        case "scanStopped": return .scanStopped
        case "challenge": return .challenge(movement)
        case "recognised": return .recognised
        case "notRecognised": return .notRecognised
        case "spoofRejected": return .spoofRejected
        case "unavailable": return .unavailable(reason)
        case "appLockShown": return payload.bundleID.map { .appLockShown(bundleID: $0) }
        case "appLockUnlocked": return payload.bundleID.map { .appLockUnlocked(bundleID: $0) }
        default: return nil
        }
    }

    static func phase(_ payload: Payload) -> GazePhase? {
        switch payload.phase {
        case "idle": return .idle
        case "locked": return .locked
        case "scanning": return .scanning
        case "challenge": return .challenge(payload.movement.flatMap(GazeMovement.init(rawValue:)))
        case "recognised": return .recognised
        case "notRecognised": return .notRecognised
        case "spoofRejected": return .spoofRejected
        case "unavailable":
            return .unavailable(payload.reason.flatMap(GazeUnavailableReason.init(rawValue:)) ?? .other)
        case "appLocked": return payload.bundleID.map { .appLocked(bundleID: $0) } ?? .idle
        default: return nil
        }
    }
}
