import AppKit

/// Draws Gaze's Dock tile while Gaze itself is not running.
///
/// The Dock loads this plug-in in its own process. This lets the tile keep the chosen
/// green or blue icon after Gaze quits, and lets it follow light and dark mode without
/// Gaze running.
@objc(GazeDockTilePlugin)
final class GazeDockTilePlugin: NSObject, NSDockTilePlugIn {

	private static let defaultsSuite = "com.gazeunlock.Gaze"
	private static let iconChangedNotification = Notification.Name("com.gazeunlock.Gaze.appIconChanged")
	private static let themeChangedNotification = Notification.Name("AppleInterfaceThemeChangedNotification")

	private var dockTile: NSDockTile?
	private var observers: [NSObjectProtocol] = []
	private var appearanceObservation: NSKeyValueObservation?
	private var lastKey: String?

	/// The app's Resources folder, found from this plugin's path inside the app bundle.
	private let resources: URL? = {
		let pluginURL = Bundle(for: GazeDockTilePlugin.self).bundleURL
		let appURL = pluginURL
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
		return appURL.appendingPathComponent("Contents/Resources")
	}()

	func setDockTile(_ dockTile: NSDockTile?) {
		let center = DistributedNotificationCenter.default()
		for observer in observers { center.removeObserver(observer) }
		observers.removeAll()
		appearanceObservation?.invalidate()
		appearanceObservation = nil
		self.dockTile = dockTile
		lastKey = nil
		guard dockTile != nil else { return }

		for name in [Self.themeChangedNotification, Self.iconChangedNotification] {
			let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
				self?.update()
			}
			observers.append(observer)
		}
		appearanceObservation = NSApp?.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
			DispatchQueue.main.async { self?.update() }
		}
		update()
	}

	private func isDarkAppearance() -> Bool {
		if let app = NSApp {
			return app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
		}
		return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
	}

	private func update() {
		guard let dockTile else { return }
		let defaults = UserDefaults(suiteName: Self.defaultsSuite)
		defaults?.synchronize()

		let nativeAnimation: Bool
		if let stored = defaults?.object(forKey: "nativeUnlockAnimation") as? Bool {
			nativeAnimation = stored
		} else {
			nativeAnimation = true
		}

		let dark = isDarkAppearance()
		let key: String
		if nativeAnimation {
			let colour = defaults?.string(forKey: "unlockAnimationColour") == "green" ? "green" : "blue"
			key = "app-icon-\(colour)\(dark ? "-dark" : "")"
		} else {
			key = "app-icon-stock\(dark ? "-dark" : "")"
		}

		guard lastKey != key else { return }
		lastKey = key

		guard let resources,
			let image = NSImage(contentsOf: resources.appendingPathComponent("Art/\(key).png")) else {
			// No content view: the Dock draws the signed bundle icon, which already
			// carries the light and dark appearances.
			dockTile.contentView = nil
			dockTile.display()
			return
		}

		let view = NSImageView(frame: NSRect(origin: .zero, size: dockTile.size))
		view.image = image
		view.imageScaling = .scaleProportionallyUpOrDown
		view.imageAlignment = .alignCenter
		dockTile.contentView = view
		dockTile.display()
	}

	func dockMenu() -> NSMenu? {
		return nil
	}
}
