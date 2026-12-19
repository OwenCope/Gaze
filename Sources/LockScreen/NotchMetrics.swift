import AppKit

/// The physical notch's position and size.
///
/// Measured rather than hardcoded: notch dimensions differ between MacBook Air and Pro and
/// across sizes, and a capsule that is a few points wider than the cutout reads as a
/// floating pill rather than as the notch itself growing.
enum NotchMetrics {

	static func panelFrame(size: CGSize, screenFrame: CGRect, scale: CGFloat) -> CGRect {
		let left = floor((screenFrame.width - size.width) * scale / 2) / scale
		let right = ceil((screenFrame.width + size.width) * scale / 2) / scale
		let height = ceil(size.height * scale) / scale
		return CGRect(
			x: screenFrame.minX + left,
			y: screenFrame.maxY - height,
			width: right - left,
			height: height)
	}

	/// The black in the display round the camera.
	struct Cutout: Equatable {
		var size: CGSize
		/// Gap between it and the top of the screen. Nought for a notch, which grows out of the
		/// edge; a few points for an island, which has screen all the way round.
		var top: CGFloat = 0
		var isIsland = false
	}

	/// The cutout as macOS measures it, or nil on a screen without one.
	///
	/// macOS 27 knows the shape exactly but only tells its own menu bar, so this asks the same
	/// questions, checks that the answers describe something that could be a camera housing, and
	/// falls back to the public areas either side of it when they don't or can't be asked.
	static func cutout(on screen: NSScreen) -> Cutout? {
		if flag("_isSafeAperture", of: screen), let hardware = rect("_centerHUDHardwareFrame", of: screen),
			let cutout = plausible(hardware, in: screen.frame, isIsland: true) { return cutout }
		if let notch = rect("_notchFrame", of: screen),
			let cutout = plausible(notch, in: screen.frame, isIsland: false) { return cutout }
		guard let width = publicWidth(on: screen) else { return nil }
		// No notch is this narrow: whatever sits between those two areas stands on its own.
		let isIsland = width < 150
		let height = height(on: screen)
		return Cutout(size: CGSize(width: width, height: isIsland ? max(24, height - 10) : height),
			top: isIsland ? 5 : 0, isIsland: isIsland)
	}

	/// A frame that could be a camera housing: near the top, in the middle, and the right sort
	/// of size. Anything else is an answer to some other question.
	static func plausible(_ frame: CGRect, in screen: CGRect, isIsland: Bool) -> Cutout? {
		guard frame.width >= 30, frame.width <= screen.width * 0.4, frame.height >= 12, frame.height <= 80 else { return nil }
		// Some answers are for the screen on its own, some for its place among the others.
		let local = screen.contains(frame) ? frame.offsetBy(dx: -screen.minX, dy: -screen.minY) : frame
		let top = screen.height - local.maxY
		guard top >= -0.5, top <= 24, abs(local.midX - screen.width / 2) <= 12 else { return nil }
		return Cutout(size: frame.size, top: isIsland ? max(0, top) : 0, isIsland: isIsland)
	}

	private static func implementation(_ name: String, returning type: String) -> (Selector, IMP)? {
		let selector = NSSelectorFromString(name)
		guard let method = class_getInstanceMethod(NSScreen.self, selector),
			let encoding = method_getTypeEncoding(method), String(cString: encoding).hasPrefix(type)
		else { return nil }
		return (selector, method_getImplementation(method))
	}

	private static func rect(_ name: String, of screen: NSScreen) -> CGRect? {
		guard let (selector, implementation) = implementation(name, returning: "{CGRect") else { return nil }
		typealias Getter = @convention(c) (AnyObject, Selector) -> CGRect
		let frame = unsafeBitCast(implementation, to: Getter.self)(screen, selector)
		return frame.isEmpty ? nil : frame
	}

	private static func flag(_ name: String, of screen: NSScreen) -> Bool {
		guard let (selector, implementation) = implementation(name, returning: "B") else { return false }
		typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
		return unsafeBitCast(implementation, to: Getter.self)(screen, selector)
	}

	/// Width of the camera housing, in points, or nil on a screen without one.
	static func width(on screen: NSScreen) -> CGFloat? { cutout(on: screen)?.size.width }

	/// Derived from the two menu bar fragments either side of the cutout: macOS reports
	/// those as auxiliary areas, and whatever lies between them is the notch.
	private static func publicWidth(on screen: NSScreen) -> CGFloat? {
		guard
			let left = screen.auxiliaryTopLeftArea,
			let right = screen.auxiliaryTopRightArea
		else { return nil }
		let gap = right.minX - left.maxX
		return gap > 0 ? gap : nil
	}

	/// Height of the notch — the menu bar's safe area inset.
	static func height(on screen: NSScreen) -> CGFloat {
		let inset = screen.safeAreaInsets.top
		return inset > 0 ? inset : screen.frame.maxY - screen.visibleFrame.maxY
	}

	/// True when this screen physically has a notch.
	static func hasNotch(on screen: NSScreen) -> Bool {
		width(on: screen) != nil
	}

	/// The rectangle the notch itself occupies, in screen coordinates.
	static func frame(on screen: NSScreen) -> NSRect? {
		guard let width = width(on: screen) else { return nil }
		let height = height(on: screen)
		return NSRect(
			x: screen.frame.midX - width / 2,
			y: screen.frame.maxY - height,
			width: width,
			height: height)
	}
}

extension Preferences.PanelShape {
	/// The shapes a screen with a notch or a camera offers. Round a camera with screen all round
	/// it (a PROLED), Camera takes Floating's place: the camera's own pill growing into its
	/// square, where Floating would have hung a second square under the camera.
	static func available(island: Bool) -> [Preferences.PanelShape] {
		island ? [.notch, .attached, .dynamicIsland] : [.notch, .attached, .island]
	}

	/// The shapes a screen without a notch can have: nothing in the screen to sit round.
	static let notchless: [Preferences.PanelShape] = [.notch, .attached, .island]

	/// What shows on a screen: Floating round a camera is Camera, and Camera on a screen without
	/// a camera in it floats.
	func resolved(island: Bool) -> Preferences.PanelShape {
		switch self {
		case .island where island: .dynamicIsland
		case .dynamicIsland where !island: .island
		default: self
		}
	}
}

extension NotchMetrics {
	/// Whether a screen has a notch, or a camera in it: the screens the first shape is for.
	@MainActor static func isNotched(_ screen: NSScreen) -> Bool {
		hasNotch(on: screen) || cutout(on: screen) != nil
	}

	/// The panel this screen shows: the one picked for this display, else the notch shape or
	/// the one picked for screens without.
	@MainActor static func panelShape(for screen: NSScreen) -> Preferences.PanelShape {
		let notched = isNotched(screen)
		// This screen's own camera, not the main screen's: a PROLED beside a second monitor
		// still grows out of its camera.
		let island = notched && cutout(on: screen)?.isIsland == true
		if let id = displayID(of: screen), let picked = Preferences.shared.panelShape(forDisplay: id) {
			return picked.resolved(island: island)
		}
		return notched ? Preferences.shared.panelShape.resolved(island: island) : Preferences.shared.notchlessPanelShape
	}

	/// A display's lasting ID (it survives unplugging and reboots), for remembering its panel.
	@MainActor static func displayID(of screen: NSScreen) -> String? {
		guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
			let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return nil }
		return CFUUIDCreateString(nil, uuid) as String?
	}

	/// A display as Settings lists it.
	struct Display: Identifiable, Hashable {
		let id: String
		let name: String
		let isBuiltIn: Bool
		let isNotched: Bool
	}

	/// The displays connected now, the Mac's own first.
	@MainActor static var connectedDisplays: [Display] {
		NSScreen.screens.compactMap { screen -> Display? in
			guard let id = displayID(of: screen),
				let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
			else { return nil }
			return Display(id: id, name: screen.localizedName, isBuiltIn: CGDisplayIsBuiltin(number) != 0, isNotched: isNotched(screen))
		}
		.sorted { $0.isBuiltIn && !$1.isBuiltIn }
	}
}
