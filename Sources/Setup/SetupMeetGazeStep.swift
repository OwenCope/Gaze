import SwiftUI

enum GazeExpressionLesson: String, CaseIterable, Identifiable {
	case waiting, scanning, turnLeft, turnRight, nod, blink, openMouth, followLight, success, retry
	var id: String { rawValue }
	var title: String {
		switch self {
		case .waiting: tr("Ready when you are", "随时可以开始")
		case .scanning: tr("Looking for you", "正在寻找你")
		case .turnLeft: tr("Turn left", "向左转头")
		case .turnRight: tr("Turn right", "向右转头")
		case .nod: tr("Nod", "点头")
		case .blink: tr("Blink", "眨眼")
		case .openMouth: tr("Open mouth", "张嘴")
		case .followLight: tr("Follow the light", "跟随光点")
		case .success: tr("Verified", "验证通过")
		case .retry: tr("Not verified", "验证未通过")
		}
	}
	func explanation(movementCount: Int = 2) -> String {
		let movement = movementCount == 1
			? tr("one short movement", "一个短动作")
			: tr("two short movements", "两个短动作")
		switch self {
		case .waiting: return tr("Gaze is ready. Its eyes may wander. You don’t need to follow them.",
			"Gaze 准备好了。它的目光可能会到处看，你不用跟着它。")
		case .scanning: return tr("Look toward the camera and hold still. Before unlocking, Gaze asks for \(movement). Follow along, then return to your starting position.",
			"看向摄像头，保持不动。解锁前，Gaze 会要求做\(movement)。跟着做，然后回到起始姿势。")
		case .turnLeft: return tr("Make a small turn toward your own left, then return to your starting position.",
			"向你的左侧稍微转一点头，然后回到起始姿势。")
		case .turnRight: return tr("Make a small turn toward your own right, then return to your starting position.",
			"向你的右侧稍微转一点头，然后回到起始姿势。")
		case .nod: return tr("Lower your chin a little, then return to your starting position. You don’t need to look up.",
			"稍微收一点下巴，然后回到起始姿势。不用抬头。")
		case .blink: return tr("Close both eyes briefly, then open them. Gaze only blinks when it’s asking you to.",
			"轻轻闭上双眼再睁开。只有在提示你眨眼时，Gaze 才会眨眼。")
		case .openMouth: return tr("Open your mouth briefly, then relax. Keep your face toward the camera.",
			"稍微张开嘴再放松，脸保持朝向摄像头。")
		case .followLight: return tr("A light glides out from the middle of the screen. Follow it with your eyes and keep your head still.",
			"一个光点会从屏幕中央滑出。用眼睛跟随它，头部保持不动。")
		case .success: return tr("Gaze recognised you. The smile means your face check passed. There’s no movement to copy.",
			"Gaze 认出了你。微笑表示人脸检查已通过，不用再跟着做动作。")
		case .retry: return tr("Gaze couldn’t confirm it’s you. Use your password or Touch ID, if available.",
			"Gaze 无法确认是你。你可以使用密码或 Touch ID（如果可用）。")
		}
	}
	var motion: GazeFaceMotion {
		switch self {
		case .waiting: .resting
		case .scanning: .scanning
		case .turnLeft: .turnLeft
		case .turnRight: .turnRight
		case .nod: .nod
		case .blink: .blink
		case .openMouth: .openMouth
		case .followLight: .resting
		case .success: .accepted
		case .retry: .rejected
		}
	}
	var category: String {
		switch self {
		case .waiting, .scanning: tr("Just look at the camera", "看着摄像头即可")
		case .success, .retry: tr("Your result", "你的结果")
		default: tr("When asked, follow along", "提示时跟着做")
		}
	}
	var index: Int { Self.allCases.firstIndex(of: self)! }
	var previous: Self? { index > 0 ? Self.allCases[index - 1] : nil }
	var next: Self? { index + 1 < Self.allCases.count ? Self.allCases[index + 1] : nil }
}

struct GazeExpressionGuide: View {
	var compact = false
	var movementCount: Int
	@State private var lesson = GazeExpressionLesson.waiting
	@State private var paused = false
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.notchReduceMotion) private var previewReduceMotion

	init(compact: Bool = false, lesson: GazeExpressionLesson = .waiting, movementCount: Int = 2) {
		self.compact = compact
		self.movementCount = movementCount
		_lesson = State(initialValue: lesson)
	}

	var body: some View {
		VStack(spacing: compact ? 16 : 24) {
			HStack(alignment: .center) {
				Text(lesson.category)
					.font(.system(size: 12, weight: .medium))
					.foregroundStyle(.secondary)
				Spacer()
				lessonMenu
			}
			HStack(spacing: compact ? 20 : 28) {
				// The Face ID mark the notch draws, on its black tile, acting out each lesson:
				// the same face people will meet at the lock screen, not a second character.
				TourTile(side: compact ? 132 : 180) {
					UnlockMark(motion: lesson.motion, paused: paused)
						.frame(width: (compact ? 132 : 180) * 0.56, height: (compact ? 132 : 180) * 0.56)
				}
				VStack(alignment: .leading, spacing: 10) {
					Text(lesson.title)
						.font(.system(size: compact ? 20 : 23, weight: .semibold))
						.accessibilityAddTraits(.isHeader)
					Text(lesson.explanation(movementCount: movementCount))
						.font(.system(size: compact ? 13 : 14))
						.foregroundStyle(.secondary)
						.lineSpacing(3)
						.fixedSize(horizontal: false, vertical: true)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			.frame(height: compact ? 154 : 180)
			HStack(spacing: 12) {
				Button { if let previous = lesson.previous { select(previous) } } label: {
					Label(tr("Previous", "上一个"), systemImage: "chevron.left")
						.frame(minWidth: compact ? 75 : 88)
				}
				.disabled(lesson.previous == nil)
				.help(lesson.previous.map {
					tr("Previous expression: \($0.title)", "上一个表情：\($0.title)")
				} ?? tr("First expression", "这已经是第一个表情"))
				Button { paused.toggle() } label: {
					Label(paused ? tr("Play", "播放") : tr("Pause", "暂停"),
						systemImage: paused ? "play.fill" : "pause.fill")
						.frame(minWidth: compact ? 56 : 64)
				}
				.disabled(reduceMotion || previewReduceMotion)
				.help(paused ? tr("Resume this animation", "继续播放这个动画")
					: tr("Pause this animation", "暂停这个动画"))
				Button {
					select(lesson.next ?? .waiting)
				} label: {
					HStack(spacing: 8) {
						Text(lesson.next == nil ? tr("Again", "再来一次") : tr("Next", "下一个"))
						Image(systemName: lesson.next == nil ? "arrow.counterclockwise" : "chevron.right")
					}
					.frame(minWidth: compact ? 75 : 88)
				}
				.help(lesson.next.map {
					tr("Next expression: \($0.title)", "下一个表情：\($0.title)")
				} ?? tr("Watch from the beginning", "从头开始观看"))
			}
			.buttonStyle(.glass)
			.buttonBorderShape(.capsule)
			.controlSize(.large)
			HStack(spacing: 6) {
				Text(reduceMotion || previewReduceMotion
					? tr("Reduce Motion is on · Camera off", "已开启“减弱动态效果” · 摄像头关闭")
					: tr("Just a demonstration · Camera off", "仅为演示 · 摄像头关闭"))
					.font(.caption).foregroundStyle(.secondary)
				InfoButton(title: tr("A preview, not a face check", "这是预览，不是人脸验证")) {
					Text(tr("Your camera stays off here. During a real check, only copy the movement Gaze asks for, not its idle glances or the nod after a smile.",
						"这里不会开启摄像头。真正验证时，只需模仿 Gaze 要求的动作，不用学它随意的目光，也不用学微笑后的点头。"))
					Text(tr("These use Gaze’s real animations. Results repeat at a gentler pace here so you can learn them. macOS still handles unlocking; a preview never unlocks anything.",
						"这些是 Gaze 的真实动画。这里的表情会以更慢的节奏循环，方便你熟悉。解锁仍由 macOS 处理；预览不会解锁任何东西。"))
				}
			}
		}
		.frame(maxWidth: 480)
	}

	/// The same clear glass menu as every other dropdown, its three kinds split by hairlines:
	/// waiting, the movement prompts, the results.
	private var lessonMenu: some View {
		GlassMenuButton(title: tr("Choose an expression", "选择表情"), value: lesson.title) {
			let groups: [[GazeExpressionLesson]] = [[.waiting, .scanning],
				[.turnLeft, .turnRight, .nod, .blink, .openMouth, .followLight], [.success, .retry]]
			return groups.enumerated().flatMap { group, items in
				items.enumerated().map { index, item in
					GlassMenuItem(id: item.index, title: item.title, isChosen: item == lesson,
						startsGroup: group > 0 && index == 0) { select(item) }
				}
			}
		} label: {
			Text(tr("\(lesson.index + 1) of \(GazeExpressionLesson.allCases.count)",
				"第 \(lesson.index + 1) 个，共 \(GazeExpressionLesson.allCases.count) 个"))
				.font(.system(size: 12, weight: .medium)).monospacedDigit()
				.padding(.horizontal, 6)
		}
		.buttonStyle(.glass)
		.buttonBorderShape(.capsule)
		.controlSize(.large)
		.accessibilityLabel(tr("Choose an expression, \(lesson.index + 1) of \(GazeExpressionLesson.allCases.count)",
			"选择表情，第 \(lesson.index + 1) 个，共 \(GazeExpressionLesson.allCases.count) 个"))
		.help(tr("See all expressions", "查看所有表情"))
		.fixedSize()
	}

	@ViewBuilder private func choices(_ items: [GazeExpressionLesson]) -> some View {
		ForEach(items) { item in
			Button { select(item) } label: {
				if item == lesson { Label(item.title, systemImage: "checkmark") }
				else { Text(item.title) }
			}
		}
	}

	private func select(_ item: GazeExpressionLesson) {
		lesson = item
		paused = false
	}
}

struct SetupMeetGazeStep: View {
	var position: SetupPosition?
	var onContinue: () -> Void
	var onBack: (() -> Void)?
	var onClose: (() -> Void)? = nil
	var movementCount = 2

	private var page: TourPage {
		TourPage(
			imageName: "Art/tour-backdrop.png",
			imageBundle: .main,
			title: LocalizedStringKey(tr("Meet Gaze", "认识 Gaze")),
			description: LocalizedStringKey(message)
		)
	}

	private var message: String {
		guard movementCount != 0 else {
			return tr("Movements are off in Settings, but here is what one looks like. When it turns back, return your head to where you started.",
				"设置中已关闭动作提示，但这里可以看看动作是什么样。它转回来之后，把头回到原来的位置。")
		}
		let movement = movementCount == 1
			? tr("one small movement", "一个小动作")
			: tr("two small movements", "两个小动作")
		return tr("Gaze asks for \(movement). When it turns back, return your head to where you started.",
			"Gaze 会要求做\(movement)。它转回来之后，把头回到原来的位置。")
	}

	var body: some View {
		GazeTourCard(
			pages: [page],
			continueButtonTitle: LocalizedStringKey(tr("Continue Setup", "继续设置")),
			finishButtonTitle: LocalizedStringKey(tr("Continue Setup", "继续设置")),
			onFinish: onContinue,
			onClose: onClose,
			sceneHeight: 400,
			pageMedia: { _ in AnyView(lessonMedia.padding(.horizontal, 48)) },
			footer: position.map { AnyView(SetupProgress(position: $0)) },
			onBack: onBack
		)
	}

	private var lessonMedia: some View {
		// The guide's natural height (~350pt non-compact) exceeds the 324pt left
		// after TourKit's media padding (36 top + 40 bottom of 400), so it is
		// scaled rather than reflowed: compact mode would shrink the lesson text
		// below setup's readable sizes, and scaleEffect keeps it interactive.
		GazeExpressionGuide(lesson: .scanning, movementCount: movementCount)
			.scaleEffect(0.85)
	}
}
