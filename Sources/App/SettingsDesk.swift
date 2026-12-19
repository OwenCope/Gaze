import AVFoundation
import AppKit
import ApplicationServices
import CoreImage
import FinderSync
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// This Mac's desktop picture behind the About header's Mac, out of focus, so the Mac in
/// front reads as an object standing on it rather than as more of the same picture.
struct AboutDesk: View {
	var blur: CGFloat = 28
	var dim: Double = 0.18
	@State private var wallpaper = DesktopWallpaper.shared
	/// The same picture blurred once, small, and kept. Blurring the whole picture live on every
	/// frame cost the pages that slide over it their smoothness, and something this soft loses
	/// nothing at this size. Until it's ready, the live blur.
	@State private var soft: NSImage?

	var body: some View {
		ZStack {
			if let image = wallpaper.image ?? wallpaper.darkTile {
				GeometryReader { proxy in
					Group {
						if let soft {
							Image(nsImage: soft).resizable().scaledToFill()
						} else {
							Image(nsImage: image).resizable().scaledToFill().blur(radius: blur, opaque: true)
						}
					}
					.frame(width: proxy.size.width, height: proxy.size.height)
					.clipped()
				}
				.task(id: DeskBlur.Key(image: image, blur: blur)) { soft = await DeskBlur.soft(image, blur: blur) }
				Color.black.opacity(dim)
			} else {
				// A desktop with no picture of itself (a live wallpaper like the Macintosh one):
				// a soft field of Gaze's own colour, fading to dark, not a black hole.
				let colour = AppColour.color(for: Preferences.shared.appColour) ?? .accentColor
				LinearGradient(colors: [colour.opacity(0.6), colour.opacity(0.28), .black.opacity(0.9)],
					startPoint: .top, endPoint: .bottom)
					.background(.black)
			}
		}
		.accessibilityHidden(true)
		.allowsHitTesting(false)
	}
}

/// Desk pictures blurred once and kept, a few at a time.
@MainActor
enum DeskBlur {
	struct Key: Hashable {
		let image: ObjectIdentifier
		let blur: CGFloat
		init(image: NSImage, blur: CGFloat) { self.image = ObjectIdentifier(image); self.blur = blur }
	}
	private static var kept: [(key: Key, image: NSImage)] = []
	/// Wide enough for a picture this soft at any window size.
	private static let width: CGFloat = 720

	static func soft(_ image: NSImage, blur: CGFloat) async -> NSImage? {
		let key = Key(image: image, blur: blur)
		if let found = kept.first(where: { $0.key == key }) { return found.image }
		guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
		let picture = Picture(image: source)
		let width = Self.width, context = Self.context
		let made = await Task.detached(priority: .utility) { () -> CGImage? in
			let input = CIImage(cgImage: picture.image)
			let scale = min(1, width / input.extent.width)
			let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
			// The page is about a thousand points wide; the live blur's radius was in those points.
			let radius = blur * width / 1000
			guard let blurred = CIFilter(name: "CIGaussianBlur", parameters: [
				kCIInputImageKey: small.clampedToExtent(), kCIInputRadiusKey: radius])?.outputImage
			else { return nil }
			return context.context.createCGImage(blurred, from: small.extent)
		}.value
		guard let made else { return nil }
		let result = NSImage(cgImage: made, size: NSSize(width: made.width, height: made.height))
		kept.append((key, result))
		if kept.count > 4 { kept.removeFirst() }
		return result
	}

	/// Core Image's context is safe to use from any thread.
	private struct Context: @unchecked Sendable { let context: CIContext }
	private static let context = Context(context: CIContext(options: [.cacheIntermediates: false]))

	private struct Picture: @unchecked Sendable { let image: CGImage }
}

/// This Mac's desktop picture, blurred until it is only its colours.
struct SettingsDesk: View {
	/// The picture as it is, rather than out of focus.
	var sharp = false
	@State private var desktop = DesktopWallpaper.shared
	@Environment(\.colorScheme) private var colorScheme

	var body: some View {
		if sharp, let image = desktop.image {
			GeometryReader { proxy in
				Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
					.frame(width: proxy.size.width, height: proxy.size.height)
					.clipped()
			}
			.accessibilityHidden(true)
		} else if let tile = colorScheme == .dark ? desktop.darkTile : desktop.lightTile {
			GeometryReader { proxy in
				Image(nsImage: tile).resizable().scaledToFill()
					.frame(width: proxy.size.width, height: proxy.size.height)
					.blur(radius: 38, opaque: true)
					.clipped()
			}
			.accessibilityHidden(true)
		}
	}
}
