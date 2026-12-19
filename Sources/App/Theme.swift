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

extension EnvironmentValues {
	/// Appearance › Concentric corners, handed down from Settings' root. Views inside buttons
	/// and button styles don't reliably redraw for a setting read on the side; handed down,
	/// every ring and selection redraws, and eases, with the window.
	@Entry var concentricCorners: Bool = true
}
