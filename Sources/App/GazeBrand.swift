import AppKit

enum GazeBrand {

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

	static let menuBarIcon: NSImage = {
		let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
			// The unlock mark, in the same proportions as `NativeGlyph`, a little heavier for its size.
			let side: CGFloat = 19, inset: CGFloat = -0.5
			func at(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: inset + x * side, y: inset + (1 - y) * side) }
			func line(_ points: [NSPoint]) {
				let path = NSBezierPath()
				path.move(to: points[0])
				points.dropFirst().forEach { path.line(to: $0) }
				path.lineWidth = 0.074 * side
				path.lineCapStyle = .round
				path.lineJoinStyle = .round
				path.stroke()
			}
			NSColor.black.setStroke()
			for (right, bottom) in [(false, false), (true, false), (false, true), (true, true)] {
				func corner(_ x: CGFloat, _ y: CGFloat) -> NSPoint { at(right ? 1 - x : x, bottom ? 1 - y : y) }
				let path = NSBezierPath()
				path.move(to: corner(0.279, 0.146))
				path.line(to: corner(0.232, 0.146))
				path.curve(to: corner(0.133, 0.245), controlPoint: corner(0.133, 0.146))
				path.line(to: corner(0.133, 0.293))
				path.lineWidth = 0.074 * side
				path.lineCapStyle = .round
				path.lineJoinStyle = .round
				path.stroke()
			}
			for x in [CGFloat(0.3355), 0.6795] { line([at(x, 0.326), at(x, 0.417)]) }
			line([at(0.528, 0.332), at(0.470, 0.500), at(0.527, 0.534)])
			let smile = NSBezierPath()
			smile.move(to: at(0.325, 0.635))
			smile.curve(to: at(0.675, 0.635), controlPoint: at(0.5, 0.773))
			smile.lineWidth = 0.074 * side
			smile.lineCapStyle = .round
			smile.stroke()
			return true
		}
		image.isTemplate = true
		image.accessibilityDescription = "Gaze"
		return image
	}()
}
