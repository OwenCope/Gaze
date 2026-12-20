//
//  GazeStatus.swift
//  Gaze
//
//  Gaze's public status feed, as values. The feed is documented in Gaze's
//  repository (docs/status-notifications.md): distributed notifications named
//  `com.gazeunlock.Gaze.status.<event>`, plain strings and numbers only, and
//  nothing a person looking at the screen could not see. No names, faces,
//  scores or passwords ever arrive here, so none can leave.
//

import DroppyKit
import Foundation
import SwiftUI

/// A movement Gaze asks for while it checks a face.
public enum GazeMovement: String, Sendable, CaseIterable {
    case nod, turnLeft, turnRight, blink, openMouth, followLight

    /// The glyph Gaze's own prompt shows for it, so the notch and Gaze agree.
    var symbol: String {
        switch self {
        case .nod: "arrowshape.down.fill"
        case .turnLeft: "arrowshape.left.fill"
        case .turnRight: "arrowshape.right.fill"
        case .blink: "eye.fill"
        case .openMouth: "mouth.fill"
        case .followLight: "light.max"
        }
    }

    /// A word or two, for the notch wing.
    var shortTitle: String {
        switch self {
        case .nod: L("Nod")
        case .turnLeft: L("Turn left")
        case .turnRight: L("Turn right")
        case .blink: L("Blink")
        case .openMouth: L("Open mouth")
        case .followLight: L("Follow light")
        }
    }

    /// The whole request, for the shelf.
    var sentence: String {
        switch self {
        case .nod: L("Nod your head")
        case .turnLeft: L("Turn your head left")
        case .turnRight: L("Turn your head right")
        case .blink: L("Blink")
        case .openMouth: L("Open your mouth")
        case .followLight: L("Follow the light")
        }
    }
}

/// Why Gaze can't check a face right now. Codes only; the feed never sends
/// Gaze's own sentence.
public enum GazeUnavailableReason: String, Sendable, CaseIterable {
    case paused, lockedOut, passwordChanged, cameraNotResponding, recognitionUnavailable, passwordEntryFailed, other

    /// Reasons that last past the unlock that follows them. A pause at an
    /// untrusted place is still a pause once you are in; too many tries is
    /// not, because your password clears it.
    var outlastsUnlock: Bool {
        switch self {
        case .paused, .cameraNotResponding, .recognitionUnavailable: true
        default: false
        }
    }

    /// The readout on the shelf: Paused, Locked out or Unavailable.
    var headline: String {
        switch self {
        case .paused: L("Paused")
        case .lockedOut: L("Locked out")
        default: L("Unavailable")
        }
    }

    /// What it means, and what to do instead.
    var detail: String {
        switch self {
        case .paused: L("Use your password for now")
        case .lockedOut: L("Too many tries. Use your password")
        case .passwordChanged: L("Your password changed. Use it once to unlock")
        case .cameraNotResponding: L("The camera isn’t responding")
        case .recognitionUnavailable: L("Gaze can’t check faces right now")
        case .passwordEntryFailed: L("Couldn’t type your password")
        case .other: L("Gaze can’t check right now")
        }
    }

    /// The same, short enough for a widget in a row.
    var shortDetail: String {
        switch self {
        case .paused, .lockedOut: L("Use your password")
        case .passwordChanged: L("Use your new password once")
        case .cameraNotResponding: L("Camera not responding")
        case .recognitionUnavailable: L("Can’t check faces now")
        case .passwordEntryFailed: L("Type your password")
        case .other: L("Can’t check now")
        }
    }

    var symbol: String {
        self == .paused ? "pause.circle.fill" : "exclamationmark.triangle.fill"
    }

    var tint: Color {
        self == .paused ? Color(white: 0.62) : .yellow
    }
}

/// The `phase` of a `state` reply, with the extras that belong to it.
public enum GazePhase: Sendable, Equatable {
    case idle
    case locked
    case scanning
    case challenge(GazeMovement?)
    case recognised
    case notRecognised
    case spoofRejected
    case unavailable(GazeUnavailableReason)
    case appLocked(bundleID: String)
}

/// One thing the feed said. Unknown events and values are dropped where they
/// are read: the feed may grow within a version, and what this droplet does not
/// know it does not show.
public enum GazeEvent: Sendable, Equatable {
    case hello(appVersion: String?)
    case state(GazePhase)
    case screenLocked
    case screenUnlocked(byGaze: Bool?)
    case scanStarted
    case scanStopped
    case challenge(GazeMovement?)
    case recognised
    case notRecognised
    case spoofRejected
    case unavailable(GazeUnavailableReason)
    case appLockShown(bundleID: String)
    case appLockUnlocked(bundleID: String)
}

/// Whether the droplet can hear Gaze at all.
public enum GazeLink: Sendable, Equatable {
    /// Asked for the state and waiting for the reply.
    case checking
    /// No Gaze on this Mac.
    case notInstalled
    /// Gaze is installed but not running.
    case notRunning
    /// Gaze is running and did not answer: Share status with other apps is off.
    case notSharing
    /// The feed answered.
    case connected
}

/// Gaze's own blue, from its app icon.
enum GazeTint {
    static let blue = Color(red: 0.16, green: 0.52, blue: 1.0)
    static let green = Color(red: 0.2, green: 0.78, blue: 0.35)
}

/// A droplet's own word, in Droppy's language when the catalog has it.
func L(_ key: String) -> String {
    String(dropletLocalized: key)
}

/// A droplet's own sentence with one value in it, kept whole for translation.
func L(_ key: String, _ value: String) -> String {
    String(format: String(dropletLocalized: key), value)
}
