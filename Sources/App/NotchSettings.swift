import SwiftUI

struct NotchSettingsSection: View {
	@Bindable var settings: Preferences
	@State private var sizeExpanded = false
	/// Which screens the thumbnails set: this Mac's own kind to start with.
	/// (The Device Preview tool can say this Mac has no notch, or that the window is on a
	/// second monitor; then it starts on screens without one.)
	@State private var notchless = !(NSScreen.main.map(NotchMetrics.isNotched) ?? true)
		|| [.flat, .neo, .studio].contains(MacTop<EmptyView>.model)

	/// The displays connected now, and the one whose panel is being set when there are two or more.
	@State private var displays = NotchMetrics.connectedDisplays
	@State private var display: String? = NSScreen.main.flatMap(NotchMetrics.displayID(of:))
	private var chosenDisplay: NotchMetrics.Display? {
		displays.count > 1 ? displays.first { $0.id == display } ?? displays.first : nil
	}

	/// Whether the preview shows a second monitor: the chosen display's kind, or Device Preview's.
	private var showsExternal: Bool {
		chosenDisplay.map { !$0.isBuiltIn } ?? DevicePreview.shared.showsExternalScreen
	}
	/// A Mac without a notch (the M1 Air, the 13-inch Pro, the Neo), real or previewed.
	private var macIsFlat: Bool {
		[MacLid.Family.airFlat, .proFlat, .neo].contains(MacLid.current?.family)
	}
	/// Screens without a notch: a second monitor, a Mac without one, or the switch's choice. Read
	/// as it changes, so Device Preview moves the preview at once.
	private var shownNotchless: Bool { showsExternal || macIsFlat || notchless }

	/// The shape being set: for the chosen display, or for screens with a notch, or without.
	private var shape: Preferences.PanelShape {
		if let id = chosenDisplay?.id, let picked = settings.panelShape(forDisplay: id) { return picked }
		return shownNotchless ? settings.notchlessPanelShape : settings.panelShape
	}

	private var isOnEar: Bool {
		shape == .attached && !notchless && settings.glyphPlacement == .ear
	}

	var body: some View {
		VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
		// Two or more displays: which one's panel these set, each remembered after it's unplugged.
		if displays.count > 1 {
			HStack {
				Spacer(minLength: 0)
				SettingsSegments(title: tr("Display", "显示器"), values: displays.map(\.id),
					selection: Binding(get: { chosenDisplay?.id ?? displays[0].id }, set: { id in
						withAnimation(.smooth) {
							display = id
							notchless = !(displays.first { $0.id == id }?.isNotched ?? true)
						}
					}),
					width: min(560, CGFloat(displays.count) * 170)) { id in
					displays.first { $0.id == id }?.name ?? ""
				}
				Spacer(minLength: 0)
			}
		}
		NotchAppearancePreview(settings: settings, notchless: shownNotchless, shapeOverride: shape,
			external: showsExternal)
			// A new preview when what it shows changes kind, so its frame and camera follow.
			.id("\(shownNotchless)|\(showsExternal)|\(DevicePreview.shared.model ?? "")")

		SettingsSection(title: tr("Notch panel", "刘海面板"), info: styleFooter) {
			PanelShapePicker(settings: settings, notchless: shownNotchless, display: chosenDisplay?.id, displayName: chosenDisplay?.name)
				.padding(14)
			// Under the shapes it sets, laid out as a row like Material's. With two displays the
			// switch above the preview says which one instead.
			if displays.count < 2 {
			RowDivider()
			SettingRow(title: tr("Screen", "屏幕"),
				detail: notchless ? tr("The shapes above are for screens without a notch", "上方的形状用于无刘海的屏幕")
					: tr("The shapes above are for screens with a notch", "上方的形状用于有刘海的屏幕")) {
				SettingsSegments(title: tr("Screen", "屏幕"), values: [false, true], selection: $notchless, width: 260) {
					$0 ? tr("Without a notch", "无刘海") : tr("With a notch", "有刘海")
				}
			}
			}

			if shape == .attached && !shownNotchless {
				RowDivider()
				SettingRow(title: tr("Face position", "面容位置")) {
					SettingsChoiceMenu(title: tr("Face position", "面容位置"),
						values: Array(Preferences.GlyphPlacement.allCases),
						selection: $settings.glyphPlacement,
						symbol: { $0 == .centred ? "rectangle.topthird.inset.filled" : "camera" }) {
						$0 == .centred ? tr("In the panel", "面板内") : tr("Beside the camera", "相机旁")
					}
				}
			}
			RowDivider()
			SettingToggle(
				title: tr("Show captions", "显示字幕"),
				detail: tr("What to do next, beside the mark", "在标记旁显示下一步操作"),
				isOn: $settings.showNotchCaptions)
			RowDivider()
			SettingRow(title: tr("Material", "材质"), detail: materialDetail) {
				SettingsSegments(title: tr("Material", "材质"), values: Array(Preferences.NotchStyle.allCases), selection: $settings.notchStyle, width: 240) { materialTitle($0) }
			}
			RowDivider()
			sizeControls
		}

		if settings.notchStyle == .liquidGlass {
			SettingsSection(title: tr("Glass", "玻璃")) { glassControls }
		}

		unlockAnimationControls
	}
		// A display plugged in or out: the switch lists what is connected now.
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
			displays = NotchMetrics.connectedDisplays
		}
		.onChange(of: settings.panelShape, initial: true) { _, shape in
			if shape != .attached && settings.glyphPlacement != .centred {
				settings.glyphPlacement = .centred
			}
		}
	}

	private static let tints = ["", "3B82F6", "8B5CF6", "EC4899", "F97316", "22C55E"]

	/// What the glass is made of: how clear it is, its colour, and where the black gives way.
	@ViewBuilder private var glassControls: some View {
		NotchAdjustmentRow(title: tr("Glass level", "玻璃程度"), value: $settings.notchTransparency,
			range: 0...1, step: 0.01, format: percent)
		if shape == .attached || shape == .notch {
			RowDivider()
			NotchAdjustmentRow(title: tr("Black from notch", "刘海黑色延伸"), value: $settings.notchBlackReach,
				range: 0...1, step: 0.01, format: percent)
		}
		RowDivider()
		SettingRow(title: tr("Tint", "色调"), detail: tr("A colour in the glass", "玻璃中的颜色")) {
			HStack(spacing: 9) {
				ForEach(Self.tints, id: \.self) { hex in tintDot(hex) }
				ColorPicker(tr("Custom tint", "自定义色调"), selection: Binding(
					get: { Color(notchHex: settings.notchTint) ?? .white },
					set: { settings.notchTint = $0.notchHex }), supportsOpacity: false)
					.labelsHidden()
			}
		}
		if !settings.notchTint.isEmpty {
			RowDivider()
			NotchAdjustmentRow(title: tr("Tint strength", "色调强度"), value: $settings.notchTintStrength,
				range: 0...1, step: 0.01, format: percent)
		}
		RowDivider()
		SettingRow(title: tr("Start over", "重新开始"), detail: tr("Back to the glass Gaze came with", "恢复 Gaze 自带的玻璃效果")) {
			Button(tr("Reset", "重置")) {
				settings.notchTransparency = 0.5
				settings.notchBlackReach = 0.5
				settings.notchTint = ""
				settings.notchTintStrength = 0.4
			}
			.gazeButton()
			.fixedSize()
		}
	}

	private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

	private func tintDot(_ hex: String) -> some View {
		let chosen = settings.notchTint == hex
		let name = [tr("None", "无"), tr("Blue", "蓝色"), tr("Purple", "紫色"), tr("Pink", "粉色"), tr("Orange", "橙色"), tr("Green", "绿色")][Self.tints.firstIndex(of: hex) ?? 0]
		return Button { settings.notchTint = hex } label: {
			Circle()
				.fill(Color(notchHex: hex) ?? Theme.surfaceRaised)
				.frame(width: 20, height: 20)
				.overlay {
					if hex.isEmpty { Image(systemName: "nosign").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondaryLabel) }
				}
				.padding(3)
				.overlay { Circle().strokeBorder(chosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 2) }
				.contentShape(Circle())
		}
		.buttonStyle(.plain)
		.help(name)
		.accessibilityLabel(name)
		.accessibilityAddTraits(chosen ? .isSelected : [])
	}

	/// The mark the panel draws, rather than the panel itself.
	///
	/// Its own section rather than a row inside Appearance: the panel's shape, material and
	/// size are about the object, and this is about what plays inside it — and the colour
	/// only means anything once the animation is on, so it appears when it can be used.
	private var unlockAnimationControls: some View {
		SettingsSection(title: tr("Unlock animation", "解锁动画"), info: animationFooter) {
			SettingRow(title: tr("Colour", "颜色"),
				detail: tr("The Face ID mark: scanning while Gaze looks, a tick when the Mac opens.", "Face ID 式标记：Gaze 注视时扫描，Mac 打开时显示对勾。")) {
				SettingsSegments(title: tr("Colour", "颜色"), values: Array(Preferences.UnlockAnimationColour.allCases), selection: $settings.unlockAnimationColour, width: 320) { $0.title }
			}
		}
	}

	private var animationFooter: String {
		tr("Plays on the lock screen, and in the preview above.", "在锁定屏幕和上方预览中播放。")
	}

	private var sizeControls: some View {
		Group {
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
		return shape.detail
	}

	private var materialDetail: String {
		switch settings.notchStyle {
		case .normal: tr("The same black as the camera housing", "与摄像头区域相同的黑色")
		case .liquidGlass: tr("Your wallpaper shows through", "透出你的墙纸")
		}
	}
}

/// The three panels, each drawn by the panel itself over this Mac's wallpaper, so a choice
/// looks like what it gives you. They hold still; the preview above them is the one that moves.
private struct PanelShapePicker: View {
	@Bindable var settings: Preferences
	var notchless = false
	/// The display being set, when there are two or more; its choice is kept for it by ID.
	var display: String? = nil
	var displayName: String? = nil
	@Environment(\.concentricCorners) private var concentric

	private var current: Preferences.PanelShape {
		if let display, let picked = settings.panelShape(forDisplay: display) { return notchless ? picked : picked.resolved }
		return notchless ? settings.notchlessPanelShape : settings.panelShape.resolved
	}

	var body: some View {
		HStack(spacing: 14) {
			ForEach(notchless ? Preferences.PanelShape.notchless : Preferences.PanelShape.available, id: \.self) { shape in
				let isSelected = current == shape
				Button {
					// For this display, kept after it is unplugged; and as the choice for screens of
					// its kind that have none of their own yet.
					if let display {
						settings.displayPanelShapes[display] = shape.rawValue
						if let displayName { settings.displayNames[display] = displayName }
					}
					if notchless { settings.notchlessPanelShapeChoice = shape } else { settings.panelShape = shape }
				} label: {
					VStack(spacing: 7) {
						PanelShapeThumbnail(shape: shape, settings: settings, notchless: notchless)
							.padding(4)
							.overlay {
								RoundedRectangle(cornerRadius: Theme.thumbnailRingRadius(concentric), style: .continuous)
									.strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 2.5)
							}
						Text(shape.title)
							.font(Typography.control.weight(isSelected ? .semibold : .regular))
							.foregroundStyle(isSelected ? Theme.label : Theme.secondaryLabel)
							.lineLimit(1)
							.minimumScaleFactor(0.85)
					}
					.frame(maxWidth: .infinity)
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.accessibilityLabel(shape.title)
				.accessibilityAddTraits(isSelected ? .isSelected : [])
			}
		}
	}
}

private struct PanelShapeThumbnail: View {
	let shape: Preferences.PanelShape
	let settings: Preferences
	var notchless = false
	@Environment(\.concentricCorners) private var concentric
	@State private var model = NotchCapsuleModel()
	@State private var wallpaper = DesktopWallpaper.shared

	/// Laid out at this size, then scaled to the card, so the panel keeps its real proportions.
	private static let size = CGSize(width: 372, height: 186)
	/// Floating's square is taller than the card's 186 points under a notch: laid out on a
	/// larger canvas of the same shape, it fits whole, with the same room round it.
	private var layoutSize: CGSize { shape == .island ? CGSize(width: 540, height: 270) : Self.size }

	var body: some View {
		GeometryReader { proxy in
			NotchPreviewCanvas(model: model, wallpaper: wallpaper.image,
				background: Color(nsColor: .windowBackgroundColor),
				screen: PanelScreenKind.canvasScreen(notchless: notchless))
				.frame(width: layoutSize.width, height: layoutSize.height)
				.scaleEffect(proxy.size.width / layoutSize.width, anchor: .topLeading)
		}
		.aspectRatio(Self.size.width / Self.size.height, contentMode: .fit)
		.clipShape(RoundedRectangle(cornerRadius: Theme.thumbnailRadius(concentric), style: .continuous))
		.allowsHitTesting(false)
		.accessibilityHidden(true)
		.onAppear(perform: sync)
		.onChange(of: [settings.notchTransparency, settings.notchTintStrength, settings.notchBlackReach]) { _, _ in sync() }
		.onChange(of: "\(settings.notchStyle)\(settings.notchTint)\(settings.nativeUnlockAnimation)\(settings.unlockAnimationColour)\(settings.showNotchCaptions)") { _, _ in sync() }
	}

	private func sync() {
		model.shape = shape
		model.style = settings.notchStyle
		model.glyphPlacement = .centred
		model.usesNativeAnimation = settings.nativeUnlockAnimation
		model.animationColour = settings.unlockAnimationColour
		model.transparency = settings.notchTransparency
		model.tint = settings.notchTint
		model.tintStrength = settings.notchTintStrength
		model.blackReach = settings.notchBlackReach
		model.showsCaptions = settings.showNotchCaptions
		model.phase = .scanning
		model.holdsStill = true
		model.isExpanded = true
	}
}

private struct NotchAppearancePreview: View {
	let settings: Preferences
	/// Shows a screen without a notch, with that screen's shape.
	let notchless: Bool
	/// The chosen display's own shape, when one is chosen.
	var shapeOverride: Preferences.PanelShape? = nil
	/// Whether the chosen display is a second monitor; nil when none is chosen.
	var external: Bool? = nil
	private var shape: Preferences.PanelShape {
		shapeOverride ?? (notchless ? settings.notchlessPanelShape : settings.panelShape)
	}
	@State private var model: NotchCapsuleModel
	@State private var wallpaper = DesktopWallpaper.shared

	init(settings: Preferences, notchless: Bool, shapeOverride: Preferences.PanelShape? = nil, external: Bool? = nil) {
		self.settings = settings
		self.notchless = notchless
		self.shapeOverride = shapeOverride
		self.external = external
		let chosen = shapeOverride ?? (notchless ? settings.notchlessPanelShape : settings.panelShape)
		let model = NotchCapsuleModel()
		model.shape = chosen
		model.style = settings.notchStyle
		model.glyphPlacement = chosen != .attached ? .centred : settings.glyphPlacement
		model.usesNativeAnimation = settings.nativeUnlockAnimation
		model.animationColour = settings.unlockAnimationColour
		model.transparency = settings.notchTransparency
		model.tint = settings.notchTint
		model.tintStrength = settings.notchTintStrength
		model.blackReach = settings.notchBlackReach
		model.showsCaptions = settings.showNotchCaptions
		model.phase = Self.previewPhase(for: chosen)
		model.isExpanded = true
		_model = State(initialValue: model)
	}

	/// The screen's frame over the preview: this Mac's own lid for a screen with a notch, the
	/// Studio Display for one without, and how much of it shows above the screen.
	private var frame: (image: NSImage, screenTop: CGFloat)? {
		if notchless {
			// A Mac without a notch, on its own screen: its own lid. Otherwise a second monitor.
			if !(external ?? DevicePreview.shared.showsExternalScreen), let own = MacTop<EmptyView>.flatLid { return own }
			return MacTop<EmptyView>.studioPhoto.map { ($0, MacTop<EmptyView>.studioScreenTop) }
		}
		return MacTop<EmptyView>.notchedLid
	}
	private var lidRim: CGFloat { frame?.screenTop ?? 0 }

	var body: some View {
		VStack(spacing: 0) {
			NotchPreviewCanvas(model: model,
				widthAdjust: settings.notchWidthAdjust,
				heightAdjust: settings.notchHeightAdjust,
				wallpaper: wallpaper.image,
				background: Color(nsColor: .windowBackgroundColor),
				screen: PanelScreenKind.canvasScreen(notchless: notchless))
				.frame(height: 252)
				// This Mac's own lid, from the photo of its model in its colour, over the drawn
				// notch: laid at real size, its screen's top edge on the preview's, with the
				// preview moved down by the bezel so the lid's edge, the bezel, the real notch
				// and the camera all show, as they do looking at the Mac.
				.padding(.top, lidRim)
				.background(.black)
				.overlay(alignment: .top) {
					if let lid = frame?.image {
						Image(nsImage: lid).resizable().interpolation(.high)
							.frame(width: MacTop<EmptyView>.size.width, height: MacTop<EmptyView>.size.height)
							.allowsHitTesting(false)
					}
				}
				.clipShape(.rect(cornerRadius: Theme.cornerRadius, style: .continuous))
				.allowsHitTesting(false)
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(tr("Notch appearance preview", "刘海外观预览"))
				.accessibilityValue(previewDescription)
		}
		.onChange(of: shape) { _, _ in syncAppearance() }
		.onChange(of: settings.notchStyle) { _, _ in syncAppearance() }
		.onChange(of: settings.glyphPlacement) { _, _ in syncAppearance() }
		.onChange(of: [settings.notchTransparency, settings.notchTintStrength, settings.notchBlackReach]) { _, _ in syncAppearance() }
		.onChange(of: settings.notchTint) { _, _ in syncAppearance() }
		.onChange(of: settings.showNotchCaptions) { _, _ in syncAppearance() }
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
		model.shape = shape
		model.phase = Self.previewPhase(for: shape)
		model.style = settings.notchStyle
		model.glyphPlacement = shape != .attached ? .centred : settings.glyphPlacement
		model.usesNativeAnimation = settings.nativeUnlockAnimation
		model.animationColour = settings.unlockAnimationColour
		model.transparency = settings.notchTransparency
		model.tint = settings.notchTint
		model.tintStrength = settings.notchTintStrength
		model.blackReach = settings.notchBlackReach
		model.showsCaptions = settings.showNotchCaptions
	}
}

struct NotchAdjustmentRow: View {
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

/// The screen the previews draw: this Mac's own when it is the kind being set, else a stand-in.
enum PanelScreenKind {
	@MainActor static var thisMacIsNotched: Bool { NSScreen.main.map(NotchMetrics.isNotched) ?? false }

	/// The camera the preview's screen is drawn round: this screen's own when it has one and no
	/// other Mac is being previewed; otherwise the shown Mac's (the PROLED's island, a notch),
	/// or a notch-wide one for a Mac without one.
	@MainActor static func canvasScreen(notchless: Bool) -> NotchMetrics.Cutout?? {
		if notchless { return .some(nil) }
		let notched = NSScreen.main.map(NotchMetrics.isNotched) ?? false
		if notched, DevicePreview.shared.model == nil { return nil }
		let shown: NotchMetrics.Cutout? = if MacLid.isProled {
			NotchMetrics.Cutout(size: CGSize(width: 59, height: 32), top: 8, isIsland: true)
		} else {
			switch MacLid.current?.family {
			case .pro: NotchMetrics.Cutout(size: CGSize(width: 185, height: 32.45))
			case .air, nil: NotchMetrics.Cutout(size: CGSize(width: 178.6, height: 32.45))
			// A Mac without a notch: none drawn.
			default: nil
			}
		}
		return .some(shown)
	}
}
