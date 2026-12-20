import SwiftUI

/// The movement guide: a seven-page camera-free introduction to the unlock prompts.
///
/// This is the embedded slideshow view, not a window controller — the `movement-guide`
/// window owns presentation, the slideshow only owns its pages. It deliberately does
/// nothing else: no camera is started, no permission is requested, nothing is enrolled,
/// and nothing here can unlock anything. It is a preview of the prompts, not a check.
///
/// The seven pages, in order: an introduction stating how many movements unlocking asks
/// for, then the six movement prompts — turn left, turn right, nod, blink, open mouth,
/// follow the light —
/// reusing `GazeExpressionLesson` titles and explanations so the directions stay correct.
struct GazeMovementTour: View {
	var onClose: () -> Void
	var movementCount: Int = 2
	var initialPageIndex: Int = 0

	var body: some View {
		GazeTourCard(
			pages: Self.pages(movementCount: movementCount),
			initialPageIndex: initialPageIndex,
			continueButtonTitle: LocalizedStringKey(tr("Next", "下一步")),
			finishButtonTitle: LocalizedStringKey(tr("Done", "完成")),
			onFinish: onClose,
			onClose: onClose,
			pageMedia: { index in
				guard index > 0 else { return AnyView(TourMovementsScene()) }
				let lesson = Self.lessons[index - 1]
				if lesson == .followLight { return AnyView(TourFollowLightScene()) }
				return AnyView(TourTile(side: 220) { UnlockMark(motion: lesson.motion).frame(width: 132, height: 132) }
					.padding(.top, 16))
			}
		)
	}

	/// Only a name `TourPage` has to have: the card draws this Mac's desktop instead.
	private static let backdrop = "Art/tour-backdrop.png"

	private static let lessons: [GazeExpressionLesson] = [.turnLeft, .turnRight, .nod, .blink, .openMouth, .followLight]

	private static func pages(movementCount: Int) -> [TourPage] {
		let movement = movementCount == 1
			? tr("one small movement", "一个小动作")
			: tr("two small movements", "两个小动作")
		var pages = [
			TourPage(
				imageName: Self.backdrop,
				imageBundle: .main,
				title: LocalizedStringKey(tr("Practice the movements", "练习这些动作")),
				description: LocalizedStringKey(
					movementCount == 0
						? tr("Movements are off, so Gaze unlocks without one. Try them here in case you turn them on. This guide keeps the camera off.",
							"动作提示已关闭，所以 Gaze 会直接解锁。你也可以在这里试一试，万一以后要开启。本指引不会开启摄像头。")
						: tr("Gaze asks for \(movement) before unlocking. Try each one here. This guide keeps the camera off.",
							"解锁前，Gaze 会要求做\(movement)。在这里把每个动作都试一试。本指引不会开启摄像头。")
				)
			)
		]
		pages += lessons.map { lesson in
			TourPage(
				imageName: Self.backdrop,
				imageBundle: .main,
				title: LocalizedStringKey(stringLiteral: lesson.title),
				description: LocalizedStringKey(stringLiteral: lesson.explanation(movementCount: movementCount))
			)
		}
		return pages
	}
}

/// The light gliding out to one side, then the other, with the mark's eyes on it. On the same
/// clock the real challenge scores against. Under Reduce Motion it holds still on one side.
private struct TourFollowLightScene: View {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private static let travel: CGFloat = 190

	var body: some View {
		TimelineView(.animation(paused: reduceMotion)) { timeline in
			let along = reduceMotion ? 1 : Self.side(at: timeline.date)
			ZStack {
				TourTile(side: 220) {
					NativeGlyph(face: Self.looking(along), tint: Preferences.shared.unlockAnimationColour.glyphTint)
						.frame(width: 132, height: 132)
				}
				Circle().fill(.white)
					.frame(width: 18, height: 18)
					.background { Circle().fill(.white.opacity(0.5)).frame(width: 44, height: 44).blur(radius: 10) }
					.offset(x: Self.travel * along)
					.opacity(min(1, abs(along) * 1.6))
			}
		}
		.padding(.top, 16)
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}

	private static func looking(_ along: CGFloat) -> GazeFacePose {
		var pose = GazeFacePose()
		pose.gaze = along * 0.62
		return pose
	}

	/// The lock screen's pass: rest, glide out, hold, glide back (as in
	/// LivenessChallenge.lookTargetPosition). Copied so setup builds without it.
	private static let period = 1.3
	private static func position(_ t: Double) -> Double {
		func ease(_ u: Double) -> Double { let u = min(max(u, 0), 1); return u * u * (3 - 2 * u) }
		switch t {
		case ..<0.1: return 0
		case ..<0.55: return ease((t - 0.1) / 0.45)
		case ..<0.75: return 1
		case ..<1.2: return 1 - ease((t - 0.75) / 0.45)
		default: return 0
		}
	}

	private static func side(at date: Date) -> CGFloat {
		let elapsed = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period * 2)
		let cycle = Int(elapsed / period)
		return (cycle % 2 == 0 ? -1 : 1) * CGFloat(position(elapsed - Double(cycle) * period))
	}
}
