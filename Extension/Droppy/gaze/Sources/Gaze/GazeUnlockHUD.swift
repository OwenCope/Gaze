//
//  GazeUnlockHUD.swift
//  Gaze
//
//  The moment after Gaze unlocks the Mac: Gaze's mark in one wing, a green
//  check and "Unlocked" in the other, for two seconds. A strip, like Droppy's
//  own Caps Lock HUD, laid out by Droppy around the camera.
//

import DroppyKit
import SwiftUI

enum GazeUnlockHUD {
    static let id = "unlocked"

    @MainActor
    static func request() -> DropletHUDRequest {
        DropletHUDRequest(
            id: id,
            duration: 2.2,
            priority: .normal,
            accessibilityLabel: L("Unlocked with Gaze")
        ) {
            GazeMarkGlyph(size: DroppyLiveActivityMetrics.iconSize + 2, color: AdaptiveColors.notchSurfacePrimaryText)
        } trailing: {
            GazeWingLabel(symbol: "checkmark.circle.fill", title: L("Unlocked"), tint: GazeTint.green)
                .font(.system(size: DroppyLiveActivityMetrics.labelFontSize, weight: .semibold))
                .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
        }
    }
}

extension GazeDroplet: HUDPresenting {}
