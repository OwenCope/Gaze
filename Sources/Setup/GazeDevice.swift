import AppKit
import IOKit
import SwiftUI

/// The top of a 13-inch MacBook Air, at its real size: one point here is one point on its screen
/// at the size it comes set to, 1470 by 956.
///
/// Real size is the point. Shrunk, the panel's words were too small to read, the mark went soft,
/// and rounding put the panel a pixel off the notch. At this size the notch in the picture and the
/// notch Gaze's panel is built round are the same 179 by 32 points, in the same place.
///
/// The picture is a crop of Apple's product photo, centred on the camera. The screen under it is
/// laid out at the screen's full size and only its top middle shows, so the wallpaper sits where
/// it would on the Mac.
struct MacTop<Screen: View>: View {
	/// How much of the Mac shows, from the top of its lid down.
	var height: CGFloat
	@ViewBuilder let screen: Screen

	/// Which Mac to show: the one this is running on. A Mac whose camera sits in an island
	/// gets the PROLED MacBook Pro's lid; every other gets the notched MacBook Air's.
	enum Model {
		case notched, proled, pro, neo

		@MainActor static var current: Model {
			if NSScreen.main.flatMap({ NotchMetrics.cutout(on: $0) })?.isIsland == true { return .proled }
			switch MacLid.current?.family {
			case .pro: return .pro
			case .neo: return .neo
			default: return .notched
			}
		}
	}

	@MainActor static var model: Model { Model.current }

	/// This Mac's own lid photo, for showing its real notch elsewhere (Settings' preview).
	@MainActor static var lidPhoto: NSImage? {
		MacLid.current.flatMap { MacLids.named($0.file) } ?? MacLids.image(proled: model == .proled, silver: true)
	}

	/// The crop, in points: the picture is twice this in pixels.
	static var size: CGSize { CGSize(width: 1000, height: 450) }
	/// The screen, in points, and where its top edge is in the crop.
	@MainActor static var screenSize: CGSize {
		let large = MacLid.current?.isLarge == true
		switch model {
		case .proled: return large ? CGSize(width: 1728, height: 1128) : CGSize(width: 1512, height: 993)
		case .pro: return large ? CGSize(width: 1728, height: 1117) : CGSize(width: 1512, height: 982)
		case .neo: return CGSize(width: 1204, height: 753)
		case .notched: return large ? CGSize(width: 1710, height: 1112) : CGSize(width: 1470, height: 956)
		}
	}
	@MainActor static var screenTop: CGFloat { model == .proled ? 23 : 35 }
	/// The camera, measured off each photo. The Air's notch is within half a point of what
	/// macOS reports on that Mac; the PROLED's island is 59 by 32, 8 below the screen's edge.
	@MainActor static var camera: NotchMetrics.Cutout? {
		switch model {
		case .proled: NotchMetrics.Cutout(size: CGSize(width: 59, height: 32), top: 8, isIsland: true)
		case .pro: NotchMetrics.Cutout(size: CGSize(width: 185, height: 32.45))
		// The Neo's camera is in the bezel: nothing in the screen.
		case .neo: nil
		case .notched: NotchMetrics.Cutout(size: CGSize(width: 178.6, height: 32.45))
		}
	}

	var body: some View {
		ZStack(alignment: .top) {
			screen
				.frame(width: Self.screenSize.width, height: Self.screenSize.height)
				.padding(.top, Self.screenTop)
			// Apple's photo of the lid in Midnight, with its notch: the screen shows through it.
			if let lid {
				Image(nsImage: lid)
					.resizable()
					.interpolation(.high)
					.frame(width: Self.size.width, height: Self.size.height)
			}
		}
		.frame(width: Self.size.width, height: height, alignment: .top)
		.clipped()
		.accessibilityHidden(true)
	}

	/// Silver on the black page, the dark finish on the white one: the lid is set off
	/// against the page either way instead of sinking into it.
	@Environment(\.colorScheme) private var colorScheme

	/// This Mac's own lid, in its own colour, when Gaze knows it; else the Air (or the PROLED
	/// Pro), silver on a dark page and dark on a light one.
	@MainActor private var lid: NSImage? {
		if let named = MacLid.current?.file, let image = MacLids.named(named) { return image }
		return MacLids.image(proled: Self.model == .proled, silver: colorScheme == .dark)
	}
}

/// Gaze's own panel on that Mac, going round one of its real sequences.
struct MacTopUnlock: View {
	var height: CGFloat = 300
	var sequence: Sequence = .unlock

	/// What it plays, each one a run of the panel's real phases.
	enum Sequence {
		/// Looking, then the tick.
		case unlock
		/// Looking, then the password going to macOS, then open.
		case password
		/// The two movements it asks for, then the tick.
		case movements
		/// Nothing to do: the padlock by the notch, while the screen shows something else.
		case rest
	}

	@State private var model: NotchCapsuleModel = {
		let model = NotchCapsuleModel()
		// The newest panel for the Mac drawn: on a PROLED Mac, Floating's square round the camera
		// in the screen; under a notch, the Notch tab as wide as the housing.
		// (On the Neo, with its camera in the bezel, Floating as it is on any screen without one.)
		model.shape = [.proled, .neo].contains(MacTop<EmptyView>.model) ? .island : .notch
		model.style = .liquidGlass
		// The glass the owner has set, as the Appearance preview and the lock screen draw it.
		// Left at the model's defaults it was a different, flatter glass from both.
		let settings = Preferences.shared
		model.transparency = settings.notchTransparency
		model.tint = settings.notchTint
		model.tintStrength = settings.notchTintStrength
		model.blackReach = settings.notchBlackReach
		model.animationColour = settings.unlockAnimationColour
		model.showsCaptions = true
		model.usesNativeAnimation = true
		model.phase = .locked
		return model
	}()
	@State private var wallpaper = DesktopWallpaper.shared
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		MacTop(height: height) {
			// The wallpaper fills the part of the screen that shows, as the Appearance preview
			// fills its strip, so the glass has the wallpaper's detail to frost. Laid out over
			// the whole screen it put plain sky behind the panel, and the glass read as flat.
			NotchPreviewCanvas(model: model,
				wallpaper: Self.band(wallpaper.image, size: CGSize(width: MacTop<EmptyView>.size.width, height: max(1, height - MacTop<EmptyView>.screenTop))),
				background: .black,
				screen: .some(MacTop<EmptyView>.camera), drawsNotch: false)
				.frame(width: MacTop<EmptyView>.size.width, height: max(0, height - MacTop<EmptyView>.screenTop))
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
		}
		// Pinned to the top: anything shorter than this takes the lid and the camera first.
		// The zero matters; without a minimum the frame would not go below the Mac's height.
		.frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(label)
		// Restarted whenever the walkthrough asks for another sequence of the same Mac.
		.task(id: sequence) {
			if sequence == .rest {
				model.phase = .locked
				model.isExpanded = false
				return
			}
			if reduceMotion {
				model.phase = .scanning
				model.isExpanded = true
				return
			}
			let steps = self.steps
			do {
				try await Task.sleep(for: .seconds(0.4))
				while true {
					model.isExpanded = true
					for (phase, hold) in steps {
						model.phase = phase
						try await Task.sleep(for: .seconds(hold))
					}
					model.phase = .locked
					try await Task.sleep(for: .seconds(0.8))
					model.isExpanded = false
					try await Task.sleep(for: .seconds(1))
				}
			} catch {}
		}
	}

	/// The wallpaper cut so it starts where the About picture's strip of it starts, however
	/// tall this picture is: the horizon then sits just under the panel, behind its glass, and
	/// not a long way below it with plain sky behind the panel.
	@MainActor private static var banded: (source: NSImage, size: CGSize, image: NSImage)?

	/// How far the wallpaper's middle band sits up into the panel: far enough that the glass's
	/// lower half has the horizon behind it to bend and catch, not only sky.
	private static let rise: CGFloat = 70

	@MainActor static func band(_ image: NSImage?, size: CGSize) -> NSImage? {
		guard let image else { return nil }
		if let banded, banded.source === image, banded.size == size { return banded.image }
		guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return image }
		let width = CGFloat(picture.width), height = CGFloat(picture.height), aspect = width / height
		let target = size.width / size.height
		let strip: CGFloat = 800 / 295
		var top = aspect < strip ? (1 - aspect / strip) / 2 : 0
		// Lifted by `rise` points' worth of this picture, then as much width as still reaches down.
		var across = min(1, (1 - top) * target / aspect)
		top = min(0.6, top + rise / size.height * across * aspect / target)
		across = min(1, (1 - top) * target / aspect)
		let down = across * aspect / target
		let rect = CGRect(x: (1 - across) / 2 * width, y: top * height, width: across * width, height: down * height).integral
		guard let cut = picture.cropping(to: rect) else { return image }
		let result = NSImage(cgImage: cut, size: NSSize(width: rect.width, height: rect.height))
		banded = (image, size, result)
		return result
	}

	private var label: String {
		switch sequence {
		case .unlock: tr("Gaze looks for you, and the Mac unlocks.", "Gaze 寻找你，然后 Mac 解锁。")
		case .password: tr("Gaze recognises you, then sends your password to macOS.", "Gaze 认出你，然后把密码交给 macOS。")
		case .movements: tr("Gaze asks you to turn your head, then to nod, then unlocks.", "Gaze 请你转头，再点头，然后解锁。")
		case .rest: tr("A Mac with Gaze, locked.", "装有 Gaze 的 Mac，已锁定。")
		}
	}

	private var steps: [(NotchCapsuleModel.Phase, Double)] {
		switch sequence {
		case .unlock: [(.locked, 1.0), (.scanning, 2.4), (.success, 2.2)]
		case .password: [(.locked, 1.0), (.scanning, 2.2), (.pending, 1.8), (.unlocked, 2.4)]
		case .movements: [
			(.locked, 0.8), (.scanning, 1.4),
			(.challenge(prompt: tr("Turn your head left · 1 of 2", "向左转头 · 第 1 步，共 2 步"), symbol: "arrow.left", hintX: -1, hintY: 0, pulses: true), 3.2),
			(.challenge(prompt: tr("Nod · 2 of 2", "点头 · 第 2 步，共 2 步"), symbol: "arrow.down", hintX: 0, hintY: 1, pulses: true), 3.2),
			(.success, 2.2)]
		case .rest: []
		}
	}
}

/// The two lid photos, each read once.
@MainActor private enum MacLids {
	private static var loaded: [String: NSImage] = [:]

	static func image(proled: Bool, silver: Bool) -> NSImage? {
		named((proled ? "device-macbook-top-proled" : "device-macbook-top") + (silver ? "-silver" : ""))
	}

	static func named(_ name: String) -> NSImage? {
		if let cached = loaded[name] { return cached }
		let image = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Art")
			.flatMap(NSImage.init(contentsOf:))
		loaded[name] = image
		return image
	}
}

/// The Mac this is running on, as its lid should be drawn: which MacBook, which size, which
/// colour. Read once from the device tree, where macOS keeps the model's name and the colour
/// code its own icons are picked by (`@ECOLOR` in CoreTypes): 1 Silver, 2 Space Gray, 3 Gold,
/// 7 Midnight, 8 Starlight. Newer colours aren't in macOS's list yet, but each model comes in
/// so few that what's left is certain: on a recent Air it is Sky Blue, on a Pro Space Black.
/// Anything else (a desktop Mac, a model this doesn't know) gets nil and today's pictures.
@MainActor enum MacLid {
	enum Family { case air, pro, neo }

	struct Look {
		let family: Family
		let colour: String
		/// The 15-inch Air or the 16-inch Pro.
		let isLarge: Bool

		@MainActor var file: String {
			switch family {
			case .air: "lid-air-\(colour)"
			case .pro: MacTop<EmptyView>.model == .proled
				? (colour == "silver" ? "device-macbook-top-proled-silver" : "device-macbook-top-proled")
				: "lid-pro-\(colour)"
			case .neo: "lid-neo-\(colour)"
			}
		}
	}

	static let current: Look? = {
		let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
		guard entry != 0 else { return nil }
		defer { IOObjectRelease(entry) }
		func data(_ key: String) -> Data? {
			IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data
		}
		guard let raw = data("product-name"),
			let name = String(data: raw, encoding: .utf8)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
		else { return nil }
		// Four 32-bit numbers: a version first, the colour last. It lives on /chosen.
		let chosen = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/chosen")
		defer { if chosen != 0 { IOObjectRelease(chosen) } }
		let housing = chosen == 0 ? nil
			: IORegistryEntryCreateCFProperty(chosen, "housing-color" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data
		let code = housing.flatMap { bytes -> UInt32? in
			bytes.count >= 16 ? bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 12, as: UInt32.self) } : nil
		}
		let isLarge = name.contains("15-inch") || name.contains("16-inch")
		let recent = name.contains("M4") || name.contains("M5")
		if name.hasPrefix("MacBook Air") {
			let colour = switch code {
			case 1: "silver"
			case 7, 2, nil: "midnight"
			case 8, 3: "starlight"
			default: recent ? "sky-blue" : "midnight"
			}
			return Look(family: .air, colour: colour, isLarge: isLarge)
		}
		if name.hasPrefix("MacBook Pro") {
			return Look(family: .pro, colour: code == 1 ? "silver" : "space-black", isLarge: isLarge)
		}
		if name.hasPrefix("MacBook Neo") {
			return Look(family: .neo, colour: "silver", isLarge: false)
		}
		return nil
	}()
}
