import AppKit
import ObjectiveC
import SwiftUI

/// The window's ground: dark glass at the top, fading toward clear at the bottom.
///
/// The window used to be a vibrancy layer under a flat black scrim, and it looked like a
/// grey slab dropped on the desktop — the wallpaper technically came through, but at one
/// unchanging density, so nothing about it read as glass. What makes the system's own
/// panels look like glass is the *gradient*: dense enough at the top to carry a title,
/// thinning as it falls, so the surface admits it is a sheet with light behind it.
///
/// The same shape the notch capsule already uses, which is the point — the panel that drops
/// out of the notch and the window you configure it from should be made of one material.
struct WindowGlass: View {
	var keepsTitle = false
	/// The Semi Liquid Glass theme: the notch panel's material, on a window.
	var extraTranslucent = false

	/// Black, always, when this is the glass theme.
	///
	/// `Theme.scrim` flips to white in a light appearance, which is right for a window that
	/// is trying to look like the system's own — and wrong here. This gradient *is* the
	/// theme: dark at the top thinning to clear at the foot, the same thing the notch panel
	/// does. Flipped white it came out as a pale slab, which is not the material anyone
	/// picked.
	private func scrim(_ opacity: Double) -> Color {
		extraTranslucent ? .black.opacity(opacity) : Theme.scrim(opacity)
	}

	/// A plain solid ground: graphite in dark, pale grey in light. `VibrantBackground` stays underneath purely
	/// for its title-bar handling; the opaque colour on top of it is what you actually see.
	/// Semi Liquid Glass (`extraTranslucent`) still gets the real material for anyone who
	/// wants it.
	private static let solidGround = Theme.dynamic(
		light: Color(white: 0.95),
		dark: Color(white: 0.145))

	var body: some View {
		ZStack {
			// `.behindWindow` on both paths: the material samples the desktop, which is the
			// only way a window is actually glazed rather than painted.
			//
			// This briefly used `.withinWindow` on the glass theme so the material would
			// frost `WallpaperBackdrop`'s copy of the desktop picture. That did make the
			// wallpaper visible, but it was the wrong wallpaper — an image scaled to the
			// window, sitting still while the real one moved. Sampling the desktop means
			// what shows through is what is behind, in the right place, at the right scale,
			// updating as the window moves.
			VibrantBackground(
				material: extraTranslucent ? .hudWindow : .underWindowBackground,
				hidesTitle: !keepsTitle,
				blending: .behindWindow)

			if extraTranslucent {
				// A fall from top to bottom, not a blackout.
				//
				// These stops used to start at 0.94, which is opaque black in all but name.
				// Stacked on `WallpaperBackdrop`'s own 0.62 and the material between them,
				// the window carried three separate scrims and the wallpaper could not
				// survive them — the glass theme rendered as the same flat slab as the solid
				// one, which is what made picking it feel like it did nothing.
				//
				// `WallpaperBackdrop` is the one that owes us legibility and is already
				// sized for it. This one only has to give the sheet its top-to-bottom
				// gradient, so it starts under half and reaches clear.
				LinearGradient(
					stops: [
						.init(color: scrim(0.22), location: 0),
						.init(color: scrim(0.14), location: 0.32),
						.init(color: scrim(0.05), location: 0.68),
						.init(color: scrim(0), location: 1),
					],
					startPoint: .top,
					endPoint: .bottom)

				// The specular top edge — the highlight that tells the eye it's glass. Only
				// on the glass theme; on a solid window it would be an unexplained sheen.
				VStack(spacing: 0) {
					LinearGradient(
						colors: [.white.opacity(0.22), .clear],
						startPoint: .top, endPoint: .bottom)
						.frame(height: 90)
					Spacer(minLength: 0)
				}
				.blendMode(.plusLighter)
				.opacity(0.5)
			} else {
				Self.solidGround
			}
		}
		.ignoresSafeArea()
	}
}

/// The window's own glass: the system's sidebar material, showing whatever is behind the
/// window, lighter or darker with the theme. Nothing drawn over it; the panel beside it is solid.
struct SettingsWindowGlass: View {
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency
	@Environment(\.colorSchemeContrast) private var contrast

	var body: some View {
		ZStack {
			if reduceTransparency || contrast == .increased {
				VibrantBackground(material: .sidebar, hidesTitle: true, blending: .behindWindow)
				Color(white: colorScheme == .dark ? 0.1 : 0.9)
			} else {
				ClearWindowGlass(dark: colorScheme == .dark)
			}
		}
		.ignoresSafeArea()
	}
}

/// The panel a settings pane lies on: pure white, or black so the pixels behind it are off.
struct SettingsPanelGround: View {
	@Environment(\.colorScheme) private var colorScheme

	var body: some View { colorScheme == .dark ? Color.black : Color.white }
}

/// The window's vibrancy layer.
///
/// `NSVisualEffectView` rather than a SwiftUI material: materials inside the content view
/// blur whatever the *window* has behind them, which on an opaque window is nothing. Only
/// a view backing the window itself samples the desktop.
struct VibrantBackground: NSViewRepresentable {
	var material: NSVisualEffectView.Material = .sidebar
	/// Settings draws its own heading, so its title would be a second one. A utility window
	/// like the recognition test has no heading of its own and needs to keep AppKit's.
	var hidesTitle = true
	/// What the material is allowed to sample.
	///
	/// `.behindWindow` frosts the desktop. `.withinWindow` frosts whatever this app drew
	/// underneath it, which is the only one of the two that can see `WallpaperBackdrop`.
	///
	/// This was hardcoded to `.behindWindow`, and that is why the wallpaper every comment
	/// in this file talks about has never once appeared on screen: a `behindWindow` effect
	/// view composites the desktop into its rectangle, so it does not blend with the
	/// SwiftUI view below it in the stack — it replaces it. `WallpaperBackdrop` was being
	/// drawn and then painted over on every frame. What you actually saw was the desktop
	/// behind the window, and over a dark desktop that is a flat grey slab, which is
	/// precisely the "painted rather than glazed" failure this type was written to avoid.
	var blending: NSVisualEffectView.BlendingMode = .behindWindow
	func makeNSView(context: Context) -> NSVisualEffectView {
		let view = TransparentHostView()
		view.hidesTitle = hidesTitle
		view.material = material
		view.blendingMode = blending
		view.state = .active
		return view
	}

	func updateNSView(_ view: NSVisualEffectView, context: Context) {
		view.material = material
		view.blendingMode = blending
	}

	/// Clears the window behind itself, and takes the title bar out of the way.
	///
	/// `behindWindow` blending samples the desktop *through* the window, which it can only
	/// do while the window is not opaque. SwiftUI's `Window` ships opaque with a solid
	/// background, so the material had nothing to sample and rendered as flat grey — the
	/// window looked painted rather than glazed.
	///
	/// `.hiddenTitleBar` alone was not enough either: it hides the *title*, but AppKit still
	/// draws a title bar behind it, which showed as a pale band across the top right of the
	/// window — the one place the glass stopped and a grey slab started. Making it
	/// transparent and letting content run full-height is what closes that seam.
	private final class TransparentHostView: NSVisualEffectView {
		var hidesTitle = true

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			guard let window else { return }
			window.isOpaque = false
			window.backgroundColor = .clear
			window.titlebarAppearsTransparent = true
			window.styleMask.insert(.fullSizeContentView)
			if hidesTitle { window.titleVisibility = .hidden }
			// Drag anywhere. With no title bar to grab, the window was only movable by a
			// strip the user cannot see.
			window.isMovableByWindowBackground = true
		}
	}
}

/// Liquid Glass with a light frost: the desktop shows through, softened just enough that the
/// sidebar's words stay readable over anything, like the glass of a menu over another app.
///
/// Makes its window see-through, as `VibrantBackground` does, since that is what it samples.
/// Before macOS 26 it is the sidebar material instead.
struct ClearWindowGlass: NSViewRepresentable {
	/// Dark is the panel's dark glass: the same glass, tinted down, as the notch panel uses.
	var dark = false

	func updateNSView(_ view: NSView, context: Context) {
		guard #available(macOS 26.0, *) else { return }
		for case let glass as NSGlassEffectView in view.subviews {
			glass.tintColor = dark ? NSColor.black.withAlphaComponent(0.42) : nil
		}
	}

	func makeNSView(context: Context) -> NSView {
		let host = SeeThroughHost()
		if #available(macOS 26.0, *) {
			// A little of the system's frost under the glass, so what is behind the window is
			// softened as well as bent. Part, not all: the desktop should still show through.
			let frost = NSVisualEffectView(frame: host.bounds)
			frost.material = .sidebar
			frost.blendingMode = .behindWindow
			frost.state = .active
			frost.alphaValue = 0.6
			frost.autoresizingMask = [.width, .height]
			host.addSubview(frost)
			let glass = NSGlassEffectView()
			// Regular, not clear: clear left the sidebar's words fighting whatever was behind.
			glass.style = .regular
			glass.translatesAutoresizingMaskIntoConstraints = false
			host.addSubview(glass)
			NSLayoutConstraint.activate([
				glass.leadingAnchor.constraint(equalTo: host.leadingAnchor),
				glass.trailingAnchor.constraint(equalTo: host.trailingAnchor),
				glass.topAnchor.constraint(equalTo: host.topAnchor),
				glass.bottomAnchor.constraint(equalTo: host.bottomAnchor),
			])
		} else {
			let frost = NSVisualEffectView(frame: host.bounds)
			frost.material = .sidebar
			frost.blendingMode = .behindWindow
			frost.state = .active
			frost.autoresizingMask = [.width, .height]
			host.addSubview(frost)
		}
		return host
	}

	private final class SeeThroughHost: NSView {
		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			guard let window else { return }
			window.isOpaque = false
			window.backgroundColor = .clear
			window.titlebarAppearsTransparent = true
			window.styleMask.insert(.fullSizeContentView)
			window.titleVisibility = .hidden
			window.isMovableByWindowBackground = true
		}
	}
}

/// Asks the window for rounder corners than macOS gives it.
///
/// The window itself has to round, not its content: the shadow and the hairline around it are
/// drawn by the system at the window's own radius, so a rounder picture inside a squarer
/// window shows two outlines. There is no public setting for it. Where the request is not
/// understood nothing happens, and the window keeps the corners every other window has.
struct WindowCorners: NSViewRepresentable {
	let radius: CGFloat

	func makeNSView(context: Context) -> Host { Host() }
	func updateNSView(_ view: Host, context: Context) { view.radius = radius }

	final class Host: NSView {
		/// The window's own corners can only be set, not animated, so a change between two
		/// rounded shapes (Appearance › Concentric corners) is eased frame by frame, over the
		/// same time the page's corners take. Into or out of full screen it just sets.
		var radius: CGFloat = 0 {
			didSet {
				guard radius != oldValue else { return }
				if oldValue > 0, radius > 0, window?.isVisible == true { ease(from: shown, to: radius) } else { apply(radius) }
			}
		}
		static let easeDuration: CFTimeInterval = 0.5
		private var shown: CGFloat = 0
		private var link: CADisplayLink?
		private var easing: (from: CGFloat, to: CGFloat, start: CFTimeInterval)?

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			apply(radius)
		}

		private func ease(from: CGFloat, to: CGFloat) {
			easing = (from, to, CACurrentMediaTime())
			if link == nil {
				link = displayLink(target: self, selector: #selector(step))
				link?.add(to: .main, forMode: .common)
			}
		}

		@objc private func step() {
			guard let easing else { link?.invalidate(); link = nil; return }
			let t = min(1, (CACurrentMediaTime() - easing.start) / Self.easeDuration)
			// The same smooth ease the page's corners use: slow out, slow in.
			let eased = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
			apply(easing.from + (easing.to - easing.from) * eased)
			if t >= 1 { self.easing = nil; link?.invalidate(); link = nil }
		}

		private func apply(_ value: CGFloat) {
			shown = value
			let request = NSSelectorFromString("_setCornerRadius:")
			guard let window, window.responds(to: request) else { return }
			typealias Setter = @convention(c) (NSWindow, Selector, CGFloat) -> Void
			unsafeBitCast(window.method(for: request), to: Setter.self)(window, request, value)
			window.invalidateShadow()
		}
	}
}

/// Lowers the window's titlebar, its buttons and the toolbar together, by a few points, so the
/// toolbar's capsule sits clear of the page's top edge instead of on it. AppKit lays the titlebar
/// out again on resize and around full screen, so it is lowered again whenever its frame changes.
struct TitlebarDrop: NSViewRepresentable {
	/// Settings' drop. The sidebar's search keeps its distance below the buttons with it.
	static let settings: CGFloat = 6
	let points: CGFloat

	func makeNSView(context: Context) -> Host { Host() }
	func updateNSView(_ view: Host, context: Context) { view.points = points }

	final class Host: NSView {
		var points: CGFloat = 0 { didSet { if points != oldValue { refresh() } } }
		private weak var watched: NSView?
		private var observers: [NSObjectProtocol] = []
		/// Checks on every frame the window draws. AppKit can put the titlebar back in a layout
		/// pass that sends no notification at all, which is how the buttons ended up on the
		/// page's edge again; this catches that before it is seen. Three lookups a frame.
		private var link: CADisplayLink?

		/// The view holding the window's buttons and toolbar, directly inside the window's frame.
		/// AppKit can put a new one in when the toolbar arrives, so it is looked up each time.
		private var titlebar: NSView? {
			guard let window, let frameView = window.contentView?.superview else { return nil }
			var view: NSView? = window.standardWindowButton(.closeButton)
			while let parent = view?.superview, parent !== frameView { view = parent }
			return view?.superview === frameView ? view : nil
		}

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			observers.forEach(NotificationCenter.default.removeObserver)
			observers = []
			watched = nil
			link?.invalidate()
			link = nil
			guard let window else { return }
			let link = displayLink(target: self, selector: #selector(frameTick))
			link.add(to: .main, forMode: .common)
			self.link = link
			// didUpdate as well, the catch-all: AppKit can lay the titlebar out again, or put a
			// new one in, without resizing anything. The check costs three view lookups and a
			// comparison, and moves nothing unless the titlebar has been put back.
			for name in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification,
				NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didUpdateNotification] {
				observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in
					MainActor.assumeIsolated { self?.refresh() }
				})
			}
			refresh()
			// Again once AppKit has finished putting the window's toolbar in.
			DispatchQueue.main.async { [weak self] in self?.refresh() }
		}

		override func layout() {
			super.layout()
			refresh()
		}

		@objc private func frameTick() { refresh() }

		private func refresh() {
			guard let titlebar else { return }
			if titlebar !== watched {
				watched = titlebar
				titlebar.postsFrameChangedNotifications = true
				// No queue: AppKit posts this on the main thread as it lays the titlebar out, and
				// handling it there and then puts the titlebar back before anything is drawn.
				observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification,
					object: titlebar, queue: nil) { [weak self] _ in
					MainActor.assumeIsolated { self?.refresh() }
				})
			}
			guard let window, let frameView = titlebar.superview else { return }
			// In full screen the titlebar slides down from the top of the screen: AppKit's place.
			let drop = window.styleMask.contains(.fullScreen) ? 0 : points
			let y = frameView.isFlipped ? drop : frameView.bounds.height - titlebar.frame.height - drop
			if abs(titlebar.frame.origin.y - y) > 0.25 {
				titlebar.setFrameOrigin(NSPoint(x: titlebar.frame.origin.x, y: y))
			}
			holdToolbar(in: titlebar)
		}

		private weak var toolbarView: NSView?

		/// The toolbar's own view, kept at the top of the titlebar it sits in.
		///
		/// After a change of theme AppKit places the toolbar again, in the window's terms: it
		/// moved the toolbar's view up inside the lowered titlebar by exactly the drop, so the
		/// window's buttons stayed down while the sidebar button and Back went back up to touch
		/// the page's edge. Measured: NSToolbarView at y 6 inside a titlebar of the same height.
		private func holdToolbar(in titlebar: NSView) {
			if toolbarView?.isDescendant(of: titlebar) != true {
				toolbarView = Self.find("NSToolbarView", in: titlebar, depth: 3)
				if let toolbarView {
					toolbarView.postsFrameChangedNotifications = true
					observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification,
						object: toolbarView, queue: nil) { [weak self] _ in
						MainActor.assumeIsolated { self?.refresh() }
					})
				}
			}
			guard let toolbarView, let parent = toolbarView.superview else { return }
			let y = parent.isFlipped ? 0 : parent.bounds.height - toolbarView.frame.height
			guard abs(toolbarView.frame.origin.y - y) > 0.25 else { return }
			toolbarView.setFrameOrigin(NSPoint(x: toolbarView.frame.origin.x, y: y))
		}

		private static func find(_ className: String, in view: NSView, depth: Int) -> NSView? {
			for subview in view.subviews {
				if NSStringFromClass(type(of: subview)) == className { return subview }
				if depth > 0, let found = find(className, in: subview, depth: depth - 1) { return found }
			}
			return nil
		}
	}
}

/// As a group scrolls toward the page's top or bottom edge it shrinks a little, blurs and
/// fades, the way messages leave the screen on Apple Watch, and comes back as it returns.
/// Driven by the scroll position itself, so it follows the finger rather than playing.
struct ScrollEdgeShrink: ViewModifier {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	func body(content: Content) -> some View {
		// Only once less than half of a group shows: a tall group mostly in view is still
		// being read, and blurring all of it because its foot had passed the edge hid it.
		content.scrollTransition(.interactive.threshold(.visible(0.5)), axis: .vertical) { view, phase in
			let amount = reduceMotion ? 0 : min(1, abs(phase.value))
			return view
				.scaleEffect(1 - 0.06 * amount, anchor: phase.value < 0 ? .bottom : .top)
				.blur(radius: 4 * amount)
				.opacity(1 - 0.4 * amount)
		}
	}
}

/// A mask that fades a page's content out over its last few points at the top and bottom,
/// so what scrolls under an edge softens away rather than being cut off by it.
struct ScrollEdgeFade: View {
	var length: CGFloat = 16
	/// What is left at the very edge. Fading all the way out washed a white band across
	/// pictures on the light page.
	var floor: Double = 0.25
	/// The page's name is in the toolbar over this edge: rows are gone before they reach its
	/// words, rather than passing under them, and come back in the space below it.
	var underTitle = false

	var body: some View {
		VStack(spacing: 0) {
			if underTitle {
				Color.clear.frame(height: 30)
				LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
					.frame(height: 26)
			} else {
				LinearGradient(colors: [.black.opacity(floor), .black], startPoint: .top, endPoint: .bottom)
					.frame(height: length)
			}
			Color.black
			LinearGradient(colors: [.black, .black.opacity(floor)], startPoint: .top, endPoint: .bottom)
				.frame(height: length)
		}
	}
}

// MARK: - Section

/// Lets a `.plain` window become key, so its fields take typing and its buttons draw active.
///
/// `.plain` windows are borderless, and borderless windows refuse key status. Giving the
/// window a title bar instead drew macOS's own glass frame around the card, and adding
/// `.titled` to the live window made SwiftUI rebuild it and broke closing it. So the
/// window keeps its borderless style and its class is swapped for a subclass that
/// answers yes to `canBecomeKey` and `canBecomeMain`.
struct KeyablePlainWindow: NSViewRepresentable {
	func makeNSView(context: Context) -> NSView { HostView() }
	func updateNSView(_ nsView: NSView, context: Context) {}

	private final class HostView: NSView {
		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			guard let window, !window.canBecomeKey else { return }
			KeyablePlainWindow.makeKeyable(window)
			window.makeKey()
		}
	}

	@MainActor
	static func makeKeyable(_ window: NSWindow) {
		let base: AnyClass = type(of: window)
		let name = "GazeKeyable_" + NSStringFromClass(base)
		var subclass: AnyClass? = NSClassFromString(name)
		if subclass == nil, let made = objc_allocateClassPair(base, name, 0) {
			let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
			let imp = imp_implementationWithBlock(yes)
			class_addMethod(made, #selector(getter: NSWindow.canBecomeKey), imp, "c@:")
			class_addMethod(made, #selector(getter: NSWindow.canBecomeMain), imp, "c@:")
			objc_registerClassPair(made)
			subclass = made
		}
		if let subclass { object_setClass(window, subclass) }
	}
}
