import AppKit
import Observation

/// Which Mac Gaze's pictures show, and on which screen: the real ones, unless the Gaze Device
/// Preview tool (Tools/DevicePreview) says otherwise.
///
/// Pictures only. The lids in About, the walkthrough and the Appearance preview read this;
/// nothing that unlocks, scans or decides anything does. The tool writes two keys into Gaze's
/// preferences and posts a notification, and every open picture redraws at once.
@MainActor @Observable
final class DevicePreview {
	static let shared = DevicePreview()

	/// Posted by the tool after it changes either key.
	static let changed = Notification.Name("com.gazeunlock.Gaze.devicePreviewChanged")
	static let modelKey = "previewMacModel"
	static let screenKey = "previewScreen"

	enum Screen: String { case auto, builtIn, external }

	/// The Mac to show, as the tool names it ("air:midnight", "air-2020", "pro:space-black",
	/// "proled:silver", "pro-13", "neo:citrus"); nil is this Mac.
	private(set) var model: String?
	/// This Mac's own screen, a second monitor, or whichever one Gaze's window is on.
	private(set) var screen: Screen = .auto

	private init() {
		read()
		DistributedNotificationCenter.default().addObserver(forName: Self.changed, object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { DevicePreview.shared.read() }
		}
	}

	func read() {
		CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
		let defaults = UserDefaults.standard
		model = defaults.string(forKey: Self.modelKey).flatMap { $0.isEmpty ? nil : $0 }
		screen = defaults.string(forKey: Self.screenKey).flatMap(Screen.init(rawValue:)) ?? .auto
	}

	/// Whether the pictures should show a second monitor (the Studio Display) rather than a Mac:
	/// when the tool says so, or, left to itself, when Gaze's window is on a screen that isn't
	/// the Mac's own.
	var showsExternalScreen: Bool {
		switch screen {
		case .external: return true
		case .builtIn: return false
		case .auto:
			guard let main = NSScreen.main,
				let number = main.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
			else { return false }
			return CGDisplayIsBuiltin(number) == 0
		}
	}
}
