import AppKit
import SwiftUI

/// The opening screen of first-run setup: a six-page introduction.
///
/// This is the embedded slideshow view, not a window controller,
/// so Gaze keeps its existing window lifecycle — the flow owns the window, the
/// slideshow only owns its pages. It deliberately does nothing else: no cameras are
/// started, no permissions are requested, no passwords are stored, and nothing here
/// can enable unlocking. That all happens on the later steps.
///
/// The six steps, in order: the hook (with the on-device statement), face data never
/// leaving this Mac, how unlock works, locking apps to your face, and a get-started
/// page stating automatic unlocking stays off unless turned on. Detailed movement
/// guidance lives in a separate TourKit guide.
///
/// The copy states what Gaze is not: a regular camera, not Apple Face ID's depth
/// sensing; automatic unlocking stays optional and password-backed.
struct GazeWelcomeTour: View {
	var onContinue: () -> Void
	var onClose: () -> Void
	var initialPageIndex: Int = 0
	/// Gaze showing itself first, the first time setup opens: over the whole window, then
	/// settling into the first page's picture.
	@State private var introStage: IntroStage = GazeIntro.isDue ? .playing : .done
	private enum IntroStage { case playing, fading, done }
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private func settleIntro() {
		guard introStage == .playing else { return }
		guard !reduceMotion else { introStage = .done; return }
		// The intro has already put the icon and its name where the welcome page has them, so
		// only its ground goes, onto the window's glass, as the words come up under them.
		withAnimation(.smooth(duration: 0.6)) { introStage = .fading }
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { introStage = .done }
	}

	/// After the first visit the icon's mark wears the unlock animation's colour, if it isn't
	/// Gaze's own blue: the walkthrough opened again from Settings is the owner's by then.
	private var markColour: Color? {
		let colour = Preferences.shared.unlockAnimationColour
		return SetupRequest.isDeliberateOpen && colour != .blue ? colour.glyphTint : nil
	}

	private var introOverlay: AnyView? {
		guard introStage != .done, initialPageIndex == 0 else { return nil }
		return AnyView(GazeIntro(markColour: markColour) { settleIntro() }
			.opacity(introStage == .fading ? 0 : 1)
			.contentShape(Rectangle())
			.onTapGesture { settleIntro() })
	}

	/// The customise page's controls, handed over by the app at launch.
	@MainActor static var customiseScene: (() -> any View)?

	private static var pages: [TourPage] {
		[
			// Where the intro lands: its icon and name, and a way in.
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("Welcome to Gaze.", "欢迎使用 Gaze")),
				description: LocalizedStringKey(tr("Face unlock, made for your Mac. Here’s a quick look at how it works.",
					"为你的 Mac 打造的面容解锁。先快速了解它如何工作。"))
			),
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("Unlock with a look.", "看一眼就解锁。")),
				description: LocalizedStringKey(tr("Look at your Mac at the lock screen and it opens. Your face never leaves this Mac.",
					"在锁屏界面看一眼，Mac 就会打开。你的面容数据绝不会离开这台 Mac。"))
			),
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("A photo won’t pass.", "照片骗不过它。")),
				description: LocalizedStringKey(tr("Gaze can ask you to turn or nod, so a picture of you can’t open your Mac.",
					"Gaze 会请你转头或点头，所以你的照片打不开你的 Mac。"))
			),
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("Approve with a look.", "看一眼就批准。")),
				description: LocalizedStringKey(tr("Admin password prompts, and sudo in Terminal, can take your face instead of your password.",
					"管理员密码提示和终端里的 sudo，都可以用你的面容代替密码。"))
			),
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("Passwords, filled for you.", "密码，自动填好。")),
				description: LocalizedStringKey(tr("Your saved logins fill in Chrome and other browsers after a quick look.",
					"看一眼确认后，你保存的登录信息会在 Chrome 等浏览器中自动填写。"))
			),
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("Lock your apps.", "锁定你的应用。")),
				description: LocalizedStringKey(tr("Choose apps that open only for your face. Everyone else needs your password.",
					"选择只为你的面容打开的应用。其他人都需要输入密码。"))
			),
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("Locks when you leave.", "离开时自动锁定。")),
				description: LocalizedStringKey(tr("Walk away and your Mac locks behind you. Come back, look, and you’re in.",
					"你一离开，Mac 就会锁上。回来看一眼，就能继续。"))
			),
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("Only where you trust.", "只在你信任的地方。")),
				description: LocalizedStringKey(tr("Gaze can unlock only at home, at work, or on Wi-Fi you trust. Everywhere else, your password.",
					"Gaze 可以只在家里、公司或你信任的 Wi-Fi 上解锁。在其他地方，用密码。"))
			),
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("Make it yours.", "让它成为你的。")),
				description: LocalizedStringKey(tr("Pick Gaze's colour. The window, the icon and the unlock animation take it. You can change this later in Appearance.",
					"选择 Gaze 的颜色。窗口、图标和解锁动画都会使用它。之后可以在“外观”中更改。"))
			),
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("Welcome, \(MacAccount.firstName).", "欢迎，\(MacAccount.firstName)")),
				description: LocalizedStringKey(tr("Next, Gaze learns your face. It takes about a minute, and you can stop at any point.",
					"接下来，Gaze 会认识你的脸。大约需要一分钟，你可以随时停下。"))
			),
		]
	}

	var body: some View {
		GazeTourCard(
			pages: Self.pages,
			initialPageIndex: initialPageIndex,
			continueButtonTitle: LocalizedStringKey(tr("Next", "下一步")),
			finishButtonTitle: LocalizedStringKey(tr("Start setup", "开始设置")),
			onFinish: onContinue,
			onClose: onClose,
			pageMedia: { index in
				switch index {
				case 0: AnyView(WelcomeMark(markColour: markColour))
				case 1...7: AnyView(TourMacStage(page: index))
				// Make it yours: handed over by the app, so the walkthrough doesn't pull Settings in.
				case 8: Self.customiseScene.map { AnyView($0()) }
				case 9: AnyView(TourMacStage(page: 8))
				default: nil
				}
			},
			holdsPage: introStage == .playing && initialPageIndex == 0,
			intro: introOverlay,
			cardless: { $0 == 0 },
			// One Mac for every page after the welcome.
			sceneKey: { $0 == 0 ? 0 : $0 == 8 ? 2 : 1 }
		)
	}
}
