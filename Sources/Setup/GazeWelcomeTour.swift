import AppKit
import SwiftUI

/// The opening screen of first-run setup: a five-page introduction.
///
/// This is the embedded slideshow view, not a window controller,
/// so Gaze keeps its existing window lifecycle — the flow owns the window, the
/// slideshow only owns its pages. It deliberately does nothing else: no cameras are
/// started, no permissions are requested, no passwords are stored, and nothing here
/// can enable unlocking. That all happens on the later steps.
///
/// The five steps, in order: hook (with the on-device statement), face data never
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

	private static var pages: [TourPage] {
		[
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("Unlock with a look", "看一眼就解锁")),
				description: LocalizedStringKey(tr("Use your Mac’s camera to recognize your face at the lock screen. Face data never leaves this Mac.",
					"在锁屏界面用 Mac 的摄像头识别你的脸。人脸数据绝不会离开这台 Mac。"))
			),
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("Stays on your Mac", "只留在这台 Mac 上")),
				description: LocalizedStringKey(tr("Face templates stay encrypted on this Mac. It uses a regular camera, not depth sensing.",
					"人脸模板会加密保存在这台 Mac 上。它使用普通摄像头，而不是深度感应。"))
			),
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("How unlock works", "解锁是怎么进行的")),
				description: LocalizedStringKey(tr("Look at the camera and follow the movements. Gaze enters your saved login password after checking.",
					"看着摄像头并跟着做动作。验证通过后，Gaze 会输入你已保存的登录密码。"))
			),
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("Lock your apps", "锁定你的应用")),
				description: LocalizedStringKey(tr("Choose apps that open only for your face. Everyone else needs your password.",
					"选择只有你的脸才能打开的应用。其他人需要使用你的密码。"))
			),
			TourPage(
				imageName: "Art/tour-backdrop.png",
				imageBundle: .main,
				title: LocalizedStringKey(tr("Unlocking stays your choice", "解不解锁由你决定")),
				description: LocalizedStringKey(tr("It uses your saved Mac password. Automatic unlocking stays off unless you turn it on.",
					"它使用你已保存的 Mac 密码。除非你主动开启，自动解锁会保持关闭。"))
			),
		]
	}

	var body: some View {
		TourSlideshowView(
			pages: Self.pages,
			width: GazeTourSizing.panelWidth,
			initialPageIndex: initialPageIndex,
			continueButtonTitle: LocalizedStringKey(tr("Next", "下一步")),
			finishButtonTitle: LocalizedStringKey(tr("Start setup", "开始设置")),
			onFinish: onContinue,
			onClose: onClose,
			// Every page plays live on Pro Black: the companion, privacy, unlock, app lock and choice.
			pageMedia: { index in
				switch index {
				case 0: AnyView(GazeTourMovementPage())
				case 1: AnyView(GazeTourPrivacyDemo())
				case 2: AnyView(GazeTourUnlockDemo())
				case 3: AnyView(GazeTourAppLockDemo())
				case 4: AnyView(GazeTourChoiceDemo())
				default: nil
				}
			}
		)
		.frame(width: GazeTourSizing.panelWidth, height: GazeTourSizing.panelHeight)
	}
}
