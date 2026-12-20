import AppKit
import CoreImage

/// The Dock icon follows the unlock animation's colour: Gaze's real icon with its orange mark
/// turned to Blue, Green or Gaze's colour, its tile and glass untouched (the tile is neutral,
/// so turning the hue moves only the mark).
///
/// In the default icon style, light or dark: the icon as macOS draws it for that style (the
/// dark tile in Dark), with only its mark turned. Clear and Tinted icons are macOS's own glass and
/// tint over the bundle's icon, which no picture can join, so there the bundle's icon goes back.
///
/// Never in Finder. A custom Finder icon is a flat picture that overrides macOS's icon styles and
/// stays when Gaze isn't running to take it off; one an earlier build put on is removed.
@MainActor enum AppIconColour {
	private static var applied: String?
	/// The turned icon now in the Dock, kept so it can be put back: when Gaze leaves the Dock
	/// (its last window closed) and comes back, macOS shows the bundle's icon again, and the
	/// colour stayed off until the colour itself was changed.
	private static var current: NSImage?

	static func start() {
		// A custom Finder icon an earlier build put on: off, so macOS styles the icon again.
		DispatchQueue.global(qos: .utility).async { setFinderIcon(nil) }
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
			MainActor.assumeIsolated { reshow(); apply() }
		}
		Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { _ in
			MainActor.assumeIsolated { apply() }
		}
	}

	/// Puts the turned icon on the app in Finder, or takes it off again. Only where the app can be
	/// written to: run from the disk image or a read-only place, Finder keeps the bundle's icon.
	nonisolated private static func setFinderIcon(_ icon: NSImage?) {
		let path = Bundle.main.bundlePath
		guard Bundle.main.bundleURL.pathExtension == "app",
			FileManager.default.isWritableFile(atPath: path) else { return }
		let marker = (path as NSString).appendingPathComponent("Icon\r")
		// Nothing to take off: leave the bundle alone.
		if icon == nil, !FileManager.default.fileExists(atPath: marker) { return }
		NSWorkspace.shared.setIcon(icon, forFile: path, options: [])
	}

	/// The icon style when it is the default one (light or dark), as a key that changes with it;
	/// nil for Clear and Tinted, which macOS draws from the bundle's icon itself.
	private static var drawnStyle: String? {
		// Read through Gaze's own defaults, which fall back to the Mac's global ones.
		let global = UserDefaults.standard
		let style = global.string(forKey: "AppleIconAppearanceTheme") ?? "RegularAutomatic"
		guard style.hasPrefix("Regular") else { return nil }
		return style + (global.string(forKey: "AppleInterfaceStyle") ?? "Light")
	}

	/// The icon as macOS draws it for the current style, with its mark's hue, kept per style:
	/// drawing the Liquid Glass icon is the slow part, and it was done on every change of colour.
	private static var bases: [String: Picture] = [:]
	/// One Core Image context for every turn: making one is far slower than using one.
	private static let context = Context(context: CIContext(options: [.workingColorSpace: NSNull()]))
	/// Counts changes, so a turn that finishes after a newer change is dropped.
	private static var generation = 0

	/// Puts the coloured icon back on a Dock tile macOS has just made again: Gaze coming back to
	/// the Dock, which shows the bundle's icon. Now, and once the tile is surely up.
	static func reshow() {
		guard current != nil else { return }
		NSApp.applicationIconImage = current
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
			MainActor.assumeIsolated { if let current { NSApp.applicationIconImage = current } }
		}
	}

	static func apply() {
		let colour = Preferences.shared.unlockAnimationColour
		let target = NSColor(colour.glyphTint).usingColorSpace(.sRGB)
		let style = drawnStyle
		let key = "\(colour.rawValue)-\(style ?? "styled")-\(target.map { "\($0.redComponent),\($0.greenComponent),\($0.blueComponent)" } ?? "")"
		guard key != applied else { return }
		generation += 1
		guard let style, let target else {
			applied = key
			current = nil
			NSApp.applicationIconImage = nil
			return
		}
		// The icon couldn't be read yet (early at launch): left unapplied, so the next look tries again.
		guard let base = baseIcon(for: style) else { return }
		applied = key
		guard !wears(target, markHue: base.hue) else {
			current = nil
			NSApp.applicationIconImage = nil
			return
		}
		var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
		target.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
		let turn = Turn(angle: (h - base.hue) * 2 * .pi, saturation: s < 0.12 ? 0 : min(1.3, s / 0.8))
		let made = generation, context = Self.context
		// Off the main thread; the Dock gets it the moment it's ready, Finder once it settles.
		Task.detached(priority: .userInitiated) {
			let turned = Self.turned(base, by: turn, in: context)
			await MainActor.run {
				guard made == generation, let turned else { return }
				let icon = NSImage(cgImage: turned.image, size: NSSize(width: 512, height: 512))
				current = icon
				NSApp.applicationIconImage = icon
			}
		}
	}

	private struct Picture: @unchecked Sendable { let image: CGImage; var hue: CGFloat = 0 }
	private struct Context: @unchecked Sendable { let context: CIContext }
	private struct Turn: Sendable { let angle: CGFloat; let saturation: CGFloat }

	/// The icon at 512 points as macOS draws it for this style (as Finder shows it: the dark tile
	/// under Dark icons), and its mark's hue, drawn the first time each style needs it.
	private static func baseIcon(for style: String) -> Picture? {
		if let base = bases[style] { return base }
		var rect = NSRect(x: 0, y: 0, width: 512, height: 512)
		let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
		guard let cg = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil),
			let hue = markHue(of: cg) else { return nil }
		// A custom Finder icon an earlier build left is already turned: its mark isn't the bundle's
		// orange. Not kept; the next look, once it has been taken off, reads the real one.
		var shippedRect = NSRect(x: 0, y: 0, width: 512, height: 512)
		if let shipped = NSImage(named: NSImage.applicationIconName)?.cgImage(forProposedRect: &shippedRect, context: nil, hints: nil),
			let shippedHue = markHue(of: shipped) {
			let apart = abs(hue - shippedHue)
			guard min(apart, 1 - apart) < 0.04 else { return nil }
		}
		bases[style] = Picture(image: cg, hue: hue)
		return bases[style]
	}

	/// Whether the icon as shipped already wears this colour: a hue within a few degrees of its
	/// mark's, and a colour rather than a grey.
	private static func wears(_ target: NSColor, markHue: CGFloat) -> Bool {
		guard target.saturationComponent > 0.5 else { return false }
		let apart = abs(target.hueComponent - markHue)
		return min(apart, 1 - apart) < 0.02
	}

	/// The icon with its coloured parts turned from the mark's own hue by `turn`.
	nonisolated private static func turned(_ base: Picture, by turn: Turn, in context: Context) -> Picture? {
		let input = CIImage(cgImage: base.image)
		let output = input
			.applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: turn.angle])
			.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: turn.saturation])
		return context.context.createCGImage(output, from: input.extent).map { Picture(image: $0) }
	}


	/// The mark's hue: the average hue of the icon's clearly coloured pixels.
	nonisolated private static func markHue(of image: CGImage) -> CGFloat? {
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
