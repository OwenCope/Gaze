import SwiftUI

/// Gaze's face on a tile, the way a page says how things stand.
///
/// One object with the state in its colour: the owner's unlock colour while it is on (the colour
/// the Dock icon and the lock screen's face wear, so all three are the same face), grey while it
/// is off, and a symbol in its place when something else has to be said first. It used to be the app icon with
/// a badge on its corner, which was two things, and the badge sat on top of the face.
struct GazeTile: View {
	var side: CGFloat = 46
	/// Shown instead of the face.
	var symbol: String?
	/// Nil is the owner's unlock colour.
	var tint: Color?
	/// The face looks gently about, the way the notch's resting face does: a slow sway and
	/// nothing else, no blinking or mouth. For the one tile on a page that says Gaze is here.
	var moves = false

	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.colorSchemeContrast) private var contrast
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		let dark = colorScheme == .dark
		let shape = RoundedRectangle(cornerRadius: side * 0.27, style: .continuous)
		let colour = tint ?? Preferences.shared.unlockAnimationColour.glyphTint
		ZStack {
			if let symbol {
				// A glass icon, like the sidebar's: the colour as a lit body, its symbol in white.
				shape.fill(LinearGradient(colors: [colour.opacity(0.78), colour], startPoint: .top, endPoint: .bottom))
				shape.fill(LinearGradient(colors: [.white.opacity(0.34), .clear], startPoint: .top, endPoint: .center))
				Image(systemName: symbol)
					.font(.system(size: side * 0.42, weight: .bold))
					.foregroundStyle(.white)
					.shadow(color: .black.opacity(0.22), radius: side * 0.03, y: side * 0.02)
					.transition(.opacity)
			} else {
				shape.fill(LinearGradient(colors: dark ? [Color(white: 0.2), Color(white: 0.1)] : [.white, Color(white: 0.95)],
					startPoint: .top, endPoint: .bottom))
				// In a layer of its own: the mark brightens what is under it, which on white is nothing.
				TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moves || reduceMotion)) { context in
					NativeGlyph(face: moves && !reduceMotion ? Self.sway(at: context.date.timeIntervalSinceReferenceDate) : GazeFacePose(),
						tint: colour)
						.compositingGroup()
				}
				.frame(width: side * 0.66, height: side * 0.66)
				.transition(.opacity)
			}
		}
		.frame(width: side, height: side)
		.clipShape(shape)
		// A hairline, as Apple's own icons have: light catching the top edge and gone by the
		// foot on dark and on colour, a faint grey edge on white. A point-wide bright rim
		// all the way round read as a second border.
		.overlay {
			shape.strokeBorder(LinearGradient(colors: dark || symbol != nil
				? [.white.opacity(0.24), .white.opacity(0.03)]
				: [.black.opacity(0.06), .black.opacity(0.11)],
				startPoint: .top, endPoint: .bottom), lineWidth: 0.5)
		}
		.overlay { if contrast == .increased { shape.strokeBorder(.primary.opacity(0.5), lineWidth: 1) } }
		.shadow(color: .black.opacity(dark ? 0.35 : 0.14), radius: side * 0.08, y: side * 0.04)
		.animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: symbol)
		.animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: tint)
		.accessibilityHidden(true)
	}

	/// A slow look round on a 4.4 second loop: left and right, with a little lift and the eyes
	/// leading the head.
	private static func sway(at time: TimeInterval) -> GazeFacePose {
		let phase = time.truncatingRemainder(dividingBy: 4.4) / 4.4 * 2 * .pi
		var face = GazeFacePose()
		face.turn = 0.32 * sin(phase)
		face.nod = 0.07 * sin(phase * 2 + .pi / 3)
		face.gaze = 0.35 * sin(phase + 0.5)
		return face
	}
}
