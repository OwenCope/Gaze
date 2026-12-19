import SwiftUI

struct RecognitionTestReadout {
	var status: String
	var matched: Bool
	var score: Float
	var threshold: Float
	var instruction: String
	var complete: Bool
	var canChallenge: Bool
	var diagnosticRows: [(String, String)]
	var yaw: Double? = nil
	var pitch: Double? = nil
	/// Presentation-only: true while the practice view is establishing its baseline.
	/// Keeps the status indicator neutral; raw matched/score stay untouched for diagnostics.
	var isCollectingBaseline: Bool = false
	/// False while there is no picture: the reason is then shown once, in the middle, and the
	/// verdict on top has nothing to say.
	var hasPicture: Bool = true
}

struct RecognitionTestPanel<CameraContent: View, CompanionContent: View>: View {
	let readout: RecognitionTestReadout
	@Binding var showsDetail: Bool
	let next: () -> Void
	let reset: () -> Void
	var onSetup: (() -> Void)? = nil
	/// Which camera the test uses, when there is more than one to choose from.
	var cameraControls: AnyView? = nil
	@ViewBuilder var camera: () -> CameraContent
	@ViewBuilder var companion: () -> CompanionContent
	@Environment(\.accessibilityReduceMotion) private var reducedMotion
	@Environment(\.notchReduceMotion) private var previewReduceMotion

	var body: some View {
		VStack(spacing: 0) {
			// Level with the window's own buttons: the verdict in the middle, the details
			// opposite them.
			// Level with the window's buttons in the toolbar: 52 points tall, so centred at 26.
			if readout.hasPicture {
				statusPill
					.frame(maxWidth: 360)
					.transition(.opacity)
					.padding(.top, 11)
			}

			Spacer(minLength: 16)

			Group {
				if let onSetup {
					VStack(spacing: 12) {
						Text(tr("Enroll your face before testing recognition.", "请先录入面容再测试识别。"))
							.font(.system(size: 17, weight: .semibold)).multilineTextAlignment(.center)
						Button(tr("Set Up Gaze", "设置 Gaze"), action: onSetup)
							.gazeButton(.primary, size: .large)
					}
					.padding(22)
				} else {
					practice
				}
			}
			.frame(maxWidth: .infinity)
			// Darker than plain glass so the words hold on any picture, without going muddy grey.
			.glassEffect(.regular.tint(.black.opacity(0.5)), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
			.padding(.horizontal, 12)
			.padding(.bottom, 12)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		// The camera is the window, edge to edge, behind everything: whatever size the picture
		// is, it fills and is cut to the window rather than widening it. The controls float on
		// it in glass, the way a camera app's do.
		.background {
			Color.black
				.overlay { camera() }
				.clipped()
				.accessibilityElement(children: .contain)
				.accessibilityLabel(tr("Live camera preview", "实时相机预览"))
		}
		.toolbar {
			if let cameraControls {
				ToolbarItem(placement: .primaryAction) { cameraControls }
			}
			ToolbarItem(placement: .primaryAction) { detailsButton }
		}
		.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
		.foregroundStyle(.white)
		// Dark on the camera whatever the Mac's appearance: these sit on a picture, not a page.
		.environment(\.colorScheme, .dark)
		.frame(minWidth: 480, idealWidth: 560, maxWidth: .infinity,
			minHeight: 520, idealHeight: 640, maxHeight: .infinity)
	}

	private var detailsButton: some View {
		// A plain icon: the toolbar draws the glass round it. Glass of its own as well made a
		// second, oversized circle.
		Button { showsDetail.toggle() } label: {
			Label(tr("Recognition details", "识别详情"), systemImage: "info.circle")
				.labelStyle(.iconOnly)
		}
		.help(tr("Recognition details", "识别详情"))
		.accessibilityLabel(tr("Recognition details", "识别详情"))
		.popover(isPresented: $showsDetail, arrowEdge: .bottom) { details }
	}

	/// The face acting out the movement and what to do, on one card, with a way to swap it.
	private var practice: some View {
		VStack(spacing: 12) {
			HStack(spacing: 14) {
				companion()
					.padding(8)
					.frame(width: 52, height: 52)
					.background(Color.black, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
					.overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
					.accessibilityHidden(true)
				VStack(alignment: .leading, spacing: 2) {
					Text(readout.complete ? tr("Movement complete", "动作完成") : tr("Try a movement", "试一个动作"))
						.font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.6))
					Text(readout.instruction)
						.font(.system(size: 19, weight: .semibold))
						.fixedSize(horizontal: false, vertical: true)
						.contentTransition(.opacity)
						.animation(reducedMotion || previewReduceMotion ? nil : .smooth(duration: 0.25), value: readout.instruction)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.accessibilityElement(children: .combine)
				// Only offered once there is a movement to swap; a greyed-out button beside
				// "look at the camera" read as broken.
				if readout.canChallenge {
					Button(tr("Try Another", "换一个"), action: next)
						.buttonStyle(.glass)
						.buttonBorderShape(.capsule)
						.controlSize(.large)
						.fixedSize()
						.accessibilityLabel(tr("Try another movement", "换一个动作"))
						.transition(.opacity)
				}
			}
			Text(tr("A test only. Nothing unlocks.", "仅为测试，不会解锁。"))
				.font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
				.frame(maxWidth: .infinity, alignment: .leading)
		}
		.padding(14)
	}

	/// Everything under the hood, for whoever asks: how close the match is, every reading,
	/// and starting the test over.
	private var details: some View {
		VStack(alignment: .leading, spacing: 14) {
			matchMeter
			Divider()
			ScrollView {
				VStack(spacing: 0) {
					let rows = summaryRows + readout.diagnosticRows.filter { row in !summaryRows.contains { $0.0 == row.0 } }
					ForEach(rows.indices, id: \.self) { index in
						let row = rows[index]
						HStack(alignment: .firstTextBaseline, spacing: 12) {
							Text(row.0).foregroundStyle(Theme.secondaryLabel)
							Spacer(minLength: 12)
							Text(row.1).monospacedDigit().multilineTextAlignment(.trailing).textSelection(.enabled)
						}
						.font(.system(size: 12))
						.padding(.vertical, 6)
					}
				}
			}
			.scrollIndicators(.automatic)
			.frame(maxHeight: 260)
			Divider()
			HStack(alignment: .center) {
				Text(tr("This window checks your face and a movement. It never types a password or unlocks your Mac.",
					"此窗口只检查你的面部和一个动作，不会输入密码，也不会解锁你的 Mac。"))
					.font(.system(size: 11)).foregroundStyle(Theme.tertiaryLabel)
					.fixedSize(horizontal: false, vertical: true)
				Spacer(minLength: 12)
				Button(tr("Reset Test", "重置测试"), action: reset)
					.gazeButton()
					.fixedSize()
			}
		}
		.padding(16)
		.frame(width: 360)
	}

	/// Green only when the lock screen would unlock; a blocked match keeps the grey dot.
	private var isRecognised: Bool { !readout.isCollectingBaseline && readout.matched && readout.status == tr("Recognised", "已识别") }

	/// The green the lock screen uses, darkened on white so the word stays readable.
	private static var recognisedText: Color { Theme.dynamic(light: Color(red: 0.05, green: 0.55, blue: 0.25), dark: Theme.faceID) }

	/// The verdict, on the camera: a dot and a few words, on dark glass with nothing round it.
	/// Rounded rather than a capsule, so a reason that runs to two lines still sits well.
	private var statusPill: some View {
		let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
		// Centred on the words, not sat on their baseline, which left it a few points low.
		return HStack(alignment: .center, spacing: 7) {
			Circle().fill(isRecognised ? Theme.faceID : Color.white.opacity(0.55)).frame(width: 7, height: 7)
			// No transition: the verdict can change ten times a second, and crossfading each
			// change showed two verdicts on top of each other.
			Text(readout.status).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
				.multilineTextAlignment(.leading)
				.lineLimit(2)
				.fixedSize(horizontal: false, vertical: true)
				.contentTransition(.identity)
				.transaction { $0.animation = nil }
		}
		.padding(.horizontal, 12).padding(.vertical, 7)
		.glassEffect(.regular.tint(.black.opacity(0.5)), in: shape)
		.accessibilityElement(children: .combine)
		// Status transitions only; the score republishes ~10x a second.
		.onChange(of: readout.status) { oldStatus, newStatus in
			if oldStatus != newStatus { AccessibilityNotification.Announcement(newStatus).post() }
		}
	}

	/// How close the face is to a match: one bar with a mark where recognition starts,
	/// instead of two raw numbers side by side.
	private var matchMeter: some View {
		VStack(alignment: .leading, spacing: 9) {
			HStack {
				Text(tr("Face match", "面容匹配")).font(Typography.row)
				Spacer()
				Text(isRecognised ? tr("Recognised", "已识别") : tr("Below the line", "低于阈值"))
					.font(.system(size: 13, weight: .medium))
					.foregroundStyle(isRecognised ? Self.recognisedText : Theme.secondaryLabel)
			}
			GeometryReader { geometry in
				let width = geometry.size.width
				let fill = CGFloat(min(max(readout.score, 0), 1))
				let mark = CGFloat(min(max(readout.threshold, 0), 1))
				ZStack(alignment: .leading) {
					Capsule().fill(Color.primary.opacity(0.08))
					Capsule().fill(isRecognised ? Theme.faceID : Color.primary.opacity(0.35))
						.frame(width: max(8, width * fill))
						.animation(reducedMotion || previewReduceMotion ? nil : .smooth(duration: 0.2), value: fill)
					Capsule().fill(Color.primary.opacity(0.7)).frame(width: 2, height: 14)
						.offset(x: width * mark - 1)
				}
			}
			.frame(height: 8)
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(tr("Face match", "面容匹配"))
		.accessibilityValue(String(format: tr("%.2f, recognition starts at %.2f", "%.2f，识别阈值为 %.2f"), readout.score, readout.threshold))
	}

	private var summaryRows: [(String, String)] {
		[
			(tr("Match score", "匹配分数"), String(format: "%.3f", readout.score)),
			(tr("Threshold", "阈值"), String(format: "%.2f", readout.threshold)),
			(tr("Yaw (raw)", "偏航角（原始）"), readout.yaw.map { String(format: "%+.2f rad", $0) } ?? "—"),
			(tr("Pitch (raw)", "俯仰角（原始）"), readout.pitch.map { String(format: "%+.2f rad", $0) } ?? "—")
		]
	}
}

/// The face the notch draws, acting out the movement asked for, and folding into the tick
/// once it is done: the same mark as the lock screen, so practising here looks like it.
struct PracticeMark: View {
	let motion: GazeFaceMotion
	var tint: Color = Preferences.shared.unlockAnimationColour.glyphTint

	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var playback: GazeCompanionPlayback?
	@State private var completedAt: Double?

	private var colour: Preferences.UnlockAnimationColour { Preferences.shared.unlockAnimationColour }
	/// Drawn under Reduce Motion, or in a build without the clips.
	private var playsClip: Bool { !reduceMotion && NativeUnlockAssets.Clip.success.url(colour: colour) != nil }

	var body: some View {
		ZStack {
			if completedAt != nil, playsClip {
				// The tick is Apple's own clip, the one the lock screen, App Lock and the tour
				// play, so a pass here looks exactly like an unlock. The clip view carries the
				// same overscale as the lock screen's drawn mark; this mark has none.
				NativeUnlockAnimation(clip: .success, colour: colour, phase: .success)
					.scaleEffect(1 / 1.30)
					.transition(.opacity)
			} else {
				TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { context in
					let now = context.date.timeIntervalSinceReferenceDate
					let done = completedAt.map { max(0, now - $0) }
					NativeGlyph(
						face: playback?.pose(at: now, reducedMotion: reduceMotion).face ?? GazeFacePose(),
						tint: tint,
						morph: done.map { reduceMotion ? 1 : min(1, $0 / 0.34) } ?? 0,
						tick: done.map { reduceMotion ? 1 : min(1, max(0, ($0 - 0.26) / 0.3)) } ?? 0)
						.compositingGroup()
				}
				.transition(.opacity)
			}
		}
		.animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: completedAt != nil)
		.task(id: motion) {
			let now = Date.timeIntervalSinceReferenceDate
			completedAt = motion == .accepted ? now : nil
			if playback != nil { playback?.retarget(to: motion, at: now) }
			else { playback = GazeCompanionPlayback(motion: motion, at: now, presentation: .notch) }
		}
	}
}
