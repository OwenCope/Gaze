import AppKit
import SwiftUI

@main struct NotchControllerTests {
	@MainActor static func main() {
		_ = NSApplication.shared
		let controller = NotchCapsuleController(usesLockScreenSpace: false)
		let laptop = CGRect(x: 0, y: 0, width: 1470, height: 956)
		let notch = NotchMetrics.plausible(CGRect(x: 645.5, y: 924, width: 179, height: 32), in: laptop, isIsland: false)
		precondition(notch == .init(size: CGSize(width: 179, height: 32)), "A notch reads as a notch, on the screen's edge")
		let island = NotchMetrics.plausible(CGRect(x: 680, y: 922, width: 110, height: 26), in: laptop, isIsland: true)
		precondition(island == .init(size: CGSize(width: 110, height: 26), top: 8, isIsland: true), "An island keeps its gap from the edge")
		let second = laptop.offsetBy(dx: 1470, dy: 200)
		precondition(NotchMetrics.plausible(CGRect(x: 2150, y: 1122, width: 110, height: 26), in: second, isIsland: true)?.top == 8,
			"A screen that isn't the first measures the same")
		precondition(NotchMetrics.plausible(.zero, in: laptop, isIsland: true) == nil, "No answer is not a cutout")
		precondition(NotchMetrics.plausible(laptop, in: laptop, isIsland: false) == nil, "The whole screen is not a cutout")
		precondition(NotchMetrics.plausible(CGRect(x: 10, y: 924, width: 110, height: 26), in: laptop, isIsland: true) == nil,
			"Something in a corner is not the camera")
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
		precondition(panel.frame.width >= 380, "Dynamic Island must reserve its widest card, the flares and margins")
		precondition(panel.frame.width >= IslandMetrics.windowWidth, "The widest card fits with its flares")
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
