//
//  GazeLiveActivity.swift
//  Gaze
//
//  The notch row while Gaze needs you at your Mac: the app App Lock is
//  holding, with its lock, then a check when you are let in; or the movement
//  Gaze asks for. Gone the moment it is over. The unlock check is a HUD of
//  its own (GazeUnlockHUD.swift).
//

import Combine
import DroppyKit
import SwiftUI

/// What the row shows, if anything.
enum GazeActivity: Equatable {
    case appLock(GazeLockedApp, opened: Bool)
    case movement(GazeMovement, app: GazeLockedApp?)

    var app: GazeLockedApp? {
        switch self {
        case .appLock(let app, _): app
        case .movement(_, let app): app
        }
    }
}

extension GazeDroplet {
    /// Nothing while the Mac is locked: Droppy draws nothing there, and Gaze
    /// draws its own.
    var activity: GazeActivity? {
        guard !isScreenLocked else { return nil }
        let app = showsAppLock ? lockedApp : nil
        if showsMovements, let movement {
            return .movement(movement, app: app)
        }
        if let app {
            return .appLock(app, opened: appLockJustOpened)
        }
        return nil
    }

    /// Publishes the row when what it says changes, and `nil` the moment it
    /// has nothing to say.
    func publishActivity() {
        guard let activity else {
            if activitySubject.value != nil { activitySubject.send(nil) }
            return
        }
        let title: String
        let width: CGFloat
        switch activity {
        case .appLock(let app, let opened):
            title = opened ? L("%@ is open", app.name) : L("%@ is locked", app.name)
            width = 84
        case .movement(let movement, let app):
            title = app.map { L("%@ is locked", $0.name) } ?? "Gaze"
            width = movement.shortTitle.count > 6 ? 116 : 92
        }
        let state = LiveActivityState(
            priority: .attention,
            kind: .custom,
            accessibilityTitle: title,
            accessibilityValue: { [weak self] in self?.activityValue ?? "" },
            joinsPersistentActivitySet: true,
            compactPresentation: CompactLiveActivityPresentationMetadata(
                id: "gaze",
                accessibilityLabel: title,
                accessibilityValue: "",
                preferredWidth: width
            ),
            expandedWidgetID: Self.widgetID
        )
        if rowContent != activity { rowContent = activity }
        if activitySubject.value != state { activitySubject.send(state) }
    }

    /// What the row reads now, for VoiceOver.
    var activityValue: String {
        switch activity {
        case .appLock(_, let opened): opened ? L("Unlocked") : L("Locked")
        case .movement(let movement, _): movement.sentence
        case nil: ""
        }
    }
}

extension GazeDroplet: LiveActivityProviding {
    public var liveActivityState: AnyPublisher<LiveActivityState?, Never> {
        activitySubject.eraseToAnyPublisher()
    }

    public func makeCompactLeading(context: CompactLiveActivityContext) -> AnyView {
        AnyView(GazeActivityLeading(droplet: self))
    }

    public func makeCompactTrailing(context: CompactLiveActivityContext) -> AnyView {
        AnyView(GazeActivityTrailing(droplet: self))
    }

    public func makeCompactLeading() -> AnyView {
        AnyView(GazeActivityLeading(droplet: self))
    }

    public func makeCompactTrailing() -> AnyView {
        AnyView(GazeActivityTrailing(droplet: self))
    }

    /// Beside one of Droppy's own activities: the locked app, or the mark.
    public func makeCompanionCompact(context: CompactLiveActivityContext) -> AnyView {
        AnyView(GazeActivityLeading(droplet: self, side: min(context.slotSize.width, context.slotSize.height) * 0.8))
    }

    /// Droppy mounts no card for a droplet's row: hovering it opens the shelf.
    public func makeExpanded(context: LiveActivityContext) -> AnyView {
        AnyView(EmptyView())
    }
}

/// The leading wing: the app App Lock is holding, else Gaze's mark.
struct GazeActivityLeading: View {
    @ObservedObject var droplet: GazeDroplet
    var side: CGFloat = DroppyLiveActivityMetrics.iconSize + 4

    var body: some View {
        Group {
            if let app = droplet.rowContent?.app, let icon = app.icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: side, height: side)
                    .accessibilityLabel(Text(verbatim: app.name))
            } else {
                GazeMarkGlyph(size: side - 2, color: AdaptiveColors.notchSurfacePrimaryText)
            }
        }
        .id(droplet.rowContent?.app?.bundleID ?? "mark")
        .transition(DroppyTransition.compactContent)
    }
}

/// The trailing wing: the lock, the check, or the movement asked for.
struct GazeActivityTrailing: View {
    @ObservedObject var droplet: GazeDroplet

    var body: some View {
        content
            .font(.system(size: DroppyLiveActivityMetrics.labelFontSize, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
            .transition(DroppyTransition.compactContent)
    }

    @ViewBuilder private var content: some View {
        switch droplet.rowContent {
        case .appLock(_, let opened):
            if opened {
                GazeWingLabel(symbol: "checkmark.circle.fill", title: L("Unlocked"), tint: GazeTint.green)
                    .id("opened")
            } else {
                GazeWingLabel(symbol: "lock.fill", title: L("Locked"), tint: nil)
                    .id("locked")
            }
        case .movement(let movement, _):
            GazeWingLabel(symbol: movement.symbol, title: movement.shortTitle, tint: nil)
                .id(movement.rawValue)
        case nil:
            EmptyView()
        }
    }
}

/// A glyph and a word, the way Droppy's own wings pair them.
struct GazeWingLabel: View {
    let symbol: String
    let title: String
    let tint: Color?

    var body: some View {
        HStack(spacing: DroppyLiveActivityMetrics.contentSpacing - 2) {
            Image(systemName: symbol)
                .font(.system(size: DroppyLiveActivityMetrics.iconSize - 1, weight: .semibold))
                .foregroundStyle(tint ?? AdaptiveColors.notchSurfacePrimaryText)
                .frame(width: DroppyLiveActivityMetrics.iconSize + 1, height: DroppyLiveActivityMetrics.iconSize + 1)
            Text(verbatim: title)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}
