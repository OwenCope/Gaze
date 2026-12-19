import AppKit
import Observation
import SwiftUI

extension NotchCapsule {
	/// A true floating capsule under the notch, on every Mac.
	var isDynamicIsland: Bool { model.shape == .island }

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
	var earCaption: String? {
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
	var earMessageWidth: CGFloat {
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
	var earFaceFlankWidth: CGFloat {
		guard earCaption != nil else { return EarFlankMetrics.flank }
		return EarFlankMetrics.flank + 6 + EarFlankMetrics.maxCaptionWidth
	}

	var isEarUnlocked: Bool {
		model.phase == .success || model.phase == .unlocked
	}

	var earNotchHeight: CGFloat { notchInset + EarFlankMetrics.heightBump }

	var earLock: some View {
		Image(systemName: isEarUnlocked ? "lock.open.fill" : "lock.fill")
			.accessibilityLabel(model.phase.markAccessibilityLabel)
			.font(.system(size: EarFlankMetrics.lockSize, weight: .semibold))
			.foregroundStyle(.white)
			.contentTransition(.symbolEffect(.replace))
	}

	var earFace: some View {
		NotchFaceMark(phase: model.phase, usesNativeAnimation: model.usesNativeAnimation,
			colour: model.animationColour, active: markPlays)
			.frame(width: EarFlankMetrics.faceSize, height: EarFlankMetrics.faceSize)
	}

	var earShape: RoundedRectangle {
		RoundedRectangle(cornerRadius: EarFlankMetrics.topRadius, style: .continuous)
	}

	/// The silhouette fill, honouring Style like the island does.
	@ViewBuilder
	var earSilhouette: some View {
		switch model.style {
		case .normal:
			earShape.fill(.black)
		case .liquidGlass:
			liquidSurface(earShape, outline: .rounded(EarFlankMetrics.topRadius))
		}
	}

	@ViewBuilder
	var earBody: some View {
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

	enum IslandForm { case pill, square, words }

	/// The iPhone's order: the pill opens into a square to look, widens to speak, opens again
	/// for the tick, and closes to a pill with the lock open.
	var dynamicForm: IslandForm {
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
	var isDynamicSuccess: Bool {
		model.phase == .success
			|| (model.phase == .unlocked && model.usesNativeAnimation
				&& NativeUnlockAssets.isAvailable(colour: model.animationColour))
	}

	var markPlays: Bool { model.isExpanded && !isCompactPhase && !model.holdsStill }

	var isDynamicUnlocked: Bool {
		model.phase == .success || model.phase == .unlocked
	}

	/// What the panel has to say. Movement prompts arrive with their step as a " · N of M"
	/// suffix (see `outwardPrompt`), which splits into a title and the line under it.
	var panelTitle: String? {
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

	var panelSubtitle: String? {
		switch model.phase {
		case .challenge(let prompt, _, _, _, _, _):
			let parts = prompt.components(separatedBy: " · ")
			return parts.count > 1 && !(parts.last ?? "").isEmpty ? parts.last : nil
		case .scanning: return tr("Look at your Mac", "看向你的 Mac")
		default: return nil
		}
	}

	var dynamicSize: CGSize {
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

	static func textWidth(_ text: String, size: CGFloat, weight: NSFont.Weight) -> CGFloat {
		(text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width.rounded(.up)
	}

	/// Floating, for one moment of it: at rest a sliver of black out of sight behind the notch,
	/// out a square of glass just under it, grown the way the camera's square is on a Mac with
	/// screen all round its camera, or a card of words for a message.
	struct FloatingLayout: Equatable {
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

	var floatingLayout: FloatingLayout {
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
			// Round a camera in the screen (PROLED), the pill is the island grown wider, the camera
			// inside it and the padlock beside it; not a second pill hanging under the camera.
			if let island = islandCutout {
				let size = CGSize(width: max(pill.width, island.size.width + 52), height: island.size.height)
				return FloatingLayout(size: size, top: island.top, radius: size.height / 2, solid: 1,
					mark: CGPoint(x: size.width / 2, y: size.height / 2), markSide: 12, wordsShown: false, lockShown: true)
			}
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
	func floatingSurface(_ at: FloatingLayout) -> some View {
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
	var dynamicBody: some View {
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
	func panelWords(titleSize: CGFloat) -> some View {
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
}
