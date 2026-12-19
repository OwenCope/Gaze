import AVFoundation
import AppKit
import ApplicationServices
import CoreImage
import FinderSync
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
	/// The app's own look, at the foot of the pane.
	///
	/// Last on purpose: everything above it configures what Gaze *does*, and this
	/// configures what the window you are reading is made of. It is the one setting whose
	/// effect you can see the instant you change it, so it does not need to be found first.
	var appearanceSection: some View {
		SettingsSection(
			title: tr("Theme", "主题"),
			info: tr(
				"Applies to Settings and onboarding. The recognition test keeps a neutral camera surround. The notch panel has its own style below.",
				"适用于设置和引导流程。识别测试保留中性的相机取景边框。刘海面板的样式在下方单独设置。")
		) {
			ThemePreviewPicker(selection: $settings.appTheme)
				.padding(.horizontal, Theme.rowInset)
				.padding(.vertical, 16)
			RowDivider()
			SettingRow(title: tr("Colour", "颜色"), detail: tr("The sidebar, the window's rim and every control", "侧边栏、窗口边缘和所有控件")) {
				AppColourSwitcher(selection: $settings.appColour)
			}
			// Only with a colour picked: following the Mac there is nothing to wash in.
			if !settings.appColour.isEmpty {
				RowDivider()
				HStack(spacing: 16) {
					VStack(alignment: .leading, spacing: 2) {
						Text(tr("Sidebar tint", "侧边栏色调")).font(Typography.row).foregroundStyle(Theme.label)
						Text(tr("How much of the colour shows in the glass", "颜色在玻璃中显示的程度"))
							.font(Typography.detail).foregroundStyle(Theme.secondaryLabel)
					}
					Spacer(minLength: 12)
					Slider(value: $settings.appColourStrength, in: 0...0.6)
						.controlSize(.small)
						.frame(width: 180)
						.accessibilityLabel(tr("Sidebar tint", "侧边栏色调"))
						.accessibilityValue("\(Int((settings.appColourStrength / 0.6 * 100).rounded()))%")
					Text("\(Int((settings.appColourStrength / 0.6 * 100).rounded()))%")
						.font(Typography.detail.monospacedDigit())
						.foregroundStyle(Theme.secondaryLabel)
						.frame(minWidth: 36, alignment: .trailing)
						.accessibilityHidden(true)
				}
				.padding(.horizontal, Theme.rowInset)
				.padding(.vertical, 12)
				.transition(.opacity)
			}
			RowDivider()
			// Changed in an animation, so every corner in the window eases to its new curve.
			SettingToggle(title: tr("Concentric corners", "同心圆角"),
				detail: tr("Panels and selections follow the window's curve", "面板和选中项随窗口弧度"),
				isOn: Binding(get: { settings.concentricCorners },
					// Every corner eases together, over the same half second as the window's own.
					set: { on in withAnimation(.timingCurve(0.65, 0, 0.35, 1, duration: WindowCorners.Host.easeDuration)) { settings.concentricCorners = on } }))
		}
	}

	// MARK: - Updates
}

/// The app's colours, as the Mac's accent colour switcher offers them, and a colour of your own.
enum AppColour {
	struct Swatch: Identifiable {
		let id: String
		let name: String
		let color: Color
	}

	static let swatches: [Swatch] = [
		Swatch(id: "blue", name: tr("Blue", "蓝色"), color: Color(nsColor: .systemBlue)),
		Swatch(id: "purple", name: tr("Purple", "紫色"), color: Color(nsColor: .systemPurple)),
		Swatch(id: "pink", name: tr("Pink", "粉色"), color: Color(nsColor: .systemPink)),
		Swatch(id: "red", name: tr("Red", "红色"), color: Color(nsColor: .systemRed)),
		Swatch(id: "orange", name: tr("Orange", "橙色"), color: Color(nsColor: .systemOrange)),
		Swatch(id: "yellow", name: tr("Yellow", "黄色"), color: Color(nsColor: .systemYellow)),
		Swatch(id: "green", name: tr("Green", "绿色"), color: Color(nsColor: .systemGreen)),
		Swatch(id: "graphite", name: tr("Graphite", "石墨色"), color: Color(nsColor: .systemGray)),
	]

	/// The swatch that follows the desktop picture's colour, as the welcome window does.
	static let auto = "auto"

	/// Nil follows the Mac. "auto" is the desktop picture's colour, made lively enough to be an
	/// accent, and changes with the picture.
	@MainActor static func color(for value: String) -> Color? {
		if value.isEmpty { return nil }
		if value == auto { return WallpaperTint.flood(of: DesktopWallpaper.shared.image).top }
		if let swatch = swatches.first(where: { $0.id == value }) { return swatch.color }
		return Color(notchHex: value)
	}

	/// The colour as words and controls wear it: deep enough to read.
	///
	/// "Auto" is always a bright colour, made to tint glass, and as text on a white page it came
	/// out near 2:1; under a white label it was no better. The glass keeps the bright colour, and
	/// everything that has to be read takes this one: the same hue, its brightness moved only as
	/// far as it must. In Light Mode it is no lighter than the Mac's own blue, which is as
	/// readable on white as Apple makes its accent. In Dark Mode a bright colour already reads on
	/// the dark page, so only a deep one is lifted, to the Mac's own blue there.
	static func readable(_ colour: Color, dark: Bool) -> Color {
		guard let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) else { return colour }
		var resolved: NSColor?
		appearance.performAsCurrentDrawingAppearance { resolved = NSColor(colour).usingColorSpace(.sRGB) }
		guard let rgb = resolved else { return colour }
		var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
		rgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
		let band: ClosedRange<Double> = dark ? 0.22...1 : 0...0.215
		func luminance(_ b: CGFloat, _ s: CGFloat) -> Double {
			guard let made = NSColor(hue: h, saturation: s, brightness: b, alpha: 1).usingColorSpace(.sRGB) else { return 0 }
			func linear(_ v: CGFloat) -> Double {
				let v = Double(v)
				return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
			}
			return 0.2126 * linear(made.redComponent) + 0.7152 * linear(made.greenComponent) + 0.0722 * linear(made.blueComponent)
		}
		var brightness = b, saturation = s
		let now = luminance(b, s)
		if now > band.upperBound {
			// Deeper, and a little richer the deeper it goes: a yellow only darkened turned olive,
			// where one with more colour in it reads as gold. The hue stays.
			func richer(_ to: CGFloat) -> CGFloat { min(1, s + (b - to) * 0.8) }
			var low: CGFloat = 0, high = b
			for _ in 0..<24 { let mid = (low + high) / 2; if luminance(mid, richer(mid)) > band.upperBound { high = mid } else { low = mid } }
			brightness = low
			saturation = richer(low)
		} else if now < band.lowerBound {
			// Lighter: brightness first, then a little less colour if full brightness isn't enough.
			if luminance(1, s) >= band.lowerBound {
				var low = b, high: CGFloat = 1
				for _ in 0..<24 { let mid = (low + high) / 2; if luminance(mid, s) < band.lowerBound { low = mid } else { high = mid } }
				brightness = high
			} else {
				brightness = 1
				var low: CGFloat = 0, high = s
				for _ in 0..<24 { let mid = (low + high) / 2; if luminance(1, mid) < band.lowerBound { high = mid } else { low = mid } }
				saturation = low
			}
		} else {
			return colour
		}
		return Color(nsColor: NSColor(hue: h, saturation: saturation, brightness: brightness, alpha: a))
	}

	static func hex(_ color: NSColor) -> String {
		guard let rgb = color.usingColorSpace(.sRGB) else { return "" }
		return String(format: "%02X%02X%02X", Int(rgb.redComponent * 255), Int(rgb.greenComponent * 255), Int(rgb.blueComponent * 255))
	}
}

/// The app's colour applied: the accent of every control, and a light wash through the
/// window's glass. The page itself stays white or black, so text keeps its contrast.
struct AppColourWash: ViewModifier {
	let colour: Color?
	/// 0 to 0.6, as Appearance's Sidebar tint sets it.
	var strength: Double = 0.18
	@Environment(\.colorScheme) private var colorScheme

	func body(content: Content) -> some View {
		if let colour {
			// Controls and coloured words in the shade that reads; the glass in the colour itself.
			let readable = AppColour.readable(colour, dark: colorScheme == .dark)
			content
				.tint(readable)
				.accentColor(readable)
				.background {
					colour.opacity(min(0.6, max(0, strength)))
						.ignoresSafeArea()
						.allowsHitTesting(false)
				}
		} else {
			content
		}
	}
}

/// Round swatches in a row, as the Mac's own accent colour picker has them: the Mac's colour
/// first, then the colours, then one of your own from the colour panel.
struct AppColourSwitcher: View {
	@Binding var selection: String
	@State private var panel = ColourPanelBridge()

	var body: some View {
		HStack(spacing: 7) {
			swatch(id: "", name: tr("Follow the Mac", "跟随 Mac"),
				fill: AnyShapeStyle(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .pink, .red], center: .center)))
			// Auto: your desktop picture's colour, in its two shades, so it reads apart from the
			// flat swatches without a symbol in the way of the chosen dot.
			let flood = WallpaperTint.flood(of: DesktopWallpaper.shared.image)
			swatch(id: AppColour.auto, name: tr("Auto, from your wallpaper", "自动，取自墙纸"),
				fill: AnyShapeStyle(LinearGradient(colors: [flood.top, flood.foot], startPoint: .topLeading, endPoint: .bottomTrailing)))
			ForEach(AppColour.swatches) { swatch(id: $0.id, name: $0.name, fill: AnyShapeStyle($0.color)) }
			let custom = AppColour.swatches.contains { $0.id == selection } || selection.isEmpty || selection == AppColour.auto
				? nil : AppColour.color(for: selection)
			Button {
				panel.open(current: custom) { selection = AppColour.hex($0) }
			} label: {
				ZStack {
					Circle().fill(custom.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.quaternary))
					Image(systemName: "eyedropper")
						.font(.system(size: 9, weight: .bold))
						.foregroundStyle(custom == nil ? Theme.secondaryLabel : .white)
				}
				.frame(width: 18, height: 18)
				.overlay(ring(selected: custom != nil))
			}
			.buttonStyle(.plain)
			.help(tr("A colour of your own", "自定颜色"))
			.accessibilityLabel(tr("Custom colour", "自定颜色"))
		}
	}

	private func swatch(id: String, name: String, fill: AnyShapeStyle) -> some View {
		Button { selection = id } label: {
			Circle()
				.fill(fill)
				.frame(width: 18, height: 18)
				.overlay {
					if selection == id { Circle().fill(.white).frame(width: 6, height: 6) }
				}
				.overlay(ring(selected: selection == id))
		}
		.buttonStyle(.plain)
		.help(name)
		.accessibilityLabel(name)
		.accessibilityAddTraits(selection == id ? .isSelected : [])
	}

	private func ring(selected: Bool) -> some View {
		Circle()
			.strokeBorder(Color.primary.opacity(selected ? 0.35 : 0.12), lineWidth: selected ? 1.5 : 0.5)
			.padding(selected ? -3 : 0)
	}
}

/// Opens the Mac's colour panel and reports the colour picked in it.
@MainActor final class ColourPanelBridge: NSObject {
	private var picked: ((NSColor) -> Void)?

	func open(current: Color?, picked: @escaping (NSColor) -> Void) {
		self.picked = picked
		let panel = NSColorPanel.shared
		panel.showsAlpha = false
		if let current { panel.color = NSColor(current) }
		panel.setTarget(self)
		panel.setAction(#selector(changed(_:)))
		panel.orderFront(nil)
	}

	@objc private func changed(_ sender: NSColorPanel) { picked?(sender.color) }
}
