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

	/// Which Mac to show: the one this is running on (or the one the Device Preview tool picks).
	/// A Mac whose camera sits in an island gets the PROLED MacBook Pro's lid; one without a
	/// notch (the M1 Air, the 13-inch Pro) its own flat-topped lid; a second monitor the Studio
	/// Display; every other the notched MacBook Air's.
	enum Model: Equatable {
		case notched, proled, pro, neo, flat, studio

		/// The screen a picture shows. `external` says which: a second monitor (true) or the
		/// Mac's own (false); nil follows Device Preview, else wherever Gaze's window is.
		/// The kind of Mac a lid is: a lid's own picture is only drawn as its own kind.
		@MainActor static func of(_ look: MacLid.Look) -> Model {
			switch look.family {
			case .pro: look.proled || MacLid.isProled ? .proled : .pro
			case .neo: .neo
			case .airFlat, .proFlat: .flat
			case .air: .notched
			}
		}

		@MainActor static func shown(external: Bool? = nil) -> Model {
			if external ?? DevicePreview.shared.showsExternalScreen { return .studio }
			let look = MacLid.current
			if look?.proled == true { return .proled }
			if DevicePreview.shared.model == nil,
				NSScreen.screens.contains(where: { NotchMetrics.cutout(on: $0)?.isIsland == true }) { return .proled }
			switch look?.family {
			case .pro: return .pro
			case .neo: return .neo
			case .airFlat, .proFlat: return .flat
			default: return .notched
			}
		}
	}

	@MainActor static var model: Model { .shown() }

	/// A Mac's frame, and how far below its top the screen starts: its own lid in its own colour
	/// when Gaze knows it (else the Air or the PROLED Pro, silver on a dark page and dark on a
	/// light one), the drawn Studio Display XDR for a second monitor. The one picture of each.
	@MainActor static func frame(_ model: Model, dark: Bool = true) -> (image: NSImage, screenTop: CGFloat)? {
		// This Mac's own lid only when it is the kind asked for: a Mac without a notch shown as a
		// screen with one gets the notched Air, not its own flat lid with a notch drawn on it.
		let own = MacLid.current.flatMap { Model.of($0) == model ? MacLids.named($0.file) : nil }
		let image: NSImage? = model == .studio
			? DisplayTopArt.image
			: own ?? MacLids.image(proled: model == .proled, silver: dark)
		return image.map { ($0, screenTop(model)) }
	}

	/// The crop, in points: the picture is twice this in pixels.
	static var size: CGSize { CGSize(width: 1000, height: 450) }
	/// The screen, in points.
	@MainActor static func screenSize(_ model: Model) -> CGSize {
		let large = MacLid.current?.isLarge == true
		switch model {
		case .proled: return large ? CGSize(width: 1728, height: 1128) : CGSize(width: 1512, height: 993)
		case .pro: return large ? CGSize(width: 1728, height: 1117) : CGSize(width: 1512, height: 982)
		case .neo: return CGSize(width: 1204, height: 753)
		case .notched: return large ? CGSize(width: 1710, height: 1112) : CGSize(width: 1470, height: 956)
		case .flat: return CGSize(width: 1440, height: 900)
		case .studio: return CGSize(width: 2560, height: 1440)
		}
	}
	/// Where each picture's screen starts below its top, measured off each picture: the older
	/// Macs', the Neo's and the Studio Display's bezels are deeper than the notched lids'.
	@MainActor static func screenTop(_ model: Model) -> CGFloat {
		switch model {
		case .proled: 23
		case .studio: DisplayTopArt.screenTop
		case .flat: MacLid.current?.family == .proFlat ? 64.5 : 61.5
		case .neo: 40.5
		case .notched, .pro: 35
		}
	}
	/// The camera in the screen; nil when the screen has none. The Air's notch is within half a
	/// point of what macOS reports on that Mac. The PROLED's island is 59 by 32 and 11 below the
	/// screen's edge, as a real one reports it: in a recording of Gaze on one the square starts
	/// 4 to 5 points below the edge, just above the island, and grows out of it. (Apple's frame
	/// draws the island 3 points higher; read off that, the square touched the edge.)
	static func camera(_ model: Model) -> NotchMetrics.Cutout? {
		switch model {
		case .proled: NotchMetrics.Cutout(size: CGSize(width: 59, height: 32), top: 11, isIsland: true)
		case .pro: NotchMetrics.Cutout(size: CGSize(width: 185, height: 32.45))
		case .notched: NotchMetrics.Cutout(size: CGSize(width: 178.6, height: 32.45))
		// The Neo's camera is in the bezel: nothing in the screen. Nor on the flat-topped Macs,
		// or a second monitor.
		case .neo, .flat, .studio: nil
		}
	}

	@MainActor static var screenSize: CGSize { screenSize(model) }
	@MainActor static var screenTop: CGFloat { screenTop(model) }
	@MainActor static var camera: NotchMetrics.Cutout? { camera(model) }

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

	@MainActor private var lid: NSImage? { Self.frame(Self.model, dark: colorScheme == .dark)?.image }
}

/// The screen every picture of Gaze is drawn on, decided here once for all of them: About, the
/// walkthrough, the Appearance preview and its shape thumbnails. Each takes its frame, camera and
/// shapes from this, so no two pages can show the same Mac differently.
@MainActor struct PicturedScreen: Equatable {
	let model: MacTop<EmptyView>.Model

	/// `external`: a second monitor (true) or the Mac's own screen (false); nil follows the
	/// Device Preview tool, else wherever Gaze's window is.
	init(external: Bool? = nil) { model = .shown(external: external) }
	init(model: MacTop<EmptyView>.Model) { self.model = model }

	var frame: (image: NSImage, screenTop: CGFloat)? { MacTop<EmptyView>.frame(model) }
	var camera: NotchMetrics.Cutout? { MacTop<EmptyView>.camera(model) }
	/// Nothing in the screen to grow from or hide behind: the M1 Air, the 13-inch Pro, the Neo,
	/// a second monitor.
	var isNotchless: Bool { camera == nil }
	/// A camera with screen all round it: a PROLED MacBook Pro.
	var hasIsland: Bool { camera?.isIsland == true }

	/// The shapes Gaze offers there, as the lock screen does: round an island Camera in
	/// Floating's place, the plain-screen set without a notch.
	var shapes: [Preferences.PanelShape] {
		isNotchless ? Preferences.PanelShape.notchless : Preferences.PanelShape.available(island: hasIsland)
	}
	/// A chosen shape as it shows there: Floating round an island is Camera, Camera floats
	/// where there is no island to grow out of.
	func resolve(_ shape: Preferences.PanelShape) -> Preferences.PanelShape {
		shape.resolved(island: hasIsland)
	}
	/// The shape About and the walkthrough show it in, the one made for that screen: the camera's
	/// pill growing into its square on a PROLED, the tab out of a notch, Floating on a screen
	/// with neither.
	var showcaseShape: Preferences.PanelShape {
		hasIsland ? .dynamicIsland : isNotchless ? .island : .notch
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
		// The panel made for the Mac drawn (PicturedScreen.showcaseShape): on a PROLED, the
		// camera's pill growing into its square; under a notch, the Notch tab; Floating where
		// the screen has neither.
		model.shape = PicturedScreen().showcaseShape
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
		macTop
			// The Device Preview tool can switch Macs while this is on screen: the panel takes the
			// shape that Mac uses (round its camera, under its notch, or floating).
			.onChange(of: PicturedScreen(), initial: false) { _, shown in model.shape = shown.showcaseShape }
	}

	private var macTop: some View {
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
	/// `airFlat` and `proFlat` are the M1 Air and the 13-inch Pro: no notch, deeper bezels.
	enum Family { case air, pro, neo, airFlat, proFlat }

	struct Look {
		let family: Family
		let colour: String
		/// The 15-inch Air or the 16-inch Pro.
		let isLarge: Bool
		/// A PROLED Pro, when the Device Preview tool asks for one (a real one is told by its screen).
		var proled = false

		/// The Device Preview tool's name for a Mac: "air:midnight", "air15:starlight",
		/// "air-2020", "pro:space-black", "pro16:silver", "proled:silver", "pro-13", "neo:citrus".
		init?(preview: String) {
			let parts = preview.split(separator: ":").map(String.init)
			let kind = parts.first ?? "", colour = parts.count > 1 ? parts[1] : "silver"
			switch kind {
			case "air", "air15": self.init(family: .air, colour: parts.count > 1 ? colour : "midnight", isLarge: kind == "air15")
			case "air-2020": self.init(family: .airFlat, colour: "silver", isLarge: false)
			case "pro", "pro16": self.init(family: .pro, colour: parts.count > 1 ? colour : "space-black", isLarge: kind == "pro16")
			case "proled", "proled16": self.init(family: .pro, colour: parts.count > 1 ? colour : "space-black", isLarge: kind == "proled16", proled: true)
			case "pro-13": self.init(family: .proFlat, colour: "silver", isLarge: false)
			case "neo": self.init(family: .neo, colour: colour, isLarge: false)
			default: return nil
			}
		}

		init(family: Family, colour: String, isLarge: Bool, proled: Bool = false) {
			self.family = family; self.colour = colour; self.isLarge = isLarge; self.proled = proled
		}

		@MainActor var file: String {
			switch family {
			case .airFlat: "lid-air-2020"
			case .proFlat: "lid-pro-13"
			case .air: "lid-air-\(colour)"
			case .pro: MacLid.isProled
				? (colour == "silver" ? "device-macbook-top-proled-silver" : "device-macbook-top-proled")
				: "lid-pro-\(colour)"
			case .neo: "lid-neo-\(colour)"
			}
		}
	}

	/// A PROLED Pro: named so by the tool, or told by a camera island in one of its screens.
	static var isProled: Bool {
		if let look = current, DevicePreview.shared.model != nil { return look.proled }
		return NSScreen.screens.contains { NotchMetrics.cutout(on: $0)?.isIsland == true }
	}

	/// This Mac, unless the Device Preview tool names another.
	static var current: Look? { DevicePreview.shared.model.flatMap(Look.init(preview:)) ?? detected }

	static let detected: Look? = {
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
		// The M1 Air and the 13-inch Pros have no notch and a deeper bezel: their own lids.
		if name.hasPrefix("MacBook Air"), name.contains("M1") {
			return Look(family: .airFlat, colour: "silver", isLarge: false)
		}
		if name.hasPrefix("MacBook Pro"), name.contains("13-inch") {
			return Look(family: .proFlat, colour: "silver", isLarge: false)
		}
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

/// The top of a Studio Display XDR at real size, drawn rather than photographed: a glass
/// front with a soft reflection running to a thin aluminium edge, the camera in the middle,
/// and the screen starting below. Laid out like the lid crops (1000 by 450 points, the screen's
/// top edge `screenTop` down, everything under it clear) and rendered once at three times.
struct DisplayTopArt: View {
	static let screenTop: CGFloat = 46
	static let size = CGSize(width: 1000, height: 450)

	@MainActor static let image: NSImage? = {
		let renderer = ImageRenderer(content: DisplayTopArt())
		renderer.scale = 3
		return renderer.nsImage
	}()

	var body: some View {
		ZStack(alignment: .top) {
			Color.clear
			VStack(spacing: 0) {
				ZStack {
					// The glass: near black, a shade lighter at the top where it catches the room.
					LinearGradient(colors: [Color(white: 0.13), Color(white: 0.05), Color(white: 0.03)],
						startPoint: .top, endPoint: .bottom)
					// A long, soft reflection across the glass.
					LinearGradient(colors: [.white.opacity(0.0), .white.opacity(0.07), .white.opacity(0.0)],
						startPoint: UnitPoint(x: 0.2, y: 0), endPoint: UnitPoint(x: 0.8, y: 1))
					// The camera: a dark lens in a faint ring, with a hint of blue coating.
					ZStack {
						Circle().fill(Color(white: 0.015)).frame(width: 9, height: 9)
						Circle().strokeBorder(Color(white: 0.24), lineWidth: 0.8).frame(width: 9, height: 9)
						Circle().fill(RadialGradient(colors: [Color(red: 0.3, green: 0.4, blue: 0.75).opacity(0.8), .clear],
							center: .center, startRadius: 0, endRadius: 2.2))
							.frame(width: 4.4, height: 4.4)
							.offset(x: -0.7, y: -0.7)
					}
					.offset(y: 1)
				}
				.frame(height: Self.screenTop)
				// The aluminium edge above the glass: bright along its top, darker underneath.
				.overlay(alignment: .top) {
					LinearGradient(colors: [Color(white: 0.86), Color(white: 0.6), Color(white: 0.32)],
						startPoint: .top, endPoint: .bottom)
						.frame(height: 2.2)
				}
				// Where the glass meets the screen: a hairline shadow, as the panel sits under it.
				.overlay(alignment: .bottom) {
					Color.black.opacity(0.6).frame(height: 0.8)
				}
				Spacer(minLength: 0)
			}
		}
		.frame(width: Self.size.width, height: Self.size.height)
	}
}
