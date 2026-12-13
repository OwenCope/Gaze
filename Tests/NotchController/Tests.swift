import AppKit
import SwiftUI

@main struct NotchControllerTests {
	@MainActor static func main() {
		_ = NSApplication.shared
		let controller = NotchCapsuleController(usesLockScreenSpace: false)
		let prefs = Preferences.shared
		controller.show()
		guard let panel = NSApp.windows.first(where: { $0 is NSPanel }) else {
			fatalError("Expected a real capsule panel")
		}
		let initial = panel.frame
		prefs.notchHeightAdjust = 20
		controller.show()
		precondition(panel.frame.height == initial.height + 20,
			"Re-showing a mounted panel must apply height changes even when caption room is unchanged")
		precondition(panel.contentView?.fittingSize.height == panel.frame.height, "Capsule root follows height changes")
		precondition(panel.frame.maxY == initial.maxY, "Panel stays attached to the screen top")
		prefs.notchWidthAdjust = 40
		controller.show()
		precondition(panel.frame.width == initial.width + 40, "Mounted panel must apply width changes")
		precondition(panel.frame.midX == initial.midX, "Panel stays centred")
		precondition(panel.contentView?.fittingSize.width == panel.frame.width, "Capsule root follows width changes")
		prefs.panelShape = .island
		controller.show()
		prefs.panelShape = .dynamicIsland
		controller.show()
		precondition(panel.frame.width >= 380, "Dynamic Island must reserve its 340pt body and margins")
		precondition(panel.contentView?.frame.size == panel.frame.size, "Hosting view follows window size")
		// After waking, the display can report new geometry while the panel is up and no
		// further show() arrives (#112). A screen-parameters change alone must re-fit it.
		prefs.panelShape = .attached
		controller.show()
		let beforeScreenChange = panel.frame
		prefs.notchHeightAdjust = 30
		NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
		precondition(panel.frame.height == beforeScreenChange.height + 10,
			"A screen change re-fits the mounted panel without another show()")
		precondition(panel.frame.maxY == beforeScreenChange.maxY, "Re-fitted panel stays attached to the screen top")
		precondition(panel.contentView?.frame.size == panel.frame.size, "Hosting view follows the re-fit")
		print("PASS: mounted capsule height, width, shape changes, screen changes and top-centre alignment")
	}
}
