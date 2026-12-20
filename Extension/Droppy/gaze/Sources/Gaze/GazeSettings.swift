//
//  GazeSettings.swift
//  Gaze
//
//  The droplet's page in Droppy's Settings: whether Gaze is sharing its
//  status, with the way to turn it on when it is not, and which moments
//  show in the notch. Droppy draws the page's header above it.
//

import DroppyKit
import SwiftUI

extension GazeDroplet: SettingsPaneProviding {
    public func makeSettingsPane(context: SettingsPaneContext) -> AnyView {
        AnyView(GazeSettings(droplet: self))
    }

    public var settingsSearchEntries: [SettingsSearchEntry] {
        [
            SettingsSearchEntry(title: L("Unlocked with Gaze"), keywords: ["unlock", "check", "face"]),
            SettingsSearchEntry(title: L("App Lock"), keywords: ["locked app", "lock"]),
            SettingsSearchEntry(title: L("Movement prompts"), keywords: ["nod", "blink", "turn", "challenge"]),
            SettingsSearchEntry(title: L("Share status with other apps"), keywords: ["gaze", "status", "feed"]),
        ]
    }
}

private struct GazeSettings: View {
    @ObservedObject var droplet: GazeDroplet

    var body: some View {
        DropletSettingsPane {
            DropletSettingsCard {
                switch droplet.link {
                case .connected:
                    DropletControlRow(title: L("Status")) {
                        DropletValuePill(text: droplet.readout.headline)
                    }
                    if let version = droplet.gazeVersion {
                        DropletControlRow(title: L("Gaze version")) {
                            DropletValuePill(text: version)
                        }
                    }
                    DropletControlRow(title: L("Gaze settings")) {
                        Button(L("Open")) { droplet.openGazeSettings() }
                    }
                case .checking:
                    DropletControlRow(title: L("Status")) {
                        DropletValuePill(text: L("Checking"))
                    }
                case .notSharing:
                    GazeSetupRow(
                        title: "Turn on status sharing in Gaze",
                        message: "In Gaze, turn on Share status with other apps. It sends only what is on screen: never your face, your name or a password.",
                        button: "Open Gaze settings"
                    ) { droplet.openGazeSettings(pane: GazeApp.sharingPane) }
                case .notRunning:
                    GazeSetupRow(
                        title: "Gaze isn’t running",
                        message: "Open Gaze, then turn on Share status with other apps if it is off.",
                        button: "Open Gaze"
                    ) { droplet.openGazeSettings(pane: GazeApp.sharingPane) }
                case .notInstalled:
                    GazeSetupRow(
                        title: "Gaze isn’t installed",
                        message: "Gaze unlocks your Mac when it sees your face. This droplet shows what it is doing.",
                        button: "Get Gaze"
                    ) { droplet.getGaze() }
                }
            }

            DropletSettingsSection {
                VStack(alignment: .leading, spacing: 2) {
                    settingsSectionHeader(LocalizedStringKey(L("In the notch")))
                    Text(L("Shown while you’re using your Mac."))
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
            } content: {
                DropletSettingsCard {
                    DropletToggleRow(
                        title: L("Unlocked with Gaze"),
                        subtitle: L("A green check for a moment after Gaze unlocks your Mac."),
                        isOn: $droplet.showsUnlockCheck
                    )
                    DropletToggleRow(
                        title: L("App Lock"),
                        subtitle: L("The app App Lock is holding, until Gaze lets you in."),
                        isOn: $droplet.showsAppLock
                    )
                    DropletToggleRow(
                        title: L("Movement prompts"),
                        subtitle: L("The movement Gaze asks for, like a nod or a blink."),
                        isOn: $droplet.showsMovements
                    )
                }
            }
        }
        .task { droplet.checkLink() }
    }
}

/// A title, a sentence on what to do, and the button that does it.
private struct GazeSetupRow: View {
    let title: String
    let message: String
    let button: String
    let action: () -> Void

    var body: some View {
        DropletStackedRow(title: L(title)) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L(message))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L(button), action: action)
                    .dropletSettingsButton(prominent: true)
            }
        }
    }
}
