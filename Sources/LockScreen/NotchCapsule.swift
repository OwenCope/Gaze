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
		/// Password or Touch ID opened the Mac: the resting lock island plays the
		/// iPhone-style padlock and ring animation before it goes home.
		case opening

		/// Compact whenever the padlock is the thing being shown.
		///
		/// A panel that hangs open all the while the Mac is locked is a permanent lump
		/// under the notch; one that sits flush and grows when it has something to say is
		/// a status indicator.
		///
		/// Success keeps the panel open to carry the tick.
		/// Unlocked is back to resting: the panel is already on its way home and the
		/// padlock is the only thing left to say.
		var isCompact: Bool { self == .locked || self == .unlocked || self == .opening }
		/// The words shown when the face does not match, with a retry cue.
		static let notRecognisedCaption = "Not recognised. Try again."
		/// The mark's own symbol for a miss, matching the Settings face glyph.
		static let notRecognisedSymbol = "faceid"
		/// The words shown when the anti-spoof check refuses the attempt.
		///
		/// It does not say "photo": the detector looks for a phone, screen or print
		/// anywhere in frame, so a real face can be refused because of a monitor or a
		/// picture on the wall behind it. Naming a cause the app cannot be sure of
		/// accuses the owner of something they did not do. "Use your password" rather
		/// than "try again" because looking again will not clear it.
		static let spoofRejectedCaption = "Face rejected. Use your password."
		/// A blocked-by-a-check symbol, rather than one naming a cause.
		static let spoofRejectedSymbol = "exclamationmark.shield"
		/// The brief tick after Follow the light passes, so it is clear it worked.
		static let movementDoneCaption = "Done"
		static let movementDoneSymbol = "checkmark"

		/// The words the panel shows, where the phase carries its own.
		var challengePrompt: String? {
			if case .challenge(let prompt, _, _, _, _, _) = self { return prompt }
			return nil
		}

		/// Every caption the panel can show: challenge words or the two rejection
		/// captions. Other padlock-closed states carry no caption.
		var captionText: String? {
			if let prompt = challengePrompt { return prompt }
			if case .notRecognised = self { return Self.notRecognisedCaption }
			if case .spoofRejected = self { return Self.spoofRejectedCaption }
			if case .unavailable(let message) = self { return message }
			return nil
		}

		/// The symbol beside the caption, if the phase carries one.
		var captionSymbol: String? {
			if case .challenge(_, let symbol, _, _, _, _) = self { return symbol }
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
			return "\(prompt) · \(completedActions + 1) of \(requiredActions)"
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
			case .scanning: "Looking for your face"
			case .pending: "Unlocking"
			case .success: "Face verified"
			case .notRecognised: "Face not recognised. Try again."
			case .spoofRejected: "Face rejected. Use your password."
			case .unavailable(let message): message
			case .locked: "Locked"
			case .unlocked, .opening: "Unlocked"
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
	/// Mirrors `Preferences.minimalized`: the notched panel uses the compact
	/// Dynamic Island layout in the notch shape.
	var isMinimalized = false
	/// Mirrors `Preferences.glyphPlacement`.
	var glyphPlacement: Preferences.GlyphPlacement = .centred
	/// Mirrors `Preferences.nativeUnlockAnimation`, captured when the panel is shown.
	///
	/// Display only: it chooses which mark the panel draws, never whether Gaze checks a
	/// face or unlocks.
	var usesNativeAnimation = true
	/// Mirrors `Preferences.unlockAnimationColour`, captured when the panel is shown.
	var animationColour: Preferences.UnlockAnimationColour = .blue
	var transparency: Double = 0.3
	/// The wallpaper behind the window, for drawing Liquid Glass on the lock screen where
	/// system glass has nothing to sample. Nil falls back to `.glassEffect`.
	var backdrop: GlassBackdrop?
	/// Mirrors `Preferences.showNotchCaptions`, captured when the panel is shown.
	/// Display only: captions reserve space only when enabled.
	var showsCaptions = true
	/// Drives the grow-out and retract-back. False collapses the panel to the notch's own
	/// height, where it is hidden behind the cutout.
	var isExpanded = false
	/// True while the controller is hiding the panel, so the floating island can
	/// collapse into its pill before the window is removed.
	var isClosing = false
	/// True once the pill has formed and should fade away quickly.
	var isFadingOut = false
}

/// The island's measurements, in one place.
///
/// Shared with the controller because the window has to be built big enough to hold what the
/// view will draw, and the two disagreeing is how the shadow ended up clipped against the
/// window's edge.
enum IslandMetrics {
	/// Between the housing and the island, so it reads as a separate object rather than as
	/// the panel with its corners filed off.
	static let gap: CGFloat = 8

	/// Empty space below the island for its shadow to fall into.
	static let shadowRoom: CGFloat = 40

	/// Height and top offset of the compact island capsule. At 150pt wide, 29.27pt
	/// tall gives the 123:24 capsule shape of the reference pill, 6.5pt below the top.
	static let dynamicIslandHeight: CGFloat = 29.27
	static let dynamicIslandTopInset: CGFloat = 6.5
	/// The idle lock-screen pill: wider than the compact capsule, with a small
	/// padlock near the leading edge, like the iPhone lock screen island.
	static let lockedIslandWidth: CGFloat = 150
	static let lockedIslandGlyphInset: CGFloat = 11

	/// The window's drop for an island of a given cutout width.
	static func dropHeight(cutoutWidth: CGFloat) -> CGFloat {
		gap + cutoutWidth + shadowRoom
	}
}

/// Shape of the attached notch outline on notched screens: a short wing each side of
/// the camera housing, with flared top corners shared by the resting bar and the active
/// drop, rounded along the bottom.
enum NotchBarMetrics {
	static let wing: CGFloat = 36
	static let topFlare: CGFloat = 10
	static let bottomRadius: CGFloat = 12

	static func outerWidth(cutoutWidth: CGFloat) -> CGFloat {
		cutoutWidth + 2 * (wing + topFlare)
	}
}

/// The panel's timings, in one place.
///
/// They have to be shared, because the controller tears the window down on a timer and the
/// view animates on a curve — and when those two numbers lived apart they disagreed. The
/// teardown fired at 0.5s against a spring whose *response* alone was 0.58, so the last third
/// of every retract was cut off and the panel appeared to snap out of the notch.
enum NotchAnimation {

	/// Growing out. A soft spring with a little bounce, like Apple's own panel
	/// openings, and one that survives interruption when a face arrives mid-open.
	static let expand = Animation.spring(response: 0.5, dampingFraction: 0.72)
	static let reducedDuration: TimeInterval = 0.14
	static let reduced = Animation.easeOut(duration: reducedDuration)
	static let feedback = Animation.easeOut(duration: 0.18)
	/// The mark arrives slightly behind the panel and settles rather than snapping.
	static let contentOpen = Animation.spring(response: 0.38, dampingFraction: 0.7)
	static let islandExpand = Animation.spring(response: 0.5, dampingFraction: 0.7)
	/// Floating panel collapsing into the idle lock pill, and opening again. A soft
	/// spring with almost no overshoot, so the two shapes read as one object.
	static let islandMorph = Animation.spring(response: 0.42, dampingFraction: 0.86)
	/// Closing into the resting pill: quicker than opening, with almost no bounce.
	static let islandCollapseDuration: TimeInterval = 0.16
	static let islandCollapse = Animation.timingCurve(0.32, 0, 0.2, 1, duration: islandCollapseDuration)
	static let islandFadeDuration: TimeInterval = 0.10
	static let islandFade = Animation.easeOut(duration: islandFadeDuration)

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
	static let retractDuration: TimeInterval = 0.22
	static var retract: Animation {
		.timingCurve(0.23, 1, 0.32, 1, duration: retractDuration)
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
/// Shaped to read as the notch itself growing: the resting bar flares outward at the top
/// corners with a short wing either side of the housing, and the active drop keeps the
/// cutout's width with the same flared shoulders and a rounded bottom.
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
		usesCompactBar ? 9 : min(width * 0.31, max(10, max(0, visibleHeight) * 0.48))
	}

	// MARK: - Island

	/// Whether this panel is the detached island rather than the attached drop.
	///
	/// Compact phases stay attached whatever the setting: the resting padlock lives in the
	/// menu bar band, and an island cannot be at rest — it is the thing that pops out.
	private var isIsland: Bool { model.shape == .island && showsDrop }

	/// The idle lock pill drawn in the same view as the floating panel.
	private var floatingIsLocked: Bool { model.phase == .locked || model.phase == .opening }

	/// The floating island's opening morphs its real size from a wide pill into a
	/// tall rounded square, and the idle phase shrinks that same shape into the lock
	/// pill. Layout animation is used instead of a scale transform so the icon inside
	/// is never squashed.
	private var floatingWidth: CGFloat {
		if model.isClosing { return IslandMetrics.lockedIslandWidth }
		if floatingIsLocked { return IslandMetrics.lockedIslandWidth }
		return islandIsOut || reduceMotion ? islandWidth : islandWidth * 1.45
	}
	private var floatingHeight: CGFloat {
		if model.isClosing { return IslandMetrics.dynamicIslandHeight }
		if floatingIsLocked { return IslandMetrics.dynamicIslandHeight }
		return islandIsOut || reduceMotion ? islandHeight : islandHeight * 0.38
	}
	private var floatingCornerRadius: CGFloat {
		if model.isClosing || floatingIsLocked { return IslandMetrics.dynamicIslandHeight / 2 }
		return islandIsOut || reduceMotion
			? min(islandWidth, islandHeight) * 0.31
			: floatingHeight / 2
	}
	private var floatingShape: RoundedRectangle {
		RoundedRectangle(cornerRadius: floatingCornerRadius, style: .continuous)
	}

	/// One dimension, used for both.
	/// As wide as the housing it comes out of.
	///
	/// It was a fraction of the window, and the window is deliberately wider than the cutout
	/// — so the island came out narrower than the notch and read as unrelated to it. Matching
	/// the cutout is what makes it look like the thing the notch handed down.
	private var islandSide: CGFloat {
		let available = height - IslandMetrics.dynamicIslandTopInset - Self.islandShadowRoom
		return max(0, min(cutoutWidth > 0 ? cutoutWidth : width * 0.52, available))
	}

	private static var islandShadowRoom: CGFloat { IslandMetrics.shadowRoom }

	private var islandHeight: CGFloat { islandSide }
	private var islandWidth: CGFloat { islandSide }

	/// Nebulark's gradient: black at the top running into green at the bottom.
	///
	/// Green only ever appears while the island is doing something — it has no resting
	/// state — so this keeps the rule the rest of the app follows, that green means Gaze
	/// and nothing else, while taking the look he built.
	/// Two gradients, not one, because they were two jobs sharing a stop list.
	///
	/// Turning the green down also turned the *black* down — the stops ran from black at the
	/// top to green at the bottom, so the bottom of the panel had nothing dark left in it and
	/// the glass simply showed the wallpaper through. Over a bright desktop the island came
	/// out pale blue.
	///
	/// The dark keeps the panel legible from top to bottom. The green is a separate wash on
	/// top of it, so it can be dialled to a hint without taking the ground with it.
	private var islandTint: LinearGradient {
		LinearGradient(
			stops: [
				.init(color: .black.opacity(0.94 + lightWallpaperBoost), location: 0),
				.init(color: .black.opacity(0.90 + lightWallpaperBoost), location: 0.45),
				.init(color: .black.opacity(0.84 + lightWallpaperBoost), location: 1),
			],
			startPoint: .top,
			endPoint: .bottom)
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
		model.shape == .attached && !model.isMinimalized && model.glyphPlacement == .ear && hasNotch
	}

	/// The notched panel in its compact, Dynamic Island-like layout.
	private var isMinimalNotch: Bool {
		model.shape == .attached && model.isMinimalized
	}

	/// The attached bar belongs to a notched screen. A floating Dynamic Island
	/// on a plain screen must not draw a notch above itself.
	private var showsNotchBar: Bool {
		!(model.shape == .island && !hasNotch)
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
	private var isDynamicIsland: Bool { model.shape == .dynamicIsland }

	private enum DynamicIslandMetrics {
		static let restingWidth: CGFloat = 126
		/// Matches Apple's MacBook Pro Dynamic Island height; with something to say the
		/// island grows only in width.
		static let restingHeight: CGFloat = IslandMetrics.dynamicIslandHeight
		static let activeHeight: CGFloat = IslandMetrics.dynamicIslandHeight
		static let successWidth: CGFloat = 170
		static let edgeInset: CGFloat = 12
		static let glyphSize: CGFloat = 14
		static let restingFaceSize: CGFloat = 20
		static let activeFaceSize: CGFloat = 24
		/// Past this total width the words truncate.
		static let maxWidth: CGFloat = 340
		/// One spring for every change of size, so width, height and radius move as one.
		static let morph = Animation.spring(response: 0.4, dampingFraction: 0.82)
		/// The small celebratory scale on success, up and back.
		static let successPulse = Animation.spring(response: 0.32, dampingFraction: 0.6)
	}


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
			return "Looking for you"
		case .pending:
			return nil
		case .notRecognised:
			return NotchCapsuleModel.Phase.notRecognisedCaption
		case .spoofRejected:
			return NotchCapsuleModel.Phase.spoofRejectedCaption
		case .unavailable(let message):
			return message
		case .success, .unlocked:
			return "Unlocked"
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
		Image(systemName: (model.phase == .opening || isEarUnlocked) ? "lock.open.fill" : "lock.fill")
			.accessibilityLabel(model.phase.markAccessibilityLabel)
			.contentTransition(.symbolEffect(.replace.downUp))
			.animation(reduceMotion ? nil : .snappy(duration: 0.3),
				value: model.phase == .opening || isEarUnlocked)
			.font(.system(size: EarFlankMetrics.lockSize, weight: .semibold))
			.foregroundStyle(.white)
	}

	private var earFace: some View {
		NotchFaceMark(phase: model.phase, usesNativeAnimation: model.usesNativeAnimation,
			colour: model.animationColour, active: model.isExpanded && !isCompactPhase)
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
		case .semiLiquidGlass:
			earShape
				.fill(.black.opacity(glassTint))
				.background { earShape.fill(.ultraThinMaterial) }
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
		.background { earSilhouette.glassEffectID("ear", in: panelGlass).glassEffectTransition(.identity) }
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

	/// The island's celebratory state: only `.success`. A face unlock (`.unlocked`) shows
	/// the same opening padlock pill as a password or Touch ID unlock.
	private var isDynamicSuccess: Bool {
		model.phase == .success
	}

	private var isDynamicUnlocked: Bool {
		model.phase == .success || model.phase == .unlocked
	}

	/// Locked, opening and unlocked all use the wide padlock pill, so its size stays the
	/// same from rest through the opening animation.
	private var isDynamicLockPill: Bool {
		model.phase == .locked || model.phase == .opening || model.phase == .unlocked
	}

	/// Padding for the row that lines the glyph up with the idle lock pill.
	private var dynamicRowInset: CGFloat {
		IslandMetrics.lockedIslandGlyphInset - (20 - DynamicIslandMetrics.glyphSize) / 2
	}

	/// Short caption that fits the 150 pt pill. Long prompts use compact words; the
	/// full sentence is still announced by VoiceOver.
	///
	/// Ignores the caption setting on purpose: the island's whole job is to carry the state,
	/// and with captions off it stayed empty while scanning.
	private var dynamicTitle: String? {
		switch model.phase {
		case .challenge(let prompt, _, _, _, _, _) where !prompt.isEmpty:
			let base = prompt.components(separatedBy: " · ").first ?? prompt
			return Self.compactPrompt(base)
		case .scanning:
			return "Looking for you"
		case .notRecognised:
			return "Try again"
		case .spoofRejected:
			return "Use password"
		case .unavailable(let message):
			return Self.compactUnavailable(message)
		case .success:
			return "Unlocked"
		default:
			return nil
		}
	}

	private static func compactPrompt(_ prompt: String) -> String {
		switch prompt {
		case "Turn slightly left", "Turn your head left":
			return "Turn left"
		case "Turn slightly right", "Turn your head right":
			return "Turn right"
		case "Nod your head":
			return "Nod"
		case "Open your mouth":
			return "Open mouth"
		case "Follow the light with your eyes", "Follow the light":
			return "Follow light"
		case "Return to your starting position", "Return to centre", "Look back at the middle":
			return "Look ahead"
		case "Open your eyes":
			return "Open eyes"
		case "Relax your mouth":
			return "Relax mouth"
		case "Face the camera to retry", "Face the camera":
			return "Face camera"
		default:
			return prompt
		}
	}

	private static func compactUnavailable(_ message: String) -> String {
		if message.contains("paused") { return "Paused" }
		if message.contains("Too many") { return "Locked out" }
		if message.contains("password changed") { return "Check password" }
		if message.contains("camera") { return "Camera issue" }
		if message.contains("check faces") { return "Check Gaze" }
		if message.contains("type your password") { return "Password failed" }
		return "Unavailable"
	}

	/// The compact minimalized pill keeps one size in every state: the same 150 x 29.27
	/// pill as the lock pill.
	private var dynamicHeight: CGFloat { DynamicIslandMetrics.restingHeight }
	private var dynamicWidth: CGFloat { IslandMetrics.lockedIslandWidth }

	private static func textWidth(_ text: String, size: CGFloat, weight: NSFont.Weight) -> CGFloat {
		(text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width.rounded(.up)
	}

	/// A capsule honouring Style, the way the ear pill did.
	@ViewBuilder
	private var dynamicSilhouette: some View {
		let shape = Capsule(style: .continuous)
		switch model.style {
		case .normal:
			shape.fill(.black)
		case .semiLiquidGlass:
			shape
				.fill(.black.opacity(glassTint))
				.background { shape.fill(.ultraThinMaterial) }
		case .liquidGlass:
			liquidSurface(shape, outline: .capsule)
		}
	}

	/// The glyph on the leading end: the movement's own symbol while a prompt is up,
	/// otherwise the lock, opening on success.
	@ViewBuilder
	private var dynamicGlyph: some View {
		Image(systemName: model.phase.challengeSymbol ?? dynamicLockSymbol)
			.accessibilityHidden(true)
			.font(.system(size: DynamicIslandMetrics.glyphSize, weight: .semibold))
			// Green only on success, as a checkmark in circle: the rest of the time
			// the glyph is a status mark, and colour there would spend the
			// confirmation colour before anything is confirmed.
			.foregroundStyle(isDynamicSuccess ? Theme.faceID : .white)
			.contentTransition(.symbolEffect(.replace.downUp))
			.animation(reduceMotion ? nil : .snappy(duration: 0.3), value: dynamicLockSymbol)
			.symbolEffect(.bounce.up, options: .speed(0.9), value: model.phase == .unlocked)
			.frame(width: 20)
	}

	/// Success ends on a green checkmark in circle; every other state keeps the lock vocabulary.
	private var dynamicLockSymbol: String {
		if isDynamicSuccess { return "checkmark.circle.fill" }
		if model.phase == .opening || isDynamicUnlocked { return "lock.open.fill" }
		return "lock.fill"
	}

	/// One row for every state: glyph, words when there are any, companion. Nothing is
	/// swapped out between states — only the words come and go — so the companion's
	/// renderer is never torn down and rebuilt mid-animation, which is what made the
	/// morph stutter.
	private var dynamicContentRow: some View {
		HStack(spacing: 6) {
			dynamicGlyph
			if let title = dynamicTitle, !isDynamicLockPill {
				Text(title)
					.font(.system(size: 12, weight: .semibold))
					.foregroundStyle(.white)
					.lineLimit(1)
					.minimumScaleFactor(0.75)
					.frame(maxWidth: .infinity, alignment: .leading)
					.accessibilityHidden(true)
					.transition(
						.asymmetric(
							insertion: .move(edge: .bottom).combined(with: .opacity),
							removal: .move(edge: .top).combined(with: .opacity)))
			} else {
				Spacer(minLength: 0)
			}
			if !isDynamicLockPill {
				NotchFaceMark(phase: model.phase, usesNativeAnimation: model.usesNativeAnimation,
					colour: model.animationColour, active: model.isExpanded && !isCompactPhase)
					.frame(width: 20, height: 20)
			}
		}
	}

	/// Whether the floating view should be visible. Locked shows whenever the panel is
	/// open; active phases show when the island is out. A compact non-locked phase
	/// (unlocked with the native clips off) stays hidden, as it did before.
	private var floatingVisible: Bool {
		if floatingIsLocked { return expanded || model.isClosing }
		return islandIsOut || model.isClosing
	}

	/// The idle lock glyph, near the leading edge of the pill.
	private var floatingLockGlyph: some View {
		HStack(spacing: 0) {
			Image(systemName: model.phase == .opening ? "lock.open.fill" : "lock.fill")
				.accessibilityLabel(model.phase.markAccessibilityLabel)
				.accessibilityHidden(!floatingIsLocked)
				.contentTransition(.symbolEffect(.replace.downUp))
				.animation(reduceMotion ? nil : .snappy(duration: 0.3), value: model.phase == .opening)
				.font(.system(size: DynamicIslandMetrics.glyphSize, weight: .semibold))
				.foregroundStyle(.white)
				.opacity(floatingIsLocked ? 1 : 0)
			Spacer(minLength: 0)
		}
		.padding(.leading, IslandMetrics.lockedIslandGlyphInset)
	}

	/// The floating panel and the idle lock pill as one shape, so scanning and the
	/// idle lock screen morph into each other instead of swapping views. The face and
	/// lock cross-fade inside the shape.
	private var floatingIslandBody: some View {
		islandBody
			.frame(width: floatingWidth, height: floatingHeight)
			.overlay {
				content
					.frame(width: glyphSide, height: glyphSide)
					.scaleEffect(floatingIsLocked && !reduceMotion ? 0.72 : 1)
					.opacity(floatingIsLocked || model.isClosing ? 0 : 1)
					.animation(reduceMotion ? nil : NotchAnimation.feedback, value: model.isClosing)
			}
			.overlay(alignment: .bottom) {
				challengeCaption
					.padding(.horizontal, 10)
					.padding(.bottom, 14)
					.opacity(floatingIsLocked || model.isClosing ? 0 : 1)
					.animation(reduceMotion ? nil : NotchAnimation.feedback, value: model.isClosing)
			}
			// Pinned to the final pill's top-leading position, so growing or
			// shrinking the shape never carries the lock sideways or down.
			.overlay(alignment: .top) {
				floatingLockGlyph
					.frame(
						width: IslandMetrics.lockedIslandWidth,
						height: IslandMetrics.dynamicIslandHeight)
			}
			.clipShape(floatingShape)
			.glassEffectID("island", in: panelGlass)
			.glassEffectTransition(.materialize)
			.shadow(color: .black.opacity(0.18), radius: 3, y: 1)
			.shadow(color: .black.opacity(0.24), radius: 20, y: 10)
			.padding(.top, IslandMetrics.dynamicIslandTopInset)
			.opacity(floatingVisible && !model.isFadingOut ? 1 : 0)
			.scaleEffect(
				x: model.isFadingOut && !reduceMotion ? 0.68 : 1,
				y: model.isFadingOut && !reduceMotion ? 0.92 : 1,
				anchor: .center)
			.animation(reduceMotion ? nil : NotchAnimation.islandMorph, value: floatingIsLocked)
			.animation(reduceMotion ? nil : NotchAnimation.islandCollapse, value: model.isClosing)
			.animation(reduceMotion ? nil : NotchAnimation.islandFade, value: model.isFadingOut)
			.animation(
				reduceMotion ? nil
					: (islandIsOut ? NotchAnimation.islandExpand : NotchAnimation.retract),
				value: islandIsOut)
	}

	/// Idle on the lock screen: a wide padlock pill, with the lock near the leading
	/// edge and empty space to its right, like the iPhone lock screen island.
	private var lockedIdleBody: some View {
		HStack(spacing: 0) {
			Image(systemName: (model.phase == .opening || model.phase == .unlocked) ? "lock.open.fill" : "lock.fill")
				.accessibilityLabel(model.phase.markAccessibilityLabel)
				.contentTransition(.symbolEffect(.replace.downUp))
				.animation(reduceMotion ? nil : .snappy(duration: 0.3), value: model.phase == .opening || model.phase == .unlocked)
				.symbolEffect(.bounce.up, options: .speed(0.9), value: model.phase == .unlocked)
				.font(.system(size: DynamicIslandMetrics.glyphSize, weight: .semibold))
				.foregroundStyle(.white)
			Spacer(minLength: 0)
		}
		.padding(.leading, IslandMetrics.lockedIslandGlyphInset)
		.frame(width: IslandMetrics.lockedIslandWidth, height: DynamicIslandMetrics.restingHeight)
		.background {
			dynamicSilhouette
				.glassEffectID("lockedIdle", in: panelGlass)
				.glassEffectTransition(.identity)
		}
		.clipShape(Capsule(style: .continuous))
		.geometryGroup()
		.padding(.top, IslandMetrics.dynamicIslandTopInset)
		.scaleEffect(reduceMotion ? 1 : (expanded ? 1 : 0.6), anchor: .top)
		.opacity(expanded ? 1 : 0)
	}

	private var dynamicBody: some View {
		dynamicContentRow
			.padding(.horizontal, dynamicRowInset)
			.frame(width: dynamicWidth, height: dynamicHeight)
			.background { dynamicSilhouette.glassEffectID("dynamic", in: panelGlass).glassEffectTransition(.identity) }
			// Words arriving mid-morph stay inside the capsule instead of spilling past it.
			.clipShape(Capsule(style: .continuous))
			.geometryGroup()
			// Same place as Apple's Dynamic Island on the MacBook Pro touchscreen.
			.padding(.top, IslandMetrics.dynamicIslandTopInset)
			.scaleEffect(reduceMotion ? 1 : (expanded ? 1 : 0.6), anchor: .top)
			.opacity(expanded ? 1 : 0)
			// No animation on `expanded` here: the outer body already animates it, and a
			// second spring on the same value fought it over scale and opacity mid-morph.
	}

	// MARK: - Attached notch

	/// Top flare shared by the resting notch bar and the active drop.
	private var notchFlare: CGFloat {
		hasNotch && cutoutWidth > 0 ? NotchBarMetrics.topFlare : 0
	}

	/// The visible top flare. Collapsed, it shrinks to nothing so the body spans the full
	/// cutout width; opening, it grows while the body stays at least as wide as the
	/// cutout, so the real notch never peeks out beside the panel.
	private var visibleFlare: CGFloat {
		expanded ? notchFlare : 0
	}

	/// Bottom rounding while collapsed: the physical cutout's own corner radius, so the
	/// hidden panel fits inside the housing instead of poking through its corners.
	private var collapsedCornerRadius: CGFloat {
		min(9, max(0, notchInset / 2))
	}

	/// The resting notch bar on notched screens: flush with the screen edge, flared at
	/// the top corners and rounded underneath, with a wing either side of the housing.
	private var notchBarShape: NotchPanelShape {
		NotchPanelShape(
			topRadius: visibleFlare,
			bottomRadius: expanded
				? (hasNotch && cutoutWidth > 0 ? NotchBarMetrics.bottomRadius : cornerRadius)
				: collapsedCornerRadius)
	}

	// MARK: - Minimalized notch

	private var minimalNotchShape: NotchPanelShape {
		NotchPanelShape(topRadius: 0, bottomRadius: min(22, dynamicHeight / 2))
	}

	/// The minimalized notch at rest is the same wide padlock pill the Dynamic Island
	/// shows: locked, or opening after the password or Touch ID.
	private var isMinimalLockedPill: Bool {
		model.phase == .locked || model.phase == .opening
	}

	private var minimalNotchWidth: CGFloat { IslandMetrics.lockedIslandWidth }

	/// Rest and the password/Touch ID opening show the padlock pill; every other phase
	/// uses the Dynamic Island's compact row, with its lock, words and face.
	@ViewBuilder
	private var minimalNotchContent: some View {
		if isMinimalLockedPill {
			HStack(spacing: 0) {
				Image(systemName: model.phase == .opening ? "lock.open.fill" : "lock.fill")
					.accessibilityLabel(model.phase.markAccessibilityLabel)
					.contentTransition(.symbolEffect(.replace.downUp))
					.animation(reduceMotion ? nil : .snappy(duration: 0.3), value: model.phase == .opening)
					.symbolEffect(.bounce.up, options: .speed(0.9), value: model.phase == .unlocked)
					.font(.system(size: DynamicIslandMetrics.glyphSize, weight: .semibold))
					.foregroundStyle(.white)
				Spacer(minLength: 0)
			}
			.padding(.leading, IslandMetrics.lockedIslandGlyphInset)
			.opacity(model.isClosing ? 0 : 1)
			.animation(reduceMotion ? nil : NotchAnimation.feedback, value: model.isClosing)
		} else {
			dynamicContentRow
				.padding(.horizontal, dynamicRowInset)
				.opacity(model.isClosing ? 0 : 1)
				.animation(reduceMotion ? nil : NotchAnimation.feedback, value: model.isClosing)
		}
	}

	/// The Dynamic Island's compact row, but attached to the notch and drawn with
	/// the notch outline instead of a floating capsule. The lock pill and the closing
	/// collapse match the Dynamic Island, in the notch shape.
	private var minimalNotchBody: some View {
		// Only the drop below the cutout is drawn. A panel wider than the cutout must not
		// grow up beside the housing: that made the pill look far taller than it is. The
		// full frame stays tall so the top edge remains at the top of the screen.
		minimalNotchContent
			.frame(width: minimalNotchWidth, height: dynamicHeight)
			.background {
				minimalNotchSilhouette
					.glassEffectID("minimalNotch", in: panelGlass)
					.glassEffectTransition(.identity)
			}
			.clipShape(minimalNotchShape)
			.geometryGroup()
			.scaleEffect(reduceMotion ? 1 : ((expanded || model.isClosing) ? 1 : 0.6), anchor: .top)
			.opacity((expanded || model.isClosing) && !model.isFadingOut ? 1 : 0)
			.animation(reduceMotion ? nil : NotchAnimation.islandFade, value: model.isFadingOut)
			.padding(.top, notchInset)
			.frame(width: minimalNotchWidth, height: notchInset + dynamicHeight, alignment: .top)
	}

	@ViewBuilder
	private var minimalNotchSilhouette: some View {
		let shape = minimalNotchShape
		switch model.style {
		case .normal:
			shape.fill(.black)
		case .semiLiquidGlass:
			shape
				.fill(.black.opacity(glassTint))
				.background { shape.fill(.ultraThinMaterial) }
		case .liquidGlass:
			liquidSurface(shape, outline: .panel(shape))
		}
	}

	private var shape: NotchPanelShape {
		if usesCompactBar { return notchBarShape }
		return NotchPanelShape(
			topRadius: visibleFlare,
			bottomRadius: expanded ? cornerRadius : collapsedCornerRadius)
	}

	/// The visible screen either side of the cutout, in whichever shape is currently drawn.
	private var earWidth: CGFloat {
		max(0, (compactBarWidth - 2 * notchFlare - cutoutWidth) / 2)
	}

	var body: some View {
		// The glass crop is measured from the panel view, not the screen, so the Settings
		// preview lines up as well as the lock screen does.
		capsuleBody.coordinateSpace(.named(GlassBackdrop.space))
	}

	private var capsuleBody: some View {
		// One morph space for every glass piece below: the container coordinates
		// the glassEffectID identities while layout and timings stay as they are.
		GlassEffectContainer(spacing: 12) {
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
			if model.shape == .island {
				if showsNotchBar {
					background
						.glassEffectID("panel", in: panelGlass)
						.glassEffectUnion(id: "panel", namespace: panelGlass)
						.glassEffectTransition(.identity)
						.frame(
							width: expanded && usesCompactBar ? compactBarWidth : backgroundWidth,
							height: expanded ? restingBarHeight : notchInset)
				}
				floatingIslandBody
			} else if isEarFlank {
				earBody
			} else if isDynamicIsland {
				dynamicBody
			} else if isMinimalNotch {
				minimalNotchBody
			} else if !hasNotch && (model.phase == .locked || model.phase == .opening || model.phase == .unlocked) {
				lockedIdleBody
			} else if showsNotchBar {
				background
					.glassEffectID("panel", in: panelGlass)
					.glassEffectUnion(id: "panel", namespace: panelGlass)
					.glassEffectTransition(.identity)
					.frame(
						width: expanded && usesCompactBar ? compactBarWidth : backgroundWidth,
						height: expanded
							? (isIsland ? restingBarHeight : currentHeight)
							: notchInset)
			}

			// The floating panel and the idle lock pill share one persistent view
			// (floatingIslandBody above), so no second island is inserted here.

			// Locked: a padlock beside the cutout, at menu bar height.
			//
			// It used to hang below the notch on a stub of panel, which is the one place it
			// could not go — the drop is the *active* state, so a resting padlock sitting in
			// it said the panel was doing something when it was doing nothing. Notch apps
			// put a resting indicator in the screen either side of the housing instead, and
			// that is space this window already covers.
		// The padlock shows only while the resting bar is compact. Once the face drop
		// opens for a scan, prompt, wait or result, the drop stands alone so the lock
		// bar is not visible behind it.
			if isCompactPhase && (model.phase != .locked || (hasNotch && cutoutWidth > 0))
				&& model.shape != .island
				&& !isEarFlank && !isDynamicIsland && !isMinimalNotch && showsNotchBar {
				lockChip
					// Always positioned against the *resting* bar, never the panel.
					//
					// This used `backgroundWidth`, which is the resting bar while compact and
					// the full window once a panel drops — so the padlock slid outward the
					// moment scanning began, ending up further left than the ear it had been
					// sitting in. The bar it belongs to does not move, so neither should it.
					// The leading inset clears the top flare so the glyph sits centred in
					// the wing.
					.padding(.leading, notchFlare)
					.frame(width: compactBarWidth, alignment: .leading)
					.opacity(expanded ? 1 : 0)
					.transition(.opacity)
			}

			if showsDrop && !isIsland && !isEarFlank && !isDynamicIsland && !isMinimalNotch {
				VStack(spacing: 7) {
					content
						.frame(width: glyphSide, height: glyphSide)
					challengeCaption
				}
					.transition(.opacity)
					.animation(reduceMotion ? nil : NotchAnimation.feedback, value: model.phase.captionText)
					// Centred in the solid band — not the whole window (whose top third is
					// behind the cutout) and not the whole visible drop (whose lower part
					// fades to clear, which would dissolve the glyph along with it).
					.padding(.top, glyphTop)
					.opacity(expanded ? 1 : 0)
					.scaleEffect(expanded || reduceMotion ? 1 : 0.84, anchor: .top)
					// A soft spring on open, a quicker fade on close so the mark is gone
					// before the panel closes over it.
					.animation(
						reduceMotion ? nil : (expanded ? NotchAnimation.contentOpen : NotchAnimation.feedback),
						value: expanded)
			}
		}
		.frame(width: width, height: height, alignment: .top)
		// Separate transactions: expand/retract timing for the drop, quicker
		// feedback timing for phase and caption changes.
		.animation(
			reduceMotion ? nil : (expanded ? NotchAnimation.expand : NotchAnimation.retract),
			value: expanded)
		// Opening from the resting lock bar uses the same soft spring as any other
		// opening, not the quick feedback timing meant for captions.
		.animation(
			reduceMotion ? nil : (isCompactPhase ? NotchAnimation.retract : NotchAnimation.expand),
			value: isCompactPhase)
		.animation(
			reduceMotion ? nil : NotchAnimation.feedback,
			value: panelFeedbackKey)
		.symbolEffectsRemoved(reduceMotion)
		}
	}

	/// Outer fast-feedback animation key. The floating shape handles its own
	/// locked/scanning morph, so its compact flag is left out to avoid a second,
	/// faster animation fighting the morph spring.
	private var panelFeedbackKey: String {
		model.phase.captionText ?? ""
	}

	private var showsChallengeCaption: Bool {
		model.showsCaptions && model.phase.captionText != nil
	}

	private var hidesReturnCaption: Bool {
		model.phase.isReturningToRest && !reduceMotion
	}

	private var challengeCaption: some View {
		ZStack {
			if showsChallengeCaption, let prompt = model.phase.captionText {
				HStack(spacing: 5) {
					if let symbol = model.phase.captionSymbol {
						Image(systemName: symbol)
							.font(.system(size: 10, weight: .semibold))
							// The words beside it already animate on change; without this the
							// glyph was the one thing that cut. Directional rather than magic:
							// a movement prompt and a rejection share no shape to morph.
							.contentTransition(.symbolEffect(.replace.downUp))
							.accessibilityHidden(true)
					}
					Text(prompt)
						.font(.system(size: 11, weight: .medium))
						.multilineTextAlignment(.center)
						.lineLimit(2)
						.fixedSize(horizontal: false, vertical: true)
				}
				.foregroundStyle(.white)
				.opacity(hidesReturnCaption || !model.showsCaptions ? 0 : 1)
				// Always hidden: GazeFaceMark already announces this same text, so
				// exposing the caption would read every state twice.
				.accessibilityHidden(true)
				.id(prompt)
				.transition(.opacity)
			}
		}
	}

	/// The detached island.
	///
	/// Honours Style, which it did not before: the fill was hardcoded, so choosing Normal or
	/// Liquid Glass changed the bar above the island and left the island itself identical.
	/// A style setting that visibly applies to one half of the panel is worse than none.
	///
	/// The island stays black in every style, with no green tint at the bottom.
	@ViewBuilder
	private var islandBody: some View {
		if model.style == .liquidGlass {
			liquidSurface(floatingShape, outline: .rounded(floatingShape.cornerSize.width))
		} else {
			floatingShape
				.fill(islandFill)
				.background { islandBacking }
				.overlay { islandEdge }
		}
	}

	/// Liquid glass gets the specular edge; Solid and Frosted get a hairline.
	@ViewBuilder
	private var islandEdge: some View {
		if model.style == .liquidGlass {
			liquidEdge(over: floatingShape)
		} else {
			floatingShape.strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
		}
	}

	/// The island's own colour, at the density the chosen style asks for.
	private var islandFill: Color {
		switch model.style {
		case .normal:
			return .black
		case .semiLiquidGlass:
			return .black.opacity(
				NotchGlass.semiTint(transparency: model.transparency, boost: lightWallpaperBoost))
		case .liquidGlass:
			return .black.opacity(liquidTint)
		}
	}

	/// A blur behind the translucent styles, and nothing behind the solid one.
	@ViewBuilder
	private var islandBacking: some View {
		if model.style == .normal {
			floatingShape.fill(.black)
		} else {
			floatingShape.fill(.ultraThinMaterial)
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
		notchBackground(shape, faded: barIsTheDrop)
	}

	@ViewBuilder
	private func notchBackground(_ panelShape: NotchPanelShape, faded: Bool) -> some View {
		switch model.style {
		case .normal:
			// Genuinely opaque, and genuinely *un-faded*.
			//
			// This used to be masked to clear at the bottom like the other two, which
			// meant the one style whose whole promise is "solid black, indistinguishable
			// from the cutout" was neither solid nor black below its first third. It
			// looked washed next to the glass styles it was supposed to contrast with.
			panelShape.fill(.black)

		case .semiLiquidGlass:
			// Dark, with the wallpaper's light coming through a blur. The slider moves
			// how much — across a range you can actually see.
			//
			// The tint ran 0.55…0.90, a 35% band at the dark end, so dragging the
			// slider from one stop to the other changed almost nothing and the control
			// read as broken. It runs nearly the whole way now.
			fadedMask(panelShape
				.fill(.black.opacity(glassTint))
				.background { panelShape.fill(.ultraThinMaterial) }, faded: faded)

		case .liquidGlass:
			// The real macOS 26 material — it refracts and picks up what is behind
			// it rather than just being a dark tint over a blur.
			fadedMask(liquidSurface(panelShape, outline: .panel(panelShape)), faded: faded)
		}
	}

	@ViewBuilder
	private func fadedMask<Content: View>(_ content: Content, faded: Bool) -> some View {
		if faded {
			content.mask { fade }
		} else {
			content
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
	/// Drawn from the wallpaper when the controller has one: this window sits in the lock
	/// screen's own space, where `.glassEffect` samples nothing and renders as an opaque slab.
	/// The settings preview has no backdrop and a real window behind it, so it keeps the
	/// system glass. Reduce Transparency or Increase Contrast gets the solid panel.
	@ViewBuilder
	private func liquidSurface<S: Shape>(_ shape: S, outline: GlassOutline) -> some View {
		if reduceTransparency || contrast == .increased {
			shape.fill(.black)
				.overlay { shape.stroke(.white.opacity(0.18), lineWidth: 1).clipShape(shape) }
		} else if let backdrop = model.backdrop {
			WallpaperGlass(
				backdrop: backdrop, shape: shape, outline: outline, lightBehind: model.lightBehind)
		} else {
			Color.clear.glassEffect(
				.clear.tint(.black.opacity(liquidTint)),
				in: shape)
				.overlay { liquidEdge(over: shape) }
		}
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
		Image(systemName: (model.phase == .unlocked || model.phase == .opening) ? "lock.open.fill" : "lock.fill")
			.accessibilityLabel(model.phase.markAccessibilityLabel)
			// The shackle morphs rather than the glyph swapping, so it reads as one padlock
			// opening rather than two icons exchanged.
			.contentTransition(.symbolEffect(.replace.magic(fallback: .replace.downUp)))
			.animation(reduceMotion ? nil : .snappy(duration: 0.3), value: model.phase == .opening)
			// The one mechanical beat in an otherwise smooth sequence: a lock lets go all at
			// once.
			.symbolEffect(.bounce.up, options: .speed(0.9), value: model.phase == .unlocked)
			.font(.system(size: 11, weight: .semibold))
			// White, not green. This is the menu bar's own vocabulary — the padlock beside
			// the cutout is a status glyph like the ones to its right, and those are never
			// coloured. Green was borrowed from a confirmation panel that no longer exists.
			.foregroundStyle(.white)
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

	/// The resting bar spans the short wings and top flares around the cutout. The active
	/// drop narrows back to the cutout's width, with extra width only for the top flares.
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
		if isCompactPhase { return compactBarWidth }
		return width + 2 * notchFlare
	}

	/// The bar at rest: the housing plus a short ear either side.
	private var compactBarWidth: CGFloat {
		guard hasNotch, cutoutWidth > 0 else {
			return min(width, cutoutWidth + 2 * NotchBarMetrics.wing)
		}
		return NotchBarMetrics.outerWidth(cutoutWidth: cutoutWidth)
	}

	/// The part of the panel that actually shows below the cutout.
	private var visibleHeight: CGFloat { currentHeight - notchInset }

	/// Whether the floating shape is out of its resting state. The locked pill counts
	/// as out, so locking does not fire the open/close animation alongside the morph.
	private var islandIsOut: Bool {
		model.shape == .island && (floatingIsLocked || showsDrop) && (expanded || model.isClosing)
	}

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
		model.shape == .island
			? min(islandWidth, islandHeight) * 0.62
			: min(width, max(0, visibleHeight - Self.captionBand)) * 0.68
	}

	/// Sits high in the drop, where the panel is still dark enough to carry it.
	private var glyphTop: CGFloat {
		guard !isIsland else {
			// Centred, because an island has no fade to stay clear of and no housing to sit
			// under — it is a panel in its own right.
			return IslandMetrics.dynamicIslandTopInset + (islandHeight - glyphSide) / 2
		}
		return notchInset + max(6, (visibleHeight - glyphSide - Self.captionBand) / 2)
	}

	private var content: some View {
		NotchFaceMark(phase: model.phase, usesNativeAnimation: model.usesNativeAnimation,
			colour: model.animationColour, active: model.isExpanded && !isCompactPhase)
			.frame(width: glyphSide, height: glyphSide)
	}
}


