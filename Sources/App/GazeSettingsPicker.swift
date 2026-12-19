import AppKit
import CoreImage
import SwiftUI

/// The icon style chosen in System Settings › Appearance, so the sidebar's icons match the Dock's.
///
/// macOS has no public way to ask. The choice is a plain global preference, read here and
/// nothing more: if it is missing or says something new, the icons look the way they ship.
@Observable @MainActor final class DockIconStyle {
	static let shared = DockIconStyle()

	enum Look: Equatable {
		case light, dark, clearLight, clearDark
		case tintedLight(Color), tintedDark(Color)

		/// The artwork this look starts from. A tint is laid over the clear one.
		var file: String {
			switch self {
			// Tinted starts from the solid art, whose tile and mark are clearly apart.
			case .light: "default"
			case .dark: "dark"
			// Icon Composer's own tinted renderings: in Dark Mode a neutral tile with the glass mark
			// tinted; in Light Mode the tile in the colour with a white mark, as macOS draws it.
			// (The dark one on a light sidebar looked washed out.)
			// Both modes take the light one: the dark render's tile came out a dim, muddy colour.
			case .tintedDark, .tintedLight: "tinted-light"
			case .clearLight: "clear-light"
			case .clearDark: "clear-dark"
			}
		}
	}

	private(set) var theme = ""
	private(set) var tint = Color.accentColor
	/// Gaze's own colour, when one is picked in Appearance (not the sidebar's wash of it).
	/// The icons then wear it, tinted, whatever the Dock does; with none picked they follow
	/// the Dock's style and its tint.
	/// Read each time an icon is drawn, so the views drawing it follow the colour as it changes.
	@ObservationIgnored var appTintSource: (@MainActor () -> Color?)?
	@ObservationIgnored private var styled: [String: NSImage] = [:]
	@ObservationIgnored private var styledTint = ""
	@ObservationIgnored private var observers: [NSObjectProtocol] = []

	init(defaults: UserDefaults = .standard) {
		refresh(defaults)
		for (center, name) in [
			(NotificationCenter.default, NSApplication.didBecomeActiveNotification),
			(NSWorkspace.shared.notificationCenter, Notification.Name("NSWorkspaceIconAppearanceConfigurationDidChangeNotification")),
		] {
			observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated { self?.refresh(.standard) }
			})
		}
	}

	func refresh(_ defaults: UserDefaults) {
		let theme = defaults.string(forKey: "AppleIconAppearanceTheme") ?? ""
		let tint = Self.tint(named: defaults.string(forKey: "AppleIconAppearanceTintColor"),
			custom: defaults.string(forKey: "AppleIconAppearanceCustomTintColor"))
		if theme != self.theme { self.theme = theme }
		if tint != self.tint { self.tint = tint }
	}

	/// `dark` is the window's own appearance, which an Automatic style follows.
	func look(dark: Bool) -> Look {
		if let appTint = appTintSource?() {
			let dark = theme.hasSuffix("Dark") || (dark && !theme.hasSuffix("Light"))
			return dark ? .tintedDark(appTint) : .tintedLight(appTint)
		}
		return Self.look(theme: theme, tint: tint, dark: dark)
	}

	/// Another app's icon in the tinted look, as macOS draws the Dock's: its light and shade
	/// kept, its own colours given up for the tint. Every other look leaves it as it is. Made
	/// once per icon and look with Core Image, so App Lock's ring and tiles can all wear it.
	func styled(_ icon: NSImage, dark: Bool) -> NSImage {
		let tint: Color
		switch look(dark: dark) {
		case .tintedDark(let colour), .tintedLight(let colour): tint = colour
		default: return icon
		}
		guard let rgb = NSColor(tint).usingColorSpace(.sRGB) else { return icon }
		// One colour's icons kept at a time: dragging through colours would otherwise pile them up.
		let tintKey = "\(rgb.redComponent)-\(rgb.greenComponent)-\(rgb.blueComponent)"
		if tintKey != styledTint { styled.removeAll(); styledTint = tintKey }
		let key = "\(ObjectIdentifier(icon).hashValue)-\(dark)"
		if let made = styled[key] { return made }
		var rect = NSRect(origin: .zero, size: NSSize(width: 256, height: 256))
		guard let cg = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return icon }
		let original = CIImage(cgImage: cg)
		// Only the colour changes: hue and saturation from the tint, every bit of light and
		// shade from the icon itself, so its glass keeps its highlights, depth and edges.
		// Repainting it in two flat colours lost all of that.
		let colour = CIImage(color: CIColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent))
			.cropped(to: original.extent)
		let toned = colour.applyingFilter("CIColorBlendMode", parameters: [kCIInputBackgroundImageKey: original])
		let shaped = toned.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: original])
		guard let made = Self.context.createCGImage(shaped, from: original.extent) else { return icon }
		let image = NSImage(cgImage: made, size: icon.size)
		styled[key] = image
		return image
	}
	/// Icon Composer rendered Gaze's own tinted icons at this hue (`ictool --rendition TintedDark
	/// --tint-color 0`); their glass is turned from it to the tint's.
	private static let renderedHue: CGFloat = 0.021
	private static let renderedSaturation: CGFloat = 0.8

	/// One of Gaze's own icons in macOS's real tinted look, turned to the tint: the tile stays
	/// neutral and the glass mark keeps every highlight and edge, only its hue changing.
	func hueTurned(_ icon: NSImage, dark: Bool) -> NSImage {
		let tint: Color
		switch look(dark: dark) {
		case .tintedDark(let colour), .tintedLight(let colour): tint = colour
		default: return icon
		}
		guard let rgb = NSColor(tint).usingColorSpace(.sRGB) else { return icon }
		let tintKey = "\(rgb.redComponent)-\(rgb.greenComponent)-\(rgb.blueComponent)"
		if tintKey != styledTint { styled.removeAll(); styledTint = tintKey }
		let key = "turn-\(ObjectIdentifier(icon).hashValue)"
		if let made = styled[key] { return made }
		var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
		rgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
		var rect = NSRect(origin: .zero, size: NSSize(width: 256, height: 256))
		guard let cg = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return icon }
		let original = CIImage(cgImage: cg)
		let turned = original
			.applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: (h - Self.renderedHue) * 2 * .pi])
			.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: min(1.3, s / Self.renderedSaturation)])
		guard let made = Self.context.createCGImage(turned, from: original.extent) else { return icon }
		let image = NSImage(cgImage: made, size: icon.size)
		styled[key] = image
		return image
	}

	/// Works on the icons' own sRGB values, as the thresholds and the tone curve above are
	/// written for: in Core Image's linear light, a mid-green tile read as dark.
	@ObservationIgnored private static let context = CIContext(options: [.workingColorSpace: NSNull()])


	static func look(theme: String, tint: Color, dark: Bool) -> Look {
		let dark = theme.hasSuffix("Dark") || (dark && !theme.hasSuffix("Light"))
		if theme.hasPrefix("Clear") { return dark ? .clearDark : .clearLight }
		if theme.hasPrefix("Tinted") { return dark ? .tintedDark(tint) : .tintedLight(tint) }
		return dark ? .dark : .light
	}

	static func tint(named name: String?, custom: String?) -> Color {
		switch name?.lowercased() {
		case "red": return .red
		case "orange": return .orange
		case "yellow": return .yellow
		case "green": return .green
		case "blue": return .blue
		case "purple": return .purple
		case "pink": return .pink
		case "graphite", "gray": return .gray
		case "other":
			let parts = (custom ?? "").split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
			guard parts.count >= 3 else { return .accentColor }
			return Color(.sRGB, red: parts[0], green: parts[1], blue: parts[2])
		default: return .accentColor
		}
	}
}

/// One pane's icon, in whichever style the Dock is wearing.
struct PaneArtwork: View {
	let pane: SettingsPane
	let dark: Bool
	/// 22 in the sidebar; larger where a page shows its own icon.
	var side: CGFloat = 22

	private static let images: [String: NSImage] = {
		var images: [String: NSImage] = [:]
		for pane in SettingsPane.sidebarGroups.joined() {
			for look in ["default", "dark", "clear-light", "clear-dark", "tinted", "tinted-light"] {
				let name = "settings-\(pane.rawValue)-\(look)"
				if let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Art") {
					images[name] = NSImage(contentsOf: url)
				}
			}
		}
		return images
	}()

	private var look: DockIconStyle.Look { DockIconStyle.shared.look(dark: dark) }

	/// The pane's art in this look; a tinted look with no tinted render (Autofill has no Icon
	/// Composer source) starts from the dark art instead.
	var artwork: NSImage? { Self.images["settings-\(pane.rawValue)-\(look.file)"] ?? (isTinted ? Self.images["settings-\(pane.rawValue)-dark"] : nil) }
	private var isTinted: Bool {
		switch look { case .tintedDark, .tintedLight: true; default: false }
	}
	private var hasTintedRender: Bool { Self.images["settings-\(pane.rawValue)-\(look.file)"] != nil }

	var body: some View {
		Group {
			if let artwork {
				let image = Image(nsImage: artwork).resizable().interpolation(.high)
				switch look {
				// A dark tile with the mark lit in the colour (in Light Mode, a tile of the colour
				// with a white mark), made the way App Lock's apps are, so every icon agrees.
				case .tintedDark, .tintedLight:
					Image(nsImage: hasTintedRender ? DockIconStyle.shared.hueTurned(artwork, dark: dark)
						: DockIconStyle.shared.styled(artwork, dark: dark)).resizable().interpolation(.high)
				default: image
				}
			} else {
				Image(systemName: pane.symbol)
			}
		}
		.frame(width: side, height: side)
		// A touch rounder than the art's own corner, and continuous, so it reads as a soft tile
		// at this size rather than a square with its corners nicked off.
		.clipShape(RoundedRectangle(cornerRadius: side * 6.4 / 22, style: .continuous))
		// A white tile on pale glass needs a little lift to have an edge at all, but a soft one:
		// a one-point shadow drew a hard dark outline round every tile.
		.shadow(color: .black.opacity(dark ? 0 : 0.09), radius: 2, y: 1)
		.accessibilityHidden(true)
	}
}

/// The settings sidebar: search, the panes in groups, and About at the foot.
///
/// Each row lights its own soft highlight, a few points apart so the pointer's and the
/// selection's never touch. Rows are buttons; the arrow keys walk them.
struct GazeSettingsPicker: View {
	@Binding var selection: SettingsPane
	@Binding var search: String
	var submit: () -> Void = {}

	@FocusState private var listFocused: Bool
	/// True while ⌘ alone is held: each row then shows its shortcut.
	@State private var commandHeld = false
	@State private var flagsMonitor: Any?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.colorSchemeContrast) private var contrast

	var selectedPane: Binding<SettingsPane?> {
		Binding {
			search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? selection.sidebarPane : nil
		} set: { pane in
			guard let pane else { return }
			search = ""
			selection = pane
		}
	}

	var body: some View {
		VStack(spacing: 0) {
			SidebarSearchField(text: $search, submit: submit)
				// The same distance below the toolbar's buttons wherever the titlebar is lowered to.
				.padding(.top, 56 + TitlebarDrop.settings)
				.padding(.bottom, 14)

			VStack(spacing: 0) {
				ForEach(Array(SettingsPane.sidebarGroups.enumerated()), id: \.offset) { index, group in
					if index == SettingsPane.sidebarGroups.count - 1 {
						Spacer(minLength: 14)
					} else if index > 0 {
						Color.clear.frame(height: 14)
					}
					VStack(spacing: 3) { ForEach(group) { row($0) } }
				}
			}
			.focusable()
			.focusEffectDisabled()
			.focused($listFocused)
			.onMoveCommand(perform: move)
			.accessibilityElement(children: .contain)
			.accessibilityLabel(tr("Settings", "设置"))
		}
		.padding(.horizontal, 12)
		.padding(.bottom, 14)
		.animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: commandHeld)
		.onAppear {
			flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
				let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
				commandHeld = flags == .command
				return event
			}
		}
		.onDisappear {
			if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
			flagsMonitor = nil
		}
		// ⌘ let go in another app never reaches this one.
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
			commandHeld = false
		}
	}

	private func row(_ pane: SettingsPane) -> some View {
		let selected = selectedPane.wrappedValue == pane
		return Button {
			selectedPane.wrappedValue = pane
			listFocused = true
		} label: {
			SidebarRow(pane: pane, selected: selected)
				.overlay(alignment: .trailing) {
					if commandHeld, let index = SettingsPane.sidebarGroups.flatMap({ $0 }).firstIndex(of: pane), index < 9 {
						// A keycap: the shortcut in a small squircle, the way Rex lists ⌘1 to ⌘9.
						Text("⌘\(index + 1)")
							.font(.system(size: 11, weight: .medium).monospacedDigit())
							.foregroundStyle(Theme.secondaryLabel)
							.padding(.horizontal, 6)
							.frame(height: 20)
							.background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
							.padding(.trailing, 8)
							.transition(.opacity)
					}
				}
		}
		.buttonStyle(SidebarRowButton(selected: selected, strong: contrast == .increased))
		.help(SettingsPane.sidebarGroups.flatMap { $0 }.firstIndex(of: pane).map { "\(pane.title)  ⌘\($0 + 1)" } ?? pane.title)
		.accessibilityLabel(pane.title)
		.accessibilityAddTraits(selected ? .isSelected : [])
	}

	private func move(_ direction: MoveCommandDirection) {
		let panes = SettingsPane.sidebarGroups.flatMap { $0 }
		guard let current = panes.firstIndex(of: selection.sidebarPane) else { return }
		switch direction {
		case .up: if current > 0 { selectedPane.wrappedValue = panes[current - 1] }
		case .down: if current < panes.count - 1 { selectedPane.wrappedValue = panes[current + 1] }
		default: break
		}
	}
}

/// A faint wash under the pointer and a small give when pressed.
/// A row's highlight, the way Proto's sidebar does it: a soft fill of its own that eases in,
/// fainter for the pointer than for the selection, and no press bounce. One highlight sliding
/// between rows, and a squeeze on every click, was more movement than choosing a page needs.
private struct SidebarRowButton: ButtonStyle {
	let selected: Bool
	let strong: Bool

	func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration, selected: selected, strong: strong) }

	private struct Row: View {
		let configuration: Configuration
		let selected: Bool
		let strong: Bool
		@State private var hovering = false
		@Environment(\.accessibilityReduceMotion) private var reduceMotion

		/// Proto's glide: leaves at once, settles slowly.
		private static let glide = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.35)

		var body: some View {
			configuration.label
				.background {
					// A view of its own, so it redraws (and eases) when Concentric corners changes:
					// a button style's body isn't watched for that.
					SidebarSelectionShape(fill: selected ? (strong ? Theme.selectionStrong : Theme.selection)
						: Color.primary.opacity(hovering || configuration.isPressed ? 0.045 : 0))
				}
				.animation(reduceMotion ? nil : Self.glide, value: selected)
				.animation(reduceMotion ? nil : Self.glide, value: hovering)
				.onHover { hovering = $0 }
		}
	}
}

private struct SidebarRow: View {
	let pane: SettingsPane
	let selected: Bool
	@Environment(\.colorSchemeContrast) private var contrast
	@Environment(\.colorScheme) private var colorScheme

	var body: some View {
		HStack(spacing: 8) {
			PaneArtwork(pane: pane, dark: colorScheme == .dark)
			Text(pane.title)
				.font(.body.weight(selected ? .semibold : .regular))
		}
		.padding(.horizontal, 9)
		.frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
		.foregroundStyle(selected || contrast == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.88)))
		.contentShape(RoundedRectangle(cornerRadius: Theme.selectionRadius, style: .continuous))
	}
}

/// The search field on the glass. Return opens the first match, Escape clears.
private struct SidebarSearchField: View {
	@Binding var text: String
	let submit: () -> Void
	@FocusState private var focused: Bool

	var body: some View {
		HStack(spacing: 7) {
			Image(systemName: "magnifyingglass")
				.foregroundStyle(.secondary)
				.accessibilityHidden(true)
			TextField(tr("Search", "搜索"), text: $text)
				.textFieldStyle(.plain)
				.focused($focused)
				.onSubmit(submit)
				.onExitCommand { text = ""; focused = false }
				.accessibilityLabel(tr("Search settings", "搜索设置"))
			if !text.isEmpty {
				Button { text = "" } label: {
					Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(tr("Clear search", "清除搜索"))
			}
		}
		.font(.body)
		.padding(.horizontal, 11)
		.frame(height: 30)
		.contentShape(Capsule())
		.onTapGesture { focused = true }
		.glassEffect(.regular, in: .capsule)
		.background {
			// ⌘F, with nothing to see.
			Button("") { focused = true }
				.keyboardShortcut("f", modifiers: .command)
				.opacity(0)
				.accessibilityHidden(true)
		}
	}
}

/// Another app's icon, in the look the sidebar's icons wear (see `DockIconStyle.styled`).
struct LookIcon: View {
	let icon: NSImage
	@Environment(\.colorScheme) private var colorScheme

	var body: some View {
		Image(nsImage: DockIconStyle.shared.styled(icon, dark: colorScheme == .dark))
			.resizable()
			.interpolation(.high)
	}
}

/// The sidebar's selection, its corners concentric with the window's or plain.
private struct SidebarSelectionShape: View {
	let fill: Color
	@Environment(\.concentricCorners) private var concentric

	var body: some View {
		RoundedRectangle(cornerRadius: Theme.selectionRadius(concentric), style: .continuous).fill(fill)
	}
}
