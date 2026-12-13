import SwiftUI

struct NotchSettingsSection: View {
	@Bindable var settings: Preferences
	@Environment(\.openWindow) private var openWindow
	@State private var sizeExpanded = false

	private var isOnEar: Bool {
		settings.panelShape == .attached && settings.glyphPlacement == .ear
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
		NotchAppearancePreview(settings: settings)

		SettingsSection(title: tr("Appearance", "外观"), info: styleFooter) {
			SettingRow(title: tr("Panel", "面板")) {
				Picker(tr("Panel", "面板"), selection: $settings.panelShape) {
					ForEach(Preferences.PanelShape.allCases, id: \.self) { shape in
						Text(shape.title).tag(shape)
					}
				}
				.pickerStyle(.segmented)
				.labelsHidden()
				.controlSize(.large)
				.frame(width: 330)
				.accessibilityLabel(tr("Panel", "面板"))
			}

				if settings.panelShape == .attached {
					RowDivider(inset: Theme.rowInset)
					SettingRow(title: tr("Face position", "面容位置")) {
						SettingsChoiceMenu(title: tr("Face position", "面容位置"),
							valueLabel: settings.glyphPlacement == .centred ? tr("In the panel", "面板内") : tr("Beside the camera", "相机旁"),
							selection: $settings.glyphPlacement) {
							ForEach(Preferences.GlyphPlacement.allCases, id: \.self) { placement in
								Text(placement == .centred ? tr("In the panel", "面板内") : tr("Beside the camera", "相机旁")).tag(placement)
							}
						}
					}
				}

				RowDivider(inset: Theme.rowInset)
				SettingRow(title: tr("Material", "材质")) {
					Picker(tr("Material", "材质"), selection: $settings.notchStyle) {
						ForEach(Preferences.NotchStyle.allCases, id: \.self) { style in
							Text(materialTitle(style)).tag(style)
						}
					}
					.pickerStyle(.segmented)
					.labelsHidden()
					.controlSize(.large)
					.frame(width: 330)
					.accessibilityLabel(tr("Material", "材质"))
				}
					if settings.notchStyle != .normal {
						RowDivider(inset: Theme.rowInset)
						NotchAdjustmentRow(
							title: tr("Transparency", "透明度"),
							value: $settings.notchTransparency,
							range: 0...1,
							step: 0.01,
							format: { "\(Int(($0 * 100).rounded()))%" })
					}
			}

		sizeControls

		unlockAnimationControls

		SettingsSection(title: tr("Expressions", "表情")) {
			SettingToggle(
				title: tr("Show captions", "显示字幕"),
				detail: tr("Shows movement guidance and status text under Gaze.", "在 Gaze 下方显示动作提示和状态文字。"),
				isOn: $settings.showNotchCaptions)
			RowDivider()
			SettingsNavigationRow(title: tr("Movement guide", "动作指南"), detail: tr("Preview the prompts with the camera off.", "在关闭相机的情况下预览提示。")) {
				AppActivation.bringToFront(userInitiated: true)
				openWindow(id: "movement-guide")
			}
		}
	}
		.onChange(of: settings.panelShape, initial: true) { _, shape in
			if shape != .attached && settings.glyphPlacement != .centred {
				settings.glyphPlacement = .centred
			}
		}
	}

	/// The mark the panel draws, rather than the panel itself.
	///
	/// Its own section rather than a row inside Appearance: the panel's shape, material and
	/// size are about the object, and this is about what plays inside it — and the colour
	/// only means anything once the animation is on, so it appears when it can be used.
	private var unlockAnimationControls: some View {
		SettingsSection(title: tr("Unlock animation", "解锁动画"), info: animationFooter) {
			SettingToggle(
				title: tr("Native unlock animation", "原生解锁动画"),
				detail: tr("The Face ID mark: scanning while Gaze looks, a tick when the Mac opens.", "Face ID 式标记：Gaze 注视时扫描，Mac 打开时显示对勾。"),
				symbol: "faceid",
				isOn: $settings.nativeUnlockAnimation)

			if settings.nativeUnlockAnimation {
				RowDivider(inset: Theme.rowInset)
				SettingRow(title: tr("Colour", "颜色")) {
					Picker(tr("Colour", "颜色"), selection: $settings.unlockAnimationColour) {
						ForEach(Preferences.UnlockAnimationColour.allCases, id: \.self) { colour in
							Text(colour.title).tag(colour)
						}
					}
					.pickerStyle(.segmented)
					.labelsHidden()
					.controlSize(.large)
					.frame(width: 330)
					.accessibilityLabel(tr("Colour", "颜色"))
				}
			}
		}
	}

	private var animationFooter: String {
		guard settings.nativeUnlockAnimation else {
			return tr("The animated head Gaze drew before, in place of the clips.",
				"以往 Gaze 绘制的动态头像，取代视频片段。")
		}
		return tr("Plays on the lock screen, and in the preview above.",
			"在锁定屏幕和上方预览中播放。")
	}

	private var sizeControls: some View {
		SettingsSection(title: tr("Size", "尺寸")) {
			DisclosureGroup(isExpanded: $sizeExpanded) {
				VStack(spacing: 0) {
					if !isOnEar {
						NotchAdjustmentRow(title: tr("Height", "高度"), value: $settings.notchHeightAdjust,
							range: -20...20, format: adjustmentLabel)
					}
					NotchAdjustmentRow(title: tr("Width", "宽度"), value: $settings.notchWidthAdjust,
						range: -40...40, format: adjustmentLabel)
					HStack(alignment: .firstTextBaseline, spacing: 16) {
						Text(tr("Adjust only if the panel doesn't fit your notch.", "仅在面板不适配你的刘海时调整。"))
							.font(Typography.detail)
							.foregroundStyle(Theme.secondaryLabel)
						Spacer(minLength: 0)
						Button(tr("Reset Size", "重置尺寸")) {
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
				Theme.disclosureLabel(tr("Fine-tune size", "微调尺寸"))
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
			return tr("The lock and face flank the camera, widening only to carry a message.",
				"锁和面容分列相机两侧，仅在显示消息时加宽。")
		}
		switch settings.notchStyle {
		case .normal:
			return tr("Solid black, blending into your Mac's camera housing.",
				"纯黑色，融入 Mac 的摄像头区域。")
		case .semiLiquidGlass:
			return tr("A dark panel with a softly blurred background.",
				"深色面板，背景柔化模糊。")
		case .liquidGlass:
			return tr("Native glass that responds to the background.",
				"原生玻璃材质，随背景而变化。")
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
		model.shape = settings.panelShape
		model.style = settings.notchStyle
		model.glyphPlacement = settings.panelShape != .attached ? .centred : settings.glyphPlacement
		model.usesNativeAnimation = settings.nativeUnlockAnimation
		model.animationColour = settings.unlockAnimationColour
		model.transparency = settings.notchTransparency
		model.showsCaptions = settings.showNotchCaptions
		model.phase = Self.previewPhase(for: settings.panelShape)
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
				.accessibilityLabel(tr("Notch appearance preview", "刘海外观预览"))
				.accessibilityValue(previewDescription)
			HStack {
				Text(tr("Appearance preview", "外观预览"))
					.font(Typography.detail)
				Spacer()
				Label(tr("Camera off", "相机已关闭"), systemImage: "video.slash")
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
			}
			.padding(.horizontal, Theme.rowInset)
			.padding(.vertical, 12)
		}
		.onChange(of: settings.panelShape) { _, _ in syncAppearance() }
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
		let appearance = model.glyphPlacement == .ear
			? tr("Mark on the ear", "标记位于耳朵旁")
			: model.style.title
		let animation = model.usesNativeAnimation
			? tr("Native unlock animation, \(model.animationColour.title)",
				"原生解锁动画，\(model.animationColour.title)")
			: tr("The drawn head", "绘制的头像")
		return tr("\(model.shape.title), \(appearance). \(animation). Simulated appearance; camera off.",
			"\(model.shape.title)，\(appearance)。\(animation)。模拟外观；相机已关闭。")
	}

	/// Always the dropped, scanning panel. At rest every shape is the same small bar by the
	/// notch, so a resting preview showed a lock and nothing about the shape being chosen.
	private static func previewPhase(for shape: Preferences.PanelShape) -> NotchCapsuleModel.Phase {
		.scanning
	}

	private func syncAppearance() {
		model.shape = settings.panelShape
		model.phase = Self.previewPhase(for: settings.panelShape)
		model.style = settings.notchStyle
		model.glyphPlacement = settings.panelShape != .attached ? .centred : settings.glyphPlacement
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
