import AppKit

enum GazeBrand {

	static let appIconChangedNotification = Notification.Name("com.gazeunlock.Gaze.appIconChanged")

	@MainActor private static var appliedIconKey: String?
	@MainActor private static var bundleIconIsCustom = false
	@MainActor private static var didSyncBundleIcon = false
	@MainActor private static var appearanceObservation: NSKeyValueObservation?
	@MainActor private static var themeObserver: NSObjectProtocol?

	/// Applies the icon for the current settings and keeps it in step with light/dark mode.
	@MainActor static func startAppIconObserver() {
		applyCurrentAppIcon()
		appearanceObservation = NSApplication.shared.observe(\.effectiveAppearance, options: [.new]) { _, _ in
			Task { @MainActor in applyCurrentAppIcon() }
		}
		// A fallback for systems where the app's effective appearance is not observed.
		themeObserver = DistributedNotificationCenter.default().addObserver(
			forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main
		) { _ in
			Task { @MainActor in applyCurrentAppIcon() }
		}
	}

	@MainActor private static func applyCurrentAppIcon() {
		let preferences = Preferences.shared
		applyAppIcon(nativeAnimation: preferences.nativeUnlockAnimation,
			colour: preferences.unlockAnimationColour)
	}

	/// Applies the app icon for the current unlock animation settings and appearance.
	///
	/// The stock icon stays when the native animation is off. With it on, the face takes
	/// the same green or blue as the clips, on a light tile in light mode and a dark tile
	/// in dark mode. Falls back to the stock icon if the tinted art is missing.
	@MainActor static func applyAppIcon(nativeAnimation: Bool, colour: Preferences.UnlockAnimationColour) {
		let isDark = NSApplication.shared.effectiveAppearance
			.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
		let suffix = isDark ? "-dark" : ""
		let name = nativeAnimation ? "app-icon-\(colour.rawValue)\(suffix)" : "app-icon-stock\(suffix)"
		let key = name
		guard appliedIconKey != key else { return }
		let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Art")
		let image = url.flatMap { NSImage(contentsOf: $0) }
		if let image {
			image.isTemplate = false
			image.accessibilityDescription = "Gaze"
			NSApplication.shared.applicationIconImage = image
		} else {
			// nil tells macOS to draw the signed bundle icon again.
			NSApplication.shared.applicationIconImage = nil
		}
		if nativeAnimation, let image {
			persistBundleIcon(iconRepresentations(from: image))
			bundleIconIsCustom = true
		} else if !didSyncBundleIcon || bundleIconIsCustom {
			persistBundleIcon(nil)
			bundleIconIsCustom = false
		}
		didSyncBundleIcon = true
		appliedIconKey = key
		DistributedNotificationCenter.default().postNotificationName(
			appIconChangedNotification,
			object: nil, userInfo: nil, deliverImmediately: true)
	}

	/// Writes the current icon onto the app bundle once more as Gaze quits.
	///
	/// A rebuild while Gaze is running swaps the bundle at the same path, and anything
	/// that clears Finder metadata during the session would otherwise leave Finder showing
	/// the stock icon after the app closes. Rewriting on the way out keeps the chosen
	/// icon on the bundle the user sees once Gaze is no longer running.
	@MainActor static func persistAppIconForNextLaunch() {
		let preferences = Preferences.shared
		let isDark = NSApplication.shared.effectiveAppearance
			.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
		let suffix = isDark ? "-dark" : ""
		if preferences.nativeUnlockAnimation {
			let name = "app-icon-\(preferences.unlockAnimationColour.rawValue)\(suffix)"
			let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Art")
			if let url, let image = NSImage(contentsOf: url) {
				persistBundleIcon(iconRepresentations(from: image))
				return
			}
		}
		persistBundleIcon(nil)
	}

	/// Writes the chosen icon onto the app bundle as a Finder custom icon, so Finder,
	/// Settings, notifications and a pinned Dock tile show it. Passing nil restores
	/// the signed bundle icon, which carries the light and dark appearances.
	@MainActor private static func persistBundleIcon(_ image: NSImage?) {
		let bundlePath = Bundle.main.bundlePath
		if NSWorkspace.shared.setIcon(image, forFile: bundlePath, options: []) { return }
		// A translocated app runs from a read-only temporary copy whose icon disappears
		// when the process exits. Apply the icon to the installed app it came from.
		guard let bundleID = Bundle.main.bundleIdentifier,
			let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
			installed.path != bundlePath else { return }
		_ = NSWorkspace.shared.setIcon(image, forFile: installed.path, options: [])
	}

	/// Finder and Icon Services need a multi-size image; a single large PNG makes
	/// `NSWorkspace.setIcon` log a fault and fail to write the custom icon.
	private static func iconRepresentations(from source: NSImage) -> NSImage {
		let icon = NSImage(size: NSSize(width: 512, height: 512))
		let specs: [(points: Int, scale: Int)] = [
			(16, 1), (32, 1), (64, 1), (128, 1), (256, 1), (512, 1),
			(16, 2), (32, 2), (64, 2), (128, 2), (256, 2), (512, 2),
		]
		for spec in specs {
			let pixels = spec.points * spec.scale
			guard let rep = NSBitmapImageRep(
				bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
				bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
				colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
				let context = NSGraphicsContext(bitmapImageRep: rep) else { continue }
			NSGraphicsContext.saveGraphicsState()
			NSGraphicsContext.current = context
			source.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels),
				from: .zero, operation: .sourceOver, fraction: 1)
			NSGraphicsContext.restoreGraphicsState()
			rep.size = NSSize(width: spec.points, height: spec.points)
			icon.addRepresentation(rep)
		}
		return icon
	}

	private static let whiteBody = toolbarBody(named: "gaze-toolbar-white")
	private static let blackBody = toolbarBody(named: "gaze-toolbar-black")

	private static func toolbarBody(named name: String) -> NSImage? {
		guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Art") else { return nil }
		return NSImage(contentsOf: url)
	}

	static func toolbarIcon(dark: Bool, gaze: CGPoint = .zero, opaque: Bool = false) -> NSImage {
		let body = dark ? whiteBody : blackBody
		let image = NSImage(size: NSSize(width: 22, height: 22), flipped: false) { rect in
			NSGraphicsContext.saveGraphicsState()
			defer { NSGraphicsContext.restoreGraphicsState() }
			let alpha = opaque ? 1.0 : (dark ? 0.82 : 0.92)
			if let body {
				body.draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha)
			} else {
				(dark ? NSColor.white : NSColor.black).withAlphaComponent(alpha).setFill()
				NSBezierPath(roundedRect: rect.insetBy(dx: 3, dy: 3), xRadius: 5, yRadius: 5).fill()
			}
			let transform = AffineTransform(translationByX: 11 + gaze.x * 1.2, byY: 9.5 - gaze.y * 0.8)
			var tilt = transform
			tilt.rotate(byDegrees: -3)
			(dark ? NSColor(white: 0.10, alpha: 1) : NSColor(white: 0.97, alpha: 1)).setFill()
			for center in [-2.4, 2.4] {
				let eye = NSBezierPath(roundedRect: NSRect(x: center - 1.05, y: -2.1, width: 2.1, height: 4.2), xRadius: 1.05, yRadius: 1.05)
				eye.transform(using: tilt)
				eye.fill()
			}
			return true
		}
		image.isTemplate = false
		image.accessibilityDescription = "Gaze"
		return image
	}

	/// Menu bar icon for the current unlock animation setting: the native Face ID mark
	/// while the native animation is on, and the drawn Gaze face when it is off.
	static func menuBarIcon(nativeAnimation: Bool) -> NSImage {
		nativeAnimation ? nativeMenuBarIcon : menuBarIcon
	}

	private static let nativeMenuBarIcon: NSImage = {
		let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
			let scale: CGFloat = 15.0 / 340.0
			let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale,
				tx: 1.5 - 46 * scale, ty: 16.19 + 53 * scale)
			let paths: [CGPath] = [
				faceIDPath { p in
					p.move(to: CGPoint(x: 57.5, y: 126.5))
					p.addLine(to: CGPoint(x: 57.5, y: 92))
					p.addQuadCurve(to: CGPoint(x: 85, y: 64.5), control: CGPoint(x: 57.5, y: 64.5))
					p.addLine(to: CGPoint(x: 120.5, y: 64.5))
				},
				faceIDPath { p in
					p.move(to: CGPoint(x: 374.5, y: 126.5))
					p.addLine(to: CGPoint(x: 374.5, y: 92))
					p.addQuadCurve(to: CGPoint(x: 347, y: 64.5), control: CGPoint(x: 374.5, y: 64.5))
					p.addLine(to: CGPoint(x: 311.5, y: 64.5))
				},
				faceIDPath { p in
					p.move(to: CGPoint(x: 57.5, y: 305.5))
					p.addLine(to: CGPoint(x: 57.5, y: 340))
					p.addQuadCurve(to: CGPoint(x: 85, y: 367.5), control: CGPoint(x: 57.5, y: 367.5))
					p.addLine(to: CGPoint(x: 120.5, y: 367.5))
				},
				faceIDPath { p in
					p.move(to: CGPoint(x: 374.5, y: 305.5))
					p.addLine(to: CGPoint(x: 374.5, y: 340))
					p.addQuadCurve(to: CGPoint(x: 347, y: 367.5), control: CGPoint(x: 374.5, y: 367.5))
					p.addLine(to: CGPoint(x: 311.5, y: 367.5))
				},
				faceIDPath { p in
					p.move(to: CGPoint(x: 145.5, y: 141.5))
					p.addLine(to: CGPoint(x: 145.5, y: 180.5))
				},
				faceIDPath { p in
					p.move(to: CGPoint(x: 293.5, y: 141.5))
					p.addLine(to: CGPoint(x: 293.5, y: 180.5))
				},
				faceIDPath { p in
					p.move(to: CGPoint(x: 227.5, y: 141.5))
					p.addLine(to: CGPoint(x: 200.5, y: 216))
					p.addQuadCurve(to: CGPoint(x: 213, y: 230.5), control: CGPoint(x: 198.5, y: 230.5))
					p.addLine(to: CGPoint(x: 226.5, y: 230.5))
				},
				faceIDPath { p in
					p.move(to: CGPoint(x: 140.5, y: 274.5))
					p.addQuadCurve(to: CGPoint(x: 297.5, y: 274.5), control: CGPoint(x: 219, y: 333))
				},
			]
			for path in paths {
				var t = transform
				guard let mapped = path.copy(using: &t) else { continue }
				let stroke = NSBezierPath(cgPath: mapped)
				stroke.lineWidth = 1.3
				stroke.lineCapStyle = .round
				stroke.lineJoinStyle = .round
				NSColor.black.setStroke()
				stroke.stroke()
			}
			return true
		}
		image.isTemplate = true
		image.accessibilityDescription = "Gaze"
		return image
	}()

	private static func faceIDPath(_ build: (CGMutablePath) -> Void) -> CGPath {
		let path = CGMutablePath()
		build(path)
		return path
	}

	static let menuBarIcon: NSImage = {
		let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
			let outline = NSBezierPath()
			outline.move(to: NSPoint(x: 9, y: 16.25))
			outline.curve(to: NSPoint(x: 16.25, y: 9), controlPoint1: NSPoint(x: 14.5, y: 16.25), controlPoint2: NSPoint(x: 16.25, y: 14))
			outline.curve(to: NSPoint(x: 9, y: 1.75), controlPoint1: NSPoint(x: 16.25, y: 4), controlPoint2: NSPoint(x: 14.5, y: 1.75))
			outline.curve(to: NSPoint(x: 1.75, y: 9), controlPoint1: NSPoint(x: 3.5, y: 1.75), controlPoint2: NSPoint(x: 1.75, y: 4))
			outline.curve(to: NSPoint(x: 9, y: 16.25), controlPoint1: NSPoint(x: 1.75, y: 14), controlPoint2: NSPoint(x: 3.5, y: 16.25))
			outline.close()
			outline.append(NSBezierPath(roundedRect: NSRect(x: 5.25, y: 5.75, width: 2.5, height: 4.25), xRadius: 1.25, yRadius: 1.25))
			outline.append(NSBezierPath(roundedRect: NSRect(x: 10.25, y: 5.75, width: 2.5, height: 4.25), xRadius: 1.25, yRadius: 1.25))
			var tilt = AffineTransform(translationByX: 9, byY: 9)
			tilt.rotate(byDegrees: -4)
			tilt.translate(x: -9, y: -9)
			outline.transform(using: tilt)
			outline.windingRule = .evenOdd
			NSColor.black.setFill()
			outline.fill()
			return true
		}
		image.isTemplate = true
		image.accessibilityDescription = "Gaze"
		return image
	}()
}
