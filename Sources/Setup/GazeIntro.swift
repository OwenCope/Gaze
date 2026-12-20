import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import SwiftUI

/// Gaze showing itself each time the walkthrough opens.
///
/// At first there is the window's own colour. A point of colour wakes in the middle and floods
/// it, a white point splits into four that run out to where the corners of the Face ID frame
/// go, the corners draw themselves, then the eyes, the nose and the smile, over faint guides.
/// The colour closes up into Gaze's icon, its name settles underneath in glass, and the two
/// rise together, the icon growing a little, to where the welcome page has them. The intro's
/// ground then goes and the welcome page is simply there.
///
/// Every colour comes from the desktop picture (`WallpaperTint`), and it is all drawn live,
/// so any colour costs nothing. Never under Reduce Motion. Everything is a function of time,
/// so any moment of it can be drawn on its own.
struct GazeIntro: View {
	/// The icon's mark in the unlock animation's colour, on visits after the first; nil is
	/// Gaze's own orange icon.
	var markColour: Color? = nil
	var onFinish: () -> Void
	@State private var start: Date?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	/// The rise into place ends at 5.5 seconds.
	static let duration: TimeInterval = 5.6

	/// Whether it plays: every time the walkthrough opens, unless motion is reduced.
	static var isDue: Bool {
		!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
	}

	var body: some View {
		TimelineView(.animation(paused: start == nil)) { context in
			GazeIntroFrame(time: start.map { context.date.timeIntervalSince($0) } ?? 0, markColour: markColour)
		}
		.onAppear {
			guard !reduceMotion else { onFinish(); return }
			start = .now
			DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration) { onFinish() }
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Gaze")
	}
}

// MARK: - The desktop's colour

/// The desktop picture's colour, averaged, and the shades of it the welcome window and the
/// intro use: deep in Dark Mode, pale in Light Mode, lively for the intro's flood.
@MainActor enum WallpaperTint {
	private static var cache: (source: NSImage, hsb: (CGFloat, CGFloat, CGFloat))?

	/// Hue, saturation and brightness of the picture's main colour: the one that covers most
	/// of it, favouring colour over grey. A plain average of a sky over sand came out a blue
	/// grey that was neither; Core Image's k-means finds the picture's few main colours and how
	/// much of it each covers, on the GPU, once per picture.
	static func average(of image: NSImage?) -> (h: CGFloat, s: CGFloat, b: CGFloat)? {
		guard let image else { return nil }
		if let cache, cache.source === image { return cache.hsb }
		guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
		let input = CIImage(cgImage: cg)
		let clusters = 5
		guard let means = CIFilter(name: "CIKMeans", parameters: [
			kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent),
			"inputCount": clusters, "inputPasses": 6, "inputPerceptual": true,
		])?.outputImage else { return nil }
		// One pixel per main colour: its colour, and in its alpha how much of the picture it covers.
		var pixels = [Float](repeating: 0, count: clusters * 4)
		CIContext(options: [.workingColorSpace: NSNull()]).render(means, toBitmap: &pixels, rowBytes: clusters * 16,
			bounds: CGRect(x: 0, y: 0, width: clusters, height: 1), format: .RGBAf, colorSpace: nil)
		var best: (score: CGFloat, hsb: (CGFloat, CGFloat, CGFloat))?
		for index in 0..<clusters {
			let weight = CGFloat(pixels[index * 4 + 3])
			guard weight > 0.04 else { continue }
			let colour = NSColor(srgbRed: CGFloat(pixels[index * 4]), green: CGFloat(pixels[index * 4 + 1]),
				blue: CGFloat(pixels[index * 4 + 2]), alpha: 1)
			var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
			colour.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
			// The most colourful of the colours that cover a real part of it: sand over a pale
			// sky, not the pale sky because there's more of it.
			let score = weight * s
			if best == nil || score > best!.score { best = (score, (h, s, b)) }
		}
		guard let hsb = best?.hsb else { return nil }
		cache = (image, hsb)
		return hsb
	}

	/// The window glass's tint. Without a picture, the plain dark and light glass.
	static func glass(of image: NSImage?, dark: Bool) -> Color {
		guard let (h, s, _) = average(of: image) else { return dark ? .black.opacity(0.42) : .white.opacity(0.32) }
		return dark
			? Color(hue: h, saturation: min(s * 1.2, 0.7), brightness: 0.2).opacity(0.62)
			: Color(hue: h, saturation: min(s * 0.45, 0.3), brightness: 0.98).opacity(0.5)
	}

	/// The ground the intro starts on: close to what the window's glass looks like, so when it
	/// goes at the end the glass under it is hardly a change.
	static func ground(of image: NSImage?, dark: Bool) -> Color {
		guard let (h, s, _) = average(of: image) else { return dark ? Color(white: 0.055) : Color(white: 0.94) }
		return dark
			? Color(hue: h, saturation: min(s * 1.1, 0.6), brightness: 0.12)
			: Color(hue: h, saturation: min(s * 0.35, 0.22), brightness: 0.95)
	}

	/// The app's own colour (Appearance › Colour), handed in at launch; nil when it follows the Mac.
	static var accentSource: (@MainActor () -> Color?)?

	/// The intro's flood: the app's colour when one is picked, so the intro matches the window
	/// it opens in; otherwise the desktop picture's.
	static func introFlood(of image: NSImage?) -> (top: Color, foot: Color) {
		guard let accent = accentSource?(), let rgb = NSColor(accent).usingColorSpace(.sRGB) else { return flood(of: image) }
		var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
		rgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
		return (Color(hue: h, saturation: s * 0.85, brightness: min(1, b * 1.08 + 0.04)),
			Color(hue: h, saturation: min(1, s * 1.05), brightness: b * 0.8))
	}

	/// The flood the face is drawn on, top and foot: the picture's colour made vivid. A grey
	/// desktop has no colour to give, so it is Face ID's blue.
	static func flood(of image: NSImage?) -> (top: Color, foot: Color) {
		guard let (h, s, _) = average(of: image), s > 0.12 else {
			return (Color(red: 0.25, green: 0.64, blue: 1), Color(red: 0.06, green: 0.42, blue: 0.98))
		}
		let saturation = max(0.55, min(s * 1.5, 0.85))
		return (Color(hue: h, saturation: saturation * 0.85, brightness: 0.92),
			Color(hue: h, saturation: saturation, brightness: 0.74))
	}
}

// MARK: - The icon and its name, where the intro ends and the welcome page begins

/// A word's own outline as a shape, so glass can take the shape of the letters.
struct TextOutline: Shape {
	let text: String
	var size: CGFloat
	var weight: NSFont.Weight = .bold

	nonisolated(unsafe) private static var outlines: [String: CGPath] = [:]

	func path(in rect: CGRect) -> Path {
		// Built once per word and size: Core Text's glyph paths were rebuilt every frame of the
		// intro while the glass name rose.
		let key = "\(text)|\(size)|\(weight.rawValue)"
		let outline = Self.outlines[key] ?? {
			let made = Self.makeOutline(text: text, size: size, weight: weight)
			Self.outlines[key] = made
			return made
		}()
		let bounds = outline.boundingBoxOfPath
		var place = CGAffineTransform(translationX: rect.midX - bounds.midX, y: rect.midY + bounds.midY).scaledBy(x: 1, y: -1)
		return Path(outline.copy(using: &place) ?? outline)
	}

	private static func makeOutline(text: String, size: CGFloat, weight: NSFont.Weight) -> CGPath {
		let font = NSFont.systemFont(ofSize: size, weight: weight)
		let line = CTLineCreateWithAttributedString(NSAttributedString(string: text,
			attributes: [.font: font, .kern: -size * 0.012]))
		let outline = CGMutablePath()
		for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
			let count = CTRunGetGlyphCount(run)
			var glyphs = [CGGlyph](repeating: 0, count: count)
			var positions = [CGPoint](repeating: .zero, count: count)
			CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
			CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
			let attributes = CTRunGetAttributes(run) as NSDictionary
			let runFont = attributes[kCTFontAttributeName as String].map { $0 as! CTFont } ?? font as CTFont
			for index in 0..<count {
				guard let glyph = CTFontCreatePathForGlyph(runFont, glyphs[index], nil) else { continue }
				outline.addPath(glyph, transform: CGAffineTransform(translationX: positions[index].x, y: positions[index].y))
			}
		}
		// Core Text draws y-up from the baseline: flipped and centred in `path(in:)`.
		return outline
	}
}

/// "Gaze" in Liquid Glass, the letters themselves the glass: lit at their edges, lighter in
/// Dark Mode and darker in Light Mode so the word reads on the window's glass either way.
struct GlassName: View {
	var size: CGFloat = 46
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency

	var body: some View {
		let outline = TextOutline(text: "Gaze", size: size)
		let dark = colorScheme == .dark
		Group {
			if reduceTransparency {
				outline.fill(dark ? Color.white : Color.black)
			} else {
				Color.clear.glassEffect(.regular.tint(dark ? .white.opacity(0.55) : .black.opacity(0.42)), in: outline)
			}
		}
		.frame(width: size * 3, height: size * 1.3)
		.accessibilityHidden(true)
	}
}

/// The welcome page's picture: the icon a little bigger than the intro shows it, and the name
/// under it, both exactly where the intro leaves them, so the hand-over is invisible.
struct WelcomeMark: View {
	var markColour: Color? = nil
	static let iconSide: CGFloat = 150
	static let iconCentreY: CGFloat = 152
	static let nameSize: CGFloat = 46
	/// From the icon's foot to the middle of its name.
	static let nameGap: CGFloat = 42
	static var nameCentreY: CGFloat { iconCentreY + iconSide / 2 + nameGap }

	var body: some View {
		let x = GazeTourSizing.panelWidth / 2
		ZStack(alignment: .topLeading) {
			if let markColour {
				DrawnGazeIcon(side: Self.iconSide, colour: markColour)
					.position(x: x, y: Self.iconCentreY)
			} else if let icon = NSApp.applicationIconImage {
				Image(nsImage: icon)
					.resizable()
					.interpolation(.high)
					.frame(width: Self.iconSide / IntroShape.iconFill, height: Self.iconSide / IntroShape.iconFill)
					.position(x: x, y: Self.iconCentreY)
			}
			GlassName(size: Self.nameSize)
				.position(x: x, y: Self.nameCentreY)
		}
		.frame(width: GazeTourSizing.panelWidth, alignment: .topLeading)
		.frame(maxHeight: .infinity, alignment: .top)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Gaze")
	}
}

// MARK: - One moment of the intro

/// One moment of the intro, drawn to fill whatever it is given.
struct GazeIntroFrame: View {
	let time: TimeInterval
	var markColour: Color? = nil
	@State private var wallpaper = DesktopWallpaper.shared
	@Environment(\.colorScheme) private var colorScheme

	var body: some View {
		GeometryReader { proxy in
			let size = proxy.size
			let shape = IntroShape(time: time, size: size)
			let flood = colours.flood
			ZStack {
				// Drawn on the GPU: Canvas alone rasterises on the CPU, the whole window's
				// gradient every frame, and dropped frames as the field closed into the icon.
				Canvas { context, _ in draw(shape, flood: flood, in: &context) }
					.drawingGroup()
				// The real icon over the drawn one as they meet, so it ends on Gaze's exact icon.
				if markColour == nil, shape.realIcon > 0, let icon = NSApp.applicationIconImage {
					Image(nsImage: icon)
						.resizable()
						.interpolation(.high)
						.frame(width: shape.iconRect.width / IntroShape.iconFill, height: shape.iconRect.height / IntroShape.iconFill)
						.position(x: shape.iconRect.midX, y: shape.iconRect.midY)
						.opacity(shape.realIcon)
				}
				if shape.name > 0 {
					GlassName(size: WelcomeMark.nameSize)
						.scaleEffect(shape.iconRect.width / WelcomeMark.iconSide)
						.position(x: shape.iconRect.midX, y: shape.nameCentreY + 8 * (1 - shape.name))
						.opacity(shape.name)
				}
			}
		}
		.background(colours.ground)
	}

	/// The flood and the ground, worked out once per picture and look rather than per frame.
	private var colours: (flood: (top: Color, foot: Color), ground: Color) {
		let key = "\(wallpaper.image.map { ObjectIdentifier($0).hashValue } ?? 0)|\(colorScheme == .dark)|\(markColour.map { "\($0)" } ?? "")"
		if let cached = Self.colourCache, cached.key == key { return cached.value }
		let value = (WallpaperTint.introFlood(of: wallpaper.image), WallpaperTint.ground(of: wallpaper.image, dark: colorScheme == .dark))
		Self.colourCache = (key, value)
		return value
	}
	@MainActor private static var colourCache: (key: String, value: (flood: (top: Color, foot: Color), ground: Color))?

	private func draw(_ shape: IntroShape, flood: (top: Color, foot: Color), in context: inout GraphicsContext) {
		// Once the real icon is over it, the drawn one has nothing left to show; in the owner's
		// colour there is no real icon, and the drawn one is the icon to the end.
		guard markColour != nil || shape.realIcon < 1 else { return }
		// The real icon's tile and mark follow the Mac's appearance, not Gaze's theme.
		let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"

		// The flood, from a point to the whole window, then down into the icon's tile.
		if shape.field > 0 {
			let colours = Gradient(colors: [flood.top, flood.foot])
			let tile = dark
				? Gradient(colors: [Color(red: 0.07, green: 0.075, blue: 0.085), .black])
				: Gradient(colors: [.white, Color(red: 0.96, green: 0.96, blue: 0.97)])
			let fieldPath: Path
			if shape.closing > 0 {
				fieldPath = Path(roundedRect: shape.fieldRect, cornerRadius: shape.fieldRadius, style: .continuous)
			} else {
				let r = shape.fieldDiscRadius
				fieldPath = Path(ellipseIn: CGRect(x: shape.center.x - r, y: shape.center.y - r, width: 2 * r, height: 2 * r))
			}
			let top = shape.fieldRect.origin, foot = CGPoint(x: shape.fieldRect.minX, y: shape.fieldRect.maxY)
			// No shadow while it closes: on the shrinking window it trailed a dark halo, and then
			// met the real icon's own, different one. The drawn icon that stays (the owner's
			// colour) takes the welcome page's shadow once it has become the icon.
			context.drawLayer { layer in
				if markColour != nil, shape.tileTurn > 0 {
					layer.addFilter(.shadow(color: .black.opacity(0.35 * shape.tileTurn), radius: 16, y: 8))
				}
				layer.fill(fieldPath, with: .linearGradient(colours, startPoint: top, endPoint: foot))
			}
			if markColour != nil, shape.tileTurn > 0 {
				context.opacity = shape.tileTurn
				context.fill(fieldPath, with: .linearGradient(tile, startPoint: top, endPoint: foot))
				context.opacity = 1
			}
		}

		// Faint guides, drawn round, gone as it closes up.
		if shape.guides > 0, shape.guideFade > 0 {
			context.opacity = 0.24 * shape.guideFade
			for radius in [0.33, 0.47] {
				let r = shape.markSide * radius
				var circle = Path()
				circle.addArc(center: shape.markCenter, radius: r, startAngle: .degrees(-90), endAngle: .degrees(270), clockwise: false)
				context.stroke(circle.trimmedPath(from: 0, to: shape.guides), with: .color(.white), lineWidth: 1)
			}
			let half = shape.markSide * 0.5
			var diagonals = Path()
			diagonals.move(to: CGPoint(x: shape.markCenter.x - half, y: shape.markCenter.y - half))
			diagonals.addLine(to: CGPoint(x: shape.markCenter.x + half, y: shape.markCenter.y + half))
			diagonals.move(to: CGPoint(x: shape.markCenter.x + half, y: shape.markCenter.y - half))
			diagonals.addLine(to: CGPoint(x: shape.markCenter.x - half, y: shape.markCenter.y + half))
			context.stroke(diagonals.trimmedPath(from: 0, to: shape.guides), with: .color(.white), lineWidth: 1)
			context.opacity = 1
		}

		// The white point, then four, running out to the corners.
		let dotRadius = shape.strokeWidth / 2
		if shape.dot > 0, shape.split == 0 {
			let r = dotRadius * 1.6 * shape.dot
			context.fill(Path(ellipseIn: CGRect(x: shape.markCenter.x - r, y: shape.markCenter.y - r, width: 2 * r, height: 2 * r)),
				with: .color(.white))
		}
		if shape.split > 0, shape.corners < 1 {
			for elbow in IntroShape.elbows {
				let end = shape.point(elbow)
				let p = CGPoint(x: shape.markCenter.x + (end.x - shape.markCenter.x) * shape.split,
					y: shape.markCenter.y + (end.y - shape.markCenter.y) * shape.split)
				let r = dotRadius * (1.6 - 0.6 * shape.split)
				context.opacity = 1 - shape.corners
				context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(.white))
				context.opacity = 1
			}
		}

		// The face, drawing itself: white on the flood, turning to the icon's own orange with the
		// tile. The same Display P3 stops as the mark in Resources/AppIcon.icon.
		let mark = dark
			? Gradient(colors: [Color(.displayP3, red: 1, green: 0.58, blue: 0.16), Color(.displayP3, red: 0.96, green: 0.42, blue: 0.02)])
			: Gradient(colors: [Color(.displayP3, red: 1, green: 0.46, blue: 0), Color(.displayP3, red: 0.76, green: 0.35, blue: 0)])
		let markInk = markColour.map { GraphicsContext.Shading.color($0) } ?? GraphicsContext.Shading.linearGradient(mark,
			startPoint: CGPoint(x: shape.markCenter.x, y: shape.markCenter.y - shape.markSide / 2),
			endPoint: CGPoint(x: shape.markCenter.x, y: shape.markCenter.y + shape.markSide / 2))
		let style = StrokeStyle(lineWidth: shape.strokeWidth, lineCap: .round, lineJoin: .round)
		var face = Path()
		if shape.corners > 0 {
			for corner in IntroShape.corners {
				face.addPath(shape.path(corner).trimmedPath(from: 0.5 - shape.corners / 2, to: 0.5 + shape.corners / 2))
			}
		}
		if shape.eyes > 0 { for eye in IntroShape.eyes { face.addPath(shape.path(eye).trimmedPath(from: 0, to: shape.eyes)) } }
		if shape.nose > 0 { face.addPath(shape.path(IntroShape.nose).trimmedPath(from: 0, to: shape.nose)) }
		if shape.smile > 0 { face.addPath(shape.path(IntroShape.smile).trimmedPath(from: 0, to: shape.smile)) }
		if !face.isEmpty {
			// White on the flood until the real icon takes over; turned to the owner's colour
			// only when the drawn icon is the one that stays.
			let turn = markColour != nil ? shape.tileTurn : 0
			if turn < 1 {
				context.opacity = 1 - turn
				context.stroke(face, with: .color(.white), style: style)
			}
			if turn > 0 {
				context.opacity = turn
				context.stroke(face, with: markInk, style: style)
			}
			context.opacity = 1
		}
	}
}

/// Where everything is at one moment.
struct IntroShape {
	let time: TimeInterval
	let size: CGSize

	/// The squircle fills this much of an icon image's canvas.
	static let iconFill: CGFloat = 0.805

	// MARK: The beats, each 0 to 1 over its own stretch of time.

	private func span(_ a: Double, _ b: Double) -> CGFloat { CGFloat(max(0, min(1, (time - a) / (b - a)))) }
	private static func smooth(_ t: CGFloat) -> CGFloat { t * t * (3 - 2 * t) }
	/// Smoother still at both ends: no jolt as the rise starts or lands.
	private static func smoother(_ t: CGFloat) -> CGFloat { t * t * t * (t * (6 * t - 15) + 10) }
	private static func easeOut(_ t: CGFloat) -> CGFloat { 1 - pow(1 - t, 3) }
	private static func easeInOut(_ t: CGFloat) -> CGFloat { t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }
	/// Past its mark a little, then back: a point arriving rather than appearing.
	private static func backOut(_ t: CGFloat) -> CGFloat {
		let c = 1.7; let x = Double(t) - 1
		return CGFloat(1 + (c + 1) * x * x * x + c * x * x)
	}

	var field: CGFloat { time >= 0.18 ? 1 : 0 }
	var fieldGrow: CGFloat { Self.easeInOut(span(0.18, 0.62)) }
	var dot: CGFloat { Self.backOut(span(0.55, 0.85)) }
	var split: CGFloat { Self.easeInOut(span(1.0, 1.45)) }
	var guides: CGFloat { Self.easeOut(span(1.2, 1.95)) }
	var guideFade: CGFloat { 1 - span(2.8, 3.15) }
	var corners: CGFloat { Self.easeOut(span(1.42, 2.0)) }
	var eyes: CGFloat { Self.easeOut(span(1.95, 2.25)) }
	var nose: CGFloat { Self.easeOut(span(2.15, 2.5)) }
	var smile: CGFloat { Self.easeOut(span(2.35, 2.8)) }
	var closing: CGFloat { Self.easeInOut(span(2.95, 3.5)) }
	var tileTurn: CGFloat { Self.smooth(span(3.2, 3.6)) }
	/// The blue tile, as it finishes closing, becomes the real icon in one crossfade. A drawn
	/// white tile in between made it three swaps, each a little off from the next: a wobble.
	var realIcon: CGFloat { Self.smooth(span(3.38, 3.85)) }
	var name: CGFloat { Self.easeOut(span(3.8, 4.3)) }
	/// The icon and its name rising together, the icon growing, to the welcome page's place.
	var rise: CGFloat { Self.smoother(span(4.65, 5.5)) }

	// MARK: Geometry

	var center: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }
	private var card: CGRect { CGRect(origin: .zero, size: size) }
	/// Where the icon lands first: a little above the middle, its name under it.
	private var landing: CGRect {
		let side = min(128, min(size.width, size.height) * 0.3)
		return CGRect(x: center.x - side / 2, y: center.y - side / 2 - 30, width: side, height: side)
	}
	/// Where the welcome page has it, when this is the whole welcome window.
	private var welcome: CGRect {
		guard abs(size.width - GazeTourSizing.panelWidth) < 1 else { return landing }
		let side = WelcomeMark.iconSide
		return CGRect(x: size.width / 2 - side / 2, y: WelcomeMark.iconCentreY - side / 2, width: side, height: side)
	}
	var iconRect: CGRect { Self.mix(landing, welcome, rise) }
	var nameCentreY: CGFloat { iconRect.maxY + WelcomeMark.nameGap * iconRect.width / WelcomeMark.iconSide }

	private static func mix(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
		CGRect(x: a.minX + (b.minX - a.minX) * t, y: a.minY + (b.minY - a.minY) * t,
			width: a.width + (b.width - a.width) * t, height: a.height + (b.height - a.height) * t)
	}

	/// The flood: a disc growing from the middle, then the whole window closing into the icon.
	var fieldDiscRadius: CGFloat { hypot(size.width, size.height) / 2 * fieldGrow + 3 * (1 - fieldGrow) * field }
	var fieldRect: CGRect { Self.mix(card, iconRect, closing) }
	/// The closing window's corners, as a share of its width moving from the window's own to
	/// the icon's squircle, and getting there early: shrunk by a fixed number of points they
	/// stayed a small curve on a big square until the last frames, then met the icon's much
	/// rounder one all at once.
	var fieldRadius: CGFloat {
		let rect = fieldRect
		let side = min(rect.width, rect.height)
		let start = 24 / max(1, min(card.width, card.height))
		let ratio = start + (0.225 - start) * pow(closing, 0.6)
		return side * ratio
	}

	/// The face's 1024-point canvas, as large as the window allows at first, the icon's at last.
	private var canvasSide: CGFloat {
		// The face at its largest takes a little over half the shorter side.
		let start = min(size.width, size.height) * 0.56 / 0.62
		return start + (iconRect.width - start) * closing
	}
	var markSide: CGFloat { canvasSide * 0.62 }
	var markCenter: CGPoint {
		CGPoint(x: center.x + (iconRect.midX - center.x) * closing, y: center.y + (iconRect.midY - center.y) * closing)
	}
	var strokeWidth: CGFloat { 48 / 1024 * canvasSide }

	/// A point on the 1024-point canvas, placed.
	func point(_ p: CGPoint) -> CGPoint {
		let s = canvasSide / 1024
		return CGPoint(x: markCenter.x + (p.x - 512) * s, y: markCenter.y + (p.y - 512) * s)
	}

	// MARK: The face's strokes, as centre lines on Gaze's 1024-point mark

	enum Stroke {
		case line([CGPoint])
		case curve(start: CGPoint, c1: CGPoint, c2: CGPoint, end: CGPoint)
		case bracket(flipX: Bool, flipY: Bool)
	}

	static let corners: [Stroke] = [.bracket(flipX: false, flipY: false), .bracket(flipX: true, flipY: false),
		.bracket(flipX: false, flipY: true), .bracket(flipX: true, flipY: true)]
	static let eyes: [Stroke] = [.line([CGPoint(x: 380.4, y: 372.4), CGPoint(x: 380.4, y: 446)]),
		.line([CGPoint(x: 655.6, y: 372.4), CGPoint(x: 655.6, y: 446)])]
	static let nose: Stroke = .line([CGPoint(x: 534.4, y: 377.6), CGPoint(x: 491, y: 513), CGPoint(x: 533.6, y: 539.2)])
	static let smile: Stroke = .curve(start: CGPoint(x: 370, y: 620), c1: CGPoint(x: 465.4, y: 693.6),
		c2: CGPoint(x: 558.7, y: 693.6), end: CGPoint(x: 654, y: 620))
	/// Where each corner bends: where the four points go.
	static let elbows: [CGPoint] = [CGPoint(x: 238.2, y: 248.6), CGPoint(x: 785.8, y: 248.6),
		CGPoint(x: 238.2, y: 775.4), CGPoint(x: 785.8, y: 775.4)]

	func path(_ stroke: Stroke) -> Path { Self.path(stroke, map: point) }

	/// The whole face, for an icon of `side` centred at `centre`.
	static func face(side: CGFloat, centre: CGPoint) -> Path {
		let map = { (p: CGPoint) in CGPoint(x: centre.x + (p.x - 512) * side / 1024, y: centre.y + (p.y - 512) * side / 1024) }
		var face = Path()
		for stroke in corners + eyes + [nose, smile] { face.addPath(path(stroke, map: map)) }
		return face
	}

	static func path(_ stroke: Stroke, map point: (CGPoint) -> CGPoint) -> Path {
		var path = Path()
		switch stroke {
		case .line(let points):
			path.move(to: point(points[0]))
			for p in points.dropFirst() { path.addLine(to: point(p)) }
		case .curve(let start, let c1, let c2, let end):
			path.move(to: point(start))
			path.addCurve(to: point(end), control1: point(c1), control2: point(c2))
		case .bracket(let flipX, let flipY):
			func f(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
				point(CGPoint(x: flipX ? 1024 - x : x, y: flipY ? 1024 - y : y))
			}
			// The top-left corner: along the top, round the bend, down the side.
			path.move(to: f(335.2, 228.8))
			path.addLine(to: f(297.6, 228.8))
			path.addCurve(to: f(218.4, 308), control1: f(244.8, 228.8), control2: f(218.4, 255.2))
			path.addLine(to: f(218.4, 346.4))
		}
		return path
	}
}

/// Gaze's icon drawn rather than loaded, so its mark can be any colour: the tile as the real
/// icon has it for the Mac's appearance, the face in `colour`.
struct DrawnGazeIcon: View {
	let side: CGFloat
	let colour: Color

	var body: some View {
		// Room round it for its shadow.
		let pad = side * 0.2
		Canvas { context, size in
			let rect = CGRect(x: pad, y: pad, width: side, height: side)
			let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
			let tile = dark
				? Gradient(colors: [Color(red: 0.07, green: 0.075, blue: 0.085), .black])
				: Gradient(colors: [.white, Color(red: 0.96, green: 0.96, blue: 0.97)])
			let path = Path(roundedRect: rect, cornerRadius: side * 0.225, style: .continuous)
			context.drawLayer { layer in
				layer.addFilter(.shadow(color: .black.opacity(0.35), radius: 16, y: 8))
				layer.fill(path, with: .linearGradient(tile, startPoint: rect.origin, endPoint: CGPoint(x: rect.minX, y: rect.maxY)))
			}
			context.stroke(IntroShape.face(side: side, centre: CGPoint(x: rect.midX, y: rect.midY)), with: .color(colour),
				style: StrokeStyle(lineWidth: 48 / 1024 * side, lineCap: .round, lineJoin: .round))
		}
		.frame(width: side + 2 * pad, height: side + 2 * pad)
		.accessibilityHidden(true)
	}
}
