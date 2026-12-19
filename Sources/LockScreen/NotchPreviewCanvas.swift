import AppKit
import SwiftUI

struct NotchPreviewCanvas: View {
	let model: NotchCapsuleModel
	var widthAdjust: Double = 0
	var heightAdjust: Double = 0
	var wallpaper: NSImage?
	var background: Color = Color(nsColor: .underPageBackgroundColor)
	/// A screen that isn't this one: a device in a picture, with its own camera.
	var screen: NotchMetrics.Cutout?? = nil
	/// False when the picture around the canvas has the real notch in it already. A drawn
	/// notch under a photographed one never matches it exactly: their edges sat a pixel
	/// apart at the foot of the panel.
	var drawsNotch = true
	/// Where the panel view really sits in the canvas, measured, so its glass crop lines up.
	@State private var panelFrame: CGRect = .zero

	private var panelSize: CGSize {
		switch model.shape {
		case .attached: CGSize(width: 278 + widthAdjust, height: 128 + heightAdjust)
		case .notch: CGSize(width: 180 + widthAdjust, height: 180 + heightAdjust)
		case .dynamicIsland: CGSize(width: IslandMetrics.windowWidth + widthAdjust, height: 32 + IslandMetrics.dropHeight + heightAdjust)
		case .island: CGSize(width: DynamicIslandMetrics.maxWidth + 8 + widthAdjust, height: 32 + DynamicIslandMetrics.dropHeight + heightAdjust)
		}
	}

	var body: some View {
		let thisMac = NSScreen.main.map { NotchMetrics.cutout(on: $0) } ?? NotchMetrics.Cutout(size: CGSize(width: 180, height: 32))
		let cutout = screen ?? thisMac
		let island = cutout.flatMap { $0.isIsland ? $0 : nil }
		let hasNotch = cutout != nil
		// The panel is built round the notch it is shown under, at that notch's size.
		let notch = cutout.flatMap { $0.isIsland ? nil : $0.size } ?? CGSize(width: 180, height: 32)
		// Under a photographed lid the panel starts a few points up, under the bezel.
		let lift: CGFloat = drawsNotch ? 0 : 3
		return GeometryReader { geometry in
			ZStack(alignment: .top) {
				background
				if let wallpaper {
					Image(nsImage: wallpaper)
						.resizable()
						.scaledToFill()
						.frame(width: geometry.size.width, height: geometry.size.height)
						.clipped()
				}
				// Under a photographed lid the panel starts a few points up, under the bezel: edge
				// to edge, the soft edges let a hairline of wallpaper through, and the glass's lit
				// rim along its top showed as a line beside the notch. It grows up rather than
				// moving up, so its foot stays level with the photographed notch's.
				NotchCapsule(model: model, width: panelSize.width,
					height: panelSize.height + lift,
					notchInset: notch.height + lift, cutoutWidth: island?.size.width ?? notch.width, hasNotch: hasNotch, islandCutout: island,
					hiddenTop: lift)
					.onGeometryChange(for: CGRect.self) { $0.frame(in: .named("notchPreview")) } action: {
						panelFrame = $0
					}
					.padding(.top, -lift)
				if let island {
					Capsule().fill(.black)
						.frame(width: island.size.width, height: island.size.height)
						.padding(.top, island.top)
				} else if hasNotch, drawsNotch {
					UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9)
						.fill(.black)
						.frame(width: notch.width, height: notch.height)
				}
			}
			.frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
			// Clipped to the canvas, but for the few points the panel reaches up under the bezel:
			// cut off at the canvas's own top, its edge lay on the photo's edge, and two soft edges on
			// one line let a hairline of wallpaper through beside the notch.
			.mask { Rectangle().padding(.top, -lift) }
			.coordinateSpace(.named("notchPreview"))
			// The lock screen draws its glass from the wallpaper (WallpaperGlass); give the
			// preview the same backdrop, cut from the wallpaper shown here, so it matches.
			.task(id: "\(geometry.size)|\(panelFrame)|\(wallpaper.map { ObjectIdentifier($0).hashValue } ?? 0)") {
				guard !panelFrame.isEmpty, let source = Self.source(wallpaper) else {
					model.backdrop = nil
					return
				}
				// Cut in the background, as the lock screen's panel is: the blur held the page up
				// while it opened, four times over on Appearance with its three thumbnails.
				let canvas = geometry.size, panel = panelFrame
				let backdrop = await Task.detached(priority: .userInitiated) {
					GlassBackdrop.make(from: source, canvas: canvas, rect: panel)
				}.value
				guard !Task.isCancelled else { return }
				model.backdrop = backdrop
			}
		}
	}

	/// The wallpaper as Core Graphics wants it, worked out once per picture rather than on
	/// every cut.
	/// Holds the picture itself, so the check is on the very same image and never on an
	/// address a newer one could reuse. One at a time: a new wallpaper replaces it.
	@MainActor private static var cached: (wallpaper: NSImage, image: CGImage)?

	@MainActor private static func source(_ wallpaper: NSImage?) -> CGImage? {
		guard let wallpaper else { return nil }
		if let cached, cached.wallpaper === wallpaper { return cached.image }
		guard let image = wallpaper.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
		cached = (wallpaper, image)
		return image
	}
}
