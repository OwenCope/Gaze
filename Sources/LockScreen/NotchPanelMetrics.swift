import AppKit
import Observation
import SwiftUI

/// The island's measurements, in one place.
///
/// Shared with the controller because the window has to be built big enough to hold what the
/// view will draw, and the two disagreeing is how the shadow ended up clipped against the
/// window's edge.
enum IslandMetrics {
	/// Between the housing and the card, so it reads as something the notch handed down
	/// rather than as the panel with its corners filed off.
	static let gap: CGFloat = 8
	/// Empty space below for the shadow to fall into.
	static let shadowRoom: CGFloat = 28

	/// A card the size of one of macOS's own notifications: the mark, and words beside it.
	static let height: CGFloat = 72
	static let radius: CGFloat = 24
	static let mark: CGFloat = 46
	static let padding: CGFloat = 13
	static let textGap: CGFloat = 12
	static let minWidth: CGFloat = 212
	static let maxWidth: CGFloat = 320
	/// With captions off there is only the mark, so the card is a square.
	static let squareSide: CGFloat = 84

	/// How far below the housing the window has to reach.
	static var dropHeight: CGFloat { gap + squareSide + shadowRoom }
	/// The widest card, the flares where it meets the screen's edge, and room to swell past
	/// its size on the way out.
	static var windowWidth: CGFloat { maxWidth + 48 }
}

/// The Dynamic Island's three shapes, the iPhone's: a pill at rest, a rounded square while the
/// mark is at work, and a wider one when there is something to read.
enum DynamicIslandMetrics {
	static let pill = CGSize(width: 122, height: 36)
	/// Grown out of a camera: a square round it, the camera at its top, a little room above it
	/// (as far as the screen's edge allows) and the mark in the middle of what is left.
	static let cameraSquare: CGFloat = 112
	static let cameraSquareRadius: CGFloat = 30
	static let cameraAbove: CGFloat = 6
	static let cameraMark: CGFloat = 46
	/// The camera's black runs across the square's whole top, as one bar, rather than only
	/// round the camera itself.
	static let cameraBand = false
	/// Floating under a notch: out of sight behind it at rest, this big, and once out the same
	/// square as round a camera, with the mark this far down it.
	static let floatingRest = CGSize(width: 64, height: 26)
	/// Floating on a screen with no notch and no camera in it, as Benteltje has it: high, over
	/// the menu bar, a bigger square with deeper corners and a bigger mark. Low under a notch
	/// that isn't there, it read as hanging from nothing.
	static let notchlessTop: CGFloat = 6.5
	static let notchlessSquare: CGFloat = 176
	/// Floating under a notch: as wide as the notch, never smaller than 150.
	static func notchedSquare(_ notchWidth: CGFloat) -> CGFloat { max(150, notchWidth) }
	static let notchlessMark: CGFloat = 0.62
	/// Waiting on the lock screen with nothing to do: a pill with the padlock, like iPhone's,
	/// instead of a still face that looked as if it were scanning. Narrower than the square,
	/// so starting a scan only ever grows it.
	static let idlePill = CGSize(width: 96, height: 28)
	static let notchlessIdlePill = CGSize(width: 150, height: 29.27)
	static let floatingMarkAt: CGFloat = 0.53
	/// Glass round a camera is dark glass, as the hardware it grows from is black: this much
	/// black over it at the middle of the transparency setting, more as it is turned down.
	static func cameraGlassDark(transparency: Double) -> Double {
		0.45 + (1 - min(1, max(0, transparency))) * 0.35
	}
	static let square: CGFloat = 118
	static let squareRadius: CGFloat = 38
	static let wordsHeight: CGFloat = 64
	static let maxWidth: CGFloat = 340
	/// Below the notch's bottom edge, or below the safe area top with no notch.
	static let topGap: CGFloat = 7
	static let pillMark: CGFloat = 22
	static let squareMark: CGFloat = 62
	static let wordsMark: CGFloat = 42
	static let shadowRoom: CGFloat = 40
	/// The mark at rest, in the black beside the camera.
	static let besideCamera: CGFloat = 19
	/// Size, radius and everything inside move on one spring, and it keeps its speed when a
	/// phase changes half way. Out with a little swell; back quicker and calmer, because
	/// nobody is waiting for that half.
	static func morph(opening: Bool) -> Animation {
		opening ? .spring(response: 0.4, dampingFraction: 0.74) : .spring(response: 0.34, dampingFraction: 0.8)
	}

	static var dropHeight: CGFloat { topGap + square + shadowRoom }
}

/// Carries the mark between its place beside the camera and its place in the card.
///
/// It stays small until it is past the camera's lower edge, then grows into the room below.
/// Growing at its own pace, its corner went behind the camera on the way.
/// A glass piece's place in the panel's SwiftUI morph, for pictures of the panel. The real
/// panel's glass is the window server's and morphs with its own shape, so it has none.
struct PanelGlassMorph: ViewModifier {
	let id: String
	let namespace: Namespace.ID
	var union = false
	let enabled: Bool

	func body(content: Content) -> some View {
		if !enabled {
			content
		} else if union {
			content.glassEffectID(id, in: namespace).glassEffectUnion(id: id, namespace: namespace)
				.glassEffectTransition(.identity)
		} else {
			content.glassEffectID(id, in: namespace).glassEffectTransition(.identity)
		}
	}
}

struct IslandMarkPath: ViewModifier, Animatable {
	var at: CGPoint
	var side: CGFloat
	/// The size it is laid out at; everything else is a scale of that.
	let natural: CGFloat
	/// Its size beside the camera, and where the camera ends. Nil with nothing to get past.
	let small: CGFloat
	let cameraBottom: CGFloat?

	var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
		get { .init(.init(at.x, at.y), side) }
		set { at = CGPoint(x: newValue.first.first, y: newValue.first.second); side = newValue.second }
	}

	func body(content: Content) -> some View {
		let room = cameraBottom.map { max(small, 2 * (at.y - $0 - 1)) } ?? side
		content
			.scaleEffect(max(1, min(side, room)) / natural)
			.position(at)
	}
}

/// The panel's timings, in one place.
///
/// They have to be shared, because the controller tears the window down on a timer and the
/// view animates on a curve — and when those two numbers lived apart they disagreed. The
/// teardown fired at 0.5s against a spring whose *response* alone was 0.58, so the last third
/// of every retract was cut off and the panel appeared to snap out of the notch.
enum NotchAnimation {

	/// Growing out. A spring, because the panel emerges from a physical object and should
	/// carry a little momentum doing it — and because a spring survives interruption, which
	/// matters when a face arrives while the panel is still on its way out.
	static let expand = Animation.spring(response: 0.4, dampingFraction: 0.8)
	/// The face, a beat behind the panel and settling rather than snapping into place.
	/// Benteltje's, from #113: on the way out it is gone quickly, before the panel closes over it.
	static let contentOpen = Animation.spring(response: 0.38, dampingFraction: 0.72)
	static let reducedDuration: TimeInterval = 0.14
	static let reduced = Animation.easeOut(duration: reducedDuration)
	static let feedback = Animation.easeOut(duration: 0.18)
	static let islandExpand = Animation.spring(response: 0.36, dampingFraction: 0.94)

	/// Going home. Ease-out, and quicker than the grow.
	///
	/// Two changes from `.smooth(duration: 0.55)`.
	///
	/// The curve: `.smooth` is SwiftUI's stock ease, and stock easings are too weak to read
	/// as deliberate — this is the strong ease-out (0.23, 1, 0.32, 1), which leaves
	/// immediately and settles slowly.
	///
	/// The duration: 550ms was longer than the grow, which is backwards. An entrance is the
	/// part somebody is waiting for; an exit is the part they have already stopped caring
	/// about, and holding a panel on screen for over half a second after its job is done is
	/// how a status indicator starts feeling like an obstacle.
	///
	/// Since then, eased at both ends and a little longer. The strong ease-out spent nearly
	/// all its motion in the first frames, so under a notch the panel seemed to shrink first
	/// and then creep in; drawn up evenly, it reads as going back into the notch.
	static let retractDuration: TimeInterval = 0.38
	static var retract: Animation {
		.timingCurve(0.32, 0, 0.18, 1, duration: retractDuration)
	}

	/// Between phases — the drop opening and closing as the state changes.
	///
	/// Ease-in-**out**, not ease-out: this is not something entering or leaving, it is the
	/// same object changing shape on screen, and movement between two on-screen states wants
	/// symmetry at both ends.
	static let phaseDuration: TimeInterval = 0.24
	static var phase: Animation {
		.timingCurve(0.4, 0, 0.2, 1, duration: phaseDuration)
	}

	/// How long the controller must leave the window alive after asking it to retract.
	/// The margin is for the frame the animation finishes on.
	static var teardownDelay: TimeInterval { max(retractDuration, phaseDuration) + 0.16 }
}

/// The one statement of how the semi-glass tint responds to its slider.
///
/// The lock screen panel and the settings preview both draw this; when the formula lived in
/// each separately they disagreed, and a preview that disagrees with the thing it previews
/// is worse than none.
enum NotchGlass {
	/// 0 = clear, 1 = opaque. Runs nearly the whole visible range so the slider does
	/// something at every position; clamped so a light-wallpaper boost can't flatten its
	/// top end into a single value.
	static func semiTint(transparency: Double, boost: Double) -> Double {
		min(0.96, 0.92 - 0.80 * transparency + boost)
	}

	/// Clearer than it was: a lower base tint so the wallpaper moves through it,
	/// with a specular edge over the glass so it still reads as a panel.
	static func liquidTint(boost: Double) -> Double {
		min(0.55, 0.20 + boost)
	}
}
