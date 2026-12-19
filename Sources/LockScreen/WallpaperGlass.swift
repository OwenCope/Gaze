import AppKit
import CoreImage
import ImageIO
import SwiftUI

/// The wallpaper behind the panel's window, cut out, for drawing glass by hand.
///
/// System glass and materials sample the compositor, and the panel's window lives in its own
/// lock screen space with nothing behind it there — so `.glassEffect` and `.ultraThinMaterial`
/// came out as an opaque grey slab. The wallpaper the person actually sees is a file on disk,
/// so the glass is drawn from that instead.
struct GlassBackdrop: @unchecked Sendable {
	/// Crop covering the whole window plus `margin` on every side, for the lens to pull from.
	let image: CGImage
	/// Pixels per point, for `Image(decorative:scale:)`.
	let scale: CGFloat
	/// The crop's size in points, the window's plus `margin` each side.
	let size: CGSize

	/// Barely any blur: the glass refracts a sharp picture and frosts it lightly itself.
	static let blurRadius: CGFloat = 1
	/// Wallpaper beyond the window's edges, in points, that the rim of the lens bends in.
	static let margin: CGFloat = 32
	/// Coordinate space of the whole panel view, which the crop is cut to match.
	static let space = "gazeGlassPanel"
	/// False draws the glass with Gaze's own shader instead of Apple's material.
	nonisolated(unsafe) static var usesSystemGlass = true

	/// The crop for `rect`, in top-left points on a canvas of `canvas` points that the image
	/// fills (aspect-fill, centred: the desktop's default "Fill Screen").
	/// One context for every cut. Making a fresh one each time cost more than the blur, and a
	/// Core Image context is safe to share between threads.
	private static let context = CIContext(options: [.cacheIntermediates: false])

	static func make(from source: CGImage, canvas: CGSize, rect: CGRect) -> GlassBackdrop? {
		let pixels = CGSize(width: source.width, height: source.height)
		guard canvas.width > 0, canvas.height > 0, rect.width > 0, rect.height > 0 else { return nil }
		// Aspect-fill: the axis with fewer pixels per point decides the scale.
		let k = min(pixels.width / canvas.width, pixels.height / canvas.height)
		let origin = CGPoint(
			x: (pixels.width - canvas.width * k) / 2, y: (pixels.height - canvas.height * k) / 2)
		let padded = rect.insetBy(dx: -margin, dy: -margin)
		let crop = CGRect(
			x: origin.x + padded.minX * k, y: origin.y + padded.minY * k,
			width: padded.width * k, height: padded.height * k
		).integral
		// CIImage is bottom-left; flip the crop rather than the picture.
		let ciCrop = CGRect(
			x: crop.minX, y: pixels.height - crop.maxY, width: crop.width, height: crop.height)
		let blurred = CIImage(cgImage: source)
			.clampedToExtent()
			.applyingGaussianBlur(sigma: Double(blurRadius * k / 2))
			.cropped(to: ciCrop)
		guard let image = context.createCGImage(blurred, from: ciCrop) else { return nil }
		return GlassBackdrop(image: image, scale: k, size: padded.size)
	}

	/// The picture the screen is actually showing. A light-and-dark wallpaper holds both in one
	/// file; always taking the first frame cut the glass from the light picture over a dark
	/// lock screen, so what showed through was not what was behind.
	static func loadImage(_ url: URL) -> CGImage? {
		guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
		let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
		return CGImageSourceCreateImageAtIndex(source, frameIndex(of: source, dark: dark), nil)
	}

	/// Which frame of a light-and-dark wallpaper is the one for this appearance.
	private static func frameIndex(of source: CGImageSource, dark: Bool) -> Int {
		guard CGImageSourceGetCount(source) > 1,
			let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
			let text = CGImageMetadataCopyStringValueWithPath(metadata, nil, "apple_desktop:apr" as CFString) as String?,
			let data = Data(base64Encoded: text),
			let frames = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Int],
			let index = frames[dark ? "d" : "l"], index < CGImageSourceGetCount(source)
		else { return 0 }
		return index
	}
}

/// The panel outline as the glass shader sees it: a rounded box with its own top and bottom
/// radii, inset from the sides. Close enough for the flared notch shape, whose clip still
/// comes from the real `Shape`.
struct GlassOutline {
	var inset: CGFloat = 0
	var topRadius: CGFloat
	var bottomRadius: CGFloat
	/// Flush with the top of the screen: no glass edge there to bend or light.
	var openTop = false

	static func rounded(_ radius: CGFloat) -> GlassOutline {
		GlassOutline(topRadius: radius, bottomRadius: radius)
	}

	/// The shader clamps radii to half the short side, so this is a capsule at any size.
	static let capsule = GlassOutline.rounded(10_000)

	static func panel(_ shape: NotchPanelShape) -> GlassOutline {
		GlassOutline(
			inset: shape.topRadius, topRadius: 0, bottomRadius: shape.bottomRadius, openTop: true)
	}
}

/// Apple's own Liquid Glass over the wallpaper, on a screen where it has nothing to look at.
///
/// The system's glass bends whatever its own window has drawn beneath it. On the lock screen
/// that is nothing, so this draws the piece of wallpaper the panel covers first, in exactly the
/// place it has on screen, and lays the real material over it. The picture runs `margin` past
/// the panel so the rim has something to pull in, and all of it is cut to the panel at the end.
struct SystemGlass<S: Shape>: View {
	/// The wallpaper behind the window, or nil for the window server's live glass.
	let backdrop: GlassBackdrop?
	let shape: S
	let outline: GlassOutline
	/// 0 to 1. How much of the glass is left clear of black.
	var transparency: Double
	/// A colour in the glass itself.
	var colour: Color?
	var strength: Double = 0.4
	/// How far down the black runs, 0 to 1.
	var reach: Double = 0.5
	/// How far down the screen's own black reaches: the height of the notch.
	var notch: CGFloat = 0
	/// The wallpaper is light: white marks need a little more behind them.
	var lightBehind = false
	/// The panel starts as the hardware does, black, even when it floats clear of the edge.
	var startsBlack = false
	/// 1 is the hardware's own black all over, which is how the island rests.
	var solid: Double = 0

	var body: some View {
		GeometryReader { proxy in
			let frame = proxy.frame(in: .named(GlassBackdrop.space))
			let margin = GlassBackdrop.margin
			let size = proxy.size
			ZStack(alignment: .topLeading) {
				if let backdrop {
					Image(decorative: backdrop.image, scale: backdrop.scale)
						.resizable()
						.frame(width: backdrop.size.width, height: backdrop.size.height)
						.offset(x: -frame.minX, y: -frame.minY)
						.frame(width: size.width + margin * 2, height: size.height + margin * 2, alignment: .topLeading)
						.clipped()
						.offset(x: -margin, y: -margin)
						.frame(width: size.width, height: size.height, alignment: .topLeading)
					// In a container of its own. Left to the panel's, the glass is drawn over everything
					// in there at once, and bends the face and the lock along with the wallpaper.
					GlassEffectContainer {
						Color.clear.glassEffect(
							colour.map { Glass.clear.tint($0.opacity(strength)) } ?? .clear,
							in: PastTheTop(shape: shape, outline: outline))
					}
				} else {
					LiveGlass(outline: outline, tint: colour.map { NSColor($0).withAlphaComponent(strength) })
						.frame(width: size.width, height: size.height)
				}
			}
			.frame(width: size.width, height: size.height)
			// A panel hanging from the notch starts as the notch: black where they meet, turning
			// to glass on the way down. The cutout has no edge to see that way.
			.overlay { if outline.openTop || startsBlack { fall(height: size.height) } else { Color.black.opacity(0.08 + black * 0.7) } }
			.overlay { Color.black.opacity(solid) }
			.compositingGroup()
			.clipShape(shape)
		}
		.allowsHitTesting(false)
	}

	/// The black left over the glass. White marks sit on it, so a bright picture keeps more.
	private var black: Double {
		min(0.85, (1 - min(1, max(0, transparency))) * 0.5 + (lightBehind ? 0.16 : 0))
	}

	private func fall(height: CGFloat) -> some View {
		let top = min(0.9, max(0, notch) / max(1, height))
		let spread = 0.35 + min(1, max(0, reach)) * 1.3
		func stop(_ along: Double, _ amount: Double) -> Gradient.Stop {
			.init(color: .black.opacity(black + (1 - black) * amount), location: min(1, top + (1 - top) * along * spread))
		}
		return LinearGradient(
			stops: [.init(color: .black, location: 0), stop(0, 1), stop(0.22, 0.86), stop(0.45, 0.52), stop(0.7, 0.18), stop(0.9, 0.02), stop(1, 0)],
			startPoint: .top, endPoint: .bottom)
	}
}

/// The panel's outline carried up off the screen when it hangs from the top edge, so the glass
/// has no rim up there to light.
///
/// The glass takes the panel's body only, between its flares. Turned into the glass's distance
/// field, the flares' inward curve came out in steps; they sit in the notch's solid black,
/// which is drawn to the full outline and keeps its curve smooth.
private struct PastTheTop<S: Shape>: Shape {
	let shape: S
	let outline: GlassOutline

	func path(in rect: CGRect) -> Path {
		guard outline.openTop else { return shape.path(in: rect) }
		// Clamped as NotchPanelShape clamps, so the body is the one it draws.
		let inset = max(0, min(outline.inset, rect.width / 2))
		let body = CGRect(x: rect.minX + inset, y: rect.minY - 60,
			width: max(0, rect.width - inset * 2), height: rect.height + 60)
		let bottom = max(0, min(outline.bottomRadius, body.width / 2, rect.height))
		return UnevenRoundedRectangle(bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, style: .continuous)
			.path(in: body)
	}
}

/// Liquid Glass drawn from a wallpaper crop by a Metal shader (LiquidGlass.metal): the sharp
/// picture behind, magnified slightly, bent and split into colour at the rim like thick
/// glass, lightly frosted, with a specular edge lit from the top left.
struct WallpaperGlass<S: Shape>: View {
	let backdrop: GlassBackdrop
	let shape: S
	let outline: GlassOutline
	/// Deepens the dimming over a light wallpaper, so white content keeps its contrast.
	var lightBehind = false

	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.colorSchemeContrast) private var contrast

	var body: some View {
		GeometryReader { proxy in
			let frame = proxy.frame(in: .named(GlassBackdrop.space))
			let margin = GlassBackdrop.margin
			let size = proxy.size
			// The crop's origin is `margin` above and left of the window's.
			Image(decorative: backdrop.image, scale: backdrop.scale)
				.resizable()
				.saturation(1.0)
				.frame(width: backdrop.size.width, height: backdrop.size.height)
				.offset(x: -frame.minX, y: -frame.minY)
				.frame(
					width: size.width + margin * 2, height: size.height + margin * 2,
					alignment: .topLeading)
				.clipped()
				.layerEffect(
					ShaderLibrary.liquidGlass(
						.float2(size),
						.float(outline.inset),
						.float(outline.topRadius),
						.float(outline.bottomRadius),
						.float(outline.openTop ? 1 : 0),
						.float(margin),
						.float(colorScheme == .dark ? 1 : 0),
						.float(contrast == .increased ? 1 : 0),
						.float(lightBehind ? 1 : 0)),
					maxSampleOffset: CGSize(width: margin, height: margin))
				.frame(width: size.width, height: size.height)
				.clipShape(shape)
				.overlay {
					// Uniform dim over a light wallpaper, where edge shading alone leaves the centre washed out.
					// Kept light: at 0.35 it flattened the panel into the same grey as the bloom above.
					if lightBehind {
						shape.fill(.black.opacity(0.18))
					}
				}
				// Crisp edge over the dim, so the panel keeps a defined outline.
				.overlay {
					shape.stroke(
						LinearGradient(
							colors: [.white.opacity(0.28), .white.opacity(0.08), .white.opacity(0.18)],
							startPoint: .top, endPoint: .bottom),
						lineWidth: 1)
				}
		}
		.allowsHitTesting(false)
	}
}

extension Color {
	/// "RRGGBB", or nil for anything else: an empty string is how no tint is stored.
	init?(notchHex hex: String) {
		guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
		self.init(.sRGB, red: Double(value >> 16) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
	}

	var notchHex: String {
		guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "" }
		return String(format: "%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
	}
}
