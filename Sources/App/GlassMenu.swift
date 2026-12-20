import AppKit
import SwiftUI

/// One choice in a glass menu.
struct GlassMenuItem: Identifiable {
	let id: Int
	let title: String
	var symbol: String?
	var isChosen = false
	var isDestructive = false
	/// Starts a new group: a hairline is drawn above it.
	var startsGroup = false
	let action: () -> Void
}

/// The sizes and springs every glass menu shares.
enum GlassMenuStyle {
	/// The app's colour, when one is picked in Appearance, for the menus' glass. The menus
	/// open in windows of their own, out of reach of the settings window's tint, so it is
	/// handed over here.
	@MainActor static var tint: NSColor?
	static let radius: CGFloat = 18
	static let inset: CGFloat = 5
	static let row: CGFloat = 34
	static let gap: CGFloat = 9
	/// From a row's leading edge to its text, matching a large capsule button's own padding, so
	/// the chosen title opens exactly on top of the title in the button.
	static let lead: CGFloat = 12
	/// Room round the glass for the spring to overshoot into.
	static let margin: CGFloat = 30

	/// Stiffness 270 at a damping ratio of 0.85: quick out of the button, with one soft settle.
	static let open = Animation.interpolatingSpring(stiffness: 270, damping: 2 * 0.85 * 270.squareRoot())
	static let close = Animation.interpolatingSpring(stiffness: 520, damping: 2 * 520.squareRoot())
	static let highlight = Animation.interpolatingSpring(stiffness: 520, damping: 42)
}

/// Opens a glass menu out of the button that asked for it, and folds it back in.
///
/// The menu is Apple's Liquid Glass in a clear panel of its own. The glass starts as the
/// button's own rectangle and springs to the menu's, so the two read as one object. The panel
/// never takes the keyboard from the window, whose controls would otherwise turn grey while a
/// menu is open; arrows, Return, Escape and typing are watched for instead.
@MainActor @Observable
final class GlassMenuPresenter {
	static let shared = GlassMenuPresenter()

	/// The button whose menu is showing. It hides itself while the glass stands in for it.
	private(set) var source: UUID?
	fileprivate(set) var items: [GlassMenuItem] = []
	fileprivate(set) var isOpen = false
	fileprivate(set) var hot: Int?
	fileprivate(set) var anchor = CGRect.zero
	fileprivate(set) var menu = CGRect.zero
	/// For a menu opened beside another: the neck of glass joining it to the row it came from,
	/// fused with the menu's glass so the two read as one liquid shape.
	fileprivate(set) var bridge: CGRect?

	@ObservationIgnored private var panel: NSPanel?
	@ObservationIgnored private var monitors: [Any] = []
	@ObservationIgnored private var resignation: NSObjectProtocol?

	static func height(of items: [GlassMenuItem]) -> CGFloat {
		GlassMenuStyle.inset * 2 + CGFloat(items.count) * GlassMenuStyle.row
			+ CGFloat(items.dropFirst().filter(\.startsGroup).count) * GlassMenuStyle.gap
	}

	/// From the menu's top to the middle of a row.
	static func middle(of id: Int, in items: [GlassMenuItem]) -> CGFloat {
		var y = GlassMenuStyle.inset
		for (index, item) in items.enumerated() {
			if index > 0, item.startsGroup { y += GlassMenuStyle.gap }
			if item.id == id { return y + GlassMenuStyle.row / 2 }
			y += GlassMenuStyle.row
		}
		return GlassMenuStyle.inset + GlassMenuStyle.row / 2
	}

	/// Where a menu of `size` goes for a button at `anchor`, both in screen coordinates with y up.
	///
	/// A choice opens with the chosen row over the button. Anything else hangs below it, or
	/// above when there is no room.
	static func place(size: CGSize, items: [GlassMenuItem], anchor: CGRect, screen: CGRect) -> CGRect {
		var origin: CGPoint
		if let chosen = items.first(where: \.isChosen) {
			origin = CGPoint(x: anchor.maxX - size.width, y: anchor.midY + middle(of: chosen.id, in: items) - size.height)
		} else {
			origin = CGPoint(x: anchor.maxX - size.width, y: anchor.minY - 6 - size.height)
			if origin.y < screen.minY + 12 { origin.y = anchor.maxY + 6 }
		}
		origin.x = min(max(origin.x, screen.minX + 12), screen.maxX - 12 - size.width)
		origin.y = min(max(origin.y, screen.minY + 12), screen.maxY - 12 - size.height)
		return CGRect(origin: origin, size: size)
	}

	/// Beside a row, as a submenu: flush with the row's side, to the right unless the screen ends
	/// first, the first (or chosen) choice level with the row.
	static func placeBeside(size: CGSize, items: [GlassMenuItem], row: CGRect, edge: CGFloat, screen: CGRect) -> (frame: CGRect, trailing: Bool) {
		let first = items.first(where: \.isChosen).map { middle(of: $0.id, in: items) }
			?? GlassMenuStyle.inset + GlassMenuStyle.row / 2
		var trailing = true
		var x = edge + 1
		if x + size.width > screen.maxX - 8 {
			trailing = false
			x = row.minX - 1 - size.width
		}
		var y = row.midY + first - size.height
		y = min(max(y, screen.minY + 12), screen.maxY - 12 - size.height)
		return (CGRect(x: x, y: y, width: size.width, height: size.height), trailing)
	}

	/// Opens a menu beside `row` (screen space, y up) of a menu whose right edge is `edge`: out
	/// of the row's end as a capsule of glass, stretching into the menu, joined to it by a neck.
	func showBeside(_ items: [GlassMenuItem], from source: UUID, row: CGRect, edge: CGFloat, in window: NSWindow) {
		let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? row
		let size = CGSize(width: Self.width(of: items, atLeast: 0), height: Self.height(of: items))
		let (frame, trailing) = Self.placeBeside(size: size, items: items, row: row, edge: edge, screen: screen)
		// The glass starts as the row's end and the neck stays there, over the seam.
		let start = trailing
			? CGRect(x: edge - 34, y: row.minY + 3, width: 34, height: row.height - 6)
			: CGRect(x: row.minX, y: row.minY + 3, width: 34, height: row.height - 6)
		let neck = trailing
			? CGRect(x: edge - 14, y: row.minY + 4, width: frame.minX - edge + 14 + GlassMenuStyle.radius, height: row.height - 8)
			: CGRect(x: frame.maxX - GlassMenuStyle.radius, y: row.minY + 4, width: row.minX - frame.maxX + 14 + GlassMenuStyle.radius, height: row.height - 8)
		present(items, from: source, anchor: start, frame: frame, bridge: neck, in: window)
	}

	private static func width(of items: [GlassMenuItem], atLeast minimum: CGFloat) -> CGFloat {
		let text = items.map { item -> CGFloat in
			let width = (item.title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width
			return width + (item.symbol == nil ? 0 : 28)
		}.max() ?? 0
		return max(minimum, text + GlassMenuStyle.inset * 2 + GlassMenuStyle.lead * 2 + 46).rounded(.up)
	}

	func show(_ items: [GlassMenuItem], from source: UUID, anchor: CGRect, in window: NSWindow) {
		dismiss(animated: false)
		guard !items.isEmpty else { return }
		let text = items.map { item -> CGFloat in
			let width = (item.title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width
			return width + (item.symbol == nil ? 0 : 28)
		}.max() ?? 0
		// The row's own parts round the words: its two gaps of 8, the 10 the spacer keeps and
		// the checkmark. Counting 30 for all of it cut "Follow System" short.
		let width = max(anchor.width, text + GlassMenuStyle.inset * 2 + GlassMenuStyle.lead * 2 + 46)
		let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? anchor
		let frame = Self.place(size: CGSize(width: width.rounded(.up), height: Self.height(of: items)), items: items, anchor: anchor, screen: screen)
		present(items, from: source, anchor: anchor, frame: frame, bridge: nil, in: window)
	}

	private func present(_ items: [GlassMenuItem], from source: UUID, anchor: CGRect, frame: CGRect, bridge: CGRect?, in window: NSWindow) {
		var stage = frame.union(anchor)
		if let bridge { stage = stage.union(bridge) }
		stage = stage.insetBy(dx: -GlassMenuStyle.margin, dy: -GlassMenuStyle.margin)
		// Into the panel's own space, y down.
		func local(_ rect: CGRect) -> CGRect {
			CGRect(x: rect.minX - stage.minX, y: stage.maxY - rect.maxY, width: rect.width, height: rect.height)
		}

		self.items = items
		self.source = source
		self.anchor = local(anchor)
		self.menu = local(frame)
		self.bridge = bridge.map(local)
		hot = items.first(where: \.isChosen)?.id
		isOpen = false

		let panel = GlassMenuPanel(contentRect: stage, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
		panel.isOpaque = false
		panel.backgroundColor = .clear
		panel.hasShadow = false
		panel.level = .popUpMenu
		panel.isReleasedWhenClosed = false
		panel.animationBehavior = .none
		panel.appearance = window.effectiveAppearance
		panel.contentView = NSHostingView(rootView: GlassMenuStage(presenter: self))
		window.addChildWindow(panel, ordered: .above)
		self.panel = panel

		watch(window)
		// A turn later, so the glass is first drawn as the button and then leaves it.
		DispatchQueue.main.async { [weak self] in
			withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .easeOut(duration: 0.12) : GlassMenuStyle.open) { self?.isOpen = true }
		}
	}

	func dismiss(animated: Bool = true) {
		monitors.forEach(NSEvent.removeMonitor)
		monitors.removeAll()
		if let resignation { NotificationCenter.default.removeObserver(resignation) }
		resignation = nil
		guard let panel else { source = nil; return }
		self.panel = nil
		func remove() {
			panel.parent?.removeChildWindow(panel)
			panel.orderOut(nil)
		}
		guard animated else { source = nil; isOpen = false; remove(); return }
		withAnimation(GlassMenuStyle.close) { isOpen = false }
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) { [weak self] in
			// Only if nothing else has opened in the meantime.
			if self?.panel == nil { self?.source = nil }
			remove()
		}
	}

	func point(at id: Int?) { hot = id }

	func pick(_ id: Int?) {
		guard let item = items.first(where: { $0.id == id }) else { return }
		dismiss()
		item.action()
	}

	private func move(_ step: Int) {
		guard !items.isEmpty else { return }
		let now = items.firstIndex { $0.id == hot } ?? (step > 0 ? -1 : items.count)
		hot = items[(now + step + items.count) % items.count].id
	}

	private func watch(_ window: NSWindow) {
		monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
			guard let self else { return event }
			switch event.keyCode {
			case 125: self.move(1)
			case 126: self.move(-1)
			case 36, 49, 76: self.pick(self.hot)
			case 53: self.dismiss()
			default:
				guard event.modifierFlags.intersection([.command, .control]).isEmpty,
					let typed = event.characters?.lowercased(), !typed.isEmpty else { self.dismiss(); return event }
				if let match = self.items.first(where: { $0.title.lowercased().hasPrefix(typed) }) { self.hot = match.id }
			}
			return nil
		} as Any)
		monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] event in
			guard let self, event.window !== self.panel else { return event }
			self.dismiss()
			// The click that closes a menu does nothing else, as with any menu.
			return event.type == .scrollWheel ? event : nil
		} as Any)
		if let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
			MainActor.assumeIsolated { self?.dismiss() }
		}) { monitors.append(outside) }
		resignation = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?.dismiss() }
		}
	}
}

/// Liquid Glass from AppKit, which looks through the panel to whatever is behind it.
///
/// The clear kind, for every dropdown: the page shows through, bent at the edges, rather than
/// frosted over. It fills the panel and moves its glass itself, on the curve of the menu's own
/// spring: out of the button with a little overshoot, back in without one.
private final class FlippedView: NSView {
	override var isFlipped: Bool { true }
}

private struct MenuGlass: NSViewRepresentable {
	var rect: CGRect
	var cornerRadius: CGFloat
	var opening: Bool
	/// A neck of glass joining a side menu to its row; fused with the menu's glass.
	var bridge: CGRect? = nil

	func makeNSView(context: Context) -> Host { Host() }

	func updateNSView(_ host: Host, context: Context) {
		let animated = context.transaction.animation != nil && !context.transaction.disablesAnimations
		host.move(to: rect, cornerRadius: cornerRadius, opening: opening, animated: animated)
		host.moveBridge(to: bridge, opening: opening, animated: animated)
	}

	final class Host: NSView {
		private let glass = NSGlassEffectView()
		/// The neck, in the same container as the menu's glass: glass that close together
		/// melts into one shape, which is what joins a side menu to its row.
		private let neck = NSGlassEffectView()
		private let container = NSGlassEffectContainerView()
		private var placed = false

		override var isFlipped: Bool { true }

		init() {
			super.init(frame: .zero)
			for piece in [glass, neck] {
				piece.style = .clear
				if let tint = GlassMenuStyle.tint { piece.tintColor = tint.withAlphaComponent(0.22) }
			}
			neck.isHidden = true
			container.spacing = 16
			let holder = FlippedView()
			holder.addSubview(neck)
			holder.addSubview(glass)
			container.contentView = holder
			addSubview(container)
		}

		override func layout() {
			super.layout()
			container.frame = bounds
			container.contentView?.frame = bounds
		}

		func moveBridge(to rect: CGRect?, opening: Bool, animated: Bool) {
			guard let rect else { neck.isHidden = true; return }
			neck.isHidden = false
			neck.cornerRadius = rect.height / 2
			guard animated, !neck.frame.isEmpty else { neck.frame = rect; return }
			NSAnimationContext.runAnimationGroup { context in
				context.allowsImplicitAnimation = true
				context.duration = opening ? 0.42 : 0.18
				context.timingFunction = opening
					? CAMediaTimingFunction(controlPoints: 0.24, 1.12, 0.38, 1)
					: CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
				neck.animator().frame = rect
			}
		}

		required init?(coder: NSCoder) { nil }

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			clarifyOnceDrawn()
		}

		/// How much the menu's glass frosts what is behind it. The system's comes at about ten,
		/// which over a soft page read as a flat tinted panel rather than glass; at one and a
		/// half it is clear, the page bends at the menu's edges and its items still read.
		private static let blur: CGFloat = 1.5

		/// The glass puts its frost back whenever it is resized or first drawn; this takes it
		/// down again. Returns false while the glass has not drawn yet.
		@discardableResult
		private func clarify() -> Bool {
			var found = false
			func walk(_ layer: CALayer) {
				if NSStringFromClass(type(of: layer)) == "CABackdropLayer",
					((layer.filters as? [NSObject]) ?? []).contains(where: { ($0.value(forKey: "name") as? String) == "glassBackground" }) {
					layer.setValue(Self.blur, forKeyPath: "filters.glassBackground.inputBlurRadius")
					// With the frost this low, the system's full lens shows the page doubled and
					// lumpy round the corners. Half the bend, over a shallower rim, reads smooth.
					layer.setValue(-30, forKeyPath: "filters.glassBackground.inputInnerRefractionAmount")
					layer.setValue(16, forKeyPath: "filters.glassBackground.inputInnerRefractionHeight")
					found = true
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

		private func clarifyOnceDrawn(tries: Int = 30) {
			DispatchQueue.main.async { [weak self] in
				guard let self, !self.clarify(), tries > 0, self.window != nil else { return }
				self.clarifyOnceDrawn(tries: tries - 1)
			}
		}

		func move(to rect: CGRect, cornerRadius: CGFloat, opening: Bool, animated: Bool) {
			guard placed, animated, glass.frame != rect else {
				glass.frame = rect
				glass.cornerRadius = cornerRadius
				placed = true
				glass.layoutSubtreeIfNeeded()
				if !clarify() { clarifyOnceDrawn() }
				return
			}
			let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
			NSAnimationContext.runAnimationGroup { context in
				context.allowsImplicitAnimation = true
				if reduceMotion {
					context.duration = 0.12
					context.timingFunction = CAMediaTimingFunction(name: .easeOut)
				} else if opening {
					context.duration = 0.42
					context.timingFunction = CAMediaTimingFunction(controlPoints: 0.24, 1.12, 0.38, 1)
				} else {
					context.duration = 0.18
					context.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
				}
				glass.animator().frame = rect
			} completionHandler: { [weak self] in
				MainActor.assumeIsolated {
					self?.glass.layoutSubtreeIfNeeded()
					self?.clarify()
				}
			}
			glass.cornerRadius = cornerRadius
			clarifyOnceDrawn()
		}
	}
}

private final class GlassMenuPanel: NSPanel {
	override var canBecomeKey: Bool { false }
	override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// The glass, sized between the button and the menu, with the rows waiting in their places.
private struct GlassMenuStage: View {
	let presenter: GlassMenuPresenter
	@Namespace private var rows
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency

	var body: some View {
		let frame = presenter.isOpen ? presenter.menu : presenter.anchor
		let shape = RoundedRectangle(cornerRadius: presenter.isOpen ? GlassMenuStyle.radius : presenter.anchor.height / 2, style: .continuous)
		ZStack(alignment: .topLeading) {
			if reduceTransparency {
				shape.fill(Color(nsColor: .controlBackgroundColor)).overlay { shape.strokeBorder(Theme.separator) }
					.frame(width: frame.width, height: frame.height)
					.offset(x: frame.minX, y: frame.minY)
			} else {
				// AppKit's glass, not SwiftUI's. SwiftUI's only refracts what is in its own
				// window, and this panel holds nothing but the menu, so it drew a flat grey
				// slab. This samples the window under it, as the system's menus do. It moves
				// itself between the button and the menu: SwiftUI does not animate a view of
				// AppKit's, which left the glass appearing at its full size at once.
				MenuGlass(rect: frame, cornerRadius: presenter.isOpen ? GlassMenuStyle.radius : presenter.anchor.height / 2,
					opening: presenter.isOpen,
					bridge: presenter.bridge.map { presenter.isOpen ? $0 : presenter.anchor })
					.frame(maxWidth: .infinity, maxHeight: .infinity)
			}

			list
				.frame(width: presenter.menu.width, height: presenter.menu.height, alignment: .top)
				.offset(x: presenter.menu.minX, y: presenter.menu.minY)
				.mask(alignment: .topLeading) {
					shape.frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
				}
				.opacity(presenter.isOpen ? 1 : 0)
				.animation(.easeOut(duration: presenter.isOpen ? 0.16 : 0.1), value: presenter.isOpen)
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
		.opacity(presenter.isOpen ? 1 : 0.001)
		.animation(presenter.isOpen ? .linear(duration: 0.04) : .easeIn(duration: 0.16), value: presenter.isOpen)
	}

	private var list: some View {
		VStack(spacing: 0) {
			ForEach(Array(presenter.items.enumerated()), id: \.element.id) { index, item in
				if index > 0, item.startsGroup {
					Rectangle().fill(Theme.separator).frame(height: 1)
						.padding(.horizontal, GlassMenuStyle.lead)
						.frame(height: GlassMenuStyle.gap)
				}
				row(item)
			}
		}
		.padding(GlassMenuStyle.inset)
		.background {
			if let hot = presenter.hot {
				RoundedRectangle(cornerRadius: GlassMenuStyle.radius - GlassMenuStyle.inset, style: .continuous)
					.fill(Theme.label.opacity(0.1))
					.matchedGeometryEffect(id: hot, in: rows, isSource: false)
			}
		}
		.animation(GlassMenuStyle.highlight, value: presenter.hot)
	}

	private func row(_ item: GlassMenuItem) -> some View {
		HStack(spacing: 8) {
			if let symbol = item.symbol {
				Image(systemName: symbol).font(.system(size: 13.5, weight: .medium)).frame(width: 20)
			}
			Text(item.title).font(.body).lineLimit(1)
			Spacer(minLength: 10)
			if item.isChosen {
				Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold))
			}
		}
		.foregroundStyle(item.isDestructive ? Theme.danger : Theme.label)
		.padding(.horizontal, GlassMenuStyle.lead)
		.frame(height: GlassMenuStyle.row)
		.contentShape(Rectangle())
		.matchedGeometryEffect(id: item.id, in: rows)
		.onContinuousHover { phase in if case .active = phase, presenter.hot != item.id { presenter.point(at: item.id) } }
		.onTapGesture { presenter.pick(item.id) }
	}
}

/// A button that opens a glass menu. With VoiceOver on it is the system's menu instead, which
/// VoiceOver already knows how to walk.
struct GlassMenuButton<Label: View>: View {
	let title: String
	var value: String?
	/// Built when the menu opens, so it is never out of date.
	let items: () -> [GlassMenuItem]
	@ViewBuilder let label: Label

	@State private var id = UUID()
	@State private var place = GlassMenuAnchor()
	@State private var presenter = GlassMenuPresenter.shared
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

	var body: some View {
		Group {
			if voiceOver {
				Menu { system } label: { label }
					.menuStyle(.button)
			} else {
				Button {
					guard let window = place.view?.window, let frame = place.frame else { return }
					presenter.show(items(), from: id, anchor: frame, in: window)
				} label: {
					label
				}
				.background { GlassMenuAnchorReader(anchor: place) }
				.opacity(presenter.source == id ? 0 : 1)
			}
		}
		.accessibilityLabel(title)
		.accessibilityValue(value ?? "")
	}

	private var system: some View {
		ForEach(items()) { item in
			if item.startsGroup { Divider() }
			Button(role: item.isDestructive ? .destructive : nil, action: item.action) {
				if item.isChosen { SwiftUI.Label(item.title, systemImage: "checkmark") } else { Text(item.title) }
			}
		}
	}
}

@MainActor private final class GlassMenuAnchor {
	weak var view: NSView?
	var frame: CGRect? {
		guard let view, let window = view.window else { return nil }
		return window.convertToScreen(view.convert(view.bounds, to: nil))
	}
}

private struct GlassMenuAnchorReader: NSViewRepresentable {
	let anchor: GlassMenuAnchor
	func makeNSView(context: Context) -> NSView { let view = NSView(); anchor.view = view; return view }
	func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
}
