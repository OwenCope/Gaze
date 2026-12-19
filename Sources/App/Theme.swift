import AppKit
import ObjectiveC
import SwiftUI

/// Design tokens.
///
/// The palette follows the system appearance. It used to be dark unconditionally, on the
/// reasoning that Gaze is dark on every Apple platform — but that is true of Apple's
/// *sheet*, which appears over whatever you were doing, not of a settings window that sits
/// among your other windows. A window that stays black while everything around it turns
/// white is the one that looks broken.
enum Theme {

	/// A colour that resolves against whichever appearance it is drawn in.
	///
	/// AppKit does the resolving, not a `@Environment(\.colorScheme)` read, because these are
	/// static tokens with no view to read an environment from — and because it then works
	/// inside `NSHostingView`, popovers and menus, which do not always inherit the
	/// environment the way the view tree suggests.
	static func dynamic(light: Color, dark: Color) -> Color {
		Color(
			nsColor: NSColor(name: nil) { appearance in
				appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
					? NSColor(dark) : NSColor(light)
			})
	}

	/// Glass tint, in whichever direction the appearance calls for.
	///
	/// This is the pair that has to flip. Every scrim in the window is black over a dark
	/// appearance, and the *same* black in light mode turns the glass into a grey smear —
	/// light glass is tinted with white.
	static func scrim(_ opacity: Double) -> Color {
		dynamic(light: .white.opacity(opacity), dark: .black.opacity(opacity))
	}

	// MARK: - Colour

	/// Opaque ground, for the windows that are not vibrant — enrolment and the recognition
	/// test, both of which are full of camera preview and want no wallpaper behind them.
	///
	/// Pro Black: near-black base in both appearances (dark-first). White text on this
	/// ground holds WCAG AA by a wide margin.
	static let background = dynamic(
		light: Color(red: 0.078, green: 0.078, blue: 0.082),
		dark: Color(red: 0.078, green: 0.078, blue: 0.082))

	/// A group's fill — and, since `GlassSurface` lost its outline, the only thing marking
	/// where a group starts and stops.
	///
	/// Light mode takes white rather than a lightened black — Jis G Jacob's point, and the
	/// right one: a group in light mode is a white card, not a pale grey one.
	///
	/// It was 0.07 in dark, which is barely a tint: it could afford to be that faint only
	/// because a hairline was drawn round it to say where the edge was. Tone has to carry
	/// that on its own now, the way System Settings does it, so the step up from the ground
	/// is a step you can actually see.
	/// Dark: graphite over black. Light: a faint grey wash over the pale ground, the way
	/// System Settings groups read in a light appearance.
	static let surface = dynamic(light: .black.opacity(0.05), dark: .white.opacity(0.12))
	static let surfaceRaised = dynamic(light: .black.opacity(0.08), dark: .white.opacity(0.18))
	static let settingsGroupFill = dynamic(light: Color(white: 0.96), dark: .white.opacity(0.085))
	/// What a group looks like once it is on the ground, as one opaque colour.
	static let settingsCard = dynamic(light: Color(white: 0.96), dark: Color(white: 0.085))
	static let separator = dynamic(light: .black.opacity(0.1), dark: .white.opacity(0.09))

	static let setupGround = dynamic(light: Color(white: 0.96), dark: .black)
	/// The muted line under a title — same level as `secondaryLabel` resolves to in dark.
	static let setupSecondary = Color.primary.opacity(0.68)
	/// The quietest text — a "Not now", a caption. Matches `tertiaryLabel` in dark.
	static let setupTertiary = Color.primary.opacity(0.52)
	/// An unfilled enrolment tick, and the placeholder ring before capture starts. Was three
	/// different values (`0.34,0.34,0.36`, `.white.opacity(0.14)`) for the one visual role.
	static let tickEmpty = Color(white: 0.34)

	/// The ground every setup screen sits on.
	///
	/// Black, with one barely-there lift behind the content.
	///
	/// Flat black across a 560×720 panel has nothing in it to say where the front of the
	/// window is, so there is a single soft highlight centred where the figure sits — the
	/// thing the screen is about is also the brightest part of it. No vignette: there is
	/// nothing to darken towards from black, and the earlier one was only there to hold
	/// the window's edge against the desktop, which black does by itself.
	///
	/// 5%, which is under the threshold of reading as a gradient. It should not be visible
	/// as an effect; it should only be visible that the flat version was flat.
	static var setupBackground: some View {
		ZStack {
			setupGround

			RadialGradient(
				colors: [.white.opacity(0.05), .clear],
				center: UnitPoint(x: 0.5, y: 0.32),
				startRadius: 0,
				endRadius: 420
			)
		}
		.ignoresSafeArea()
	}

	// MARK: - Motion

	/// The app's timing, in one place.
	///
	/// These were scattered as literals — `.easeInOut(duration: 0.3)` for a step change,
	/// `.spring(response: 0.5, dampingFraction: 0.72)` for a mark, `.easeOut(0.22)` for a
	/// dim — which is why setup read as a stack of separate screens rather than one flow:
	/// nothing moved on a shared clock.
	///
	/// `standard` is Apple's own curve (0.32, 0.72, 0, 1) — the one UIKit and AppKit use
	/// for view transitions. It leaves immediately and arrives slowly, which is what makes
	/// a transition feel like the screen was already moving before you looked at it.
	enum Motion {
		/// Screen-to-screen, and anything that moves a whole block of content.
		static let standard = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.28)
		/// The same curve, shortened — a control changing state under the pointer.
		static let quick = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.14)
		/// Something arriving that should feel physical: a tick, a mark, a result.
		static let arrive = Animation.spring(response: 0.34, dampingFraction: 0.86)

		/// The settings sidebar's parts. Each has its own spring, so the panel's edge leads and
		/// the sidebar settles in behind it. Springs keep their speed when they are turned
		/// around, so pressing the button twice quickly reverses instead of jumping.
		static let sidebarEdge = Animation.interpolatingSpring(stiffness: 270, damping: 28)
		static let sidebarDrift = Animation.interpolatingSpring(stiffness: 210, damping: 25)
		static let sidebarReveal = Animation.easeOut(duration: 0.2)
		/// The highlight travelling between sidebar rows: quick, and it stops where it lands.
		static let slide = Animation.interpolatingSpring(stiffness: 400, damping: 36)

		/// How far a block travels as it arrives. Small on purpose — a long slide reads
		/// as a page turn, and these are not pages.
		static let rise: CGFloat = 8
		/// The blur an element carries in from. Enough to read as focus resolving; not
		/// enough to look like a mistake in a screenshot.
		static let entryBlur: CGFloat = 3
	}

	// MARK: - Icon palette

	/// There isn't one. That is the palette.
	///
	/// This used to be six saturated hues — blue, orange, purple, pink, teal, indigo — one
	/// per settings row, on the argument that Apple colour-codes its own icons. Apple does,
	/// in the *top-level* list of System Settings, where the categories are fixed and
	/// learnable. Inside a pane it buys nothing: nobody navigates to a switch by remembering
	/// that it was the pink one, and five hues in a group of five rows is chroma with no
	/// information in it.
	///
	/// Monochrome tiles keep what the icon column is actually for — a shape per row to scan
	/// by — and hand the whole colour budget to state. When something in this window is
	/// coloured, it is because it is telling you something.
	static let grey = Color(red: 0.56, green: 0.56, blue: 0.58)

	/// What a switched-on control's icon turns.
	///
	/// The argument against colour was that hue inside a pane carries no information. A
	/// switch is the exception: on and off is exactly the information an icon can carry, and
	/// carrying it in colour means the state of five switches reads in one glance instead of
	/// five. Grey when off, and this when on.
	static let active = dynamic(
		light: Color(red: 0.00, green: 0.42, blue: 0.90),
		dark: Color(red: 0.16, green: 0.56, blue: 1.00))

	/// Label opacities are set against the *worst* case, not the average one.
	///
	/// White text on the dark ground, near-black on the light one; both ramps hold WCAG AA.
	/// Light used to be the dark values too, so choosing the Light theme changed nothing.
	static let label = dynamic(light: Color(white: 0.11), dark: .white)
	static let secondaryLabel = dynamic(light: .black.opacity(0.62), dark: .white.opacity(0.68))
	static let tertiaryLabel = dynamic(light: .black.opacity(0.48), dark: .white.opacity(0.52))

	/// Controls are neutral.
	///
	/// Tinting every switch, slider and icon green made the whole window read as one
	/// undifferentiated colour, so the green stopped meaning anything. Reserving it for
	/// Gaze itself — the glyph, the enrolment ring, the success tick — is what gives it
	/// back its meaning: green here says *recognised*, not *this is a control*.
	/// Black and white, which is exactly what an accent of "no colour" means in each
	/// appearance — and what makes a filled button read as filled in both.
	static let accent = dynamic(light: .black, dark: .white)

	/// What a filled control's label is knocked out in: the opposite of `accent`.
	static let onAccent = dynamic(light: .white.opacity(0.95), dark: .black.opacity(0.88))

	/// Selected and hovered rows: a white wash on dark, a grey wash on light.
	static let selection = dynamic(light: .black.opacity(0.08), dark: .white.opacity(0.16))
	/// The same highlight under Increase Contrast.
	static let selectionStrong = dynamic(light: .black.opacity(0.18), dark: .white.opacity(0.3))
	static let hoverFill = dynamic(light: .black.opacity(0.05), dark: .white.opacity(0.07))

	/// Sampled neon green. Gaze identity only, never chrome.
	static let faceID = Color(red: 74.0 / 255.0, green: 238.0 / 255.0, blue: 127.0 / 255.0)
	/// Dim green for the fail end-state: the same hue held back, not grey.
	static let faceIDDim = Color(red: 34.0 / 255.0, green: 100.0 / 255.0, blue: 55.0 / 255.0)
	static let warning = Color(red: 1.0, green: 0.62, blue: 0.04)
	static let danger = Color(red: 1.0, green: 0.27, blue: 0.23)

	// MARK: - Metrics

	/// Generous and continuous. Small radii on a dark panel read as a dialog box; the
	/// system's own glass surfaces — Spotlight, the Siri panel, the notch capsule this app
	/// already draws — are much rounder than a settings group used to be.
	static var cornerRadius: CGFloat { concentric ? 20 : 12 }
	/// The settings window and the panel inside it. The groups' 20 sits inside these.
	static var windowRadius: CGFloat { concentric ? 32 : 18 }
	/// The sidebar's selection: concentric with the window it sits in, or plain.
	static var selectionRadius: CGFloat { concentric ? 14 : 6 }
	/// A picture to choose (theme, panel shape) and the ring that marks the chosen one, 4 points
	/// out: concentric, the ring's curve is the picture's plus the gap; plain, they're the same.
	static var thumbnailRadius: CGFloat { concentric ? 14 : 4 }
	static var thumbnailRingRadius: CGFloat { concentric ? thumbnailRadius + 4 : 6 }
	/// A picture-to-choose's corners and its ring's, for views that are handed the setting.
	static func thumbnailRadius(_ concentric: Bool) -> CGFloat { concentric ? 14 : 4 }
	static func thumbnailRingRadius(_ concentric: Bool) -> CGFloat { concentric ? 18 : 6 }
	static func selectionRadius(_ concentric: Bool) -> CGFloat { concentric ? 14 : 6 }

	/// Appearance › Concentric corners, read as the views draw so a change animates everywhere.
	static var concentric: Bool { MainActor.assumeIsolated { Preferences.shared.concentricCorners } }
	static let rowInset: CGFloat = 16
	static let sectionSpacing: CGFloat = 16
}

// MARK: - Glass

/// The window's ground: dark glass at the top, fading toward clear at the bottom.
///
/// The window used to be a vibrancy layer under a flat black scrim, and it looked like a
/// grey slab dropped on the desktop — the wallpaper technically came through, but at one
/// unchanging density, so nothing about it read as glass. What makes the system's own
/// panels look like glass is the *gradient*: dense enough at the top to carry a title,
/// thinning as it falls, so the surface admits it is a sheet with light behind it.
///
/// The same shape the notch capsule already uses, which is the point — the panel that drops
/// out of the notch and the window you configure it from should be made of one material.
struct WindowGlass: View {
	var keepsTitle = false
	/// The Semi Liquid Glass theme: the notch panel's material, on a window.
	var extraTranslucent = false

	/// Black, always, when this is the glass theme.
	///
	/// `Theme.scrim` flips to white in a light appearance, which is right for a window that
	/// is trying to look like the system's own — and wrong here. This gradient *is* the
	/// theme: dark at the top thinning to clear at the foot, the same thing the notch panel
	/// does. Flipped white it came out as a pale slab, which is not the material anyone
	/// picked.
	private func scrim(_ opacity: Double) -> Color {
		extraTranslucent ? .black.opacity(opacity) : Theme.scrim(opacity)
	}

	/// A plain solid ground: graphite in dark, pale grey in light. `VibrantBackground` stays underneath purely
	/// for its title-bar handling; the opaque colour on top of it is what you actually see.
	/// Semi Liquid Glass (`extraTranslucent`) still gets the real material for anyone who
	/// wants it.
	private static let solidGround = Theme.dynamic(
		light: Color(white: 0.95),
		dark: Color(white: 0.145))

	var body: some View {
		ZStack {
			// `.behindWindow` on both paths: the material samples the desktop, which is the
			// only way a window is actually glazed rather than painted.
			//
			// This briefly used `.withinWindow` on the glass theme so the material would
			// frost `WallpaperBackdrop`'s copy of the desktop picture. That did make the
			// wallpaper visible, but it was the wrong wallpaper — an image scaled to the
			// window, sitting still while the real one moved. Sampling the desktop means
			// what shows through is what is behind, in the right place, at the right scale,
			// updating as the window moves.
			VibrantBackground(
				material: extraTranslucent ? .hudWindow : .underWindowBackground,
				hidesTitle: !keepsTitle,
				blending: .behindWindow)

			if extraTranslucent {
				// A fall from top to bottom, not a blackout.
				//
				// These stops used to start at 0.94, which is opaque black in all but name.
				// Stacked on `WallpaperBackdrop`'s own 0.62 and the material between them,
				// the window carried three separate scrims and the wallpaper could not
				// survive them — the glass theme rendered as the same flat slab as the solid
				// one, which is what made picking it feel like it did nothing.
				//
				// `WallpaperBackdrop` is the one that owes us legibility and is already
				// sized for it. This one only has to give the sheet its top-to-bottom
				// gradient, so it starts under half and reaches clear.
				LinearGradient(
					stops: [
						.init(color: scrim(0.22), location: 0),
						.init(color: scrim(0.14), location: 0.32),
						.init(color: scrim(0.05), location: 0.68),
						.init(color: scrim(0), location: 1),
					],
					startPoint: .top,
					endPoint: .bottom)

				// The specular top edge — the highlight that tells the eye it's glass. Only
				// on the glass theme; on a solid window it would be an unexplained sheen.
				VStack(spacing: 0) {
					LinearGradient(
						colors: [.white.opacity(0.22), .clear],
						startPoint: .top, endPoint: .bottom)
						.frame(height: 90)
					Spacer(minLength: 0)
				}
				.blendMode(.plusLighter)
				.opacity(0.5)
			} else {
				Self.solidGround
			}
		}
		.ignoresSafeArea()
	}
}

/// The window's own glass: the system's sidebar material, showing whatever is behind the
/// window, lighter or darker with the theme. Nothing drawn over it; the panel beside it is solid.
struct SettingsWindowGlass: View {
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency
	@Environment(\.colorSchemeContrast) private var contrast

	var body: some View {
		ZStack {
			if reduceTransparency || contrast == .increased {
				VibrantBackground(material: .sidebar, hidesTitle: true, blending: .behindWindow)
				Color(white: colorScheme == .dark ? 0.1 : 0.9)
			} else {
				ClearWindowGlass(dark: colorScheme == .dark)
			}
		}
		.ignoresSafeArea()
	}
}

/// The panel a settings pane lies on: pure white, or black so the pixels behind it are off.
struct SettingsPanelGround: View {
	@Environment(\.colorScheme) private var colorScheme

	var body: some View { colorScheme == .dark ? Color.black : Color.white }
}

struct GlassSurface: ViewModifier {

	var cornerRadius: CGFloat = Theme.cornerRadius
	/// Slightly brighter for things that sit *on* a group rather than being one.
	var fill: Color = Theme.surface

	private var shape: RoundedRectangle {
		RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
	}

	func body(content: Content) -> some View {
		content
			.background { shape.fill(fill) }
			.clipShape(shape)
	}
}

extension View {
	func glassSurface(cornerRadius: CGFloat = Theme.cornerRadius, fill: Color = Theme.surface)
		-> some View
	{
		modifier(GlassSurface(cornerRadius: cornerRadius, fill: fill))
	}
}

// MARK: - Type

/// The type scale.
///
/// Every size in the app comes from here. It used to be a dozen loose `.system(size:)`
/// literals scattered across the views — 9, 10, 11, 12, 13, 14, 15, 19, 20 — which is a
/// spread rather than a scale, and it showed: rows and their details differed by a point in
/// one window and three in another.
///
/// These are macOS's own text styles rather than fixed sizes, so they match the metrics
/// AppKit uses for the same job (`.body` *is* 13pt, `.callout` 12, `.subheadline` 11) and
/// they follow the system text size where the user has changed it. Nothing is below
/// `.caption` — 10pt is the floor macOS draws at, and the 9pt labels that were here before
/// were under it.
enum Typography {

	/// The pane heading in the detail column.
	static let paneTitle = Font.system(.title2, weight: .bold)

	// The three setup sizes below are larger than any macOS text style, so they are written
	// as a style *scaled* rather than as a fixed point size.
	//
	// `Font.system(size:)` does not move when somebody raises their text size — it is a
	// number of points, forever — and these three carry every word on the setup screens:
	// the title, the one line under it, and the hero. Set as literals, the flow that
	// introduces the app was the part of the app that ignored the accessibility setting
	// most completely.
	//
	// Anchored to the closest style rather than all to `.body`, because the styles do not
	// grow at the same rate at accessibility sizes — a display face is meant to grow more
	// slowly than body copy, and scaling a title from `.body` would have it overtake
	// everything around it. macOS's own metrics are `.body` 13pt and `.largeTitle` 26pt,
	// which is where the ratios come from.

	/// A setup screen's title. One size across welcome / capture / done, where there used to
	/// be three (25 / 26 / 30pt) for the same "screen title" role.
	static let setupTitle = Font.largeTitle.weight(.bold).scaled(by: 34.0 / 26.0)

	/// The one line on the opening screen, and nothing else.
	///
	/// Bigger than `setupTitle` and tracked tighter. A hero line set at body tracking
	/// looks like a heading that happened to be large; the negative tracking is most of
	/// what separates a product's first screen from a dialog's.
	static let setupHero = Font.largeTitle.weight(.bold).scaled(by: 52.0 / 26.0)

	/// Body copy under a setup title.
	static let setupBody = Font.body.scaled(by: 14.0 / 13.0)

	/// A group's heading.
	static let groupTitle = Font.headline

	/// A row's label, and body copy generally.
	static let row = Font.body

	/// The explanatory line under a row's label, and a group's footer.
	static let detail = Font.subheadline

	/// Text inside a control — buttons, pop-up menus, value read-outs.
	static let control = Font.callout

	/// The status line in the hero row.
	static let heroTitle = Font.system(.title3, weight: .semibold)

	/// A large figure that changes — a score, a peak. Rounded because it is a *number*
	/// being read as a quantity, which is the one place macOS uses the rounded face.
	static let metric = Font.system(.title2, design: .rounded, weight: .semibold)

	/// The caption over a metric.
	static let metricLabel = Font.system(.caption, weight: .semibold)

	/// Figures that must line up column-wise between frames — a score that updates ten
	/// times a second jitters horribly in a proportional face.
	static let mono = Font.system(.subheadline, design: .monospaced, weight: .medium)

	/// The value pill on a slider.
	static let pill = Font.system(.caption, design: .rounded, weight: .medium)

	/// The smallest thing in the app.
	static let caption = Font.caption

	/// The Gaze mark used as a picture rather than as text — the hero row, the About
	/// panel. Fixed rather than scaled: this is an illustration sized against the layout
	/// around it, and it is never the only statement of what it says.
	///
	/// This is the rule the rest of the app's remaining `.system(size:)` literals follow.
	/// Text scales; drawings do not. `StoredPasswordRowArt` and `PermissionRowIllustration`
	/// are reconstructions of real rows, composed at the size they are displayed, and the
	/// notch panel is drawn against a physical cutout — grow the type inside any of them and
	/// the picture stops being a picture of the thing. A fixed size in one of those is a
	/// decision, not an oversight.
	static let glyph = Font.system(size: 34, weight: .thin)
	static let glyphLarge = Font.system(size: 40, weight: .thin)
}

// MARK: - Window background

/// The window's vibrancy layer.
///
/// `NSVisualEffectView` rather than a SwiftUI material: materials inside the content view
/// blur whatever the *window* has behind them, which on an opaque window is nothing. Only
/// a view backing the window itself samples the desktop.
struct VibrantBackground: NSViewRepresentable {
	var material: NSVisualEffectView.Material = .sidebar
	/// Settings draws its own heading, so its title would be a second one. A utility window
	/// like the recognition test has no heading of its own and needs to keep AppKit's.
	var hidesTitle = true
	/// What the material is allowed to sample.
	///
	/// `.behindWindow` frosts the desktop. `.withinWindow` frosts whatever this app drew
	/// underneath it, which is the only one of the two that can see `WallpaperBackdrop`.
	///
	/// This was hardcoded to `.behindWindow`, and that is why the wallpaper every comment
	/// in this file talks about has never once appeared on screen: a `behindWindow` effect
	/// view composites the desktop into its rectangle, so it does not blend with the
	/// SwiftUI view below it in the stack — it replaces it. `WallpaperBackdrop` was being
	/// drawn and then painted over on every frame. What you actually saw was the desktop
	/// behind the window, and over a dark desktop that is a flat grey slab, which is
	/// precisely the "painted rather than glazed" failure this type was written to avoid.
	var blending: NSVisualEffectView.BlendingMode = .behindWindow
	func makeNSView(context: Context) -> NSVisualEffectView {
		let view = TransparentHostView()
		view.hidesTitle = hidesTitle
		view.material = material
		view.blendingMode = blending
		view.state = .active
		return view
	}

	func updateNSView(_ view: NSVisualEffectView, context: Context) {
		view.material = material
		view.blendingMode = blending
	}

	/// Clears the window behind itself, and takes the title bar out of the way.
	///
	/// `behindWindow` blending samples the desktop *through* the window, which it can only
	/// do while the window is not opaque. SwiftUI's `Window` ships opaque with a solid
	/// background, so the material had nothing to sample and rendered as flat grey — the
	/// window looked painted rather than glazed.
	///
	/// `.hiddenTitleBar` alone was not enough either: it hides the *title*, but AppKit still
	/// draws a title bar behind it, which showed as a pale band across the top right of the
	/// window — the one place the glass stopped and a grey slab started. Making it
	/// transparent and letting content run full-height is what closes that seam.
	private final class TransparentHostView: NSVisualEffectView {
		var hidesTitle = true

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			guard let window else { return }
			window.isOpaque = false
			window.backgroundColor = .clear
			window.titlebarAppearsTransparent = true
			window.styleMask.insert(.fullSizeContentView)
			if hidesTitle { window.titleVisibility = .hidden }
			// Drag anywhere. With no title bar to grab, the window was only movable by a
			// strip the user cannot see.
			window.isMovableByWindowBackground = true
		}
	}
}

/// Liquid Glass with a light frost: the desktop shows through, softened just enough that the
/// sidebar's words stay readable over anything, like the glass of a menu over another app.
///
/// Makes its window see-through, as `VibrantBackground` does, since that is what it samples.
/// Before macOS 26 it is the sidebar material instead.
struct ClearWindowGlass: NSViewRepresentable {
	/// Dark is the panel's dark glass: the same glass, tinted down, as the notch panel uses.
	var dark = false

	func updateNSView(_ view: NSView, context: Context) {
		guard #available(macOS 26.0, *) else { return }
		for case let glass as NSGlassEffectView in view.subviews {
			glass.tintColor = dark ? NSColor.black.withAlphaComponent(0.42) : nil
		}
	}

	func makeNSView(context: Context) -> NSView {
		let host = SeeThroughHost()
		if #available(macOS 26.0, *) {
			// A little of the system's frost under the glass, so what is behind the window is
			// softened as well as bent. Part, not all: the desktop should still show through.
			let frost = NSVisualEffectView(frame: host.bounds)
			frost.material = .sidebar
			frost.blendingMode = .behindWindow
			frost.state = .active
			frost.alphaValue = 0.6
			frost.autoresizingMask = [.width, .height]
			host.addSubview(frost)
			let glass = NSGlassEffectView()
			// Regular, not clear: clear left the sidebar's words fighting whatever was behind.
			glass.style = .regular
			glass.translatesAutoresizingMaskIntoConstraints = false
			host.addSubview(glass)
			NSLayoutConstraint.activate([
				glass.leadingAnchor.constraint(equalTo: host.leadingAnchor),
				glass.trailingAnchor.constraint(equalTo: host.trailingAnchor),
				glass.topAnchor.constraint(equalTo: host.topAnchor),
				glass.bottomAnchor.constraint(equalTo: host.bottomAnchor),
			])
		} else {
			let frost = NSVisualEffectView(frame: host.bounds)
			frost.material = .sidebar
			frost.blendingMode = .behindWindow
			frost.state = .active
			frost.autoresizingMask = [.width, .height]
			host.addSubview(frost)
		}
		return host
	}

	private final class SeeThroughHost: NSView {
		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			guard let window else { return }
			window.isOpaque = false
			window.backgroundColor = .clear
			window.titlebarAppearsTransparent = true
			window.styleMask.insert(.fullSizeContentView)
			window.titleVisibility = .hidden
			window.isMovableByWindowBackground = true
		}
	}
}

/// Asks the window for rounder corners than macOS gives it.
///
/// The window itself has to round, not its content: the shadow and the hairline around it are
/// drawn by the system at the window's own radius, so a rounder picture inside a squarer
/// window shows two outlines. There is no public setting for it. Where the request is not
/// understood nothing happens, and the window keeps the corners every other window has.
struct WindowCorners: NSViewRepresentable {
	let radius: CGFloat

	func makeNSView(context: Context) -> Host { Host() }
	func updateNSView(_ view: Host, context: Context) { view.radius = radius }

	final class Host: NSView {
		/// The window's own corners can only be set, not animated, so a change between two
		/// rounded shapes (Appearance › Concentric corners) is eased frame by frame, over the
		/// same time the page's corners take. Into or out of full screen it just sets.
		var radius: CGFloat = 0 {
			didSet {
				guard radius != oldValue else { return }
				if oldValue > 0, radius > 0, window?.isVisible == true { ease(from: shown, to: radius) } else { apply(radius) }
			}
		}
		static let easeDuration: CFTimeInterval = 0.5
		private var shown: CGFloat = 0
		private var link: CADisplayLink?
		private var easing: (from: CGFloat, to: CGFloat, start: CFTimeInterval)?

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			apply(radius)
		}

		private func ease(from: CGFloat, to: CGFloat) {
			easing = (from, to, CACurrentMediaTime())
			if link == nil {
				link = displayLink(target: self, selector: #selector(step))
				link?.add(to: .main, forMode: .common)
			}
		}

		@objc private func step() {
			guard let easing else { link?.invalidate(); link = nil; return }
			let t = min(1, (CACurrentMediaTime() - easing.start) / Self.easeDuration)
			// The same smooth ease the page's corners use: slow out, slow in.
			let eased = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
			apply(easing.from + (easing.to - easing.from) * eased)
			if t >= 1 { self.easing = nil; link?.invalidate(); link = nil }
		}

		private func apply(_ value: CGFloat) {
			shown = value
			let request = NSSelectorFromString("_setCornerRadius:")
			guard let window, window.responds(to: request) else { return }
			typealias Setter = @convention(c) (NSWindow, Selector, CGFloat) -> Void
			unsafeBitCast(window.method(for: request), to: Setter.self)(window, request, value)
			window.invalidateShadow()
		}
	}
}

/// Lowers the window's titlebar, its buttons and the toolbar together, by a few points, so the
/// toolbar's capsule sits clear of the page's top edge instead of on it. AppKit lays the titlebar
/// out again on resize and around full screen, so it is lowered again whenever its frame changes.
struct TitlebarDrop: NSViewRepresentable {
	/// Settings' drop. The sidebar's search keeps its distance below the buttons with it.
	static let settings: CGFloat = 6
	let points: CGFloat

	func makeNSView(context: Context) -> Host { Host() }
	func updateNSView(_ view: Host, context: Context) { view.points = points }

	final class Host: NSView {
		var points: CGFloat = 0 { didSet { if points != oldValue { refresh() } } }
		private weak var watched: NSView?
		private var observers: [NSObjectProtocol] = []
		/// Checks on every frame the window draws. AppKit can put the titlebar back in a layout
		/// pass that sends no notification at all, which is how the buttons ended up on the
		/// page's edge again; this catches that before it is seen. Three lookups a frame.
		private var link: CADisplayLink?

		/// The view holding the window's buttons and toolbar, directly inside the window's frame.
		/// AppKit can put a new one in when the toolbar arrives, so it is looked up each time.
		private var titlebar: NSView? {
			guard let window, let frameView = window.contentView?.superview else { return nil }
			var view: NSView? = window.standardWindowButton(.closeButton)
			while let parent = view?.superview, parent !== frameView { view = parent }
			return view?.superview === frameView ? view : nil
		}

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			observers.forEach(NotificationCenter.default.removeObserver)
			observers = []
			watched = nil
			link?.invalidate()
			link = nil
			guard let window else { return }
			let link = displayLink(target: self, selector: #selector(frameTick))
			link.add(to: .main, forMode: .common)
			self.link = link
			// didUpdate as well, the catch-all: AppKit can lay the titlebar out again, or put a
			// new one in, without resizing anything. The check costs three view lookups and a
			// comparison, and moves nothing unless the titlebar has been put back.
			for name in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification,
				NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didUpdateNotification] {
				observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in
					MainActor.assumeIsolated { self?.refresh() }
				})
			}
			refresh()
			// Again once AppKit has finished putting the window's toolbar in.
			DispatchQueue.main.async { [weak self] in self?.refresh() }
		}

		override func layout() {
			super.layout()
			refresh()
		}

		@objc private func frameTick() { refresh() }

		private func refresh() {
			guard let titlebar else { return }
			if titlebar !== watched {
				watched = titlebar
				titlebar.postsFrameChangedNotifications = true
				// No queue: AppKit posts this on the main thread as it lays the titlebar out, and
				// handling it there and then puts the titlebar back before anything is drawn.
				observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification,
					object: titlebar, queue: nil) { [weak self] _ in
					MainActor.assumeIsolated { self?.refresh() }
				})
			}
			guard let window, let frameView = titlebar.superview else { return }
			// In full screen the titlebar slides down from the top of the screen: AppKit's place.
			let drop = window.styleMask.contains(.fullScreen) ? 0 : points
			let y = frameView.isFlipped ? drop : frameView.bounds.height - titlebar.frame.height - drop
			if abs(titlebar.frame.origin.y - y) > 0.25 {
				titlebar.setFrameOrigin(NSPoint(x: titlebar.frame.origin.x, y: y))
			}
			holdToolbar(in: titlebar)
		}

		private weak var toolbarView: NSView?

		/// The toolbar's own view, kept at the top of the titlebar it sits in.
		///
		/// After a change of theme AppKit places the toolbar again, in the window's terms: it
		/// moved the toolbar's view up inside the lowered titlebar by exactly the drop, so the
		/// window's buttons stayed down while the sidebar button and Back went back up to touch
		/// the page's edge. Measured: NSToolbarView at y 6 inside a titlebar of the same height.
		private func holdToolbar(in titlebar: NSView) {
			if toolbarView?.isDescendant(of: titlebar) != true {
				toolbarView = Self.find("NSToolbarView", in: titlebar, depth: 3)
				if let toolbarView {
					toolbarView.postsFrameChangedNotifications = true
					observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification,
						object: toolbarView, queue: nil) { [weak self] _ in
						MainActor.assumeIsolated { self?.refresh() }
					})
				}
			}
			guard let toolbarView, let parent = toolbarView.superview else { return }
			let y = parent.isFlipped ? 0 : parent.bounds.height - toolbarView.frame.height
			guard abs(toolbarView.frame.origin.y - y) > 0.25 else { return }
			toolbarView.setFrameOrigin(NSPoint(x: toolbarView.frame.origin.x, y: y))
		}

		private static func find(_ className: String, in view: NSView, depth: Int) -> NSView? {
			for subview in view.subviews {
				if NSStringFromClass(type(of: subview)) == className { return subview }
				if depth > 0, let found = find(className, in: subview, depth: depth - 1) { return found }
			}
			return nil
		}
	}
}

/// As a group scrolls toward the page's top or bottom edge it shrinks a little, blurs and
/// fades, the way messages leave the screen on Apple Watch, and comes back as it returns.
/// Driven by the scroll position itself, so it follows the finger rather than playing.
struct ScrollEdgeShrink: ViewModifier {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	func body(content: Content) -> some View {
		// Only once less than half of a group shows: a tall group mostly in view is still
		// being read, and blurring all of it because its foot had passed the edge hid it.
		content.scrollTransition(.interactive.threshold(.visible(0.5)), axis: .vertical) { view, phase in
			let amount = reduceMotion ? 0 : min(1, abs(phase.value))
			return view
				.scaleEffect(1 - 0.06 * amount, anchor: phase.value < 0 ? .bottom : .top)
				.blur(radius: 4 * amount)
				.opacity(1 - 0.4 * amount)
		}
	}
}

/// A mask that fades a page's content out over its last few points at the top and bottom,
/// so what scrolls under an edge softens away rather than being cut off by it.
struct ScrollEdgeFade: View {
	var length: CGFloat = 16
	/// What is left at the very edge. Fading all the way out washed a white band across
	/// pictures on the light page.
	var floor: Double = 0.25
	/// The page's name is in the toolbar over this edge: rows are gone before they reach its
	/// words, rather than passing under them, and come back in the space below it.
	var underTitle = false

	var body: some View {
		VStack(spacing: 0) {
			if underTitle {
				Color.clear.frame(height: 30)
				LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
					.frame(height: 26)
			} else {
				LinearGradient(colors: [.black.opacity(floor), .black], startPoint: .top, endPoint: .bottom)
					.frame(height: length)
			}
			Color.black
			LinearGradient(colors: [.black, .black.opacity(floor)], startPoint: .top, endPoint: .bottom)
				.frame(height: length)
		}
	}
}

// MARK: - Section

/// A titled group of rows.
///
/// Sentence case, not caps. Uppercased letterspaced headers are an iOS convention that
/// macOS dropped in Ventura.
private struct NativeSettingsFormKey: EnvironmentKey {
	static let defaultValue = false
}

/// True for the control at the end of a settings row.
private struct SettingsRowControlKey: EnvironmentKey {
	static let defaultValue = false
}

private struct SettingsGroupFillKey: EnvironmentKey {
	static let defaultValue = Theme.settingsGroupFill
}

extension EnvironmentValues {
	var nativeSettingsForm: Bool {
		get { self[NativeSettingsFormKey.self] }
		set { self[NativeSettingsFormKey.self] = newValue }
	}
	var settingsRowControl: Bool {
		get { self[SettingsRowControlKey.self] }
		set { self[SettingsRowControlKey.self] = newValue }
	}
	var settingsGroupFill: Color {
		get { self[SettingsGroupFillKey.self] }
		set { self[SettingsGroupFillKey.self] = newValue }
	}
}

struct SettingsSection<Content: View>: View {
	@Environment(\.nativeSettingsForm) private var nativeForm
	@Environment(\.settingsGroupFill) private var groupFill
	@Environment(\.colorSchemeContrast) private var contrast
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency

	let title: String?
	var footer: String?
	var info: String?
	@ViewBuilder var content: Content

	init(title: String? = nil, footer: String? = nil, info: String? = nil, @ViewBuilder content: () -> Content) {
		self.title = title
		self.footer = footer
		self.info = info
		self.content = content()
	}

	var body: some View {
		if nativeForm {
			Section {
				content
			} header: {
				sectionHeader
			} footer: {
				if let footer, !footer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { Text(footer) }
			}
		} else {
			legacyBody
		}
	}

	private var legacyBody: some View {
		VStack(alignment: .leading, spacing: 7) {
			sectionHeader
				.padding(.horizontal, Theme.rowInset)

			VStack(spacing: 0) {
				content
			}
			.glassSurface(fill: reduceTransparency ? Color(nsColor: .controlBackgroundColor) : groupFill)
			.overlay {
				// The fill is the edge. A line as well is only for those who asked for more contrast.
				if contrast == .increased {
					RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
						.strokeBorder(Color.primary.opacity(0.45), lineWidth: 1)
						.allowsHitTesting(false)
				}
			}

			if let footer, !footer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				Text(footer)
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
					.fixedSize(horizontal: false, vertical: true)
					.padding(.horizontal, Theme.rowInset)
			}
		}
	}

	@ViewBuilder private var sectionHeader: some View {
		if let title {
			HStack {
				Text(title)
					.font(Typography.groupTitle)
					.foregroundStyle(Theme.label)
					.accessibilityAddTraits(.isHeader)
				if let info, !info.isEmpty {
					Spacer()
					InfoButton(title: tr("About \(title)", "关于\(title)"), opensOnHover: true) {
						Text(info)
					}
				}
			}
		}
	}
}

/// Hairline between rows, inset to line up with the labels rather than the group edge.
struct RowDivider: View {
	@Environment(\.nativeSettingsForm) private var nativeForm
	@Environment(\.displayScale) private var displayScale
	@Environment(\.colorSchemeContrast) private var contrast
	var inset: CGFloat = Theme.rowInset

	var body: some View {
		if !nativeForm {
			Rectangle()
				.fill(contrast == .increased ? Color.primary.opacity(0.4) : Theme.separator)
				.frame(height: contrast == .increased ? 1 : 1 / displayScale)
				.padding(.horizontal, inset)
				.accessibilityHidden(true)
		}
	}
}

// MARK: - Rows

/// A row with a title, optional explanation, and trailing control.
struct SettingRow<Trailing: View>: View {
	@Environment(\.nativeSettingsForm) private var nativeForm

	let title: String
	var detail: String?
	/// Reserve leading symbols for rows reporting a state.
	var symbol: String?
	var symbolTint: Color?
	var portrait: NSImage?
	var isEnabled = true
	@ViewBuilder var trailing: Trailing

	var body: some View {
		if nativeForm {
			LabeledContent {
				trailing
			} label: {
				HStack(spacing: 10) {
					if let portrait {
						Image(nsImage: portrait)
							.resizable()
							.scaledToFit()
							.frame(width: 26, height: 26)
							.accessibilityHidden(true)
					}
					VStack(alignment: .leading, spacing: 3) {
						Text(title)
						if let detail {
							Text(detail).font(.callout).foregroundStyle(.secondary)
								.fixedSize(horizontal: false, vertical: true)
						}
					}
				}
			}
			.disabled(!isEnabled)
		} else {
			legacyBody
		}
	}

	private var legacyBody: some View {
		HStack(spacing: 12) {
			if let portrait {
				// Rounded square, not a circle. Half of these are app icons, and macOS app
				// icons are squircles — circling them crops the artwork its designer chose.
				Image(nsImage: portrait)
					.resizable()
					.interpolation(.high)
					.aspectRatio(contentMode: .fill)
					.frame(width: 26, height: 26)
					.clipShape(.rect(cornerRadius: 6, style: .continuous))
					.opacity(isEnabled ? 1 : 0.45)
					.accessibilityHidden(true)
			} else if let symbol, let symbolTint {
				Image(systemName: symbol)
					.foregroundStyle(symbolTint)
					.accessibilityHidden(true)
			}
			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.font(Typography.row)
					.foregroundStyle(isEnabled ? Theme.label : Theme.tertiaryLabel)
					.fixedSize(horizontal: false, vertical: true)
				if let detail {
					Text(detail)
						.font(Typography.detail)
						.foregroundStyle(Theme.secondaryLabel)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
			Spacer(minLength: 8)
			trailing
				.environment(\.settingsRowControl, true)
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 10)
		.frame(minHeight: 42)
	}
}

/// A switch row.
struct SettingToggle: View {
	@Environment(\.nativeSettingsForm) private var nativeForm

	let title: String
	var detail: String?
	var symbol: String?
	var symbolTint: Color?
	var portrait: NSImage?
	var isEnabled = true
	@Binding var isOn: Bool

	var body: some View {
		if nativeForm {
			Toggle(isOn: $isOn) {
				Text(title)
				if let detail { Text(detail) }
			}
			.disabled(!isEnabled)
		} else {
			legacyBody
		}
	}

	private var legacyBody: some View {
		SettingRow(
			title: title, detail: detail, symbol: symbol, symbolTint: symbolTint,
			portrait: portrait,
			isEnabled: isEnabled
		) {
			Toggle(title, isOn: $isOn)
				.labelsHidden()
				.accessibilityLabel(title)
				.accessibilityHint(detail ?? "")
				.toggleStyle(.switch)
				.controlSize(.small)
				.disabled(!isEnabled)
		}
	}
}

/// A short status line — readiness, lockout, warnings.
///
/// Plain text with a small coloured symbol, not a tinted banner. Full-width colour bars
/// inside a group shout at a volume the message rarely earns.
///
/// Named for what it is. It was `StatusPill`, and it has never been a pill — the same file
/// held a real capsule-backed pill in the recognition test, so the two names were the wrong
/// way round.
struct StatusLine: View {

	enum Kind {
		case ok, warning, error

		var tint: Color {
			switch self {
			case .ok: return Theme.faceID
			case .warning: return Theme.warning
			case .error: return Theme.danger
			}
		}

		var symbol: String {
			switch self {
			case .ok: return "checkmark.circle.fill"
			case .warning: return "exclamationmark.triangle.fill"
			case .error: return "xmark.circle.fill"
			}
		}

		/// Colour is the only thing separating these three on screen, which is no separation
		/// at all for a colour-blind user. Spoken, the severity has to be said.
		var accessibilityPrefix: String {
			switch self {
			case .ok: return ""
			case .warning: return tr("Warning: ", "警告：")
			case .error: return tr("Problem: ", "问题：")
			}
		}
	}

	let kind: Kind
	let message: String
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: 7) {
			Image(systemName: kind.symbol)
				.font(Typography.caption)
				.foregroundStyle(kind.tint)
				// The readiness line flips between warning and error as unlock setup
				// changes underneath it, so the glyph rolls over rather than cutting.
				.contentTransition(.symbolEffect(.replace.downUp))
			Text(message)
				.font(Typography.detail)
				.foregroundStyle(Theme.secondaryLabel)
				.fixedSize(horizontal: false, vertical: true)
			Spacer(minLength: 0)
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 9)
		.background(Color.primary.opacity(0.025))
		// The symbol is decoration for a message that already says it; without this,
		// VoiceOver reads "checkmark circle fill" before every status line.
		.accessibilityElement(children: .combine)
		.accessibilityLabel(Text(kind.accessibilityPrefix + message))
		.symbolEffectsRemoved(reduceMotion)
	}
}

/// A text field matching the group's surface.
struct SettingsField: View {
	let placeholder: String
	@Binding var text: String
	var isSecure = true

	var body: some View {
		Group {
			if isSecure {
				SecureField(placeholder, text: $text)
			} else {
				TextField(placeholder, text: $text)
			}
		}
		.textFieldStyle(.plain)
		.font(Typography.row)
		.padding(.horizontal, 14)
		.padding(.vertical, 7)
		// The system's glass, in a capsule — the same treatment `GlassField` gives the field
		// on the setup screen.
		//
		// This drew its own well: a rounded rectangle at radius 8, filled darker than the
		// group behind it, with a hairline round the edge. Two problems. It was the one
		// control in the window still hand-drawn, so on macOS 26 it sat in a row between a
		// real glass button and a real glass popup looking like neither; and it was the only
		// text field in the app that was not a capsule, so the password field in Settings and
		// the password field in setup — the same field, asking the same question — had
		// different shapes.
		//
		// `.glassEffect` is the real material, with the system's own focus ring, so there is
		// nothing left here to approximate.
		.glassEffect(.regular, in: .capsule)
	}
}

/// The app's push button.
///
/// The system's own button styles — `.bordered` for anything, `.borderedProminent` for the
/// one action a screen exists for — and nothing else. On macOS 26 these render as real
/// Liquid Glass, with the system's press, hover and focus behaviour for free; a hand-rolled
/// glass style could only ever approximate them, and the whole point is that a button here
/// reads as Apple's because it *is* Apple's.
///
/// No custom tint: buttons take the system accent, which keeps green reserved for the one
/// thing it means everywhere else in this app — *recognised*. A destructive button is a plain
/// `Button(role: .destructive)`, which the system already draws in red.
enum GazeButtonProminence {
	/// The action the screen exists for — at most one per screen. Filled (`.borderedProminent`).
	case primary
	/// Everything else. Bordered.
	case standard
}

extension View {
	/// Apply the app's standard push-button styling. `size` defaults to `.regular`; hero and
	/// setup actions take `.large`.
	func gazeButton(_ prominence: GazeButtonProminence = .standard, size: ControlSize = .regular)
		-> some View
	{
		modifier(GazeButtonModifier(prominence: prominence, size: size))
	}
}

/// Gives a row's control its natural width, or `minimum` if that is wider.
///
/// `frame(minWidth:)` cannot do this: a flexible button fills whatever it is offered, and a
/// fixed one never draws wider than its label.
private struct RowControlWidth: Layout {
	let minimum: CGFloat

	private func size(of subview: LayoutSubview) -> CGSize {
		let natural = subview.sizeThatFits(.unspecified)
		return subview.sizeThatFits(ProposedViewSize(width: max(minimum, natural.width), height: nil))
	}

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		subviews.first.map(size(of:)) ?? .zero
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
	}
}

struct GazeButtonModifier: ViewModifier {
	@Environment(\.nativeSettingsForm) private var nativeForm
	@Environment(\.settingsRowControl) private var rowControl
	let prominence: GazeButtonProminence
	let size: ControlSize

	@ViewBuilder func body(content: Content) -> some View {
		// A quiet button keeps ordinary text whatever the app's colour: tinted, a pale colour
		// left its label nearly invisible on its own pale capsule. The prominent one carries it.
		if prominence == .standard {
			styled(content).tint(nil)
		} else {
			styled(content)
		}
	}

	@ViewBuilder private func styled(_ content: Content) -> some View {
		if nativeForm {
			switch prominence {
			case .primary: content.buttonStyle(.borderedProminent).controlSize(size)
			case .standard: content.buttonStyle(.bordered).controlSize(size)
			}
		} else if rowControl, prominence == .standard {
			// At the end of a row: the same quiet capsule as a pop-up menu, at one width, so
			// the right edge of a group reads as a column.
			RowControlWidth(minimum: 112) {
				content
					.buttonStyle(.bordered)
					.buttonBorderShape(.capsule)
					.buttonSizing(.flexible)
					.controlSize(.large)
			}
		} else {
			legacyBody(content: content)
		}
	}

	private func legacyBody(content: Content) -> some View {
		Group {
			// `.glass` / `.glassProminent` are the Liquid Glass styles proper: a lensing,
			// refracting control rather than `.bordered`'s flat capsule with a glass-ish
			// fill. Same system press, hover and focus behaviour, same accent, and no
			// hand-rolled material — this is Apple's, which is the whole point.
			if #available(macOS 26.0, *) {
				switch prominence {
				case .primary: content.buttonStyle(.glassProminent)
				case .standard: content.buttonStyle(.glass)
				}
			} else {
				switch prominence {
				case .primary: content.buttonStyle(.borderedProminent)
				case .standard: content.buttonStyle(.bordered)
				}
			}
		}
		.controlSize(size)
		// Capsule, everywhere, stated once.
		//
		// `.glass` picks its own shape from the control's size, so a regular button came out
		// a rounded rectangle and a small one came out nearly a capsule — two shapes for the
		// same control, side by side in the same row on the credits and test panes. macOS 26
		// draws its own glass controls as capsules; matching that also means the app has one
		// button shape rather than a shape per size.
		.buttonBorderShape(.capsule)
	}
}

/// A choice from a list: a quiet capsule holding the value, which opens as a glass menu with
/// the chosen row over the button.
///
/// One type for every "pick one of a list" row, so they share a size, a type scale and a menu.
/// The capsule has a floor on its width and grows for a longer value instead of clipping it.
struct SettingsChoiceMenu<Value: Hashable>: View {
	let title: String
	let values: [Value]
	@Binding var selection: Value
	/// An SF Symbol for each choice, when a picture says it faster than the word.
	var symbol: ((Value) -> String)?
	let label: (Value) -> String

	var body: some View {
		GlassMenuButton(title: title, value: label(selection)) {
			values.enumerated().map { index, value in
				GlassMenuItem(id: index, title: label(value), symbol: symbol?(value), isChosen: value == selection) { selection = value }
			}
		} label: {
			SettingsMenuLabel(label(selection))
		}
		.buttonStyle(.bordered)
		.buttonBorderShape(.capsule)
		.controlSize(.large)
		.fixedSize()
	}
}

/// One of a few, all visible at once: Apple's segmented control.
///
/// On macOS 27 it is the glass one, whose thumb lifts into a lens and can be dragged across.
/// macOS 26 has only the plain one.
struct SettingsSegments<Value: Hashable>: View {
	let title: String
	let values: [Value]
	@Binding var selection: Value
	var width: CGFloat = 250
	let label: (Value) -> String

	var body: some View {
		let picker = Picker(title, selection: $selection) {
			ForEach(values, id: \.self) { Text(label($0)).tag($0) }
		}
		Group {
			if #available(macOS 27.0, *) {
				picker.pickerStyle(.tabs)
			} else {
				picker.pickerStyle(.segmented)
			}
		}
		.labelsHidden()
		.controlSize(.large)
		.buttonSizing(.flexible)
		.frame(width: width, alignment: .trailing)
		.accessibilityLabel(title)
	}
}

/// The label inside a row's menu button: the value, and the mark that says there are others.
struct SettingsMenuLabel: View {
	let title: String
	init(_ title: String) { self.title = title }

	var body: some View {
		HStack(spacing: 8) {
			Text(title)
				.font(Typography.row)
				.lineLimit(1)
				.frame(minWidth: 64, alignment: .leading)
			Image(systemName: "chevron.up.chevron.down")
				.font(.system(size: 9.5, weight: .semibold))
				.foregroundStyle(Theme.secondaryLabel)
				.accessibilityHidden(true)
		}
	}
}

/// The shared expandable-row treatment for the native `DisclosureGroup`s.
///
/// Label styling lives in `Theme.disclosureLabel(_:)`; this modifier carries the native
/// disclosure tint and the row padding. Inside a native `Form` it applies neither padding:
/// the form owns row insets there, and adding its own would double them.
struct SettingsDisclosureRowStyle: ViewModifier {
	@Environment(\.nativeSettingsForm) private var nativeForm

	func body(content: Content) -> some View {
		content
			.tint(Theme.secondaryLabel)
			.padding(.horizontal, nativeForm ? 0 : Theme.rowInset)
			.padding(.vertical, nativeForm ? 0 : 14)
	}
}

extension Theme {
	/// An expandable row's label: the row type scale in the primary label colour.
	static func disclosureLabel(_ title: String) -> some View {
		Text(title)
			.font(Typography.row)
			.foregroundStyle(Theme.label)
	}
}

extension View {
	func settingsDisclosureRow() -> some View {
		modifier(SettingsDisclosureRowStyle())
	}
}

/// A small ⓘ that opens a popover.
///
/// For the explanation that is too long to sit in a row's subtitle but too important to leave
/// in a file on GitHub. A footer under the group would hold it, but a footer is read by
/// nobody who has already decided — this is read by the person hesitating.
struct InfoButton<Content: View>: View {

	let title: String
	var opensOnHover = false
	@ViewBuilder var content: Content

	@State private var isShowing = false
	@State private var buttonHovered = false
	@State private var popoverHovered = false
	@State private var pinned = false
	@FocusState private var buttonFocused: Bool
	@FocusState private var popoverFocused: Bool
	// Keyboard focus and VoiceOver focus are separate systems; the popover needs both.
	@AccessibilityFocusState private var popoverVoiceOverFocused: Bool

	var body: some View {
		Button {
			if pinned {
				pinned = false
				isShowing = false
			} else {
				pinned = true
				isShowing = true
			}
		} label: {
			Image(systemName: "info.circle")
				.font(Typography.control)
				.foregroundStyle(Theme.secondaryLabel)
				.frame(minWidth: 22, minHeight: 22)
				.contentShape(.circle)
		}
		.buttonStyle(.plain)
		.help(title)
		.accessibilityLabel(title)
		.focused($buttonFocused)
		.onHover { buttonHovered = $0 }
		.popover(isPresented: $isShowing, arrowEdge: .bottom) {
			VStack(alignment: .leading, spacing: 10) {
				Text(title)
					.font(Typography.groupTitle)
					.foregroundStyle(Theme.label)
				content
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
					.fixedSize(horizontal: false, vertical: true)
			}
			.multilineTextAlignment(.leading)
			.padding(16)
			.frame(width: 300)
			// Focusable so keyboard and VoiceOver users can reach the explanation, but
			// without the ring macOS draws around a focusable container — a blue box
			// around a paragraph of help text reads as an error, not as focus.
			.focusable()
			.focusEffectDisabled()
			.focused($popoverFocused)
			.accessibilityElement(children: .combine)
			.accessibilityFocused($popoverVoiceOverFocused)
			.onHover { popoverHovered = $0 }
		}
		.task(id: buttonHovered || popoverHovered) {
			guard opensOnHover else { return }
			let hovering = buttonHovered || popoverHovered
			do { try await Task.sleep(for: .milliseconds(hovering ? 350 : 250)) }
			catch { return }
			guard !pinned else { return }
			isShowing = hovering
		}
		.onChange(of: isShowing) { _, shown in
			// Escape and outside-clicks dismiss via the binding, so focus is restored here rather than in key handling.
			if shown { popoverFocused = true; popoverVoiceOverFocused = true } else {
				let hadFocus = popoverFocused
				pinned = false; popoverHovered = false
				if hadFocus { buttonFocused = true }
			}
		}
		.onDisappear { isShowing = false; pinned = false }
	}
}

/// Lets a `.plain` window become key, so its fields take typing and its buttons draw active.
///
/// `.plain` windows are borderless, and borderless windows refuse key status. Giving the
/// window a title bar instead drew macOS's own glass frame around the card, and adding
/// `.titled` to the live window made SwiftUI rebuild it and broke closing it. So the
/// window keeps its borderless style and its class is swapped for a subclass that
/// answers yes to `canBecomeKey` and `canBecomeMain`.
struct KeyablePlainWindow: NSViewRepresentable {
	func makeNSView(context: Context) -> NSView { HostView() }
	func updateNSView(_ nsView: NSView, context: Context) {}

	private final class HostView: NSView {
		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			guard let window, !window.canBecomeKey else { return }
			KeyablePlainWindow.makeKeyable(window)
			window.makeKey()
		}
	}

	@MainActor
	static func makeKeyable(_ window: NSWindow) {
		let base: AnyClass = type(of: window)
		let name = "GazeKeyable_" + NSStringFromClass(base)
		var subclass: AnyClass? = NSClassFromString(name)
		if subclass == nil, let made = objc_allocateClassPair(base, name, 0) {
			let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
			let imp = imp_implementationWithBlock(yes)
			class_addMethod(made, #selector(getter: NSWindow.canBecomeKey), imp, "c@:")
			class_addMethod(made, #selector(getter: NSWindow.canBecomeMain), imp, "c@:")
			objc_registerClassPair(made)
			subclass = made
		}
		if let subclass { object_setClass(window, subclass) }
	}
}

/// Apple's Liquid Glass panel, after the panel recipe in the macOS 27 Figma kit: the
/// system glass as the base, the kit's tint, light bands inside the top and bottom
/// edges, a hairline rim with thin side rims, and the drop shadow.
///
/// Callers pass their own shape so radii stay concentric with what sits inside.
struct GazeGlassPanel<S: InsettableShape>: ViewModifier {
	let shape: S
	/// False inside an `NSVisualEffectView`, where glass has nothing of its own to sample.
	var usesGlass = true
	/// False for a panel that is its own borderless window: the window server's shadow
	/// follows the glass already, and a SwiftUI one would be clipped by the window bounds.
	var castsShadow = true

	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency
	@Environment(\.colorSchemeContrast) private var contrast

	private var isDark: Bool { colorScheme == .dark }

	func body(content: Content) -> some View {
		content
			.background {
				ZStack {
					if castsShadow { dropShadow }
					base
					if !reduceTransparency { GazeGlassFinish(shape: shape, isDark: isDark) }
				}
				.allowsHitTesting(false)
			}
			.overlay { GazeGlassRims(shape: shape, isDark: isDark, increasedContrast: contrast == .increased) }
	}

	@ViewBuilder
	private var base: some View {
		if reduceTransparency {
			shape.fill(Color(nsColor: .windowBackgroundColor))
		} else if usesGlass {
			Color.clear.glassEffect(.regular, in: shape)
		} else {
			shape.fill(.regularMaterial)
		}
	}

	/// Kit: light y 8 blur 48 black 25%; dark y 8 blur 15 black 2%. Cut out of the
	/// panel's own interior so it never shows through the glass.
	private var dropShadow: some View {
		shape.fill(.black)
			.shadow(color: .black.opacity(isDark ? 0.02 : 0.25), radius: isDark ? 7.5 : 24, y: 8)
			.mask {
				Rectangle().padding(-80)
					.overlay { shape.fill(.black).blendMode(.destinationOut) }
					.compositingGroup()
			}
	}
}

/// The kit's tint and inner-shadow bands, drawn over the glass.
private struct GazeGlassFinish<S: InsettableShape>: View {
	let shape: S
	let isDark: Bool

	var body: some View {
		ZStack {
			if isDark {
				// #101010 plus-lighter + white 4% luminosity: a slight lift.
				shape.fill(.white.opacity(0.06)).blendMode(.plusLighter)
			} else {
				// White 70% lighten + #BFBFBF 10% darken.
				shape.fill(.white.opacity(0.7)).blendMode(.lighten)
				shape.fill(Color(white: 0.75).opacity(0.1)).blendMode(.darken)
			}
			GeometryReader { proxy in
				let height = max(proxy.size.height, 1)
				// Inner shadows spread -40, y ±40, blur 10, #282828 plus-lighter.
				let band = min(10 / height, 0.5)
				shape.fill(LinearGradient(stops: [
					.init(color: .white.opacity(0.16), location: 0),
					.init(color: .clear, location: band),
					.init(color: .clear, location: 1 - band),
					.init(color: .white.opacity(0.16), location: 1),
				], startPoint: .top, endPoint: .bottom))
				.blendMode(.plusLighter)
				if isDark {
					// Inner shadow y +40 blur 30 #E6E6E6 plus-darker: a faint shade along the top.
					let shade = min(30 / height, 0.5)
					shape.fill(LinearGradient(stops: [
						.init(color: Color(white: 0.9), location: 0),
						.init(color: .white, location: shade),
					], startPoint: .top, endPoint: .bottom))
					.blendMode(.plusDarker)
				}
			}
		}
	}
}

/// The kit's 0.5 pt rim outside the shape, plus the two side rims: the outline eroded
/// 0.75 pt and shifted 1.25 pt inward from each side, kept only along that side.
private struct GazeGlassRims<S: InsettableShape>: View {
	let shape: S
	let isDark: Bool
	let increasedContrast: Bool

	var body: some View {
		ZStack {
			if increasedContrast {
				shape.inset(by: -0.5).strokeBorder(Color.primary.opacity(0.45), lineWidth: 1)
			} else {
				shape.inset(by: -0.5).strokeBorder(Color(white: isDark ? 0.8 : 0.86), lineWidth: 0.5)
					.blendMode(.plusDarker)
				sideRim(offset: 1.25, from: .leading)
				sideRim(offset: -1.25, from: .trailing)
			}
		}
		.allowsHitTesting(false)
	}

	private func sideRim(offset: CGFloat, from edge: UnitPoint) -> some View {
		shape.inset(by: 0.75).strokeBorder(Color(white: isDark ? 0.82 : 0.86), lineWidth: 0.5)
			.offset(x: offset)
			.blendMode(.plusDarker)
			.mask {
				LinearGradient(colors: [.black, .clear], startPoint: edge, endPoint: .center)
			}
			.clipShape(shape)
	}
}

extension View {
	/// Apple's Liquid Glass panel recipe in `shape`. See `GazeGlassPanel`.
	func gazeGlassPanel<S: InsettableShape>(in shape: S, usesGlass: Bool = true, castsShadow: Bool = true) -> some View {
		modifier(GazeGlassPanel(shape: shape, usesGlass: usesGlass, castsShadow: castsShadow))
	}

	/// Apple's Liquid Glass panel recipe in a continuous rounded rectangle.
	func gazeGlassPanel(cornerRadius: CGFloat, usesGlass: Bool = true, castsShadow: Bool = true) -> some View {
		gazeGlassPanel(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
			usesGlass: usesGlass, castsShadow: castsShadow)
	}
}

extension EnvironmentValues {
	/// Appearance › Concentric corners, handed down from Settings' root. Views inside buttons
	/// and button styles don't reliably redraw for a setting read on the side; handed down,
	/// every ring and selection redraws, and eases, with the window.
	@Entry var concentricCorners: Bool = true
}
