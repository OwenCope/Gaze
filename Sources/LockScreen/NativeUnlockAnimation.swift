import AVFoundation
import AppKit
import SwiftUI

/// The native unlock animation: the iOS-style Face ID mark, shipped as clips.
///
/// This is what the panel draws when the setting asks for it, instead of the drawn head.
/// The head is a procedurally animated character — it turns, nods, smiles and frowns;
/// these are the mark most people mean when they say "unlock animation": the brackets
/// scanning, the swirl, and the tick.
///
/// The clips are black-backed, and they are composited with `.screen` so the black drops
/// out over whatever the panel is made of. On the Solid style that is a no-op — the panel
/// is black too — but on the glass styles a plain video layer would put a hard black
/// square on a translucent panel, which is the one thing that would give the setting away
/// as an add-on rather than part of the notch.
enum NativeUnlockAssets {

	/// Which clip a phase plays.
	enum Clip: String {
		/// Waiting: locked, scanning, or macOS still deciding. Loops.
		///
		/// A movement prompt never reaches this — `NotchFaceMark` takes every challenge
		/// beat, so the pose a prompt stops on is not snapped back to neutral when the
		/// return-to-rest or tick beat arrives.
		case idle
		/// The unlock landed. Plays once and holds on the tick.
		case success
		/// The face did not get through. Plays once and holds.
		case failure

		/// The bundle resource for this clip, in a given colour.
		///
		/// Nil when the clips are not in the bundle — a build from a tree that predates
		/// them, or one where they were not copied. Callers fall back rather than showing
		/// an empty panel.
		func url(colour: Preferences.UnlockAnimationColour) -> URL? {
			Bundle.main.url(
				forResource: "unlock-native-\(rawValue)-\(colour.clipName)",
				withExtension: "mp4", subdirectory: "Art")
		}

		/// The mark's resting frame: shown under Reduce Motion, and used when a clip
		/// will not load.
		func stillURL(colour: Preferences.UnlockAnimationColour) -> URL? {
			Bundle.main.url(
				forResource: "unlock-native-static-\(colour.clipName)",
				withExtension: "png", subdirectory: "Art")
		}

		var isLooping: Bool { self == .idle }
	}

	/// Which clip a phase plays.
	///
	/// `.unlocked` is the Mac agreeing to the unlock, and on this platform that is *the*
	/// unlock moment — the watcher goes straight from waiting to open, with no `.success`
	/// in between. Sending it to the resting clip is what left the panel with nothing to
	/// celebrate at the one instant worth celebrating.
	static func clip(for phase: NotchCapsuleModel.Phase) -> Clip {
		switch phase {
		case .success, .unlocked:
			return .success
		case .notRecognised, .spoofRejected, .unavailable:
			return .failure
		case .locked, .scanning, .challenge, .pending:
			return .idle
		}
	}

	/// Whether this colour ships the success image.
	///
	/// The panel reads this before deciding to stay dropped through the unlock, so a
	/// build without the clips keeps the retract-immediately behaviour it always had.
	static func isAvailable(colour: Preferences.UnlockAnimationColour) -> Bool {
		Clip.success.url(colour: colour) != nil || Clip.success.stillURL(colour: colour) != nil
	}
}

/// The mark the lock-screen panel draws.
///
/// A single switch rather than three call sites each making it for themselves: the
/// native animation and the drawn head have to change together, and a panel where one
/// mark swapped and the other two did not would be a worse bug than no option at all.
struct NotchFaceMark: View {
	let phase: NotchCapsuleModel.Phase
	/// Mirrors `Preferences.nativeUnlockAnimation`, captured when the panel was shown.
	let usesNativeAnimation: Bool
	let colour: Preferences.UnlockAnimationColour
	var active = true

	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		// A movement prompt is drawn rather than clipped: the idle clip has no idea what
		// is being asked for and would sit there breathing through the instruction.
		//
		// Every challenge beat uses the drawn mark, not only the ones that demonstrate an
		// action. Skipping the two that do not (return-to-rest and the brief tick) handed
		// those back to the idle clip, and because the mark is usually mid-turn or mid-nod
		// when they arrive, the swap snapped it back to the clip's neutral position. One
		// mark for the whole prompt, so the pose it stops on is the pose it keeps animating
		// from.
		//
		// The clip waits underneath, paused on a picture, for as long as a prompt is up.
		// Building its player only when the prompt ended left the mark blank until the first
		// frame had been decoded.
		ZStack {
			if let clip, playsClip(clip) {
				// The tick is Apple's own clip: the brackets close, the rings spin into a circle and
				// the tick draws. Drawn, that spin was lost.
				NativeUnlockAnimation(clip: clip, colour: colour, phase: phase, active: active)
					.transition(.opacity)
			} else if let clip {
				// One drawing for waiting and every prompt beat: two marks crossfading there
				// showed two faces at once whenever one beat handed over to the next.
				NativeUnlockDrawing(clip: clip, colour: colour, phase: phase, active: active)
					.transition(.opacity)
			} else if usesNativeAnimation && isChallenge {
				NativeMovementMark(phase: phase, colour: colour, active: active)
			} else {
				GazeFaceMark(phase: phase, active: active)
			}
		}
		.animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: clipPlaying)
	}

	private var clipPlaying: Bool { clip.map(playsClip) ?? false }

	/// Only the tick plays its clip, when it is in the bundle and motion is wanted. Waiting stays
	/// drawn, so a prompt flows on from it without a snap, and so does a refusal: the drawn face
	/// shaking its head, which Owen prefers to the clip's.
	private func playsClip(_ clip: NativeUnlockAssets.Clip) -> Bool {
		clip == .success && !reduceMotion && clip.url(colour: colour) != nil
	}

	/// True for any challenge — the whole prompt sequence, whatever the beat.
	private var isChallenge: Bool {
		if case .challenge = phase { return true }
		return false
	}

	/// The clip this phase plays, or nil to draw the head instead.
	///
	/// Anything that would end with nothing on screen — the option off, or a colour with
	/// no images in the bundle — resolves to nil here, so `body` has exactly two outcomes
	/// and one of them is always the mark that used to be there.
	///
	/// Reduce Motion settles on the still rather than a clip. If this colour ships no
	/// still, that is a nil too, and the drawn head takes over — it already settles to a
	/// static pose under Reduce Motion, so the setting's promise holds either way. Playing
	/// the clip regardless would be the one branch that ignores what Reduce Motion asks.
	///
	/// The mark is drawn now, not played, so it needs only to know which beat it is on: a
	/// build without the clip files still gets the Face ID mark, rather than the older head.
	private var clip: NativeUnlockAssets.Clip? {
		guard usesNativeAnimation else { return nil }
		return NativeUnlockAssets.clip(for: phase)
	}
}

/// The unlock mark, drawn rather than played: sharp at any size, and the same strokes as the
/// movement prompts, so moving between them is one mark changing rather than two swapping.
///
/// Waiting, the face looks about. Accepted, the four brackets bend into a circle and a tick is
/// drawn inside it. Refused, the face shakes its head.
struct NativeUnlockDrawing: View {
	let clip: NativeUnlockAssets.Clip
	let colour: Preferences.UnlockAnimationColour
	let phase: NotchCapsuleModel.Phase
	var active = true

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var current = Beat(key: .idle, start: Date.timeIntervalSinceReferenceDate)
	/// Where the mark was when this beat began, so it carries on from there.
	@State private var origin: Look?
	/// A one-off that has finished holds its last frame without redrawing.
	@State private var settled = false

	private static let overscale = 1.30
	/// How long a new beat takes to take over from wherever the last one had got to.
	private static let handover = 0.26

	enum Key: Equatable {
		case idle, success, failure
		case move(GazeFaceMotion, look: CGFloat?)
	}

	struct Beat: Equatable {
		var key: Key
		var start: TimeInterval
	}

	struct Look {
		var face = GazeFacePose()
		var morph: CGFloat = 0
		var tick: CGFloat = 0
		var pop: CGFloat = 1
		var shift: CGFloat = 0

		func mixed(to target: Look, _ amount: CGFloat) -> Look {
			func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * amount }
			return Look(face: face.blended(to: target.face, progress: Double(amount)), morph: mix(morph, target.morph),
				tick: mix(tick, target.tick), pop: mix(pop, target.pop), shift: mix(shift, target.shift))
		}
	}

	private var key: Key {
		if case .challenge = phase {
			return .move(GazeFaceMotion(phase: phase), look: NativeMovementAssets.lookDirection(for: phase))
		}
		switch clip {
		case .idle: return .idle
		case .success: return .success
		case .failure: return .failure
		}
	}

	var body: some View {
		TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !active || reduceMotion || settled)) { context in
			let look = self.look(at: context.date.timeIntervalSinceReferenceDate)
			NativeGlyph(face: look.face, tint: colour.glyphTint, morph: look.morph, tick: look.tick)
				.scaleEffect(look.pop)
				.modifier(ShakeOffset(amount: look.shift))
		}
		.modifier(DrawnLarger(factor: Self.overscale))
		.onChange(of: key, initial: true) { old, new in
			let now = Date.timeIntervalSinceReferenceDate
			origin = old == new ? nil : look(at: now)
			current = Beat(key: new, start: now)
			settled = false
		}
		.task(id: current) {
			guard current.key == .success || current.key == .failure else { return }
			try? await Task.sleep(for: .seconds(1.6))
			settled = true
		}
		.accessibilityElement(children: .ignore)
		.accessibilityHidden(false)
		.accessibilityLabel(phase.markAccessibilityLabel)
	}

	private func look(at time: TimeInterval) -> Look {
		// Not playing (the panel is down to its resting bar) or no motion wanted: the beat's
		// resting frame, straight away. A paused clock would otherwise hold the last handover.
		if reduceMotion || !active { return Self.target(current.key, at: current.key == .idle ? 0 : 10) }
		let elapsed = max(0, time - current.start)
		let target = Self.target(current.key, at: elapsed)
		guard let origin, !reduceMotion, elapsed < Self.handover else { return target }
		let progress = CGFloat(GazeCompanionTiming.settle(elapsed / Self.handover))
		return origin.mixed(to: target, progress)
	}

	/// Each beat on its own clock: looking about, a prompt, the tick, the shake.
	static func target(_ key: Key, at t: TimeInterval) -> Look {
		func clamp(_ v: Double) -> CGFloat { CGFloat(min(1, max(0, v))) }
		switch key {
		case .idle:
			// Looking about, and nothing else: a blink or an open mouth here read as being asked for.
			return Look(face: GazeFacePose(turn: 0.34 * sin(t * .pi * 2 / 3.6), nod: 0.08 * sin(t * .pi * 2 / 3.6 + .pi / 2)))
		case .success:
			let tick = clamp((t - 0.26) / 0.3)
			return Look(morph: clamp(t / 0.34), tick: tick * tick * (3 - 2 * tick),
				pop: 1 + 0.05 * sin(.pi * clamp((t - 0.22) / 0.4)))
		case .failure:
			let swing = sin(t * 2 * .pi * 2.4) * exp(-2.6 * t) * (t < 1.4 ? 1 : 0)
			return Look(face: GazeFacePose(turn: 0.55 * swing), shift: CGFloat(swing) * 0.05)
		case .move(let motion, let look):
			if let look {
				// Follow the light keeps the head still: the eyes sweep out and back.
				var face = GazeFacePose()
				face.gaze = Double(look) * 0.62 * GazeCompanionTiming.pulse(t, 0.28, 1.05, 1.65, 2.55)
				return Look(face: face)
			}
			return Look(face: GazeCompanionPresentation.notch.pose(for: motion, at: t).face)
		}
	}
}

/// Moves the whole mark sideways by a share of its own width.
private struct ShakeOffset: ViewModifier {
	let amount: CGFloat
	func body(content: Content) -> some View {
		GeometryReader { proxy in content.offset(x: amount * proxy.size.width) }
	}
}

struct NativeUnlockAnimation: View {
	let clip: NativeUnlockAssets.Clip
	let colour: Preferences.UnlockAnimationColour
	let phase: NotchCapsuleModel.Phase
	var active = true

	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	/// The drawn head overscales itself by this much, so the clip does too — swapping
	/// one mark for the other should not change how large it reads in the panel.
	private static let overscale = 1.30

	var body: some View {
		media
			.modifier(DrawnLarger(factor: Self.overscale))
			.accessibilityElement(children: .ignore)
			.accessibilityHidden(false)
			.accessibilityLabel(phase.markAccessibilityLabel)
	}

	/// A colour as sRGB red, green and blue, for the player's filters.
	private static func components(of colour: Color) -> [Double]? {
		guard let rgb = NSColor(colour).usingColorSpace(.sRGB) else { return nil }
		return [Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent)]
	}

	@ViewBuilder
	private var media: some View {
		// Reduce Motion asks for no moving image, and a looping mark is exactly that.
		// The still is the same mark's own resting frame, so nothing is lost but the motion.
		let recolour = colour.recolour
		if reduceMotion, let still = clip.stillURL(colour: colour) {
			NativeUnlockStill(url: still)
				.hueRotation(.radians(recolour?.angle ?? 0)).saturation(recolour?.saturation ?? 1)
		} else if let url = clip.url(colour: colour) {
			// No `.screen` blend: the player's own filters clear the clip's black ground, and a
			// screen blend on top lightened the mark against a bright wallpaper behind glass.
			// The tick is Apple's clip, drawn teal whatever the face's colour: a blue or orange
			// face resolved into a teal check. It is painted in the face's own colour instead.
			NativeUnlockPlayer(url: url, looping: clip.isLooping, active: active,
				recolour: clip == .success ? nil : recolour.map { [$0.angle, $0.saturation] },
				paint: clip == .success ? Self.components(of: colour.glyphTint) : nil)
		} else if let still = clip.stillURL(colour: colour) {
			NativeUnlockStill(url: still)
				.hueRotation(.radians(recolour?.angle ?? 0)).saturation(recolour?.saturation ?? 1)
		} else {
			GazeFaceMark(phase: phase, active: active)
		}
	}
}

/// One clip, muted, with no controls.
///
/// An `NSViewRepresentable` around `AVPlayerLayer` rather than SwiftUI's `VideoPlayer`,
/// which draws controls on hover — there is nothing here to control.
private struct NativeUnlockPlayer: NSViewRepresentable {

	let url: URL
	let looping: Bool
	let active: Bool
	/// Turns the blue clips into Gaze's colour: [hue turn in radians, saturation]; nil leaves
	/// them as they are.
	var recolour: [Double]? = nil
	/// Paints the whole clip in one colour, [red, green, blue], its brightness kept as how
	/// solid each pixel is. For the tick, whose teal matches no face colour.
	var paint: [Double]? = nil

	func makeCoordinator() -> Coordinator { Coordinator() }

	func makeNSView(context: Context) -> NSView {
		let view = PlayerHostingView()
		view.wantsLayer = true
		Self.apply(recolour, paint: paint, to: view)

		context.coordinator.host = view
		context.coordinator.load(url: url, looping: looping)
		return view
	}

	func updateNSView(_ nsView: NSView, context: Context) {
		let coordinator = context.coordinator
		if coordinator.url != url || coordinator.looping != looping {
			coordinator.load(url: url, looping: looping)
		}
		// Paused, never torn down. The panel goes compact between phases, and a rebuild
		// on every one of those would restart the clip from frame zero each time.
		if active { coordinator.player?.play() } else { coordinator.player?.pause() }
		Self.apply(recolour, paint: paint, to: nsView)
	}

	/// The colour turn, as Core Image filters on the layer that holds the clips: applied by the
	/// window server to the video itself, frame by frame, at no cost to the CPU.
	///
	/// The clips' black ground normally drops out through the `.screen` blend; a layer with
	/// filters is drawn on its own first, which kept that blend from reaching what is under it
	/// and left a black square on a dark tile. So the chain also turns the black itself clear:
	/// each pixel as opaque as its brightest channel, the mark solid, its glow soft, the ground gone.
	/// An sRGB component in linear light.
	private static func linear(_ value: Double) -> CGFloat {
		CGFloat(value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4))
	}

	private static func apply(_ recolour: [Double]?, paint: [Double]?, to view: NSView) {
		guard let layer = view.layer else { return }
		view.layerUsesCoreImageFilters = true
		// One colour throughout, the ground clear: each pixel the paint's colour, as opaque as
		// the clip was bright there. The ring and the tick solid, their glow soft at the edge.
		if let paint, paint.count == 3 {
			let solidity: CGFloat = 0.8
			layer.filters = [CIFilter(name: "CIColorMatrix", parameters: [
				"inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
				"inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
				"inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
				"inputAVector": CIVector(x: solidity, y: solidity, z: solidity, w: 0),
				// Core Image works in linear light: the colour goes in linear, or it comes out pale.
				"inputBiasVector": CIVector(x: linear(paint[0]), y: linear(paint[1]), z: linear(paint[2]), w: 0),
			])].compactMap { $0 }
			return
		}
		// The black ground made clear for every clip, recoloured or not: inside a glass tile the
		// `.screen` blend never reached the tile either.
		let clear = CIFilter(name: "CIColorMatrix", parameters: [
			"inputAVector": CIVector(x: 1.4, y: 1.4, z: 1.4, w: 0),
			"inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
		])
		guard let recolour, recolour.count == 2 else {
			layer.filters = [clear].compactMap { $0 }
			return
		}
		let hue = CIFilter(name: "CIHueAdjust", parameters: [kCIInputAngleKey: recolour[0]])
		let colour = CIFilter(name: "CIColorControls", parameters: [kCIInputSaturationKey: recolour[1]])
		layer.filters = [hue, colour, clear].compactMap { $0 }
	}

	static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
		coordinator.teardown()
	}

	/// Holds the player, its looper, and the layer they draw into.
	///
	/// Without a strong reference to the looper it is collected as soon as `makeNSView`
	/// returns and the clip plays exactly once.
	@MainActor
	final class Coordinator {
		/// One clip on screen: its player, its looper and the layer it draws in.
		private struct Reel {
			let player: AVQueuePlayer
			let looper: AVPlayerLooper?
			let layer: AVPlayerLayer

			func end() {
				looper?.disableLooping()
				player.pause()
				player.removeAllItems()
				layer.player = nil
				layer.removeFromSuperlayer()
			}
		}

		weak var host: NSView?
		var url: URL?
		var looping: Bool?
		var player: AVQueuePlayer? { current?.player }

		private var current: Reel?
		/// The clip being replaced. It stays up, on its last picture, until the new one has
		/// a frame to show: an empty player layer is a blank mark.
		private var outgoing: Reel?
		private var ready: NSKeyValueObservation?

		func load(url: URL, looping: Bool) {
			self.url = url
			self.looping = looping

			let player = AVQueuePlayer()
			player.isMuted = true
			// Nothing on the lock screen makes a sound, and a player that ducks the user's
			// music in order to play silence is a thing real apps do.
			player.audiovisualBackgroundPlaybackPolicy = .pauses

			var looper: AVPlayerLooper?
			if looping {
				// A looper rather than seeking on `didPlayToEndTime`: the notification
				// approach leaves a frame or two of nothing at the seam, which on a
				// three-second idle loop is a stutter every three seconds.
				looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
			} else {
				// Pause on the last frame rather than cutting to black. The success clip
				// ends on the tick and the failure clip on the mark dismissing itself,
				// and both endings are the part worth reading.
				player.actionAtItemEnd = .pause
				player.insert(AVPlayerItem(url: url), after: nil)
			}

			// No autoresizing. The layer is created while the view's bounds are still zero,
			// and CALayer's autoresizing worked from that zero-sized base: every layout pass
			// nudged it a pixel larger, and it never came back down. The frame is pinned on
			// every layout instead (see `PlayerHostingView.layout()`).
			let layer = AVPlayerLayer(player: player)
			layer.videoGravity = .resizeAspect
			// At the display's own scale. Added by hand, the layer kept CALayer's 1x and was
			// drawn at half the Retina pixels and stretched: the mark came out soft and jagged.
			layer.contentsScale = host?.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
			layer.frame = host?.bounds ?? .zero

			// A second change while the first is still waiting drops the one nobody saw.
			if let outgoing, let current {
				if current.layer.isReadyForDisplay { outgoing.end(); self.outgoing = current }
				else { current.end() }
			} else {
				outgoing = current
			}
			current = Reel(player: player, looper: looper, layer: layer)

			CATransaction.begin()
			CATransaction.setDisableActions(true)
			// Under the old picture, which is black-backed and hides it while it decodes.
			if let old = outgoing?.layer { host?.layer?.insertSublayer(layer, below: old) }
			else { host?.layer?.addSublayer(layer) }
			CATransaction.commit()

			ready = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
				guard layer.isReadyForDisplay else { return }
				Task { @MainActor in self?.reveal(layer) }
			}
			player.play()
		}

		/// The new clip has a picture, so the old one can go.
		private func reveal(_ layer: AVPlayerLayer) {
			guard current?.layer === layer, let old = outgoing else { return }
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			old.end()
			CATransaction.commit()
			outgoing = nil
		}

		func teardown() {
			ready = nil
			outgoing?.end()
			outgoing = nil
			current?.end()
			current = nil
		}
	}
}

/// Hosts the player layer and pins it to the view on every layout pass.
///
/// Pinning rather than autoresizing is the whole point: autoresizing drifted a pixel per
/// pass from the layer's zero-sized origin and left the mark drawing outside its frame.
private final class PlayerHostingView: NSView {
	override func layout() {
		super.layout()
		let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
		for sub in layer?.sublayers ?? [] {
			sub.frame = bounds
			sub.contentsScale = scale
		}
	}

	/// Moved to a screen of another scale: the clip follows it.
	override func viewDidChangeBackingProperties() {
		super.viewDidChangeBackingProperties()
		needsLayout = true
	}
}

/// The mark's resting frame, for Reduce Motion and for a clip that will not load.
private struct NativeUnlockStill: View {
	let url: URL
	/// Loaded once, not on every body evaluation — this sits inside a `TimelineView`
	/// driven panel, and reading a PNG from the bundle per frame would be needless work.
	@State private var image: NSImage?

	init(url: URL) {
		self.url = url
		_image = State(initialValue: NSImage(contentsOf: url))
	}

	var body: some View {
		if let image {
			Image(nsImage: image)
				.resizable()
				.interpolation(.high)
				.aspectRatio(1, contentMode: .fit)
				// The still is drawn on black, for the same reason the clips are.
				.blendMode(.screen)
		}
	}
}

/// A mark shown larger than its frame, overflowing it, and drawn at that size. Scaled up with
/// `scaleEffect` instead, a Canvas or a video is magnified as a picture and its edges step.
struct DrawnLarger: ViewModifier {
	let factor: CGFloat

	func body(content: Content) -> some View {
		GeometryReader { proxy in
			content
				.frame(width: proxy.size.width * factor, height: proxy.size.height * factor)
				.position(x: proxy.size.width / 2, y: proxy.size.height / 2)
		}
	}
}
