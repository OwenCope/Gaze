import AppKit
import Observation
import SwiftUI

/// Live state for the lock screen panel.
///
/// The phase lives in an observable model rather than being passed as a plain value,
/// because the panel is hosted in an `NSHostingView` that outlives any single phase.
/// Replacing the hosting view's `rootView` on each change destroys the SwiftUI view's
/// identity, which resets its `@State` and leaves the transitions with nothing to animate
/// between — the symptom is a glyph that appears, sits still, and vanishes.
@Observable
@MainActor
final class NotchCapsuleModel {
	enum Phase: Equatable {
		/// Screen is locked, nobody in frame. A padlock, no camera activity implied.
		case locked
		case scanning
		case notRecognised
		/// Gaze couldn't check at all: a camera that stopped, a missing model, a lockout,
		/// a changed password. Its own phase so the panel never says "Try again" about
		/// something trying again can't fix.
		case unavailable(String)
		/// Matched the enrolled face, but the anti-spoof model judged it a fake — a photo
		/// or a screen held to the camera. Its own phase, not `notRecognised`, because it
		/// is a different answer: "that is your face, but it isn't you here."
		case spoofRejected
		/// Recognised, and now being asked to prove they are present — blink, turn, nod.
		///
		/// Between the match and the password, and only when the user has asked for it. The
		/// object detector catches a device held in frame; this catches the case it cannot,
		/// a photograph filling the whole frame with no bezel to see. A photo cannot blink.
		///
		/// The prompt travels with the phase rather than being read from a model, because
		/// the panel is drawn by an `NSHostingView` in a different process context from the
		/// watcher that picks the action, and a shared observable across that boundary is a
		/// great deal of machinery for one short string.
		case challenge(prompt: String, symbol: String, hintX: CGFloat, hintY: CGFloat, pulses: Bool, isReturningToRest: Bool = false)
		/// The password has been submitted and macOS has not confirmed the unlock yet.
		/// Waiting, neutrally: the padlock stays closed and there is no tick.
		///
		/// A tick here would read as a completed unlock while the login window is still
		/// deciding. `.success` is autofill-only; confirmation arrives as `.unlocked`.
		case pending
		/// Autofill filled the password into a saved app. The tick.
		///
		/// The Mac unlock path never presents this between submission and confirmation —
		/// that gap is `.pending`. Collapsing the two announced an outcome the Mac had
		/// not confirmed yet.
		case success
		/// The Mac is actually open. The padlock lets go.
		///
		/// Separate from `pending` because they are separate events, and the gap between them
		/// is real: pending is this app saying "that was you, here is your password", and the
		/// padlock opening is the Mac agreeing. Collapsing the two meant the padlock opened
		/// while the login window was still deciding — announcing an outcome we had not been
		/// told yet.
		case unlocked

		/// Compact whenever the padlock is the thing being shown.
		///
		/// A panel that hangs open all the while the Mac is locked is a permanent lump
		/// under the notch; one that sits flush and grows when it has something to say is
		/// a status indicator.
		///
		/// Success and pending keep the panel open to carry the tick and the waiting words.
		/// Unlocked is back to resting: the panel is already on its way home and the
		/// padlock is the only thing left to say.
		var isCompact: Bool { self == .locked || self == .unlocked }

		/// The words shown beneath the mark while waiting for macOS to confirm the unlock.
		///
		/// Computed rather than stored so the words follow a language change while the panel
		/// is still up; a stored `let` would freeze whichever language was current first.
		static var pendingCaption: String { tr("Waiting for macOS", "正在等待 macOS") }
		/// Neutral waiting symbol: an hourglass, never a tick or an opening padlock.
		static let pendingSymbol = "hourglass"
		/// The words shown when the face does not match, with a retry cue.
		static var notRecognisedCaption: String { tr("Not recognised. Try again.", "未识别到面部，请重试。") }
		/// The mark's own symbol for a miss, matching the Settings face glyph.
		static let notRecognisedSymbol = "faceid"
		/// The words shown when the anti-spoof check refuses the attempt.
		///
		/// It does not say "photo": the detector looks for a phone, screen or print
		/// anywhere in frame, so a real face can be refused because of a monitor or a
		/// picture on the wall behind it. Naming a cause the app cannot be sure of
		/// accuses the owner of something they did not do. "Use your password" rather
		/// than "try again" because looking again will not clear it.
		static var spoofRejectedCaption: String { tr("Face rejected. Use your password.", "面部被拒绝，请使用密码。") }
		/// A blocked-by-a-check symbol, rather than one naming a cause.
		static let spoofRejectedSymbol = "exclamationmark.shield"
		/// The brief tick after Follow the light passes, so it is clear it worked.
		static var movementDoneCaption: String { tr("Done", "完成") }
		static let movementDoneSymbol = "checkmark"

		/// The words the panel shows, where the phase carries its own.
		var challengePrompt: String? {
			if case .challenge(let prompt, _, _, _, _, _) = self { return prompt }
			return nil
		}

		/// Every caption the panel can show: challenge words, the neutral pending
		/// message, or the two rejection captions. Other padlock-closed states
		/// carry no caption.
		var captionText: String? {
			if let prompt = challengePrompt { return prompt }
			if case .pending = self { return Self.pendingCaption }
			if case .notRecognised = self { return Self.notRecognisedCaption }
			if case .spoofRejected = self { return Self.spoofRejectedCaption }
			if case .unavailable(let message) = self { return message }
			return nil
		}

		/// The symbol beside the caption, if the phase carries one.
		var captionSymbol: String? {
			if case .challenge(_, let symbol, _, _, _, _) = self { return symbol }
			if case .pending = self { return Self.pendingSymbol }
			if case .notRecognised = self { return Self.notRecognisedSymbol }
			if case .spoofRejected = self { return Self.spoofRejectedSymbol }
			if case .unavailable = self { return "exclamationmark.triangle.fill" }
			return nil
		}

		/// An outward movement prompt with the gate's progress, in two-movement mode.
		///
		/// The first presentation reads "… · 1 of 2" and the second "… · 2 of 2", so a
		/// fresh prompt after a completed movement reads as progress rather than a reset.
		/// One-movement mode stays exactly as-is: with nothing to count, a suffix would
		/// be clutter. Return-to-rest prompts never pass through here — the animated
		/// return stays captionless by design.
		///
		/// Pure presentation: the gate keeps the count, and `reset()` clears it, so a
		/// reset can never leave a stale "2 of 2" behind — the next presentation is
		/// recomputed from the cleared gate.
		static func outwardPrompt(_ prompt: String, completedActions: Int, requiredActions: Int) -> String {
			guard requiredActions == 2 else { return prompt }
			return tr(
				"\(prompt) · \(completedActions + 1) of \(requiredActions)",
				"\(prompt) · 第 \(completedActions + 1) 步，共 \(requiredActions) 步")
		}

		/// How the mark should move to demonstrate the action, if it should.
		var challengeHint: (x: CGFloat, y: CGFloat, pulses: Bool)? {
			if case .challenge(_, _, let x, let y, let pulses, _) = self { return (x, y, pulses) }
			return nil
		}

		/// The action's own symbol, shown beside the words rather than instead of the face.
		var challengeSymbol: String? {
			if case .challenge(_, let symbol, _, _, _, _) = self { return symbol }
			return nil
		}

		var isReturningToRest: Bool {
			if case .challenge(_, _, _, _, _, let returning) = self { return returning }
			return false
		}

		/// What the mark in the panel announces to VoiceOver.
		///
		/// On the phase rather than on either mark, because there are two marks — the drawn
		/// head and the native unlock animation — and they must say the same thing. One
		/// statement of it is what stops them drifting.
		var markAccessibilityLabel: String {
			switch self {
			case .challenge(let prompt, _, _, _, _, _): prompt
			case .scanning: tr("Looking for your face", "正在寻找你的面部")
			case .pending: tr("Waiting for macOS", "正在等待 macOS")
			case .success: tr("Face verified", "面部验证通过")
			case .notRecognised: tr("Face not recognised. Try again.", "未识别到面部，请重试。")
			case .spoofRejected: tr("Face rejected. Use your password.", "面部被拒绝，请使用密码。")
			case .unavailable(let message): message
			case .locked: tr("Locked", "已锁定")
			case .unlocked: tr("Unlocked", "已解锁")
			}
		}
	}

	var phase: Phase = .scanning
	/// Deepen the tint when the wallpaper behind is light, or glass goes pale and the
	/// glyph disappears into it.
	var lightBehind = false
	/// Mirrors `Preferences.notchStyle`, captured when the panel is shown.
	var style: Preferences.NotchStyle = .normal
	/// Mirrors `Preferences.panelShape`, captured when the panel is shown.
	var shape: Preferences.PanelShape = .attached
	/// Mirrors `Preferences.glyphPlacement`.
	var glyphPlacement: Preferences.GlyphPlacement = .centred
	/// Mirrors `Preferences.nativeUnlockAnimation`, captured when the panel is shown.
	///
	/// Display only: it chooses which mark the panel draws, never whether Gaze checks a
	/// face or unlocks.
	var usesNativeAnimation = true
	/// Mirrors `Preferences.unlockAnimationColour`, captured when the panel is shown.
	var animationColour: Preferences.UnlockAnimationColour = .blue
	var transparency: Double = 0.5
	/// The glass's own colour as "RRGGBB", empty for none, and how much of it there is.
	var tint = ""
	var tintStrength: Double = 0.4
	/// How far the notch's black runs down a connected panel.
	var blackReach: Double = 0.5
	/// The wallpaper behind a picture of the panel (Settings, About, the tour), for its glass
	/// to bend. The real panel's glass draws from what is really behind it instead.
	var backdrop: GlassBackdrop?
	/// The panel's own window rather than a picture of it, so its glass can be the window
	/// server's, drawn from what is really behind the window.
	var isLiveWindow = false
	/// Mirrors `Preferences.showNotchCaptions`, captured when the panel is shown.
	/// Display only: captions reserve space only when enabled.
	var showsCaptions = true
	/// A picture of the panel rather than the panel: its mark stays on its first frame.
	var holdsStill = false
	/// Drives the grow-out and retract-back. False collapses the panel to the notch's own
	/// height, where it is hidden behind the cutout.
	var isExpanded = false
}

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
private struct PanelGlassMorph: ViewModifier {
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

private struct IslandMarkPath: ViewModifier, Animatable {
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

/// The panel that drops out of the notch while Gaze runs.
///
/// Shaped to read as the notch itself growing downwards: same width as the camera
/// housing, square across the top where it meets the cutout, rounded only along the
/// bottom — the way the Dynamic Island expands.
struct NotchCapsule: View {

	@Bindable var model: NotchCapsuleModel
	var width: CGFloat
	var height: CGFloat
	/// Top strip hidden behind the physical cutout. Content is centred below it.
	var notchInset: CGFloat = 0
	/// The physical cutout's width. The window is wider than it, and the difference is the
	/// screen either side of the camera housing — where a padlock can sit at menu bar height
	/// without dropping anything out of the notch at all.
	var cutoutWidth: CGFloat = 0
	/// False on screens without a physical notch, where Connected + Beside the camera
	/// falls back to the centred panel.
	var hasNotch: Bool = true
	/// Set when the cutout is an island with screen all round it, rather than a notch.
	var islandCutout: NotchMetrics.Cutout?
	/// Points of the panel's top hidden under a photographed lid's edge, in a picture of it.
	/// The flare grows by as much, so the part that shows keeps its whole curve.
	var hiddenTop: CGFloat = 0

	@Environment(\.accessibilityReduceMotion) private var systemReduceMotion
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency
	@Environment(\.colorSchemeContrast) private var contrast
	@Environment(\.notchReduceMotion) private var previewReduceMotion
	/// Shared morph space for the panel's glass pieces, so splits and rejoins reshape
	/// rather than swap. Visuals, shapes and timings are unchanged; this only coordinates.
	@Namespace private var panelGlass
	private var reduceMotion: Bool { systemReduceMotion || previewReduceMotion }
	// Reduce Motion skips the grow-out by reading as expanded, so opacity must never gate on isExpanded — that would blank the resting padlock.
	private var expanded: Bool { reduceMotion || model.isExpanded }

	/// Proportional to what is actually showing, not to the window.
	///
	/// This was a constant 15 derived from the window height, so a panel retracting through
	/// its last twenty points kept a 15pt radius on a shape only a few points tall — which
	/// is what made the retract go square and hard right before it vanished. Tying the
	/// radius to the visible drop lets it round off to nothing as the panel closes.
	/// Floored, not just derived.
	///
	/// A radius proportional to the drop goes to nothing as the panel retracts, and the last
	/// thing you see before it disappears is a hard-cornered rectangle. The floor keeps the
	/// resting lip rounded, which is the whole reason it hangs below the cutout at all.
	/// Capped at 26, not 15.
	///
	/// 15 was set when the panel was small, and on a fully dropped panel it reads as a
	/// square-cornered box — the corner is there but too tight to see against 160pt of
	/// height. The floor and the divisor are unchanged, so the retracting animation still
	/// keeps its rounded lip all the way down; only the ceiling moved.
	private var cornerRadius: CGFloat {
		guard !usesCompactBar else { return 9 }
		// The Notch tab rounds as Benteltje drew it: deep corners, about a third of its width,
		// so a nearly square tab reads as part of the housing rather than a box under it.
		if model.shape == .notch { return min(width * 0.31, max(10, max(0, shownHeight) * 0.48)) }
		return min(26, max(9, max(0, shownHeight) / 1.9))
	}

	/// How far the panel is out of the notch: none once it is folding back in.
	///
	/// The radius and the flares used the open height throughout, so a panel folding away
	/// kept its 26pt corners and 17pt flares all the way into a housing whose own corners are
	/// 9pt: it arrived a rounded blob on a squarer notch and snapped. Read from here they ease
	/// to the notch's own shape on the same curve as the fold.
	private var shownHeight: CGFloat { expanded ? visibleHeight : 0 }

	// MARK: - Island

	/// Whether this panel is the detached island rather than the attached drop.
	///
	/// Compact phases stay attached whatever the setting: the resting padlock lives in the
	/// menu bar band, and an island cannot be at rest — it is the thing that pops out.
	private var isIsland: Bool { model.shape == .dynamicIsland && showsDrop }

	private static var islandGap: CGFloat { IslandMetrics.gap }

	/// Whether the card has words beside the mark.
	/// Around a camera, never: the square shows the mark alone, as Face ID does on iPhone.
	private var islandSpeaks: Bool { islandCutout == nil && model.showsCaptions && panelTitle != nil }

	private var islandHeight: CGFloat { islandSpeaks ? IslandMetrics.height : IslandMetrics.squareSide }

	/// As wide as its words, measured, so the card animates as one number.
	private var islandWidth: CGFloat {
		guard islandSpeaks, let title = panelTitle else { return IslandMetrics.squareSide }
		let words = max(Self.textWidth(title, size: 13.5, weight: .semibold),
			panelSubtitle.map { Self.textWidth($0, size: 12, weight: .regular) } ?? 0)
		let wanted = IslandMetrics.padding * 2 + IslandMetrics.mark + IslandMetrics.textGap + words + 8
		return min(min(IslandMetrics.maxWidth, width - 16), max(IslandMetrics.minWidth, wanted.rounded(.up)))
	}

	/// Whether the phase is drawn as the resting bar rather than the dropped panel.
	///
	/// Normally this is just `phase.isCompact`, and every geometry decision below reads
	/// it here rather than the phase, so there is one answer to "which shape is drawn".
	///
	/// The one exception is the unlock. `.unlocked` collapses immediately in the drawn-head
	/// design because the padlock opening is the only thing left to say, and it says it
	/// from the bar — but the watcher keeps the panel alive for three seconds after the
	/// unlock (`LockWatcher.unlockAnimationDuration`), and the native animation has
	/// something worth showing for those three seconds: the tick. With it on, the panel
	/// stays dropped and plays that clip before retracting.
	///
	/// Guarded on the clips actually being in the bundle: a build without them falls
	/// straight through to the old behaviour rather than holding a panel open on an
	/// animation it cannot play.
	private var isCompactPhase: Bool {
		guard model.phase == .unlocked, model.usesNativeAnimation,
			NativeUnlockAssets.isAvailable(colour: model.animationColour)
		else { return model.phase.isCompact }
		return false
	}

	/// How far the top corners flare out into the screen edge.
	///
	/// Grows with the panel rather than being fixed. Collapsed, the panel is hidden behind
	/// the physical cutout and a flare there would put two curves on screen that belong to
	/// nothing; as it drops, the flare opens with it so the join is always the width of the
	/// thing it is joining.
	private var usesCompactBar: Bool { isIsland || isCompactPhase }

	// MARK: - Ear flank (Connected + Beside the camera)

	/// Connected with the mark beside the camera: black flanking the housing on both
	/// sides, never over it. The middle of the row is the physical cutout, so nothing
	/// is drawn there.
	///
	/// Only Connected offers the choice, and only on a screen with a physical notch to
	/// flank — without one this falls back to the centred panel, as before.
	private var isEarFlank: Bool {
		model.shape == .attached && model.glyphPlacement == .ear && hasNotch
	}

	private enum EarFlankMetrics {
		/// Black beside the cutout on each side. The resting silhouette is the cutout
		/// plus twice this, and grows only sideways from there.
		static let flank: CGFloat = 54
		/// The cutout's own height cannot change, so this is the visible black below it.
		static let heightBump: CGFloat = 8
		static let topRadius: CGFloat = 12
		static let bottomRadius: CGFloat = 12
		static let lockSize: CGFloat = 15
		static let faceSize: CGFloat = 30
		/// Past this width the caption truncates with an ellipsis. The window controller
		/// sizes the ear window for this, so the two must change together.
		static let maxCaptionWidth: CGFloat = 170
	}

	// MARK: - Dynamic Island

	/// A true floating capsule under the notch, on every Mac.
	private var isDynamicIsland: Bool { model.shape == .island }

	/// The one-line caption on the face-side flank. Only the phases that carry
	/// guidance show it here: challenge prompts and the two rejection captions. Pending
	/// and success keep the resting silhouette.
	///
	/// Same titles the island carries: the prompt without its " · N of M" step suffix,
	/// which the flank has no room for — the island splits that half into a subtitle.
	///
	/// `.scanning` and `.success` are the two it did *not* carry, and that omission is what
	/// moved the mark. The flank measured its width from whatever sentence was in hand, so
	/// a plain rejection — the first words an unchallenged scan ever sees — had to grow the
	/// silhouette underneath the mark by ~146pt at the very moment the failure animation
	/// began. A scan with a movement prompt had no such jump, because the prompt had
	/// already widened the bar: exactly the asymmetry between the two paths.
	///
	/// Everything but the closed padlock now speaks, so the bar opens once when the attempt
	/// starts and no later caption can ask it to move again.
	private var earCaption: String? {
		guard model.showsCaptions else { return nil }
		switch model.phase {
		case .challenge(let prompt, _, _, _, _, _) where !prompt.isEmpty:
			let parts = prompt.components(separatedBy: " · ")
			return parts.count > 1 ? parts.dropLast().joined(separator: " · ") : prompt
		case .scanning:
			return tr("Looking for you", "正在寻找你")
		case .pending:
			return NotchCapsuleModel.Phase.pendingCaption
		case .notRecognised:
			return NotchCapsuleModel.Phase.notRecognisedCaption
		case .spoofRejected:
			return NotchCapsuleModel.Phase.spoofRejectedCaption
		case .unavailable(let message):
			return message
		case .success, .unlocked:
			return tr("Unlocked", "已解锁")
		default:
			return nil
		}
	}

	/// The measured words for the face-side flank, capped so a long prompt cannot push
	/// the silhouette past its window. A number, not a hug, so the
	/// flank width below animates as one value instead of re-measuring text each frame.
	private var earMessageWidth: CGFloat {
		guard let caption = earCaption else { return 0 }
		return min(Self.textWidth(caption, size: 12, weight: .semibold), EarFlankMetrics.maxCaptionWidth)
	}

	/// The face-side flank widens only to carry a message: resting width plus the reserved
	/// words and the gap between face and text. No words, no widening.
	///
	/// Reserved at the *longest* message the flank can carry rather than measured from the
	/// one in hand, so the silhouette is one number for the whole attempt. Sizing it to the
	/// sentence made the bar itself the thing that moved: each caption's length became a
	/// different silhouette, and the mark's neighbours grew and shrank under it. The text
	/// still hugs its own measure inside that slot, so short words look natural — it is only
	/// the black behind them that stops changing.
	private var earFaceFlankWidth: CGFloat {
		guard earCaption != nil else { return EarFlankMetrics.flank }
		return EarFlankMetrics.flank + 6 + EarFlankMetrics.maxCaptionWidth
	}

	private var isEarUnlocked: Bool {
		model.phase == .success || model.phase == .unlocked
	}

	private var earNotchHeight: CGFloat { notchInset + EarFlankMetrics.heightBump }

	private var earLock: some View {
		Image(systemName: isEarUnlocked ? "lock.open.fill" : "lock.fill")
			.accessibilityLabel(model.phase.markAccessibilityLabel)
			.font(.system(size: EarFlankMetrics.lockSize, weight: .semibold))
			.foregroundStyle(.white)
			.contentTransition(.symbolEffect(.replace))
	}

	private var earFace: some View {
		NotchFaceMark(phase: model.phase, usesNativeAnimation: model.usesNativeAnimation,
			colour: model.animationColour, active: markPlays)
			.frame(width: EarFlankMetrics.faceSize, height: EarFlankMetrics.faceSize)
	}

	private var earShape: RoundedRectangle {
		RoundedRectangle(cornerRadius: EarFlankMetrics.topRadius, style: .continuous)
	}

	/// The silhouette fill, honouring Style like the island does.
	@ViewBuilder
	private var earSilhouette: some View {
		switch model.style {
		case .normal:
			earShape.fill(.black)
		case .liquidGlass:
			liquidSurface(earShape, outline: .rounded(EarFlankMetrics.topRadius))
		}
	}

	@ViewBuilder
	private var earBody: some View {
		HStack(spacing: 0) {
			earLock
				.frame(width: EarFlankMetrics.flank, height: earNotchHeight)
			// The physical cutout itself: reserved space, never drawn over.
			Spacer(minLength: 0)
				.frame(width: cutoutWidth)
			// The mark keeps the same place whether or not there are words beside it.
			//
			// It sat centred in the captionless slot and *led* the row when there were
			// words, so the padding that centres it disappeared the moment a message
			// arrived and took the mark 12pt sideways with it. A rejection is the one thing
			// that brings words to this flank — `.scanning` and `.success` carry none — so
			// it was the rejected animation that jumped while the accepted one sat still.
			//
			// The inset below is exactly the centring the captionless branch gets for free,
			// stated rather than derived, so the two agree.
			if let caption = earCaption {
				HStack(spacing: 6) {
					earFace
						.padding(.leading, (EarFlankMetrics.flank - EarFlankMetrics.faceSize) / 2)
					Text(caption)
						.font(.system(size: 12, weight: .semibold))
						.foregroundStyle(.white)
						.lineLimit(1)
						.truncationMode(.tail)
						.frame(width: earMessageWidth)
						.accessibilityHidden(true)
				}
				.frame(width: earFaceFlankWidth, height: earNotchHeight, alignment: .leading)
				.transition(.opacity)
			} else {
				earFace
					.frame(width: EarFlankMetrics.flank, height: earNotchHeight)
			}
		}
		.padding(.horizontal, 4)
		.background { earSilhouette.modifier(PanelGlassMorph(id: "ear", namespace: panelGlass, enabled: !model.isLiveWindow)) }
		// Only the face side grows, so matching clear space on the lock side keeps the
		// reserved gap centred on the camera instead of sliding left of it.
		.padding(.leading, earFaceFlankWidth - EarFlankMetrics.flank)
		.frame(height: earNotchHeight)
		.scaleEffect(expanded ? 1 : 0.94, anchor: .top)
		.opacity(expanded ? 1 : 0)
		.animation(reduceMotion ? nil : NotchAnimation.phase, value: earCaption ?? "")
		.animation(
			reduceMotion ? nil : (expanded ? NotchAnimation.expand : NotchAnimation.retract),
			value: "\(expanded)-\(earFaceFlankWidth)")
	}

	// MARK: - Dynamic island body

	private enum IslandForm { case pill, square, words }

	/// The iPhone's order: the pill opens into a square to look, widens to speak, opens again
	/// for the tick, and closes to a pill with the lock open.
	private var dynamicForm: IslandForm {
		// The Dynamic Island keeps one layout from looking to the tick, the face on the left
		// and the words beside it. Opening into a square, widening for words and closing back
		// to the square sent the face from the middle to the left and back again.
		if model.shape == .dynamicIsland {
			switch model.phase {
			case .locked, .pending: return .pill
			case .unlocked where !isDynamicSuccess: return .pill
			default: return panelTitle == nil ? .square : .words
			}
		}
		if isDynamicSuccess { return .square }
		switch model.phase {
		case .scanning: return .square
		// Floating stays the square from the scan to the tick: the face acts out each movement.
		// Narrowing to a strip of words for the prompt and back for the tick made it jump
		// between two shapes mid-unlock. Only a real message, like a camera fault, needs words.
		case .challenge, .notRecognised, .spoofRejected:
			return model.shape == .island || panelTitle == nil ? .square : .words
		case .unavailable: return panelTitle == nil ? .square : .words
		case .locked, .pending, .success, .unlocked: return .pill
		}
	}

	/// `.unlocked` is the tick only when the native animation is there to play it.
	private var isDynamicSuccess: Bool {
		model.phase == .success
			|| (model.phase == .unlocked && model.usesNativeAnimation
				&& NativeUnlockAssets.isAvailable(colour: model.animationColour))
	}

	private var markPlays: Bool { model.isExpanded && !isCompactPhase && !model.holdsStill }

	private var isDynamicUnlocked: Bool {
		model.phase == .success || model.phase == .unlocked
	}

	/// What the panel has to say. Movement prompts arrive with their step as a " · N of M"
	/// suffix (see `outwardPrompt`), which splits into a title and the line under it.
	private var panelTitle: String? {
		switch model.phase {
		case .challenge(let prompt, _, _, _, _, _) where !prompt.isEmpty:
			let parts = prompt.components(separatedBy: " · ")
			return parts.count > 1 ? parts.dropLast().joined(separator: " · ") : prompt
		case .scanning: return tr("Looking for you", "正在寻找你")
		case .notRecognised: return NotchCapsuleModel.Phase.notRecognisedCaption
		case .spoofRejected: return NotchCapsuleModel.Phase.spoofRejectedCaption
		case .unavailable(let message): return message
		case .success, .unlocked: return tr("Unlocked", "已解锁")
		default: return nil
		}
	}

	private var panelSubtitle: String? {
		switch model.phase {
		case .challenge(let prompt, _, _, _, _, _):
			let parts = prompt.components(separatedBy: " · ")
			return parts.count > 1 && !(parts.last ?? "").isEmpty ? parts.last : nil
		case .scanning: return tr("Look at your Mac", "看向你的 Mac")
		default: return nil
		}
	}

	private var dynamicSize: CGSize {
		switch dynamicForm {
		case .pill: return DynamicIslandMetrics.pill
		case .square: return CGSize(width: DynamicIslandMetrics.square, height: DynamicIslandMetrics.square)
		case .words:
			let words = max(Self.textWidth(panelTitle ?? "", size: 13.5, weight: .semibold),
				panelSubtitle.map { Self.textWidth($0, size: 12, weight: .regular) } ?? 0)
			let wanted = 12 + DynamicIslandMetrics.wordsMark + 11 + words + 24
			return CGSize(width: min(min(DynamicIslandMetrics.maxWidth, width - 8), max(190, wanted.rounded(.up))),
				height: DynamicIslandMetrics.wordsHeight)
		}
	}

	private static func textWidth(_ text: String, size: CGFloat, weight: NSFont.Weight) -> CGFloat {
		(text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width.rounded(.up)
	}

	/// Floating, for one moment of it: at rest a sliver of black out of sight behind the notch,
	/// out a square of glass just under it, grown the way the camera's square is on a Mac with
	/// screen all round its camera, or a card of words for a message.
	private struct FloatingLayout: Equatable {
		var size: CGSize
		var top: CGFloat
		var radius: CGFloat
		/// 1 at rest, when it is only more of the notch's black.
		var solid: Double
		var mark: CGPoint
		var markSide: CGFloat
		var wordsShown: Bool
		/// The idle pill's padlock, with the mark put away.
		var lockShown = false
	}

	private var floatingLayout: FloatingLayout {
		let rest = DynamicIslandMetrics.floatingRest
		guard expanded else {
			// Back into the housing it came from, as Dynamic Island goes: narrowing to the
			// notch's width, rising and turning black until it is the notch's own outline (or
			// the camera's island on PROLED), where nothing drawn can be seen. It grows back out
			// of the same shape. Ending as a small sliver behind the notch's middle read as
			// vanishing into a point rather than going home.
			if let island = islandCutout {
				return FloatingLayout(size: island.size, top: island.top, radius: island.size.height / 2, solid: 1,
					mark: CGPoint(x: island.size.width / 2, y: island.size.height / 2), markSide: 12, wordsShown: false)
			}
			if hasNotch {
				let housing = CGSize(width: max(40, cutoutWidth - 2), height: max(12, notchInset - 1))
				return FloatingLayout(size: housing, top: 0, radius: min(10, housing.height / 2), solid: 1,
					mark: CGPoint(x: housing.width / 2, y: housing.height / 2), markSide: 12, wordsShown: false)
			}
			return FloatingLayout(size: rest, top: 0, radius: rest.height / 2, solid: 1,
				mark: CGPoint(x: rest.width / 2, y: rest.height / 2), markSide: 12, wordsShown: false)
		}
		// No notch and no camera in the screen: high, over the menu bar.
		let notchless = !hasNotch && islandCutout == nil
		let top = notchless ? DynamicIslandMetrics.notchlessTop : notchInset + DynamicIslandMetrics.topGap
		if model.phase == .locked {
			let pill = notchless ? DynamicIslandMetrics.notchlessIdlePill : DynamicIslandMetrics.idlePill
			return FloatingLayout(size: pill, top: top, radius: pill.height / 2, solid: 1,
				mark: CGPoint(x: pill.width / 2, y: pill.height / 2), markSide: 12, wordsShown: false, lockShown: true)
		}
		if dynamicForm == .words {
			let size = dynamicSize
			return FloatingLayout(size: size, top: top, radius: size.height / 2, solid: 0,
				mark: CGPoint(x: 12 + DynamicIslandMetrics.wordsMark / 2, y: size.height / 2),
				markSide: DynamicIslandMetrics.wordsMark, wordsShown: true)
		}
		if notchless {
			let side = DynamicIslandMetrics.notchlessSquare
			return FloatingLayout(size: CGSize(width: side, height: side), top: top, radius: side * 0.31, solid: 0,
				mark: CGPoint(x: side / 2, y: side / 2), markSide: side * DynamicIslandMetrics.notchlessMark, wordsShown: false)
		}
		// Under a notch (not a camera in the screen): Benteltje's square, as wide as the notch,
		// hanging just below it. The 112-point camera square was made for PROLED's island and
		// looked small and lost under a notch.
		if islandCutout == nil {
			let side = DynamicIslandMetrics.notchedSquare(cutoutWidth)
			return FloatingLayout(size: CGSize(width: side, height: side), top: top, radius: side * 0.31, solid: 0,
				mark: CGPoint(x: side / 2, y: side / 2), markSide: side * DynamicIslandMetrics.notchlessMark, wordsShown: false)
		}
		let side = DynamicIslandMetrics.cameraSquare
		return FloatingLayout(size: CGSize(width: side, height: side), top: top,
			radius: DynamicIslandMetrics.cameraSquareRadius, solid: 0,
			mark: CGPoint(x: side / 2, y: side * DynamicIslandMetrics.floatingMarkAt),
			markSide: DynamicIslandMetrics.cameraMark, wordsShown: false)
	}

	@ViewBuilder
	private func floatingSurface(_ at: FloatingLayout) -> some View {
		let shape = RoundedRectangle(cornerRadius: at.radius, style: .continuous)
		switch model.style {
		case .normal:
			shape.fill(.black)
		case .liquidGlass:
			// Black at rest like the notch it hides behind, then, out, black at the top melting
			// into clear glass below. The camera's square is dark all over to lose the camera in
			// it; with no camera in this one, that only made it a black tile.
			liquidSurface(shape, outline: .rounded(at.radius), blackDownTo: 0, solid: at.solid)
		}
	}

	/// The mark and the words, each with one place per shape.
	///
	/// Both are always there and only ever move, fade or scale. The mark in particular is
	/// one view throughout, so its animation is never torn down and started again half way.
	private var dynamicBody: some View {
		let at = floatingLayout
		let words = max(0, at.size.width - 12 - DynamicIslandMetrics.wordsMark - 11 - 18)
		return ZStack {
			Image(systemName: "lock.fill")
				.font(.system(size: 12, weight: .semibold))
				.foregroundStyle(.white)
				.accessibilityHidden(true)
				.opacity(at.lockShown ? 1 : 0)
				.blur(radius: at.lockShown || reduceMotion ? 0 : 4)
				.position(x: 11 + 6, y: at.size.height / 2)

			panelWords(titleSize: 13.5)
				.frame(width: words, alignment: .leading)
				.opacity(at.wordsShown ? 1 : 0)
				.blur(radius: at.wordsShown || reduceMotion ? 0 : 4)
				.position(x: 12 + DynamicIslandMetrics.wordsMark + 11 + words / 2, y: at.size.height / 2)

			NotchFaceMark(phase: model.phase, usesNativeAnimation: model.usesNativeAnimation,
				colour: model.animationColour, active: markPlays)
				.frame(width: DynamicIslandMetrics.squareMark, height: DynamicIslandMetrics.squareMark)
				.scaleEffect(at.markSide / DynamicIslandMetrics.squareMark)
				.position(at.mark)
				// Out with the square, and gone in a tenth of a second going back in, before it
				// reaches the notch, as round the camera.
				.animation(reduceMotion ? nil : .easeOut(duration: expanded && !at.lockShown ? 0.24 : 0.1)) {
					$0.opacity(expanded && !at.lockShown ? 1 : 0)
				}
		}
		.frame(width: at.size.width, height: at.size.height)
		.background { floatingSurface(at).modifier(PanelGlassMorph(id: "dynamic", namespace: panelGlass, enabled: !model.isLiveWindow)) }
		// Words arriving mid-morph stay inside the island instead of spilling past it.
		.clipShape(RoundedRectangle(cornerRadius: at.radius, style: .continuous))
		// Two shadows, as #113 has them: a close one that gives the edge, a wide one for the lift.
		.shadow(color: .black.opacity(at.solid == 1 ? 0 : 0.16), radius: 3, y: 1)
		.shadow(color: .black.opacity(at.solid == 1 ? 0 : 0.24), radius: 20, y: 10)
		// One layer, so size, radius and contents stay in step.
		.geometryGroup()
		.padding(.top, at.top)
		// Behind the notch at rest; with no notch to hide in, it fades as it goes.
		.opacity(expanded || hasNotch ? 1 : 0)
		.animation(reduceMotion ? NotchAnimation.reduced : DynamicIslandMetrics.morph(opening: at.solid == 0), value: at)
	}

	/// The title and the line under it, shared by the card and the island.
	private func panelWords(titleSize: CGFloat) -> some View {
		ZStack(alignment: .leading) {
			VStack(alignment: .leading, spacing: 1) {
				if let title = panelTitle {
					Text(title)
						.font(.system(size: titleSize, weight: .semibold))
						.foregroundStyle(.white)
				}
				if let subtitle = panelSubtitle {
					Text(subtitle)
						.font(.system(size: 12))
						.foregroundStyle(.white.opacity(0.66))
				}
			}
			// The old words are gone before the new ones rise: crossed, the two were unreadable.
			.id("\(panelTitle ?? "")|\(panelSubtitle ?? "")")
			.transition(reduceMotion ? .opacity : .asymmetric(
				insertion: .opacity.combined(with: .offset(y: 5)).animation(.easeOut(duration: 0.22).delay(0.1)),
				removal: .opacity.combined(with: .offset(y: -4)).animation(.easeIn(duration: 0.1))))
		}
		.lineLimit(1)
		.truncationMode(.tail)
		.accessibilityHidden(true)
	}

	// MARK: - The island that is the cutout

	private var isNativeIsland: Bool { model.shape == .dynamicIsland }

	/// Where everything in the island is, for one moment of it.
	private struct IslandLayout: Equatable {
		var size: CGSize
		/// How far down the card is the hardware's black before it starts turning to glass.
		var header: CGFloat = 0
		/// 1 at rest, when the island is only more of the cutout.
		var solid: Double = 0
		/// Gap above the island, for a cutout that floats clear of the screen's edge.
		var top: CGFloat
		var flare: CGFloat
		var radius: CGFloat
		var lock: CGPoint
		var lockShown: Bool
		var mark: CGPoint
		var markSide: CGFloat
		var words: CGRect
		var wordsShown: Bool
		/// Where a camera sits in the card. Only the camera is black then: the glass round it
		/// stays clear, with no fall of black down from the top.
		var camera: CGRect? = nil
	}

	/// The Dynamic Island on this screen's own hardware.
	///
	/// The black round the camera is the island at rest, with the mark on the left of it and the
	/// lock on the right. To speak it grows down and out from there as one shape, and the mark
	/// drops from beside the camera to its place in the card, never passing behind it. On a notch it hangs from
	/// the screen's edge; a cutout that is an island already keeps all four corners and its own
	/// place on the screen; with no cutout at all the same pill floats under the menu bar.
	private var islandLayout: IslandLayout {
		let notched = hasNotch && islandCutout == nil
		let wing: CGFloat = 38
		let top: CGFloat = notched ? 0 : islandCutout?.top ?? 5
		let head: CGFloat = notched ? max(24, notchInset) : islandCutout?.size.height ?? 34
		let bar = (hasNotch ? cutoutWidth : 46) + wing * 2
		let out = islandIsOut

		guard out else {
			// Round a camera the pill stays only the camera at rest, and grows straight into the
			// square when Gaze looks: widening into a bar first put a step in between.
			if let camera = islandCutout {
				return IslandLayout(
					size: camera.size, header: camera.size.height, solid: 1, top: camera.top, flare: 0,
					radius: camera.size.height / 2,
					lock: CGPoint(x: camera.size.width / 2, y: camera.size.height / 2), lockShown: false,
					mark: CGPoint(x: camera.size.width / 2, y: camera.size.height / 2), markSide: DynamicIslandMetrics.besideCamera,
					words: CGRect(x: camera.size.width / 2, y: 0, width: 0, height: camera.size.height), wordsShown: false,
					camera: CGRect(origin: .zero, size: camera.size))
			}
			let width = expanded ? bar : max(24, hasNotch ? cutoutWidth : 46)
			return IslandLayout(
				size: CGSize(width: width, height: head), header: head, solid: 1, top: top, flare: notched && expanded ? 6 : 0,
				radius: notched ? 11 : head / 2,
				lock: CGPoint(x: expanded ? width - wing / 2 - 1 : width / 2, y: head / 2), lockShown: expanded,
				mark: CGPoint(x: expanded ? wing / 2 + 1 : width / 2, y: head / 2), markSide: DynamicIslandMetrics.besideCamera,
				words: CGRect(x: width / 2, y: 0, width: 0, height: head), wordsShown: false)
		}
		if let camera = islandCutout {
			// The camera's own black grows straight down into a square round it, as Face ID
			// does on iPhone: the camera in its top, the mark in the middle from the scan to the
			// tick, nothing beside it.
			let side = DynamicIslandMetrics.cameraSquare
			let above = min(DynamicIslandMetrics.cameraAbove, camera.top)
			let header = above + camera.size.height
			let mark = DynamicIslandMetrics.cameraMark
			return IslandLayout(
				size: CGSize(width: side, height: side), header: header, top: camera.top - above, flare: 0,
				radius: DynamicIslandMetrics.cameraSquareRadius,
				lock: CGPoint(x: side / 2, y: header / 2), lockShown: false,
				mark: CGPoint(x: side / 2, y: header + (side - header) * 0.45), markSide: mark,
				words: CGRect(x: side / 2, y: header, width: 0, height: side - header), wordsShown: false,
				camera: DynamicIslandMetrics.cameraBand
					? CGRect(x: 0, y: 0, width: side, height: header)
					: CGRect(x: (side - camera.size.width) / 2, y: above, width: camera.size.width, height: camera.size.height))
		}
		let body: CGFloat = islandSpeaks ? 64 : 74
		// With a cutout in the way the card starts below it; without one it is only the card.
		let header: CGFloat = hasNotch ? head - 4 : 0
		let width = max(hasNotch ? bar + 8 : 0, islandSpeaks ? islandWidth : 108)
		let height = header + body + (hasNotch ? 6 : 4)
		let middle = header + body / 2
		let lead: CGFloat = 16
		return IslandLayout(
			size: CGSize(width: width, height: height), header: header, top: top, flare: notched ? 12 : 0, radius: 30,
			lock: CGPoint(x: width - wing / 2 - 5, y: head / 2), lockShown: false,
			mark: CGPoint(x: islandSpeaks ? lead + IslandMetrics.mark / 2 : width / 2, y: middle), markSide: IslandMetrics.mark,
			words: CGRect(x: lead + IslandMetrics.mark + IslandMetrics.textGap, y: header,
				width: max(0, width - lead * 2 - IslandMetrics.mark - IslandMetrics.textGap + 4), height: body),
			wordsShown: islandSpeaks)
	}

	@ViewBuilder
	private func islandSurface<S: Shape>(_ shape: S, outline: GlassOutline, at: IslandLayout) -> some View {
		if model.style == .liquidGlass, let camera = at.camera {
			// Dark glass: black from the top, so the camera is lost in it as the square grows, and
			// dark all the way down, so the black reads as the glass's own depth, not a bar on it.
			liquidSurface(shape, outline: outline, blackDownTo: at.header, solid: at.solid)
				.overlay { shape.fill(.black.opacity(DynamicIslandMetrics.cameraGlassDark(transparency: model.transparency))) }
				.overlay(alignment: .topLeading) {
					// A band across the top is square below; the camera alone is its own capsule.
					Group {
						if DynamicIslandMetrics.cameraBand && islandIsOut { Rectangle().fill(.black) } else { Capsule().fill(.black) }
					}
						.frame(width: camera.width, height: camera.height)
						.offset(x: camera.minX, y: camera.minY)
						.allowsHitTesting(false)
				}
				.clipShape(shape)
		} else if model.style == .liquidGlass {
			liquidSurface(shape, outline: outline, blackDownTo: at.header, solid: at.solid)
		} else {
			shape.fill(.black)
		}
	}

	/// The lock beside the camera. Both drawings are there and cross over: a symbol swapping
	/// itself runs on its own clock, and was left hanging outside the island as it folded.
	private func islandLock(_ at: IslandLayout) -> some View {
		ZStack {
			Image(systemName: "lock.fill").opacity(isDynamicUnlocked ? 0 : 1)
			Image(systemName: "lock.open.fill").opacity(isDynamicUnlocked ? 1 : 0)
		}
		.font(.system(size: 12, weight: .semibold))
		.foregroundStyle(.white)
		.accessibilityHidden(true)
		.opacity(at.lockShown ? 1 : 0)
		.blur(radius: at.lockShown || reduceMotion ? 0 : 5)
		.position(at.lock)
	}

	private var nativeIslandBody: some View {
		let at = islandLayout
		let hangs = at.top == 0
		return ZStack(alignment: .topLeading) {
			islandLock(at)

			panelWords(titleSize: 13.5)
				.frame(width: at.words.width, height: at.words.height, alignment: .leading)
				.opacity(at.wordsShown ? 1 : 0)
				.blur(radius: at.wordsShown || reduceMotion ? 0 : 6)
				.position(x: at.words.midX, y: at.words.midY)

			// One mark from first to last. Its size is a scale of the largest, so it is never
			// laid out again on the way and its own animation carries straight through.
			NotchFaceMark(phase: model.phase, usesNativeAnimation: model.usesNativeAnimation,
				colour: model.animationColour, active: markPlays)
				.frame(width: IslandMetrics.mark, height: IslandMetrics.mark)
				.modifier(IslandMarkPath(at: at.mark, side: at.markSide, natural: IslandMetrics.mark,
					small: DynamicIslandMetrics.besideCamera, cameraBottom: hasNotch ? islandCutout?.size.height ?? notchInset : nil))
				// Round a camera the pill at rest is only the camera: the mark comes out of it with
				// the square and goes back in with it. Going in it is gone in a tenth of a second,
				// before it reaches the camera: faded on the shape's spring, its lower arc was
				// still showing under the camera as it passed, like a smile.
				.animation(reduceMotion ? nil : .easeOut(duration: isIsland && expanded ? 0.24 : 0.1)) {
					$0.opacity(islandCutout != nil && !islandIsOut ? 0 : 1)
				}
		}
		.frame(width: at.size.width, height: at.size.height)
		.background {
			if hangs {
				let shape = NotchPanelShape(topRadius: at.flare, bottomRadius: at.radius)
				islandSurface(shape, outline: .panel(shape), at: at).padding(.horizontal, -at.flare)
			} else {
				let shape = RoundedRectangle(cornerRadius: at.radius, style: .continuous)
				islandSurface(shape, outline: .rounded(at.radius), at: at)
			}
		}
		.geometryGroup()
		.padding(.top, at.top)
		.opacity(expanded || hasNotch ? 1 : 0)
		.animation(reduceMotion ? NotchAnimation.reduced : DynamicIslandMetrics.morph(opening: at.solid == 0), value: at)
	}

	private var flareRadius: CGFloat {
		// The resting bar reaches out beside the notch, so where it meets the screen's edge it
		// curves in a little too rather than meeting it at a hard corner. Only once it is out:
		// tucked behind the cutout, a curve there would belong to nothing.
		let resting: CGFloat = expanded && hasNotch && !isIsland ? 8 : 0
		let flare = min(17, max(resting, (usesCompactBar ? restingBarHeight - notchInset : shownHeight) / 2.4))
		return flare > 0 ? flare + hiddenTop : 0
	}

	private var shape: NotchPanelShape {
		NotchPanelShape(topRadius: flareRadius, bottomRadius: cornerRadius)
	}

	/// The visible screen either side of the cutout, in whichever shape is currently drawn.
	private var earWidth: CGFloat { max(0, (compactBarWidth - cutoutWidth) / 2) }

	var body: some View {
		// The glass crop is measured from the panel view, not the screen, so the Settings
		// preview lines up as well as the lock screen does.
		capsuleBody.coordinateSpace(.named(GlassBackdrop.space))
	}

	private var capsuleBody: some View {
		// One morph space for every glass piece below: the container coordinates
		// the glassEffectID identities while layout and timings stay as they are.
		//
		// Pictures of the panel only. The real panel's glass is the window server's, which the
		// container does not morph but holds as a picture of itself: on the way back into the
		// notch that picture stayed at the old size, a glass ghost with the panel shrinking
		// inside it, and its rim landed on the notch a step behind the shape.
		Group {
			if model.isLiveWindow {
				capsuleStack
			} else {
				GlassEffectContainer(spacing: 12) { capsuleStack }
			}
		}
	}

	private var capsuleStack: some View {
			ZStack(alignment: .top) {
			// Grows downward out of the cutout and retracts back into it. Collapsed, the
			// shape is exactly the notch's height, so it is completely hidden behind the
			// physical cutout — nothing appears or disappears, it emerges.
			// The bar is always drawn in the attached and island modes. The ear flank
			// draws its own flanking silhouette instead (see earBody), and the
			// dynamic island draws its own floating capsule (see dynamicBody).
			//
			// Island mode used to draw the island *instead* of it, which left the padlock
			// standing on bare menu bar with nothing behind it — the chip's ground is the
			// bar, and taking the bar away took the ground with it. The bar is the notch;
			// the island is a thing the notch hands down. Both, always.
			if isEarFlank {
				earBody
			} else if isDynamicIsland {
				dynamicBody
			} else if isNativeIsland {
				nativeIslandBody
			} else {
				background
					.modifier(PanelGlassMorph(id: "panel", namespace: panelGlass, union: true, enabled: !model.isLiveWindow))
				// Widened by the flare on each side, not narrowed by it.
				//
				// `NotchPanelShape` insets its body to leave room for the flares, so
				// passing `backgroundWidth` straight through made the panel's body 2×12pt
				// narrower than it had been — the walls moved inward and the panel stopped
				// lining up with the cutout. Adding the flare back on means the body stays
				// exactly `backgroundWidth` and the wings extend beyond it, which is what
				// "flared" is supposed to mean.
				.frame(
					// With the card out the bar folds back into the housing it came from: its
					// padlock has been handed down, and two black wings with nothing on them
					// are only clutter beside it.
					width: (islandIsOut && hasNotch ? cutoutWidth : expanded && usesCompactBar ? compactBarWidth : backgroundWidth) + flareRadius * 2,
					height: expanded
						? (isIsland ? restingBarHeight : currentHeight)
						: notchInset)
			}

			// Locked: a padlock beside the cutout, at menu bar height.
			//
			// It used to hang below the notch on a stub of panel, which is the one place it
			// could not go — the drop is the *active* state, so a resting padlock sitting in
			// it said the panel was doing something when it was doing nothing. Notch apps
			// put a resting indicator in the screen either side of the housing instead, and
			// that is space this window already covers.
		// The padlock stays closed for the wait: pending shows the waiting words in the
		// drop and the same padlock shut where it has sat all along. Only the confirmed
		// unlock opens it.
			if !isEarFlank && !isDynamicIsland && !isNativeIsland {
				lockChip
					// Always positioned against the *resting* bar, never the panel.
					//
					// This used `backgroundWidth`, which is the resting bar while compact and
					// the full window once a panel drops — so the padlock slid outward the
					// moment scanning began, ending up further left than the ear it had been
					// sitting in. The bar it belongs to does not move, so neither should it.
					.frame(width: compactBarWidth, alignment: .leading)
					// Beside the Notch tab, which is only as wide as the housing, the padlock
					// floated on its own next to it: the tab's own mark says enough while it is down.
					.opacity(expanded && !islandIsOut && !(model.shape == .notch && showsDrop) ? 1 : 0)
					.transition(.opacity)
			}

			if showsDrop && !isNativeIsland && !isEarFlank && !isDynamicIsland {
				VStack(spacing: 7) {
					content
						.frame(width: glyphSide, height: glyphSide)
					challengeCaption
				}
					.animation(reduceMotion ? nil : NotchAnimation.feedback, value: model.phase.captionText)
					// Centred in the solid band — not the whole window (whose top third is
					// behind the cutout) and not the whole visible drop (whose lower part
					// fades to clear, which would dissolve the glyph along with it).
					.padding(.top, glyphTop)
					.opacity(expanded ? 1 : 0)
					.scaleEffect(expanded || reduceMotion ? 1 : 0.86, anchor: .top)
					// Out before the panel is, so the panel never closes over a glyph that
					// is still solid — that overlap is what made the retract look like two
					// separate events instead of one.
					.animation(reduceMotion ? nil : (expanded ? NotchAnimation.contentOpen : NotchAnimation.feedback), value: expanded)
			}
		}
		.frame(width: width, height: height, alignment: .top)
		// Separate transactions: expand/retract timing for the drop, quicker
		// feedback timing for phase and caption changes.
		.animation(
			reduceMotion ? nil : (expanded ? NotchAnimation.expand : NotchAnimation.retract),
			value: expanded)
		.animation(
			reduceMotion ? nil : NotchAnimation.feedback,
			value: [String(describing: isCompactPhase), model.phase.captionText ?? ""].joined(separator: "|"))
		.symbolEffectsRemoved(reduceMotion)
	}

	private var showsChallengeCaption: Bool {
		model.showsCaptions && model.phase.captionText != nil
	}

	private var hidesReturnCaption: Bool {
		model.phase.isReturningToRest && !reduceMotion
	}

	/// The caption's words, and its step ("1 of 2") pulled out to be drawn as dots.
	static func captionParts(_ caption: String) -> (words: String, step: (current: Int, total: Int)?) {
		guard let cut = caption.range(of: " · ", options: .backwards) else { return (caption, nil) }
		let numbers = caption[cut.upperBound...].split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
		guard numbers.count == 2, numbers[1] > 1, (1...numbers[1]).contains(numbers[0]) else { return (caption, nil) }
		return (String(caption[..<cut.lowerBound]), (numbers[0], numbers[1]))
	}

	private var challengeCaption: some View {
		ZStack {
			if showsChallengeCaption, let prompt = model.phase.captionText {
				let parts = Self.captionParts(prompt)
				// The words on one line, the step under them as dots like a page indicator:
				// "· 1 of 2" on the end made one long line that ran to the panel's edges.
				VStack(spacing: 6) {
					HStack(spacing: 5) {
						if let symbol = model.phase.captionSymbol {
							Image(systemName: symbol)
								.font(.system(size: 10.5, weight: .bold))
								// The words beside it already animate on change; without this the
								// glyph was the one thing that cut. Directional rather than magic:
								// a movement prompt and a rejection share no shape to morph.
								.contentTransition(.symbolEffect(.replace.downUp))
								.accessibilityHidden(true)
						}
						Text(parts.words)
							.font(.system(size: 12, weight: .semibold))
							.multilineTextAlignment(.center)
							.lineLimit(2)
							.minimumScaleFactor(0.85)
							.fixedSize(horizontal: false, vertical: true)
					}
					if let step = parts.step {
						HStack(spacing: 4) {
							ForEach(1...step.total, id: \.self) { index in
								Capsule()
									.fill(.white.opacity(index <= step.current ? 0.95 : 0.3))
									.frame(width: index == step.current ? 12 : 5, height: 5)
							}
						}
					}
				}
				.padding(.horizontal, 10)
				.foregroundStyle(.white)
				.opacity(hidesReturnCaption || !model.showsCaptions ? 0 : 1)
				// Always hidden: GazeFaceMark already announces this same text, so
				// exposing the caption would read every state twice.
				.accessibilityHidden(true)
				.id(prompt)
				.transition(
					.asymmetric(
						insertion: .move(edge: .bottom).combined(with: .opacity),
						removal: .move(edge: .top).combined(with: .opacity)))
			}
		}
	}


	/// The panel body.
	///
	/// Three styles, chosen in Settings: solid black, or black at a chosen opacity over a
	/// blurred material. The material is applied here rather than relying on `.glassEffect`
	/// to sample the wallpaper — this window lives in its own SkyLight space, so there is
	/// nothing behind it in the compositor for a material to blur, and unbacked glass falls
	/// back to a pale grey slab on a dark lock screen.
	private var background: some View {
		Group {
			switch model.style {
			case .normal:
				// Genuinely opaque, and genuinely *un-faded*.
				//
				// This used to be masked to clear at the bottom like the other two, which
				// meant the one style whose whole promise is "solid black, indistinguishable
				// from the cutout" was neither solid nor black below its first third. It
				// looked washed next to the glass styles it was supposed to contrast with.
				shape.fill(.black)

			case .liquidGlass:
				// The real macOS 26 material — it refracts and picks up what is behind
				// it rather than just being a dark tint over a blur.
				// Apple's glass ends in a lit rim, which is the best part of it, so only the
				// drawn one fades away at the foot.
				if model.isLiveWindow || (model.backdrop != nil && GlassBackdrop.usesSystemGlass) {
					liquidSurface(shape, outline: .panel(shape))
						// At rest the bar is the notch made wider, black like the housing: its last
						// point of glass lit a rim along its foot that showed the notch's own corners
						// through it, two shapes where there should be one.
						.overlay {
							shape.fill(.black)
								.animation(reduceMotion ? nil : NotchAnimation.feedback) {
									$0.opacity(isCompactPhase && !isIsland ? 1 : 0)
								}
								.allowsHitTesting(false)
						}
				} else {
					liquidSurface(shape, outline: .panel(shape))
						.mask { fade }
				}
			}
		}
	}

	/// Fades to clear toward the bottom, so a glass panel has no visible end and reads as
	/// the notch extending rather than a rectangle stuck under it.
	///
	/// Only while it is extending. The resting bar sits inside the menu bar band, where a
	/// fade has nothing to resolve into — it just softens the one edge that should be as
	/// crisp as the housing it continues, and every other notch app's bar is crisp there.
	private var fade: some View {
		// Applied only when this shape *is* the panel that hangs below the housing.
		//
		// In island and ear modes the background is the resting bar and nothing more — the
		// island is a separate object below it, and on the ear nothing drops at all. A
		// gradient meant for a tall panel was dissolving the bottom third of a shape exactly
		// one notch tall, so the bar came out visibly shorter than the housing beside it.
		// Stating the condition positively is what stops this needing fixing once per mode.
		let stops: [Gradient.Stop] =
			barIsTheDrop
			? [
				.init(color: .black, location: 0),
				.init(color: .black, location: 0.36),
				.init(color: .black.opacity(0.72), location: 0.55),
				.init(color: .black.opacity(0.38), location: 0.76),
				.init(color: .black.opacity(0.12), location: 0.92),
				.init(color: .clear, location: 1),
			]
			: [
				.init(color: .black, location: 0),
				.init(color: .black, location: 1),
			]
		return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
	}

	private var glassTint: Double {
		NotchGlass.semiTint(transparency: model.transparency, boost: lightWallpaperBoost)
	}

	/// Liquid glass follows the Transparency slider too: clearer as it rises.
	/// Scaled rather than direct, so full transparency stays a panel, not a hole.
	private var liquidTint: Double {
		min(0.6, max(0, NotchGlass.liquidTint(boost: lightWallpaperBoost) * (1.2 - model.transparency)))
	}

	/// The Liquid Glass surface in any of the panel's shapes.
	///
	/// The real panel's is the window server's, from what is really behind it. A picture of
	/// the panel draws its glass over the wallpaper it is shown on. Reduce Transparency or
	/// Increase Contrast gets the solid panel.
	private func liquidSurface<S: Shape>(
		_ shape: S, outline: GlassOutline, blackDownTo header: CGFloat? = nil, solid: Double = 0
	) -> some View {
		liquidMaterial(shape, outline: outline, blackDownTo: header, solid: solid)
			// Into the notch as the notch: black as it folds in, clearing to glass as it opens.
			// Folding in as glass, its rim bent whatever sat under the housing into a stripe
			// that rode up into it.
			.overlay {
				shape.fill(.black)
					// Black before the fold is half done; clear only once the panel is out. The
					// timing is the opacity's alone: given to the whole layer it moved the black's
					// shape on its own curve too, and two panels slid together on every open.
					.animation(reduceMotion ? nil : (expanded ? .easeInOut(duration: 0.45) : .easeOut(duration: 0.18))) {
						$0.opacity(expanded ? 0 : 1)
					}
					.allowsHitTesting(false)
			}
	}

	@ViewBuilder
	private func liquidMaterial<S: Shape>(
		_ shape: S, outline: GlassOutline, blackDownTo header: CGFloat?, solid: Double
	) -> some View {
		if reduceTransparency || contrast == .increased {
			shape.fill(.black)
				.overlay { shape.stroke(.white.opacity(0.18), lineWidth: 1).clipShape(shape) }
		} else if model.isLiveWindow {
			// The window server's glass, clear, from whatever is really behind the panel: the
			// lock screen, then the desktop as the Mac unlocks, bent at the rim.
			systemGlass(nil, shape: shape, outline: outline, header: header, solid: solid)
		} else if let backdrop = model.backdrop {
			if GlassBackdrop.usesSystemGlass {
				systemGlass(backdrop, shape: shape, outline: outline, header: header, solid: solid)
			} else {
				WallpaperGlass(
					backdrop: backdrop, shape: shape, outline: outline, lightBehind: model.lightBehind)
			}
		} else {
			Color.clear.glassEffect(
				.clear.tint(.black.opacity(liquidTint)),
				in: shape)
				.overlay { liquidEdge(over: shape) }
		}
	}

	/// The glass the lock screen and the desktop share: from the wallpaper, or live with none.
	private func systemGlass<S: Shape>(
		_ backdrop: GlassBackdrop?, shape: S, outline: GlassOutline, header: CGFloat?, solid: Double
	) -> some View {
		SystemGlass(backdrop: backdrop, shape: shape, outline: outline,
			transparency: model.transparency, colour: Color(notchHex: model.tint), strength: model.tintStrength,
			reach: model.blackReach, notch: header ?? notchInset, lightBehind: model.lightBehind,
			startsBlack: header != nil, solid: solid)
	}

	/// Specular edge over liquid glass, so the clearer tint still reads as a panel.
	private func liquidEdge<S: Shape>(over shape: S) -> some View {
		// The dark panel recipe from the macOS 27 Figma kit, kept to what reads on a tinted
		// panel: light bands inside the top and bottom edges and thin side rims. Centred
		// strokes clipped to the shape, so they sit inside like strokeBorder but work for
		// the custom panel shape too.
		GeometryReader { _ in
			ZStack {
				shape.stroke(
					LinearGradient(
						colors: [.white.opacity(0.45), .white.opacity(0.08), .white.opacity(0.18)],
						startPoint: .top, endPoint: .bottom),
					lineWidth: 1)
				ForEach([CGFloat(-1.25), 1.25], id: \.self) { offset in
					shape.stroke(.white.opacity(0.14), lineWidth: 0.5)
						.offset(x: offset)
						.mask {
							LinearGradient(colors: [.black, .clear],
								startPoint: offset > 0 ? .leading : .trailing, endPoint: .center)
						}
				}
			}
			.clipShape(shape)
		}
		.allowsHitTesting(false)
	}

	/// Extra black mixed in when the wallpaper behind the panel is bright.
	///
	/// `lightBehind` was computed on every show — `WallpaperBrightness.isLight(on:)`, set
	/// on the model, and then read by nothing at all. The whole point of measuring it is
	/// this: over a pale wallpaper both glass styles wash out and a white glyph on them has
	/// almost no contrast left. Only the two translucent styles use it; `.normal` is already
	/// solid black and has nothing to gain.
	private var lightWallpaperBoost: Double { model.lightBehind ? 0.22 : 0 }

	/// The padlock, in the screen beside the cutout.
	///
	/// A bare glyph, with nothing behind it.
	///
	/// It used to sit in a circle — `black 0.55` over `.ultraThinMaterial`, ringed in white.
	/// Every one of those layers was working against it: a translucent dark fill laid over a
	/// band that is *already* black comes out **lighter** than its surroundings, so the
	/// container read as a grey disc stuck onto the notch, and the ring drew a hard outline
	/// around the blob. It looked applied, not built in.
	///
	/// The band it stands on is the panel's own black, so there is nothing to separate the
	/// glyph from — it can simply be drawn into the bar. That is the whole difference
	/// between a status indicator and a sticker.
	private var lockChip: some View {
		Image(systemName: model.phase == .unlocked ? "lock.open.fill" : "lock.fill")
			.accessibilityLabel(model.phase.markAccessibilityLabel)
			.font(.system(size: 11, weight: .semibold))
			// White, not green. This is the menu bar's own vocabulary — the padlock beside
			// the cutout is a status glyph like the ones to its right, and those are never
			// coloured. Green was borrowed from a confirmation panel that no longer exists.
			.foregroundStyle(.white)
			// The shackle morphs rather than the glyph swapping, so it reads as one padlock
			// opening rather than two icons exchanged.
			.contentTransition(.symbolEffect(.replace.magic(fallback: .replace.downUp)))
			// The one mechanical beat in an otherwise smooth sequence: a lock lets go all at
			// once.
			.symbolEffect(.bounce.up, options: .speed(0.9), value: model.phase == .unlocked)
			// No chip behind it.
			//
			// It briefly had one, added when the resting panel was hidden behind the housing
			// and the padlock was left standing on bare wallpaper with nothing to read
			// against. Now that the panel is back to full width, the glyph stands on the
			// panel's own black again — and a translucent dark chip laid over black comes out
			// *lighter* than what surrounds it, which is what made it look like a sticker
			// pasted next to the notch rather than part of it.
			//
			// Optically centred in the bar it stands on, lip included — centring it on the
			// housing alone pushed it up against the top edge once the bar grew.
			.frame(width: earWidth, height: restingBarHeight)
	}

	/// Flush with the cutout while resting, the full drop once it is scanning.
	///
	/// The 11pt lip this had was almost the entire overhang: the notch is 32pt tall and a
	/// notch app's bar sits flush with it, so anything hanging below shows as a second shape
	/// behind the first. Nothing hangs below now — the resting bar occupies the menu bar band
	/// and no more, and its corners round *within* that band, which is what the radius floor
	/// is for.
	private var currentHeight: CGFloat {
		isCompactPhase ? restingBarHeight : height
	}

	/// The bar that carries the padlock: the housing's height plus a single point.
	///
	/// It looked short once, but that was the bottom fade dissolving its lower third rather
	/// than the height being wrong — and a 12pt lip added to "fix" it made the bar hang below
	/// the notch, which is worse than either.
	///
	/// The one point is not a fudge. Flush leaves the bar's bottom edge and the housing's on
	/// exactly the same line, and any rounding in either direction shows as a hairline of
	/// wallpaper between them; a point of overlap guarantees they meet.
	private var restingBarHeight: CGFloat { notchInset + 1 }

	/// Narrower while resting, full width once it drops.
	///
	/// Deliberately smaller than the bar a notch app draws over the same area. Dynamic Lake
	/// Pro's is about 276pt across and flush with the menu bar; ours resting inside that
	/// disappears under it entirely, instead of peeking out a few points wider and lower and
	/// reading as a second notch behind the first.
	///
	/// It still has to look right on its own, so this is a smaller version of the same shape
	/// rather than nothing at all — rounded, ears either side of the housing, just tighter.
	private var backgroundWidth: CGFloat {
		// Going home: narrow to the cutout, so the whole shape ends up behind the housing.
		//
		// The retract used to bring the height down to the menu bar band and stop there,
		// leaving the bar's ears — 36pt either side of the camera housing — sitting on open
		// menu bar. Those are visible screen, so ordering the window out made them disappear
		// in one frame: the height animated beautifully and then the last of it went *boop*.
		//
		// Collapsing the width as well means the bar slides in behind the cutout and there is
		// nothing left on screen to pop when the window goes.
		guard expanded else { return cutoutWidth }
		return isCompactPhase ? compactBarWidth : width
	}

	/// The bar at rest: the housing plus a short ear either side.
	private var compactBarWidth: CGFloat {
		// The Notch tab is only as wide as the housing, but its resting bar still reaches past
		// it for the padlock: the window leaves room either side for that.
		model.shape == .notch ? cutoutWidth + 2 * Self.restingEar : min(width, cutoutWidth + 2 * Self.restingEar)
	}

	/// Screen either side of the housing that the resting bar covers.
	private static let restingEar: CGFloat = 36

	/// The part of the panel that actually shows below the cutout.
	private var visibleHeight: CGFloat { currentHeight - notchInset }

	/// Whether the island is currently down out of the notch.
	/// Idle on the lock screen the camera's square goes back to being only the camera.
	private var islandIsOut: Bool { isIsland && expanded && model.phase != .locked }

	/// True when the background shape is the panel that hangs below the housing, rather than
	/// just the bar the padlock sits on.
	private var barIsTheDrop: Bool { showsDrop && !isIsland }

	/// Whether anything drops out of the notch at all.
	///
	/// The ear flank and the dynamic island carry their captions inline, so neither
	/// uses the drop.
	private var showsDrop: Bool { !isCompactPhase }

	/// Vertical room the challenge caption needs in the drop — held whether or not a
	/// caption is currently showing.
	///	///
	/// Reserving it on the caption's *presence* is what made the mark change size and
	/// position the instant a prompt cleared, which is the same instant the unlock animation
	/// begins: the tick appeared larger and lower than the face that had just been there, so
	/// the whole mark seemed to jump. The band is now always held, so the mark is one size in
	/// every phase of the drop and only the caption fades in and out beneath it.
	private static let captionBand: CGFloat = 28
	private var glyphSide: CGFloat {
		model.shape == .dynamicIsland
			? (islandSpeaks ? IslandMetrics.mark : IslandMetrics.squareSide * 0.62)
			: min(width, max(0, visibleHeight - Self.captionBand)) * 0.68
	}

	/// Sits high in the drop, where the panel is still dark enough to carry it.
	private var glyphTop: CGFloat {
		guard !isIsland else {
			// Centred, because an island has no fade to stay clear of and no housing to sit
			// under — it is a panel in its own right.
			return notchInset + Self.islandGap + (islandHeight - glyphSide) / 2
		}
		return notchInset + max(6, (visibleHeight - glyphSide - Self.captionBand) / 2)
	}

	private var content: some View {
		NotchFaceMark(phase: model.phase, usesNativeAnimation: model.usesNativeAnimation,
			colour: model.animationColour, active: markPlays)
			.frame(width: glyphSide, height: glyphSide)
	}
}

