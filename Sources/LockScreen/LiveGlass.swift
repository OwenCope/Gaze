import AppKit
import SwiftUI

/// Liquid Glass drawn by the window server from whatever is really behind the panel's window:
/// the desktop and the apps on it, clear through the middle, bent and lit at the rim.
///
/// An AppKit view, because SwiftUI's own glass only sees what is drawn inside its window, and
/// the panel's window has nothing drawn behind it. SwiftUI moves the view with the panel's
/// spring frame by frame (measured within a point the whole way), and the corner radius and
/// inset animate here too, so the lit rim stays on the outline while the panel reshapes.
struct LiveGlass: View, Animatable {
	var outline: GlassOutline
	/// A colour in the glass itself, already at its strength.
	var tint: NSColor?

	var animatableData: AnimatablePair<CGFloat, CGFloat> {
		get { AnimatablePair(outline.inset, outline.bottomRadius) }
		set {
			outline.inset = newValue.first
			outline.bottomRadius = newValue.second
		}
	}

	var body: some View {
		LiveGlassView(inset: outline.inset, radius: outline.bottomRadius, openTop: outline.openTop, tint: tint)
			.allowsHitTesting(false)
			.accessibilityHidden(true)
	}
}

private struct LiveGlassView: NSViewRepresentable {
	var inset: CGFloat
	var radius: CGFloat
	var openTop: Bool
	var tint: NSColor?

	func makeNSView(context: Context) -> LiveGlassBox { LiveGlassBox(frame: .zero) }

	func updateNSView(_ box: LiveGlassBox, context: Context) {
		box.update(inset: inset, radius: radius, openTop: openTop, tint: tint)
	}
}

/// Holds the glass and places it by hand: between a panel's flares, and carried up past the
/// top of the screen when the panel hangs from it, so no rim is lit along an edge that is
/// really the screen's.
final class LiveGlassBox: NSView {
	private let glass = NSGlassEffectView()
	private var inset: CGFloat = 0
	private var radius: CGFloat = 0
	private var openTop = false

	override init(frame: NSRect) {
		super.init(frame: frame)
		glass.style = .clear
		addSubview(glass)
	}

	required init?(coder: NSCoder) { nil }

	override var isFlipped: Bool { true }
	override func hitTest(_ point: NSPoint) -> NSView? { nil }

	func update(inset: CGFloat, radius: CGFloat, openTop: Bool, tint: NSColor?) {
		if glass.tintColor != tint {
			// A new tint builds the glass's layers afresh, frosted again.
			glass.tintColor = tint
			glass.layoutSubtreeIfNeeded()
			clarify()
			clarifyOnceDrawn()
		}
		guard inset != self.inset || radius != self.radius || openTop != self.openTop else { return }
		self.inset = inset
		self.radius = radius
		self.openTop = openTop
		place()
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		place()
	}

	override func layout() {
		super.layout()
		place()
	}

	private func place() {
		let lift: CGFloat = openTop ? 60 : 0
		let width = max(0, bounds.width - inset * 2)
		let rect = CGRect(x: inset, y: -lift, width: width, height: bounds.height + lift)
		// Clamped as the panel's own shapes clamp: a capsule asks for far more than fits.
		let corner = max(0, min(radius, width / 2, openTop ? bounds.height : bounds.height / 2))
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		if glass.frame != rect {
			glass.frame = rect
			// The glass puts its frost back whenever its size changes, in its own layout. Run
			// that now and clear it straight after, so no frame of the spring goes frosted.
			glass.layoutSubtreeIfNeeded()
			if !clarify() { clarifyOnceDrawn() }
		}
		if glass.cornerRadius != corner { glass.cornerRadius = corner }
		CATransaction.commit()
	}

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		clarifyOnceDrawn()
	}

	private var awaitingDraw = false

	/// The glass builds its layers on its first draw, not when it is made, so clearing it
	/// before then finds nothing. Tries again each turn of the run loop until it is there.
	private func clarifyOnceDrawn(tries: Int = 30) {
		guard !awaitingDraw else { return }
		awaitingDraw = true
		DispatchQueue.main.async { [weak self] in
			guard let self else { return }
			self.awaitingDraw = false
			if !self.clarify(), tries > 0, self.window != nil { self.clarifyOnceDrawn(tries: tries - 1) }
		}
	}

	/// What the panel's glass changes from the system's, on its `glassBackground` filter.
	///
	/// The system's glass comes frosted, a blur of about ten points scaled with its size, with
	/// its blacks lifted to a fifth grey and its whites held under full. Over a desktop that
	/// reads as a grey slab rather than glass. The panel's is the clear kind: what is behind it
	/// stays true through the middle and bends at the rim. The light and the rim are the
	/// system's own.
	///
	/// The blur never goes all the way to nothing. The system's lens bends the backdrop along
	/// the shape's distance field, and over a razor-sharp backdrop that bending shows as
	/// rippled, stepped smears along the edges and round the corners: the giveaway of glass
	/// that has been forced clear. A trace of blur (0.4) and a gentler lens (22 rather than
	/// the system's 60, over 14 points rather than 20) keep text behind it sharp and the rim
	/// smooth; both were measured side by side over text and over the wallpaper. No colour
	/// split: the system's clear glass has none, and it drew a bright seam along the edge.
	static let clear: [(key: String, value: Double)] = [
		("inputBlurRadius", 0.4),
		("inputFaceColorMatrixBlack", 0),
		("inputFaceColorMatrixWhite", 1),
		("inputInnerRefractionAmount", -22),
	]

	/// How deep the lens runs in from the rim: 14 points, less on a small shape, where 14
	/// points would bend all of it.
	static func lensDepth(for size: CGSize) -> Double {
		max(6, min(14, Double(min(size.width, size.height)) * 0.2))
	}

	/// Makes the glass's backdrop clear, at full resolution.
	///
	/// Private: the backdrop layer and its `glassBackground` filter are how macOS 26 draws
	/// the glass. Every step checks first, so a release that draws it differently keeps the
	/// system's frosted glass rather than failing.
	@discardableResult
	private func clarify() -> Bool {
		var found = false
		func walk(_ layer: CALayer) {
			if NSStringFromClass(type(of: layer)) == "CABackdropLayer" {
				let filters = (layer.filters as? [NSObject]) ?? []
				if let filter = filters.first(where: { ($0.value(forKey: "name") as? String) == "glassBackground" }) {
					let inputs = Set((filter.value(forKey: "inputKeys") as? [String]) ?? [])
					for (key, value) in Self.clear where inputs.contains(key) {
						layer.setValue(value, forKeyPath: "filters.glassBackground.\(key)")
					}
					if inputs.contains("inputInnerRefractionHeight") {
						layer.setValue(Self.lensDepth(for: glass.bounds.size), forKeyPath: "filters.glassBackground.inputInnerRefractionHeight")
					}
					found = true
				}
				if layer.responds(to: NSSelectorFromString("setScale:")) {
					layer.setValue(1, forKey: "scale")
				}
			}
			layer.sublayers?.forEach(walk)
		}
		guard let layer = glass.layer else { return false }
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		walk(layer)
		CATransaction.commit()
		return found
	}
}
