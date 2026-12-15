import AppKit
import SwiftUI

struct NotchSettingsSection: View {
	@Bindable var settings: Preferences
	@Environment(\.openWindow) private var openWindow
	@State private var sizeExpanded = false

	private var screenHasNotch: Bool {
		NSScreen.main.map { NotchMetrics.hasNotch(on: $0) } ?? true
	}

	private var panelShape: Preferences.PanelShape {
		screenHasNotch ? .attached : .dynamicIsland
	}

	private var isOnEar: Bool {
		panelShape == .attached && !settings.minimalized && settings.glyphPlacement == .ear
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
		NotchAppearancePreview(settings: settings)

		SettingsSection(title: "Appearance", info: styleFooter) {
			SettingRow(title: "Panel",
				detail: screenHasNotch ? "Uses the notch on this screen." : "Shows a floating Dynamic Island on this screen.") {
				Text(screenHasNotch ? "Notch" : "Dynamic Island")
					.font(Typography.row)
					.foregroundStyle(Theme.secondaryLabel)
			}

				RowDivider(inset: Theme.rowInset)
				SettingToggle(title: "Minimalized",
					detail: screenHasNotch
						? "Uses the Dynamic Island capsule layout in the notch shape."
						: "Shows the compact Dynamic Island capsule.",
					isOn: $settings.minimalized)

				if panelShape == .attached && !settings.minimalized {
					RowDivider(inset: Theme.rowInset)
					SettingRow(title: "Face position") {
						SettingsChoiceMenu(title: "Face position",
							valueLabel: settings.glyphPlacement == .centred ? "In the panel" : "Beside the camera",
							selection: $settings.glyphPlacement) {
							ForEach(Preferences.GlyphPlacement.allCases, id: \.self) { placement in
								Text(placement == .centred ? "In the panel" : "Beside the camera").tag(placement)
							}
						}
					}
				}

				RowDivider(inset: Theme.rowInset)
				SettingRow(title: "Material") {
					Picker("Material", selection: $settings.notchStyle) {
						ForEach(Preferences.NotchStyle.allCases, id: \.self) { style in
							Text(materialTitle(style)).tag(style)
						}
					}
					.pickerStyle(.segmented)
					.labelsHidden()
					.controlSize(.large)
					.frame(width: 330)
					.accessibilityLabel("Material")
				}
					if settings.notchStyle != .normal {
						RowDivider(inset: Theme.rowInset)
						NotchAdjustmentRow(
							title: "Transparency",
							value: $settings.notchTransparency,
							range: 0...1,
							step: 0.01,
							format: { "\(Int(($0 * 100).rounded()))%" })
					}
			}

		sizeControls

		unlockAnimationControls

		SettingsSection(title: "Expressions") {
			SettingToggle(
				title: "Show captions",
				detail: "Shows movement guidance and status text under Gaze.",
				isOn: $settings.showNotchCaptions)
			RowDivider()
			SettingsNavigationRow(title: "Movement guide", detail: "Preview the prompts with the camera off.") {
				AppActivation.bringToFront(userInitiated: true)
				openWindow(id: "movement-guide")
			}
		}
			}
	}


	/// The mark the panel draws, rather than the panel itself.
	///
	/// Its own section rather than a row inside Appearance: the panel's shape, material and
	/// size are about the object, and this is about what plays inside it — and the colour
	/// only means anything once the animation is on, so it appears when it can be used.
	private var unlockAnimationControls: some View {
		SettingsSection(title: "Unlock animation", info: animationFooter) {
			SettingToggle(
				title: "Native unlock animation",
				detail: "The Face ID mark: scanning while Gaze looks, a tick when the Mac opens.",
				symbol: "faceid",
				isOn: $settings.nativeUnlockAnimation)

			if settings.nativeUnlockAnimation {
				RowDivider(inset: Theme.rowInset)
				SettingRow(title: "Colour") {
					Picker("Colour", selection: $settings.unlockAnimationColour) {
						ForEach(Preferences.UnlockAnimationColour.allCases, id: \.self) { colour in
							Text(colour.title).tag(colour)
						}
					}
					.pickerStyle(.segmented)
					.labelsHidden()
					.controlSize(.large)
					.frame(width: 330)
					.accessibilityLabel("Colour")
				}
			}
		}
	}

	private var animationFooter: String {
		guard settings.nativeUnlockAnimation else {
			return "The animated head Gaze drew before, in place of the clips."
		}
		return "Plays on the lock screen, and in the preview above."
	}

	private var sizeControls: some View {
		SettingsSection(title: "Size") {
			DisclosureGroup(isExpanded: $sizeExpanded) {
				VStack(spacing: 0) {
					if !isOnEar {
						NotchAdjustmentRow(title: "Height", value: $settings.notchHeightAdjust,
							range: -20...20, format: adjustmentLabel)
					}
					NotchAdjustmentRow(title: "Width", value: $settings.notchWidthAdjust,
						range: -40...40, format: adjustmentLabel)
					HStack(alignment: .firstTextBaseline, spacing: 16) {
						Text("Adjust only if the panel doesn't fit your notch.")
							.font(Typography.detail)
							.foregroundStyle(Theme.secondaryLabel)
						Spacer(minLength: 0)
						Button("Reset Size") {
							if !isOnEar { settings.notchHeightAdjust = 0 }
							settings.notchWidthAdjust = 0
						}
						.gazeButton(.standard, size: .large)
						.disabled(settings.notchWidthAdjust == 0 && (isOnEar || settings.notchHeightAdjust == 0))
					}
					.padding(.horizontal, Theme.rowInset)
					.padding(.top, 4)
					.padding(.bottom, 12)
				}
			} label: {
				Theme.disclosureLabel("Fine-tune size")
			}
			.settingsDisclosureRow()
		}
	}

	private func adjustmentLabel(_ value: Double) -> String {
		"\(value > 0 ? "+" : "")\(Int(value.rounded())) pt"
	}

	private func materialTitle(_ style: Preferences.NotchStyle) -> String {
		style.title
	}

	private var styleFooter: String {
		if isOnEar {
			return "The lock and face flank the camera, widening only to carry a message."
		}
		switch settings.notchStyle {
		case .normal:
			return "Solid black, blending into your Mac's camera housing."
		case .semiLiquidGlass:
			return "A dark panel with a softly blurred background."
		case .liquidGlass:
			return "Native glass that responds to the background."
		}
	}
}

private struct NotchAppearancePreview: View {
	let settings: Preferences
	@State private var model: NotchCapsuleModel
	@State private var wallpaper = DesktopWallpaper.shared

	init(settings: Preferences) {
		self.settings = settings
		let model = NotchCapsuleModel()
		let shape = Self.currentPanelShape(minimalized: settings.minimalized)
		model.shape = shape
		model.style = settings.notchStyle
		model.isMinimalized = shape == .attached && settings.minimalized
		model.glyphPlacement = shape == .attached && !settings.minimalized ? settings.glyphPlacement : .centred
		model.usesNativeAnimation = settings.nativeUnlockAnimation
		model.animationColour = settings.unlockAnimationColour
		model.transparency = settings.notchTransparency
		model.showsCaptions = settings.showNotchCaptions
		model.phase = Self.previewPhase(for: shape)
		model.isExpanded = true
		_model = State(initialValue: model)
	}

	var body: some View {
		VStack(spacing: 0) {
			NotchPreviewCanvas(model: model,
				widthAdjust: settings.notchWidthAdjust,
				heightAdjust: settings.notchHeightAdjust,
				wallpaper: wallpaper.image,
				background: Color(nsColor: .windowBackgroundColor))
				.frame(height: 252)
				.clipShape(.rect(cornerRadius: 12))
				.allowsHitTesting(false)
				.accessibilityElement(children: .ignore)
				.accessibilityLabel("Notch appearance preview")
				.accessibilityValue(previewDescription)
			HStack {
				Text("Appearance preview")
					.font(Typography.detail)
				Spacer()
				Label("Camera off", systemImage: "video.slash")
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
			}
			.padding(.horizontal, Theme.rowInset)
			.padding(.vertical, 12)
		}
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
			syncAppearance()
		}
		.onChange(of: settings.minimalized) { _, _ in syncAppearance() }
		.onChange(of: settings.notchStyle) { _, _ in syncAppearance() }
		.onChange(of: settings.glyphPlacement) { _, _ in syncAppearance() }
		.onChange(of: settings.notchTransparency) { _, _ in syncAppearance() }
		.onChange(of: settings.showNotchCaptions) { _, _ in syncAppearance() }
		.onChange(of: settings.nativeUnlockAnimation) { _, _ in syncAppearance() }
		.onChange(of: settings.unlockAnimationColour) { _, _ in syncAppearance() }
		.onAppear { syncAppearance(); model.isExpanded = true }
		.onDisappear { model.isExpanded = false }
	}

	private var previewDescription: String {
		let appearance = model.glyphPlacement == .ear ? "Mark on the ear" : model.style.title
		let animation = model.usesNativeAnimation
			? "Native unlock animation, \(model.animationColour.title)"
			: "The drawn head"
		return "\(model.shape.title), \(appearance). \(animation). Simulated appearance; camera off."
	}

	/// Always the dropped, scanning panel. At rest every shape is the same small bar by the
	/// notch, so a resting preview showed a lock and nothing about the shape being chosen.
	private static func previewPhase(for shape: Preferences.PanelShape) -> NotchCapsuleModel.Phase {
		.scanning
	}

	private static func currentPanelShape(minimalized: Bool) -> Preferences.PanelShape {
		NotchMetrics.panelShape(on: NSScreen.main, minimalized: minimalized)
	}

	private func syncAppearance() {
		let shape = Self.currentPanelShape(minimalized: settings.minimalized)
		model.shape = shape
		model.phase = Self.previewPhase(for: shape)
		model.style = settings.notchStyle
		model.isMinimalized = shape == .attached && settings.minimalized
		model.glyphPlacement = shape == .attached && !settings.minimalized ? settings.glyphPlacement : .centred
		model.usesNativeAnimation = settings.nativeUnlockAnimation
		model.animationColour = settings.unlockAnimationColour
		model.transparency = settings.notchTransparency
		model.showsCaptions = settings.showNotchCaptions
	}
}

private struct NotchAdjustmentRow: View {
	let title: String
	@Binding var value: Double
	let range: ClosedRange<Double>
	var step: Double = 1
	let format: (Double) -> String

	var body: some View {
		HStack(spacing: 16) {
			Text(title)
				.font(Typography.row)
				.frame(width: 104, alignment: .leading)
			Slider(value: Binding(get: { value }, set: { value = min(range.upperBound, max(range.lowerBound, ($0 / step).rounded() * step)) }), in: range, step: step)
				.controlSize(.small)
				.tint(Theme.label.opacity(0.85))
				.accessibilityLabel(title)
				.accessibilityValue(format(value))
			Text(format(value))
				.font(Typography.detail.monospacedDigit())
				.foregroundStyle(Theme.secondaryLabel)
				.frame(minWidth: 48, alignment: .trailing)
				.accessibilityHidden(true)
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 12)
	}
}
