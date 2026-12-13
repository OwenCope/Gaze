import SwiftUI

/// What Gaze actually does, before it asks for anything.
///
/// A single tour scene: the notch panel plays look, move, unlocked on a loop,
/// with one line underneath saying the password and Touch ID still work.
struct SetupHowStep: View {
	var position: SetupPosition?
	var onContinue: () -> Void
	var onBack: (() -> Void)?
	var onClose: (() -> Void)? = nil
	var movementCount = 2

	private var message: String {
		if movementCount == 0 {
			return tr("Look at your Mac and it unlocks. Your password and Touch ID still work.",
				"看一眼 Mac 就会解锁。密码和 Touch ID 依然照常可用。")
		}
		let moves = movementCount == 2
			? tr("two small movements", "两个小动作")
			: tr("one small movement", "一个小动作")
		return tr("Look at your Mac, make \(moves), and it unlocks. Your password and Touch ID still work.",
			"看着 Mac，做\(moves)，就会解锁。密码和 Touch ID 依然照常可用。")
	}

	private var page: TourPage {
		TourPage(
			imageName: "Art/tour-backdrop.png",
			imageBundle: .main,
			title: LocalizedStringKey(tr("How Gaze unlocks your Mac", "Gaze 如何解锁你的 Mac")),
			description: LocalizedStringKey(message)
		)
	}

	var body: some View {
		TourSlideshowView(
			pages: [page],
			width: GazeTourSizing.panelWidth,
			continueButtonTitle: LocalizedStringKey(tr("Continue", "继续")),
			finishButtonTitle: LocalizedStringKey(tr("Continue", "继续")),
			onFinish: onContinue,
			onClose: onClose,
			pageMedia: { _ in AnyView(GazeTourUnlockDemo()) },
			footer: position.map { AnyView(SetupProgress(position: $0)) },
			onBack: onBack
		)
		.frame(width: GazeTourSizing.panelWidth, height: GazeTourSizing.panelHeight)
	}
}
