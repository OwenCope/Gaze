//
//  GazeWidget.swift
//  Gaze
//
//  Gaze at a glance on the shelf: whether it is on, paused, locked out or
//  unavailable, how many times it unlocked the Mac today and when it last
//  did. Alone on the shelf it has room for all of that; in a row, for the
//  state and one line.
//

import DroppyKit
import SwiftUI

extension GazeDroplet: ShelfWidgetCompositionProviding {
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        [
            ShelfWidgetDescriptor(
                id: ShelfWidgetID(Self.widgetID),
                title: "Gaze",
                systemImage: "faceid",
                layoutTraits: ShelfWidgetLayoutTraits(
                    // Content heights, the header row included; Droppy adds
                    // the insets for each placement.
                    single: ShelfWidgetModeSize(width: 400, height: .fitting(range: 150...200)),
                    split: ShelfWidgetModeSize(width: 210, height: .fitting(range: 84...120)),
                    header: .standard
                ),
                searchKeywords: ["face", "unlock", "face id", "app lock", "lock screen"]
            )
        ]
    }

    public func makeWidgetContent(_ id: ShelfWidgetID, layout: ShelfWidgetLayout) -> AnyView {
        AnyView(GazeWidget(droplet: self))
    }
}

/// What the readout says.
struct GazeReadout: Equatable {
    let headline: String
    let detail: String
    /// The detail, short enough for a widget in a row.
    var shortDetail: String? = nil
    let tint: Color
}

extension GazeDroplet {
    var readout: GazeReadout {
        if case .unavailable(let reason) = phase {
            return GazeReadout(headline: reason.headline, detail: reason.detail, shortDetail: reason.shortDetail, tint: reason.tint)
        }
        if let reason = carriedReason {
            return GazeReadout(headline: reason.headline, detail: reason.detail, shortDetail: reason.shortDetail, tint: reason.tint)
        }
        let detail: String = switch phase {
        case .idle, .locked: L("Ready to unlock")
        case .scanning: L("Looking for you")
        case .challenge(let movement): movement?.sentence ?? L("Looking for you")
        case .recognised: L("Recognised")
        case .notRecognised: L("Not recognised")
        case .spoofRejected: L("Face rejected")
        case .appLocked: lockedApp.map { L("%@ is locked", $0.name) } ?? L("An app is locked")
        case .unavailable: ""
        }
        return GazeReadout(headline: L("On"), detail: detail, tint: GazeTint.blue)
    }

    /// The readout when the droplet cannot hear Gaze, for a widget in a row.
    var linkReadout: GazeReadout {
        let grey = Color(white: 0.55)
        return switch link {
        case .connected, .checking: GazeReadout(headline: L("Checking"), detail: L("Asking Gaze"), tint: grey)
        case .notSharing: GazeReadout(headline: L("Not sharing"), detail: L("Turn it on in Gaze"), tint: grey)
        case .notRunning: GazeReadout(headline: L("Not running"), detail: L("Click to open Gaze"), tint: grey)
        case .notInstalled: GazeReadout(headline: L("Not installed"), detail: L("Click to get Gaze"), tint: grey)
        }
    }

    /// What a click on that readout does.
    func linkAction() {
        switch link {
        case .notInstalled: getGaze()
        case .notSharing, .notRunning: openGazeSettings(pane: GazeApp.sharingPane)
        case .connected, .checking: checkLink()
        }
    }

    var unlocksTodayText: String {
        let count = unlockTally.count(on: Date())
        return count.formatted()
    }

    var unlocksTodaySentence: String {
        let count = unlockTally.count(on: Date())
        return count == 1 ? L("1 unlock today") : L("%@ unlocks today", count.formatted())
    }

    /// The header's menu: Gaze's own Settings, a pane at a time, and this
    /// droplet's page. Nothing in it changes Gaze.
    var optionItems: [DropletLiquidMenuItem] {
        guard link != .notInstalled else {
            return [DropletLiquidMenuItem(title: L("Get Gaze"), systemImage: "arrow.down.circle") { [weak self] in self?.getGaze() }]
        }
        return [
            DropletLiquidMenuItem(title: L("Open Gaze settings"), systemImage: "gearshape") { [weak self] in
                self?.openGazeSettings(pane: GazeApp.sharingPane)
            },
            DropletLiquidMenuItem(title: L("Unlock settings"), systemImage: "faceid") { [weak self] in
                self?.openGazeSettings(pane: GazeApp.unlockPane)
            },
            DropletLiquidMenuItem(title: L("App Lock settings"), systemImage: "lock.app.dashed") { [weak self] in
                self?.openGazeSettings(pane: GazeApp.appLockPane)
            },
            DropletLiquidMenuItem(title: L("Notch settings"), systemImage: "slider.horizontal.3", beginsGroup: true) { [weak self] in
                self?.openDropletSettings()
            },
        ]
    }
}

struct GazeWidget: View {
    @ObservedObject var droplet: GazeDroplet

    var body: some View {
        DropletWidgetComposition {
            scaffold { GazeWidgetSolo(droplet: droplet) }
        } split: {
            scaffold { GazeWidgetPaired(droplet: droplet) }
        }
        // Gaze may have been switched off or quit since the shelf last
        // opened: ask again whenever it opens.
        .task { droplet.checkLink() }
    }

    private func scaffold<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ShelfWidgetScaffold("Gaze", systemImage: "faceid") {
            DropletOptionsButton(L("Gaze options")) { droplet.optionItems }
        } content: {
            content()
        }
    }
}

/// Alone on the shelf: the readout, then today's count and the last unlock.
private struct GazeWidgetSolo: View {
    @ObservedObject var droplet: GazeDroplet
    @Environment(\.dropletWidgetLayout) private var layout

    var body: some View {
        if droplet.link == .connected {
            let metrics = (layout?.metrics ?? DroppyWidgetMetrics.single)
            VStack(alignment: .leading, spacing: metrics.sectionSpacing) {
                GazeReadoutRow(readout: droplet.readout, markSize: metrics.figureTextSize + 8)
                VStack(alignment: .leading, spacing: metrics.rowSpacing) {
                    ShelfWidgetValueRow("Unlocks today", value: droplet.unlocksTodayText)
                    ShelfWidgetValueRow("Last unlock", value: droplet.lastUnlock?.text ?? L("Not yet"))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            GazeLinkState(droplet: droplet)
        }
    }
}

/// In a row: the readout and one line under it.
private struct GazeWidgetPaired: View {
    @ObservedObject var droplet: GazeDroplet
    @Environment(\.dropletWidgetLayout) private var layout

    var body: some View {
        let metrics = (layout?.metrics ?? DroppyWidgetMetrics.single)
        if droplet.link == .connected {
            let readout = droplet.readout
            let calm = readout.headline == L("On") && droplet.phase == .idle
            GazeReadoutRow(
                readout: GazeReadout(
                    headline: readout.headline,
                    detail: calm ? droplet.unlocksTodaySentence : (readout.shortDetail ?? readout.detail),
                    tint: readout.tint),
                markSize: metrics.figureTextSize + 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // No room for the empty-state card in a row: the same readout,
            // greyed, and a click does what the card's button would.
            Button(action: droplet.linkAction) {
                GazeReadoutRow(readout: droplet.linkReadout, markSize: metrics.figureTextSize + 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(droplet.linkReadout.detail)
        }
    }
}

/// Gaze's mark in the state's colour, the state, and what it means.
private struct GazeReadoutRow: View {
    let readout: GazeReadout
    let markSize: CGFloat
    @Environment(\.dropletWidgetLayout) private var layout

    var body: some View {
        let metrics = (layout?.metrics ?? DroppyWidgetMetrics.single)
        HStack(alignment: .center, spacing: metrics.controlSpacing + 4) {
            GazeMarkGlyph(size: markSize, color: readout.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: readout.headline)
                    .droppyWidgetText(.figure)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(verbatim: readout.detail)
                    .droppyWidgetText(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .id(readout.headline)
            .transition(DroppyTransition.compactContent)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What the widget says when it cannot hear Gaze, with the one thing to do.
private struct GazeLinkState: View {
    @ObservedObject var droplet: GazeDroplet

    var body: some View {
        switch droplet.link {
        case .connected, .checking:
            ShelfWidgetEmptyState("Checking Gaze", systemImage: "faceid")
        case .notSharing:
            ShelfWidgetEmptyState(
                "Turn on status sharing",
                systemImage: "faceid",
                message: "In Gaze, turn on Share status with other apps.",
                action: .init("Open Gaze settings", systemImage: "gearshape") {
                    droplet.openGazeSettings(pane: GazeApp.sharingPane)
                })
        case .notRunning:
            ShelfWidgetEmptyState(
                "Gaze isn’t running",
                systemImage: "faceid",
                message: "Open Gaze to see it here.",
                action: .init("Open Gaze", systemImage: "arrow.up.forward.app") {
                    droplet.openGazeSettings(pane: GazeApp.sharingPane)
                })
        case .notInstalled:
            ShelfWidgetEmptyState(
                "Gaze isn’t installed",
                systemImage: "faceid",
                message: "Gaze unlocks your Mac when it sees your face.",
                action: .init("Get Gaze", systemImage: "arrow.down.circle") {
                    droplet.getGaze()
                })
        }
    }
}
