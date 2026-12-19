import AppKit
import Observation
import SwiftUI

extension NotchCapsule {
	/// Whether this panel is the detached island rather than the attached drop.
	///
	/// Compact phases stay attached whatever the setting: the resting padlock lives in the
	/// menu bar band, and an island cannot be at rest — it is the thing that pops out.
	var isIsland: Bool { model.shape == .dynamicIsland && showsDrop }

	static var islandGap: CGFloat { IslandMetrics.gap }

	/// Whether the card has words beside the mark.
	/// Around a camera, never: the square shows the mark alone, as Face ID does on iPhone.
	var islandSpeaks: Bool { islandCutout == nil && model.showsCaptions && panelTitle != nil }

	var islandHeight: CGFloat { islandSpeaks ? IslandMetrics.height : IslandMetrics.squareSide }

	/// As wide as its words, measured, so the card animates as one number.
	var islandWidth: CGFloat {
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
	var isCompactPhase: Bool {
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
	var usesCompactBar: Bool { isIsland || isCompactPhase }

	// MARK: - Ear flank (Connected + Beside the camera)

	var isNativeIsland: Bool { model.shape == .dynamicIsland }

	/// Where everything in the island is, for one moment of it.
	struct IslandLayout: Equatable {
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
	var islandLayout: IslandLayout {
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
	func islandSurface<S: Shape>(_ shape: S, outline: GlassOutline, at: IslandLayout) -> some View {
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
	func islandLock(_ at: IslandLayout) -> some View {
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

	var nativeIslandBody: some View {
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
}
