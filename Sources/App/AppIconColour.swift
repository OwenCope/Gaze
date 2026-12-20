import AppKit
import CoreImage

/// The Dock icon follows the unlock animation's colour: Gaze's real icon with its orange mark
/// turned to Blue, Green or Gaze's colour, its tile and glass untouched (the tile is neutral,
/// so turning the hue moves only the mark).
///
/// In Finder too, as a custom icon on the app (the way Finder's Get Info sets one): Finder
/// information on the bundle, outside its signed contents, so the signature checks Gaze's
/// plug-ins make still pass. The icon file itself is never touched. A colour close to the
/// mark's own puts the bundle's icon back, in the Dock and in Finder.
///
/// Only in the Mac's default icon style, in Light. A turned icon is a finished picture, and the
/// Dock can't restyle a picture: under Tinted, Clear or Dark icons it stayed full colour among
/// all the styled ones. In those styles the bundle's icon goes back, for macOS to style.
@MainActor enum AppIconColour {
	private static var applied: String?

	static func start() {
		apply()
		NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { apply() }
		}
		// Light and Dark switching, and coming back to Gaze. Changing the icon style in System
		// Settings tells no one, so it is also read again every few seconds: one string.
		DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
			object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { apply() }
		}
		NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { apply() }
		}
		Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in
			MainActor.assumeIsolated { apply() }
		}
	}

	/// Puts the turned icon on the app in Finder, or takes it off again. Only where the app can be
	/// written to: run from the disk image or a read-only place, Finder keeps the bundle's icon.
	private static func setFinderIcon(_ icon: NSImage?) {
		let path = Bundle.main.bundlePath
		guard Bundle.main.bundleURL.pathExtension == "app",
			FileManager.default.isWritableFile(atPath: path) else { return }
		let marker = (path as NSString).appendingPathComponent("Icon\r")
		// Nothing to take off: leave the bundle alone.
		if icon == nil, !FileManager.default.fileExists(atPath: marker) { return }
		NSWorkspace.shared.setIcon(icon, forFile: path, options: [])
	}

	/// Whether the Dock shows icons as they are: the default (Regular) style, in Light. Tinted,
	/// Clear and Dark styles are drawn by macOS from the bundle's icon, which a picture can't join.
	private static var iconsAsDrawn: Bool {
		// Read through Gaze's own defaults, which fall back to the Mac's global ones.
		let global = UserDefaults.standard
		let style = global.string(forKey: "AppleIconAppearanceTheme") ?? "RegularAutomatic"
		guard style.hasPrefix("Regular") else { return false }
		if style.hasSuffix("Dark") { return false }
		if style.hasSuffix("Automatic") { return global.string(forKey: "AppleInterfaceStyle") != "Dark" }
		return true
	}

	static func apply() {
		let colour = Preferences.shared.unlockAnimationColour
		let target = NSColor(colour.glyphTint).usingColorSpace(.sRGB)
		let asDrawn = iconsAsDrawn
		let key = "\(colour.rawValue)-\(asDrawn)-\(target.map { "\($0.redComponent),\($0.greenComponent),\($0.blueComponent)" } ?? "")"
		guard key != applied else { return }
		applied = key
		guard asDrawn, let target, let base = NSImage(named: NSImage.applicationIconName), !wears(target, base) else {
			NSApp.applicationIconImage = nil
			setFinderIcon(nil)
			return
		}
		let icon = turned(base, to: target) ?? base
		NSApp.applicationIconImage = icon
		setFinderIcon(icon)
	}

	/// Whether the icon as shipped already wears this colour: a hue within a few degrees of its
	/// mark's, and a colour rather than a grey.
	private static func wears(_ target: NSColor, _ icon: NSImage) -> Bool {
		var rect = NSRect(x: 0, y: 0, width: 512, height: 512)
		guard target.saturationComponent > 0.5,
			let cg = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil),
			let mark = markHue(of: cg) else { return false }
		let apart = abs(target.hueComponent - mark)
		return min(apart, 1 - apart) < 0.02
	}

	/// The icon with its coloured parts turned from the mark's own hue to `target`'s.
	private static func turned(_ icon: NSImage, to target: NSColor) -> NSImage? {
		var rect = NSRect(x: 0, y: 0, width: 512, height: 512)
		guard let cg = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil),
			let markHue = markHue(of: cg) else { return nil }
		var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
		target.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
		let input = CIImage(cgImage: cg)
		let output = input
			.applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: (h - markHue) * 2 * .pi])
			.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: s < 0.12 ? 0 : min(1.3, s / 0.8)])
		guard let made = CIContext(options: [.workingColorSpace: NSNull()]).createCGImage(output, from: input.extent) else { return nil }
		return NSImage(cgImage: made, size: NSSize(width: 512, height: 512))
	}

	/// The mark's hue: the average hue of the icon's clearly coloured pixels.
	private static func markHue(of image: CGImage) -> CGFloat? {
		let width = 64, height = 64
		var pixels = [UInt8](repeating: 0, count: width * height * 4)
		guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
			space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
		context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
		var x: CGFloat = 0, y: CGFloat = 0, count = 0
		for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 200 {
			let colour = NSColor(srgbRed: CGFloat(pixels[i]) / 255, green: CGFloat(pixels[i + 1]) / 255, blue: CGFloat(pixels[i + 2]) / 255, alpha: 1)
			guard colour.saturationComponent > 0.4, colour.brightnessComponent > 0.3 else { continue }
			// Averaged round the circle, so reds either side of zero don't cancel out.
			x += cos(colour.hueComponent * 2 * .pi); y += sin(colour.hueComponent * 2 * .pi); count += 1
		}
		guard count > 20 else { return nil }
		let angle = atan2(y, x) / (2 * .pi)
		return angle < 0 ? angle + 1 : angle
	}
}
