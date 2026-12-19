import AppKit
import Observation
import SwiftUI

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

	@Environment(\.accessibilityReduceMotion) var systemReduceMotion
	@Environment(\.accessibilityReduceTransparency) var reduceTransparency
	@Environment(\.colorSchemeContrast) var contrast
	@Environment(\.notchReduceMotion) var previewReduceMotion
	/// Shared morph space for the panel's glass pieces, so splits and rejoins reshape
	/// rather than swap. Visuals, shapes and timings are unchanged; this only coordinates.
	@Namespace var panelGlass
	var reduceMotion: Bool { systemReduceMotion || previewReduceMotion }
	// Reduce Motion skips the grow-out by reading as expanded, so opacity must never gate on isExpanded — that would blank the resting padlock.
	var expanded: Bool { reduceMotion || model.isExpanded }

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
	var cornerRadius: CGFloat {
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
	var shownHeight: CGFloat { expanded ? visibleHeight : 0 }

	// MARK: - Island

	var flareRadius: CGFloat {
		// The resting bar reaches out beside the notch, so where it meets the screen's edge it
		// curves in a little too rather than meeting it at a hard corner. Only once it is out:
		// tucked behind the cutout, a curve there would belong to nothing.
		let resting: CGFloat = expanded && hasNotch && !isIsland ? 8 : 0
		let flare = min(17, max(resting, (usesCompactBar ? restingBarHeight - notchInset : shownHeight) / 2.4))
		return flare > 0 ? flare + hiddenTop : 0
	}

	var shape: NotchPanelShape {
		NotchPanelShape(topRadius: flareRadius, bottomRadius: cornerRadius)
	}

	/// The visible screen either side of the cutout, in whichever shape is currently drawn.
	var earWidth: CGFloat { max(0, (compactBarWidth - cutoutWidth) / 2) }

	var body: some View {
		// The glass crop is measured from the panel view, not the screen, so the Settings
		// preview lines up as well as the lock screen does.
		capsuleBody.coordinateSpace(.named(GlassBackdrop.space))
	}

	var capsuleBody: some View {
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

	var capsuleStack: some View {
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

	var showsChallengeCaption: Bool {
		model.showsCaptions && model.phase.captionText != nil
	}

	var hidesReturnCaption: Bool {
		model.phase.isReturningToRest && !reduceMotion
	}

	/// The caption's words, and its step ("1 of 2") pulled out to be drawn as dots.
	static func captionParts(_ caption: String) -> (words: String, step: (current: Int, total: Int)?) {
		guard let cut = caption.range(of: " · ", options: .backwards) else { return (caption, nil) }
		let numbers = caption[cut.upperBound...].split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
		guard numbers.count == 2, numbers[1] > 1, (1...numbers[1]).contains(numbers[0]) else { return (caption, nil) }
		return (String(caption[..<cut.lowerBound]), (numbers[0], numbers[1]))
	}

	var challengeCaption: some View {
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
	var background: some View {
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
	var fade: some View {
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

	var glassTint: Double {
		NotchGlass.semiTint(transparency: model.transparency, boost: lightWallpaperBoost)
	}

	/// Liquid glass follows the Transparency slider too: clearer as it rises.
	/// Scaled rather than direct, so full transparency stays a panel, not a hole.
	var liquidTint: Double {
		min(0.6, max(0, NotchGlass.liquidTint(boost: lightWallpaperBoost) * (1.2 - model.transparency)))
	}

	/// The Liquid Glass surface in any of the panel's shapes.
	///
	/// The real panel's is the window server's, from what is really behind it. A picture of
	/// the panel draws its glass over the wallpaper it is shown on. Reduce Transparency or
	/// Increase Contrast gets the solid panel.
	func liquidSurface<S: Shape>(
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
	func liquidMaterial<S: Shape>(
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
	func systemGlass<S: Shape>(
		_ backdrop: GlassBackdrop?, shape: S, outline: GlassOutline, header: CGFloat?, solid: Double
	) -> some View {
		SystemGlass(backdrop: backdrop, shape: shape, outline: outline,
			transparency: model.transparency, colour: Color(notchHex: model.tint), strength: model.tintStrength,
			reach: model.blackReach, notch: header ?? notchInset, lightBehind: model.lightBehind,
			startsBlack: header != nil, solid: solid)
	}

	/// Specular edge over liquid glass, so the clearer tint still reads as a panel.
	func liquidEdge<S: Shape>(over shape: S) -> some View {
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
	var lightWallpaperBoost: Double { model.lightBehind ? 0.22 : 0 }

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
	var lockChip: some View {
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
	var currentHeight: CGFloat {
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
	var restingBarHeight: CGFloat { notchInset + 1 }

	/// Narrower while resting, full width once it drops.
	///
	/// Deliberately smaller than the bar a notch app draws over the same area. Dynamic Lake
	/// Pro's is about 276pt across and flush with the menu bar; ours resting inside that
	/// disappears under it entirely, instead of peeking out a few points wider and lower and
	/// reading as a second notch behind the first.
	///
	/// It still has to look right on its own, so this is a smaller version of the same shape
	/// rather than nothing at all — rounded, ears either side of the housing, just tighter.
	var backgroundWidth: CGFloat {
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
	var compactBarWidth: CGFloat {
		// The Notch tab is only as wide as the housing, but its resting bar still reaches past
		// it for the padlock: the window leaves room either side for that.
		model.shape == .notch ? cutoutWidth + 2 * Self.restingEar : min(width, cutoutWidth + 2 * Self.restingEar)
	}

	/// Screen either side of the housing that the resting bar covers.
	static let restingEar: CGFloat = 36

	/// The part of the panel that actually shows below the cutout.
	var visibleHeight: CGFloat { currentHeight - notchInset }

	/// Whether the island is currently down out of the notch.
	/// Idle on the lock screen the camera's square goes back to being only the camera.
	var islandIsOut: Bool { isIsland && expanded && model.phase != .locked }

	/// True when the background shape is the panel that hangs below the housing, rather than
	/// just the bar the padlock sits on.
	var barIsTheDrop: Bool { showsDrop && !isIsland }

	/// Whether anything drops out of the notch at all.
	///
	/// The ear flank and the dynamic island carry their captions inline, so neither
	/// uses the drop.
	var showsDrop: Bool { !isCompactPhase }

	/// Vertical room the challenge caption needs in the drop — held whether or not a
	/// caption is currently showing.
	///	///
	/// Reserving it on the caption's *presence* is what made the mark change size and
	/// position the instant a prompt cleared, which is the same instant the unlock animation
	/// begins: the tick appeared larger and lower than the face that had just been there, so
	/// the whole mark seemed to jump. The band is now always held, so the mark is one size in
	/// every phase of the drop and only the caption fades in and out beneath it.
	static let captionBand: CGFloat = 28
	var glyphSide: CGFloat {
		model.shape == .dynamicIsland
			? (islandSpeaks ? IslandMetrics.mark : IslandMetrics.squareSide * 0.62)
			: min(width, max(0, visibleHeight - Self.captionBand)) * 0.68
	}

	/// Sits high in the drop, where the panel is still dark enough to carry it.
	var glyphTop: CGFloat {
		guard !isIsland else {
			// Centred, because an island has no fade to stay clear of and no housing to sit
			// under — it is a panel in its own right.
			return notchInset + Self.islandGap + (islandHeight - glyphSide) / 2
		}
		return notchInset + max(6, (visibleHeight - glyphSide - Self.captionBand) / 2)
	}

	var content: some View {
		NotchFaceMark(phase: model.phase, usesNativeAnimation: model.usesNativeAnimation,
			colour: model.animationColour, active: markPlays)
			.frame(width: glyphSide, height: glyphSide)
	}
}
