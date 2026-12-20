//
//  GazeHarness.swift
//
//  Run with: droppykit run
//
//  The harness hands the droplet a scripted feed instead of Gaze's real one,
//  so a preview never posts a Gaze event other apps on the Mac would hear.
//  Pick what it plays with GAZE_SCENE:
//
//      connected (default)  on, with a few unlocks today
//      unlocked             Gaze has just unlocked the Mac (the HUD)
//      appLock              App Lock holding Notes
//      movement             App Lock holding Notes, asking for a nod
//      paused               Gaze paused here
//      lockedOut            too many tries
//      notSharing           Gaze running with Share status with other apps off
//      notRunning           Gaze installed, not running
//      notInstalled         no Gaze on this Mac
//
//  Not named main.swift: Swift treats that name as top-level code, which
//  cannot coexist with @main.
//

import DroppyKit
import DroppyKitHarness
import Foundation
import Gaze

@main
struct GazeHarness: DropletHarnessApp {
    @MainActor
    static func makeDroplet() -> any Droplet {
        let scene = ProcessInfo.processInfo.environment["GAZE_SCENE"] ?? "connected"
        return GazeDroplet(feed: SampleGazeFeed(scene: scene))
    }
}

/// Plays a scene's events when the droplet asks for Gaze's state.
@MainActor
final class SampleGazeFeed: GazeFeedSource {
    private let scene: String
    private var onEvent: (@MainActor (GazeEvent) -> Void)?
    private var played = false

    init(scene: String) { self.scene = scene }

    var isInstalled: Bool { scene != "notInstalled" }
    var isRunning: Bool { isInstalled && scene != "notRunning" }
    var installedVersion: String? { isInstalled ? "1.3" : nil }

    func start(onEvent: @escaping @MainActor (GazeEvent) -> Void, onAppChange: @escaping @MainActor () -> Void) {
        self.onEvent = onEvent
        // The harness may switch the droplet off and on again; each start
        // plays the scene from the top, at once, so the offscreen pictures
        // (taken a second after activation) catch the moment.
        played = false
        if isRunning, scene != "notSharing" { reply() }
    }

    func stop() { onEvent = nil }

    func requestState() {
        // Share status with other apps is off: Gaze says nothing.
        guard isRunning, scene != "notSharing" else { return }
        Task { @MainActor [weak self] in self?.reply() }
    }

    private func send(_ events: [GazeEvent]) {
        events.forEach { onEvent?($0) }
    }

    /// A morning's unlocks, so the widget has something to count.
    private var earlierUnlocks: [GazeEvent] {
        Array(repeating: [.screenLocked, .scanStarted, .recognised, .screenUnlocked(byGaze: true)], count: 6)
            .flatMap { $0 }
    }

    /// What Gaze would answer a later `request` with, once the scene has played.
    private var restingState: GazePhase {
        switch scene {
        case "appLock": .appLocked(bundleID: "com.apple.Notes")
        case "movement": .challenge(.turnLeft)
        case "lockedOut": .unavailable(.lockedOut)
        default: .idle
        }
    }

    private func reply() {
        guard !played else { return send([.state(restingState)]) }
        played = true
        switch scene {
        case "unlocked":
            send([.hello(appVersion: "1.3")] + earlierUnlocks + [
                .screenLocked, .scanStarted, .challenge(.blink), .recognised, .screenUnlocked(byGaze: true),
            ])
        case "appLock":
            send([.hello(appVersion: "1.3")] + earlierUnlocks + [.appLockShown(bundleID: "com.apple.Notes")])
        case "movement":
            send([.hello(appVersion: "1.3")] + earlierUnlocks + [
                .appLockShown(bundleID: "com.apple.Notes"), .scanStarted, .challenge(.turnLeft),
            ])
        case "paused":
            send([.hello(appVersion: "1.3")] + earlierUnlocks + [
                .screenLocked, .unavailable(.paused), .screenUnlocked(byGaze: false),
            ])
        case "lockedOut":
            send([.hello(appVersion: "1.3")] + earlierUnlocks + [
                .screenLocked, .scanStarted, .notRecognised, .unavailable(.lockedOut),
            ])
        default:
            send([.hello(appVersion: "1.3")] + earlierUnlocks + [.state(.idle)])
        }
    }
}
