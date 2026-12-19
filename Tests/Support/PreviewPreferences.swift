import Foundation

/// Test double for the app Preferences in preview renders. The Notch suite
/// compiles this instead of Sources/App/Preferences.swift, so every
/// Preferences read in the lock views needs a member here.
final class PreviewPrefs {
	var notchStyle: Preferences.NotchStyle = .normal
	var panelShape: Preferences.PanelShape = .attached
	var notchlessPanelShape: Preferences.PanelShape = .attached
	var displayPanelShapes: [String: String] = [:]
	func panelShape(forDisplay id: String) -> Preferences.PanelShape? { displayPanelShapes[id].flatMap(Preferences.PanelShape.init(rawValue:)) }
	var concentricCorners = true
	var glyphPlacement: Preferences.GlyphPlacement = .centred
	var nativeUnlockAnimation = false
	var unlockAnimationColour: Preferences.UnlockAnimationColour = .blue
	var notchTransparency = 0.0
	var notchTint = ""
	var notchTintStrength = 0.4
	var notchBlackReach = 0.5
	var showNotchCaptions = true
	var notchWidthAdjust = 0.0
	var notchHeightAdjust = 0.0
}

enum Preferences {
	static let shared = PreviewPrefs()
	enum NotchStyle: String, CaseIterable, Sendable {
		case normal, liquidGlass
		var title: String {
			switch self {
			case .normal: "Normal"
			case .liquidGlass: "Liquid Glass"
			}
		}
	}

	enum PanelShape: String, CaseIterable, Sendable {
		case notch, attached, island, dynamicIsland = "minimal"
		var title: String {
			switch self {
			case .notch: "Notch"
			case .attached: "Wide notch"
			case .island: "Floating"
			case .dynamicIsland: "Dynamic Island"
			}
		}
	}

	enum GlyphPlacement: String, CaseIterable, Sendable {
		case centred, ear
		var title: String { self == .centred ? "In the panel" : "On the ear" }
	}

	enum UnlockAnimationColour: String, CaseIterable, Sendable {
		case app
		case blue
		case green
		var title: String { rawValue }
		var clipName: String { self == .green ? "green" : "blue" }
	}
}
