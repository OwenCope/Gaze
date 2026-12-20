import SwiftUI

/// The movement prompt, drawn in the same line-art mark the unlock clips use.
///
/// Until now the native animation had a hole in the middle of the unlock. `clip(for:)`
/// sent `.challenge` to the idle clip, so with the option on the panel played a face
/// quietly breathing while the caption underneath asked you to turn or blink — the mark
/// stopped demonstrating the movement it was asking for, which was the one thing the drawn
/// head did that made the prompt readable without reading it.
///
/// There are no clips for this. The shipped clips are a blue line-art mark and the only
/// movement artwork in the tree is a storyboard of an unrelated character, so rather than
/// invent a second art style the mark is drawn here instead, from the same measurements as
/// the clips, and animated from `GazeCompanionTiming.guidance` — the very function that
/// drives the drawn head. Both marks therefore turn, nod and blink to the same clock, and
/// switching the option off changes how the movement looks but never when it happens.
enum NativeMovementAssets {

	/// True for Follow the light: a look action, where the head holds still and only the
	/// eyes move.
	///
	/// `GazeFaceMotion` folds both look actions into `.resting` — the drawn head has no
	/// way to show them and leans on a chevron and a light at the panel edge instead. The
	/// mark drawn here does have eyes, so it can show the movement itself.
	static func lookDirection(for phase: NotchCapsuleModel.Phase) -> CGFloat? {
		guard case .challenge(_, let symbol, let horizontal, _, _, _) = phase,
			symbol == "eye.fill", horizontal != 0 else { return nil }
		return horizontal < 0 ? -1 : 1
	}
}

/// The mark itself: the four brackets, two eyes, nose and smile from the unlock clips.
///
/// Measured off `unlock-native-idle-*.mp4` rather than eyeballed — the component bounding
/// boxes and stroke weight of a decoded frame are what the constants below are, as fractions
/// of the clip's 432pt canvas. Getting these from the pixels is the difference between a
/// mark that reads as the same character and one that reads as a similar one.
struct NativeGlyph: View {

	var face = GazeFacePose()
	var tint: Color
	/// 0 is the four brackets, 1 is the circle they bend into when the face is accepted.
	var morph: CGFloat = 0
	/// How much of the tick inside that circle is drawn.
	var tick: CGFloat = 0

	/// Stroke weight, as a fraction of the canvas. The clips are one weight throughout —
	/// measured at 23pt on the 432pt canvas across brackets, smile and nose alike.
	private static let stroke: CGFloat = 0.053
	/// Eye width; the capsules are this thick and about two and a half times as tall.
	private static let eyeWidth: CGFloat = 0.053

	var body: some View {
		Canvas { context, size in
			let u = min(size.width, size.height)
			// Everything below is in unit space — 0 to 1 — and the context is scaled once,
			// so the stroke weight is a unit value too. Mixing the two, as an earlier
			// version did, scaled the stroke by 432 as well and painted the panel solid.
			let stroke = StrokeStyle(lineWidth: Self.stroke, lineCap: .round, lineJoin: .round)

			context.translateBy(x: size.width / 2, y: size.height / 2)
			context.scaleBy(x: u, y: u)
			context.translateBy(x: -0.5, y: -0.5)

			// The brackets are the crop, and they never move.
			//
			// They used to parallax against the face and take the whole mark with them,
			// which put it up to six points off centre across a prompt and sent it
			// visibly travelling on the return to rest — up and to the right, because
			// that is the direction a left turn and a nod unwind in. The frame is what
			// says where the face is supposed to be; it has to stay where it was put for
			// that to mean anything.
			if morph <= 0 {
				for bracket in Self.brackets {
					context.stroke(bracket, with: .color(tint), style: stroke)
				}
			} else {
				for corner in Self.corners {
					context.stroke(Self.bend(corner, toward: min(1, morph)), with: .color(tint), style: stroke)
				}
			}
			if tick > 0 {
				var path = Path()
				path.addLines([CGPoint(x: 0.352, y: 0.512), CGPoint(x: 0.452, y: 0.612), CGPoint(x: 0.652, y: 0.392)])
				context.stroke(path.trimmedPath(from: 0, to: min(1, tick)), with: .color(tint), style: stroke)
			}

			// The face goes as the circle closes: it shrinks toward the middle and fades.
			let fade = max(0, 1 - morph * 1.6)
			guard fade > 0 else { return }
			context.opacity = fade
			if morph > 0 {
				let shrink = 1 - 0.35 * min(1, morph)
				context.translateBy(x: 0.5, y: 0.5)
				context.scaleBy(x: shrink, y: shrink)
				context.translateBy(x: -0.5, y: -0.5)
			}

			// The face is a head inside the frame: its features sit on a rounded surface and turn
			// with it, so the near side slides out and the far side tucks in. Sliding them flat
			// moved a nose and nothing else, which read as the drawing twitching.
			let head = Head(face: face)
			drawNose(context: context, head: head, stroke: stroke)
			drawMouth(context: context, head: head, stroke: stroke)
			drawEyes(context: context, head: head)
		}
		.aspectRatio(1, contentMode: .fit)
		.blendMode(.screen)
		.accessibilityHidden(true)
	}

	// MARK: - Features

	/// Where a point on the face ends up once the head has turned and nodded.
	///
	/// The face is treated as part of a ball: a point's depth comes from how far it is from the
	/// middle, and the ball is rotated left or right, then down. Drawn straight on, without
	/// perspective, which is how the mark itself is drawn.
	private struct Head {
		let yaw: CGFloat
		let pitch: CGFloat
		let gaze: CGFloat

		/// The ball's radius, and how much of a ball the face is: less than one is a flatter face.
		private static let radius: CGFloat = 0.42
		private static let depth: CGFloat = 0.78
		/// How much nearer a point looks bigger and further a point smaller. Measured from
		/// where the point sits at rest, so the face straight on is exactly the drawing.
		///
		/// Without it every feature slid the same way at the same size, and a turn read as
		/// the features drifting across a still face rather than a head turning.
		private static let perspective: CGFloat = 0.6

		init(face: GazeFacePose) {
			yaw = CGFloat(face.turn) * .pi / 180 * 30
			pitch = CGFloat(face.nod) * .pi / 180 * 32
			gaze = CGFloat(face.gaze)
		}

		/// `lift` stands a point off the surface: the nose's tip, which swings further than
		/// the eyes as the head turns, the plainest sign that it is turning.
		func place(_ point: CGPoint, lift: CGFloat = 0) -> CGPoint {
			let x = point.x - 0.5, y = point.y - 0.5
			let z = sqrt(max(0.04, Self.radius * Self.radius - x * x - y * y)) * Self.depth + lift
			let x1 = x * cos(yaw) + z * sin(yaw)
			let z1 = -x * sin(yaw) + z * cos(yaw)
			let y1 = y * cos(pitch) + z1 * sin(pitch)
			let z2 = -y * sin(pitch) + z1 * cos(pitch)
			let scale = 1 + (z2 - z) * Self.perspective
			return CGPoint(x: 0.5 + x1 * scale, y: 0.5 + y1 * scale)
		}

		/// How wide something at this point now looks across, against straight on: under one
		/// on the side turning away. The far eye narrows with it.
		func breadth(at point: CGPoint) -> CGFloat {
			let step: CGFloat = 0.01
			let a = place(CGPoint(x: point.x - step, y: point.y)), b = place(CGPoint(x: point.x + step, y: point.y))
			return min(1.25, max(0.3, hypot(b.x - a.x, b.y - a.y) / (2 * step)))
		}

		/// A line through the given points, each placed on the head.
		func path(_ points: [CGPoint], lifts: [CGFloat]? = nil, closed: Bool = false) -> Path {
			var path = Path()
			path.addLines(points.enumerated().map { index, point in place(point, lift: lifts?[index] ?? 0) })
			if closed { path.closeSubpath() }
			return path
		}
	}

	private func drawEyes(context: GraphicsContext, head: Head) {
		// A capsule is a round-capped line, so closing the eye is shortening it — at zero
		// it collapses to a dot and then, as the opacity goes with it, to nothing, which
		// is a blink rather than a squint.
		let closed = 1 - min(1, max(0, face.eyesOpen))
		let half = (0.145 - Self.eyeWidth) / 2
		for centre in [CGFloat(0.3355), CGFloat(0.6795)] {
			// The gaze moves the eyes further than anything else moves, because it is the
			// only cue Follow the light has: the head is deliberately still for it. At 0.06
			// it was a point or two at notch size, too little to see as a look.
			let x = centre + head.gaze * 0.1
			let reach = half * (1 - closed)
			let path = head.path([CGPoint(x: x, y: 0.3715 - reach), CGPoint(x: x, y: 0.3715 + reach)])
			let width = Self.eyeWidth * head.breadth(at: CGPoint(x: x, y: 0.3715))
			context.stroke(path, with: .color(tint.opacity(1 - closed * 0.9)),
				style: StrokeStyle(lineWidth: width, lineCap: .round))
		}
	}

	private func drawNose(context: GraphicsContext, head: Head, stroke: StrokeStyle) {
		// The tip stands off the face and the bridge rises to it, so the nose points where the
		// head turns.
		let path = head.path([CGPoint(x: 0.528, y: 0.332), CGPoint(x: 0.470, y: 0.500), CGPoint(x: 0.527, y: 0.534)],
			lifts: [0.0, 0.04, 0.02])
		context.stroke(path, with: .color(tint), style: stroke)
	}

	private func drawMouth(context: GraphicsContext, head: Head, stroke: StrokeStyle) {
		let open = CGFloat(min(1, max(0, face.mouthOpen)))
		// The smile draws in to the width of a mouth first, then its lips part into a small
		// oval. Morphing the wide smile straight into the "O" passed through a flat, filled
		// half moon, and the O it ended on was big enough to hang onto the bottom corners.
		let narrow = min(1, open / 0.45)
		let narrowed = narrow * narrow * (3 - 2 * narrow)
		let part = max(0, (open - 0.35) / 0.65)
		let parted = sin(min(1, part) * .pi / 2)
		let halfWidth = 0.175 + (0.088 - 0.175) * narrowed
		// The shut smile: corners up, middle down. It flattens as it draws in.
		let corner: CGFloat = 0.635 + 0.03 * narrowed, sag: CGFloat = 0.069 * (1 - 0.7 * narrowed)
		let middle: CGFloat = 0.695, halfHeight: CGFloat = 0.078
		let steps = 24
		func lip(_ s: CGFloat, top: Bool) -> CGPoint {
			let shut = corner + sag * (1 - s * s)
			let round = sqrt(max(0, 1 - s * s))
			let apart = middle + (top ? -1 : 1) * halfHeight * round
			return CGPoint(x: 0.5 + halfWidth * s, y: shut + (apart - shut) * parted)
		}
		var points: [CGPoint] = []
		for i in 0...steps { points.append(lip(-1 + 2 * CGFloat(i) / CGFloat(steps), top: true)) }
		if parted > 0.001 {
			for i in 0...steps { points.append(lip(1 - 2 * CGFloat(i) / CGFloat(steps), top: false)) }
		}
		context.stroke(head.path(points, closed: parted > 0.001), with: .color(tint), style: stroke)
	}

	// MARK: - Geometry

	/// One corner, as points from its top end round to its side end, before mirroring.
	private static let corner: [CGPoint] = {
		var points: [CGPoint] = []
		for i in 0..<4 { let t = CGFloat(i) / 4; points.append(CGPoint(x: 0.279 + (0.232 - 0.279) * t, y: 0.146)) }
		for i in 0...16 {
			let t = CGFloat(i) / 16
			let a = CGPoint(x: 0.232, y: 0.146), c = CGPoint(x: 0.133, y: 0.146), b = CGPoint(x: 0.133, y: 0.245)
			points.append(CGPoint(x: (1 - t) * (1 - t) * a.x + 2 * (1 - t) * t * c.x + t * t * b.x,
				y: (1 - t) * (1 - t) * a.y + 2 * (1 - t) * t * c.y + t * t * b.y))
		}
		for i in 1...4 { let t = CGFloat(i) / 4; points.append(CGPoint(x: 0.133, y: 0.245 + (0.293 - 0.245) * t)) }
		return points
	}()

	/// The same number of points round a quarter of the circle: from the top to the left side.
	private static let quarter: [CGPoint] = {
		let count = corner.count
		return (0..<count).map { i in
			let angle = (1.5 - 0.5 * CGFloat(i) / CGFloat(count - 1)) * .pi
			return CGPoint(x: 0.5 + 0.355 * cos(angle), y: 0.5 + 0.355 * sin(angle))
		}
	}()

	/// The four corners as point pairs, bracket and circle, mirrored into place.
	private static let corners: [[(CGPoint, CGPoint)]] = [(false, false), (true, false), (false, true), (true, true)].map { mirrorX, mirrorY in
		zip(corner, quarter).map { a, b in
			func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: mirrorX ? 1 - p.x : p.x, y: mirrorY ? 1 - p.y : p.y) }
			return (flip(a), flip(b))
		}
	}

	/// A corner part of the way from bracket to arc. Point by point, so it bends rather than fades.
	private static func bend(_ pairs: [(CGPoint, CGPoint)], toward amount: CGFloat) -> Path {
		let eased = amount * amount * (3 - 2 * amount)
		var path = Path()
		path.addLines(pairs.map { a, b in CGPoint(x: a.x + (b.x - a.x) * eased, y: a.y + (b.y - a.y) * eased) })
		return path
	}

	/// The four viewfinder brackets, in unit space, before mirroring.
	///
	/// A single rounded right angle: along the top, round the corner, down the side.
	private static let brackets: [Path] = {
		func corner(mirrorX: Bool, mirrorY: Bool) -> Path {
			// Mirroring every point rather than mirroring the finished path, so the round
			// caps and joins come out the same way round at each corner.
			func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
				CGPoint(x: (mirrorX ? 1 - x : x), y: (mirrorY ? 1 - y : y))
			}
			var path = Path()
			path.move(to: pt(0.279, 0.146))
			path.addLine(to: pt(0.232, 0.146))
			// A generous corner: the arc is a full 0.099 across, a fifth of the mark.
			// Tighter than this and it reads as an L-bracket rather than a viewfinder.
			path.addQuadCurve(to: pt(0.133, 0.245), control: pt(0.133, 0.146))
			path.addLine(to: pt(0.133, 0.293))
			return path
		}
		return [
			corner(mirrorX: false, mirrorY: false),
			corner(mirrorX: true, mirrorY: false),
			corner(mirrorX: false, mirrorY: true),
			corner(mirrorX: true, mirrorY: true),
		]
	}()
}

/// The animated movement prompt.
///
/// Driven the same way `GazeCompanionView` drives the drawn head — the same playback
/// object, retargeted when the action changes, so a prompt that moves from turning to
/// blinking blends between them instead of cutting.
struct NativeMovementMark: View {

	let phase: NotchCapsuleModel.Phase
	let colour: Preferences.UnlockAnimationColour
	var active = true

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var playback: GazeCompanionPlayback?

	/// The drawn head overscales itself, so this does too — swapping one mark for the
	/// other should not change how large it reads in the panel.
	private static let overscale = 1.30

	private struct PlaybackKey: Equatable {
		let motion: GazeFaceMotion
		let look: CGFloat?
	}

	var body: some View {
		let key = PlaybackKey(motion: motion, look: look)
		TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !canAnimate)) { context in
			NativeGlyph(face: pose(at: context.date.timeIntervalSinceReferenceDate).face, tint: colour.glyphTint)
		}
		.modifier(DrawnLarger(factor: Self.overscale))
		.task(id: key) {
			let time = Date.timeIntervalSinceReferenceDate
			if playback != nil { playback?.retarget(to: motion, at: time) }
			else { playback = GazeCompanionPlayback(motion: motion, at: time, presentation: .notch) }
		}
		.accessibilityElement(children: .ignore)
		.accessibilityHidden(false)
		.accessibilityLabel(phase.markAccessibilityLabel)
	}

	/// Follow the light keeps its head still, so it needs a pose of its own: the eyes
	/// sweep one way and back on the same 3.2 second loop the other actions use.
	///
	/// Timed from when the prompt appeared rather than from the clock, so the sweep
	/// starts where a turn or a nod would start instead of joining the loop at whatever
	/// point it happens to have reached.
	private func pose(at time: TimeInterval) -> GazeCompanionPose {
		guard let look else { return playback?.pose(at: time, reducedMotion: reduceMotion) ?? GazeCompanionPose() }
		if reduceMotion { return GazeCompanionPose(face: motion.stillPose) }
		let elapsed = max(0, time - (playback?.startedAt ?? time))
		var pose = GazeCompanionPose()
		pose.face.gaze = look * 0.62 * GazeCompanionTiming.pulse(elapsed, 0.28, 1.05, 1.65, 2.55)
		return pose
	}

	private var motion: GazeFaceMotion { GazeFaceMotion(phase: phase) }
	private var look: CGFloat? { NativeMovementAssets.lookDirection(for: phase) }
	/// Paused rather than torn down when the panel blinks between phases.
	private var canAnimate: Bool { active && !reduceMotion }
}

extension Preferences.UnlockAnimationColour {
	/// The mark's stroke colour, matching the clips exactly rather than approximating them.
	///
	/// Sampled from the decoded frames: `#3398FD` and `#2FFB80`.
	@MainActor var glyphTint: Color {
		switch self {
		case .app: return Self.appColour
		case .blue: return Color(red: 0x33 / 255, green: 0x98 / 255, blue: 0xFD / 255)
		case .green: return Color(red: 0x2F / 255, green: 0xFB / 255, blue: 0x80 / 255)
		}
	}

	/// Gaze's colour from Appearance, handed over by the app at launch; the Mac's accent colour
	/// when none is picked.
	@MainActor static var appColourSource: (@MainActor () -> Color?)?
	@MainActor static var appColour: Color { appColourSource?() ?? Color(nsColor: .controlAccentColor) }

	/// How to turn the blue clips into Gaze's colour: a hue turn and a saturation, from the blue
	/// clips' own `#3398FD` (hue 0.583, saturation 0.8). Nil for the clips' own colours. A grey
	/// picked colour takes the colour out, leaving the mark white.
	@MainActor var recolour: (angle: Double, saturation: Double)? {
		guard self == .app, let rgb = NSColor(Self.appColour).usingColorSpace(.sRGB) else { return nil }
		var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
		rgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
		return (Double(h - 0.583) * 2 * .pi, s < 0.12 ? 0 : min(1.4, Double(s) / 0.8))
	}
}
