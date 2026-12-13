import SwiftUI

/// What setup could not finish, read at the moment the last screen is shown.
struct SetupUnfinished: Equatable {
	var needsPassword = false
	var needsAccessibility = false

	var isComplete: Bool { !needsPassword && !needsAccessibility }

	/// The one sentence that says what is still missing.
	///
	/// Both missing is one sentence rather than two bullets: they are skipped together
	/// by the same person pressing "later" twice, and a list of two makes it read like
	/// setup went badly when it went exactly as they asked.
	var summary: String {
		switch (needsPassword, needsAccessibility) {
		case (true, true):
			return tr("Gaze recognises you, but it can't unlock yet — it still needs your login password and Accessibility access. Both are in Settings whenever you want them.",
				"Gaze 已经能认出你，但还不能解锁：它还需要你的登录密码和辅助功能权限。想要时随时可以在设置里添加这两项。")
		case (true, false):
			return tr("Gaze recognises you, but it can't unlock yet — it still needs your login password. You can add it in Settings whenever you want.",
				"Gaze 已经能认出你，但还不能解锁：它还需要你的登录密码。想要时随时可以在设置里添加。")
		case (false, true):
			return tr("Gaze recognises you, but it can't type at the lock screen until you turn on Accessibility access. It's in Settings whenever you want it.",
				"Gaze 已经能认出你，但在你开启辅助功能权限之前，它还不能在锁屏界面替你输入。想要时随时可以在设置里开启。")
		case (false, false):
			return tr("Your face and unlock settings are saved.\nYour password and Touch ID remain available as usual.",
				"你的人脸和解锁设置已保存。\n密码和 Touch ID 依然照常可用。")
		}
	}
}

/// The last screen — which is not always a success, and not always a failure either.
///
/// Enrollment can end badly: the camera covered, the face never resolved, the
/// keychain refusing to save. A flow whose final screen is always a green tick
/// would claim success for those too, and the person would find out at the lock
/// screen. Same screen, both outcomes, and the failure says what actually went
/// wrong rather than "something went wrong".
///
/// There is a third outcome between them, and it used to be reported as the first:
/// the face saved, but the password or the Accessibility permission skipped. That
/// is a working enrolment attached to an app that cannot unlock anything, and
/// "You're all set" was a straightforwardly false thing to tell someone about it.
/// It gets the tick — nothing went wrong, they chose this — and a sentence naming
/// what is still outstanding.
///
/// No progress row. Like the welcome, this is an end rather than a step, and a
/// filled-to-the-last-dash indicator on a screen you have already arrived at is
/// telling you something you can see.
struct SetupDoneStep: View {

	/// Nil when enrollment succeeded.
	let failure: String?
	/// What is still missing. Ignored when `failure` is set: a flow that never got a
	/// face has bigger news than a missing password.
	var unfinished = SetupUnfinished()
	var isAddingFace = false
	var onDone: () -> Void
	var onRetry: () -> Void
	/// Opens Gaze Settings so a partial setup can be finished there. Nil where there
	/// is nothing to open (previews, tests): the screen stays a single button.
	/// Ignored on failure and add-face runs, which keep their existing buttons.
	var onOpenSettings: (() -> Void)? = nil
	/// Opens the recognition check without locking the Mac. Only shown after a
	/// complete first-run setup; nil keeps existing callers and previews unchanged.
	var onTestRecognition: (() -> Void)? = nil

	private var didFail: Bool { failure != nil }

	/// Whether the Done screen offers the secondary route into Settings.
	///
	/// Only a partial first-run setup: the face saved but the password or
	/// Accessibility skipped. Complete, failed and add-face runs keep their
	/// existing buttons, and a nil opener means a single Done button.
	static func showsFinishInSettings(failed: Bool, unfinished: SetupUnfinished, isAddingFace: Bool, canOpenSettings: Bool) -> Bool {
		canOpenSettings && !failed && !isAddingFace && !unfinished.isComplete
	}

	private var showsSettingsAction: Bool {
		Self.showsFinishInSettings(failed: didFail, unfinished: unfinished, isAddingFace: isAddingFace, canOpenSettings: onOpenSettings != nil)
	}

	private var showsRecognitionAction: Bool {
		!didFail && unfinished.isComplete && !isAddingFace && onTestRecognition != nil
	}

	static func title(failed: Bool, unfinished: SetupUnfinished, isAddingFace: Bool) -> String {
		if failed { return tr("Setup didn’t finish", "设置没有完成") }
		if isAddingFace { return tr("Face added", "已添加人脸") }
		return unfinished.isComplete
			? tr("Enjoy a little less typing.", "少打一点字吧。")
			: tr("Your face is saved", "人脸已保存")
	}

	private var message: String {
		if let failure { return failure }
		if isAddingFace {
			return tr("Your new face is saved.\nYour unlock settings haven’t changed.",
				"新的人脸已保存。\n解锁设置没有改变。")
		}
		return unfinished.summary
	}

	/// The single TourKit page for this outcome, with the existing title and
	/// message. The photo shows Settings; the text reports this setup's outcome.
	/// When the recognition test is offered, the page
	/// carries the same truthful camera-without-locking explanation the old
	/// detail row showed.
	private var page: TourPage {
		let description: String
		if showsRecognitionAction {
			description = message + "\n\n" + tr("Test Recognition uses the camera without locking or unlocking this Mac.",
				"“测试识别”只会使用摄像头，不会锁定或解锁这台 Mac。")
		} else {
			description = message
		}
		return TourPage(
			imageName: "Art/tour-backdrop.png",
			imageBundle: .main,
			title: LocalizedStringKey(Self.title(failed: didFail, unfinished: unfinished, isAddingFace: isAddingFace)),
			description: LocalizedStringKey(description)
		)
	}

	/// The primary button title for this outcome.
	///
	/// Failure retries; a partial setup finishes in Settings; a complete
	/// first-run setup with a recognition opener offers the test; everything
	/// else just closes.
	private var primaryTitle: String {
		if didFail { return tr("Try Again", "重试") }
		if showsSettingsAction { return tr("Finish in Settings", "在设置中完成") }
		if showsRecognitionAction { return tr("Test Recognition", "测试识别") }
		return tr("Done", "完成")
	}

	/// The primary action for this outcome, matching `primaryTitle`.
	///
	/// TourKit's built-in close control always invokes `onDone`, so the
	/// recognition test stays optional: closing never tests, it just closes.
	private var primaryAction: () -> Void {
		if didFail { return onRetry }
		if showsSettingsAction { return { onOpenSettings?() } }
		if showsRecognitionAction, let onTestRecognition { return onTestRecognition }
		return onDone
	}

	var body: some View {
		TourSlideshowView(
			pages: [page],
			width: GazeTourSizing.panelWidth,
			continueButtonTitle: "\(primaryTitle)",
			finishButtonTitle: "\(primaryTitle)",
			onFinish: primaryAction,
			onClose: onDone,
			pageMedia: { _ in AnyView(SetupDoneArt(failed: didFail)) },
			primaryHoverSymbol: showsSettingsAction && !didFail ? "gearshape.fill" : nil
		)
		.frame(width: GazeTourSizing.panelWidth, height: GazeTourSizing.panelHeight)
	}
}

/// The companion on Pro Black, reacting to how setup went: a happy nod on success, a small
/// shake on failure. Nothing else; the face is the message.
private struct SetupDoneArt: View {
	let failed: Bool
	var body: some View {
		ZStack {
			RadialGradient(colors: [.black.opacity(0.7), .clear], center: .center, startRadius: 60, endRadius: 170)
				.frame(width: 340, height: 340)
			GazeLessonAnimation(motion: failed ? .rejected : .accepted, paused: false, material: .ink)
				.frame(width: 170, height: 170)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.accessibilityHidden(true)
	}
}
