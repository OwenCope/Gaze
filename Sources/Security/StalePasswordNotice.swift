import AppKit

enum StalePasswordNotice {
	case mismatch, checkRequired

	@MainActor func present(on desktop: AutofillConsoleSession) -> Bool {
		guard AutofillConsoleSession.current() == desktop else { return false }
		guard PasswordVault.requiresUnlockCheck, PasswordReplaySafety.isEnabled,
			Preferences.shared.unlockBackend == .keystroke else { return true }
		let alert = NSAlert()
		alert.messageText = String(localized: "Gaze automatic unlock is paused")
		switch self {
		case .mismatch:
			alert.informativeText = String(localized: "The saved password no longer matches. Choose Change to enter your current Mac password.")
		case .checkRequired:
			alert.informativeText = String(localized: "macOS did not confirm the unlock, and Gaze could not check the saved password. Choose Check Unlock in Gaze Settings.")
		}
		alert.addButton(withTitle: String(localized: "Open Settings"))
		alert.addButton(withTitle: String(localized: "Later"))
		NSApp.activate()
		if alert.runModal() == .alertFirstButtonReturn, AutofillConsoleSession.current() == desktop {
			SettingsNavigator.shared.openUnlock()
		}
		return true
	}
}
