import AVFoundation
import AppKit
import ApplicationServices
import CoreImage
import FinderSync
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// Two fingers sideways on the trackpad turn Settings to the page beside this one, the way pages
/// turn on a phone: the next page is joined to the edge of this one, both move with the fingers
/// one to one, a tap under them says when letting go will turn it, and the turn finishes on its
/// own from wherever the fingers left it.
@MainActor @Observable
final class PageSwipe {
	/// How far the pages have moved with the fingers. Negative brings the next page in.
	var drag: CGFloat = 0
	/// The page coming in, and which side it comes from: 1 the next, on the right; -1 the one before.
	var neighbour: SettingsPlace?
	var side = 0
	/// The page's width, which is how far a turn travels.
	var width: CGFloat = 600
	/// A turn or a spring back is finishing; a new swipe waits for it.
	var settling = false { didSet { settlingSince = settling ? .now : nil } }
	/// When the settle began, so one whose end never came can't hold every swipe after it.
	private(set) var settlingSince: Date?
	/// How far the page goes for each point the fingers go, and where letting go turns it: a
	/// page follows a little ahead of the fingers, and a third of the way is enough.
	static let gain: CGFloat = 1.5
	static let turnAt: CGFloat = 0.32
	/// Past halfway: the tap has been given, the incoming page has come sharp, the outgoing one
	/// has begun to blur, and the title has swapped.
	var pastHalf = false
	/// A page growing out of something on the page, rather than sliding in: where from, and how far.
	var genieFrom: CGRect?
	var genie: CGFloat = 0
	/// The genie running backwards: the page shrinking into the icon it came out of.
	var genieClosing = false
	/// Where each app's page grew from, so it can go back into the same icon.
	var genieOrigins: [String: CGRect] = [:]
	/// Rows with a swipe of their own (Remove) under the pointer: a gesture that starts over one
	/// is the row's.
	static var rowsUnderPointer = 0
	/// Things that scroll sideways themselves, by frame in the window: a swipe that starts over
	/// one is theirs. SwiftUI's scrollers are not AppKit scroll views a hit test can find.
	static var sidewaysZones: [UUID: SidewaysZone] = [:]

	/// A sideways scroller, and whether it has more to show each way. At its end, a swipe over
	/// it turns the page instead.
	struct SidewaysZone {
		var frame: CGRect = .zero
		var moreBefore = false
		var moreAfter = false
		/// Whether a swipe bringing in the page on `side` (1 the next) would scroll this instead.
		func keeps(side: Int) -> Bool { side > 0 ? moreAfter : moreBefore }
	}

	/// Share of the way across, for things that move with the pages: -1 to 1.
	var progress: CGFloat { width > 0 ? max(-1, min(1, drag / width)) : 0 }

	/// How soft a page is while the swipe is under way: the one leaving stays sharp to halfway
	/// and softens after it; the one arriving is soft until it is nearly halfway in.
	func blur(leaving: Bool) -> CGFloat {
		func step(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat) -> CGFloat {
			let t = max(0, min(1, (x - a) / (b - a)))
			return t * t * (3 - 2 * t)
		}
		let along = abs(progress)
		return 7 * (leaving ? step(0.5, 0.85, along) : 1 - step(0.2, 0.5, along))
	}

	/// At either end there is no page to bring in: the page gives a little and no more.
	static func rubber(_ travel: CGFloat) -> CGFloat {
		(travel < 0 ? -1 : 1) * 44 * (1 - exp(-abs(travel) / 110))
	}
}

/// Behind the page: reads the trackpad's scroll events for the page's own window and area.
/// It never takes a click, and vertical scrolling, a mouse wheel and anything that scrolls
/// sideways under the fingers pass through untouched.
struct PageSwipeCatcher: NSViewRepresentable {
	let swipe: PageSwipe
	let reduceMotion: Bool
	/// The page beside the current one: 1 the next, -1 the one before; nil at an end.
	let beside: (Int) -> SettingsPlace?
	/// Makes the page that has come all the way in the current one.
	let turn: (SettingsPlace) -> Void
	/// Two fingers down: closes a page that came out of an icon. False where nothing closes that way.
	var collapse: () -> Bool = { false }

	func makeNSView(context: Context) -> CatcherView {
		let view = CatcherView()
		view.swipe = swipe
		update(view)
		return view
	}

	func updateNSView(_ view: CatcherView, context: Context) { update(view) }

	private func update(_ view: CatcherView) {
		view.beside = beside
		view.turn = turn
		view.collapse = collapse
		view.reduceMotion = reduceMotion
	}

	final class CatcherView: NSView {
		var swipe: PageSwipe?
		var beside: ((Int) -> SettingsPlace?)?
		var turn: ((SettingsPlace) -> Void)?
		var collapse: (() -> Bool)?
		var reduceMotion = false
		/// A downward pull is being read, and how far it has come.
		private var pulling = false
		private var pull: CGFloat = 0
		private var monitor: Any?
		private var tracking = false
		private var travel: CGFloat = 0
		/// Finishes a swipe whose end never arrives: something else can take the gesture's last
		/// events for itself, and the pages were left halfway.
		private var watchdog: DispatchWorkItem?
		/// The last few movements, for a flick that turns the page short of halfway.
		private var recent: [CGFloat] = []
		/// Past halfway, where letting go turns the page; the tap is given each time it's crossed.
		private var pastHalf = false
		private var tapped = false
		/// The pages have started to move under the fingers: one light tap says so.
		private var started = false
		/// At either end the page has given as far as it will: one bump says there's nothing more.
		private var bumped = false
		/// The flick after a swipe belongs to the swipe, not to the page under it.
		private var swallowMomentum = false
		/// A gesture is under way, and which way it goes isn't known yet: its first events can be
		/// tiny or a little diagonal, and deciding from the first alone left the page standing.
		private var inGesture = false
		private var deciding = false
		private var sum = CGSize.zero
		private var eligible = false
		private var startPoint = NSPoint.zero

		override func hitTest(_ point: NSPoint) -> NSView? { nil }

		override func viewDidMoveToWindow() {
			super.viewDidMoveToWindow()
			if window == nil { uninstall() } else { install() }
		}

		private func install() {
			guard monitor == nil else { return }
			monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
				guard let self else { return event }
				return MainActor.assumeIsolated { self.takes(event) } ? nil : event
			}
		}

		private func uninstall() {
			if let monitor { NSEvent.removeMonitor(monitor) }
			monitor = nil
		}

		/// Whether this event is the page's: true swallows it.
		private func takes(_ event: NSEvent) -> Bool {
			guard let window, event.window === window, let swipe else { return false }
			if !event.momentumPhase.isEmpty {
				guard swallowMomentum else { return false }
				if event.momentumPhase == .ended || event.momentumPhase == .cancelled { swallowMomentum = false }
				return true
			}
			let phase = event.phase
			let ends = phase == .ended || phase == .cancelled
			// A new gesture, also when something else took its first event.
			if phase == .began || (phase == .changed && !inGesture) {
				recoverStaleSettle(swipe)
				inGesture = true
				deciding = true
				sum = .zero
				startPoint = event.locationInWindow
				eligible = bounds.contains(convert(startPoint, from: nil)) && !swipe.settling
					&& PageSwipe.rowsUnderPointer == 0
				tracking = false
				pulling = false
				pull = 0
				travel = 0
				recent = []
				pastHalf = false
				tapped = false
				started = false
				bumped = false
			}
			guard inGesture else { return false }
			if ends { inGesture = false }

			if deciding {
				sum.width += event.scrollingDeltaX
				sum.height += event.scrollingDeltaY
				// A few points of movement say which way it goes.
				guard hypot(sum.width, sum.height) >= 4 || ends else { return false }
				deciding = false
				guard eligible else { return false }
				if abs(sum.width) > abs(sum.height) * 1.2 {
					let first = fingers(sum.width, event)
					// Bringing in the next page is fingers to the left.
					let side = first < 0 ? 1 : -1
					let fromTop = CGPoint(x: startPoint.x, y: (window.contentView?.bounds.height ?? 0) - startPoint.y)
					let scrollerHasMore = PageSwipe.sidewaysZones.values.contains { $0.frame.contains(fromTop) && $0.keeps(side: side) }
					guard !scrollerHasMore, !scrollsSideways(at: startPoint, in: window) else { return false }
					tracking = true
					travel = first
					recent = [first]
					follow(swipe)
				} else {
					// Mostly downward: a pull that may close a page grown from an icon.
					let down = event.isDirectionInvertedFromDevice ? sum.height : -sum.height
					guard down > 0, abs(sum.height) > abs(sum.width) * 1.5 else { return false }
					pulling = true
					pull = down
				}
			} else if pulling {
				pull += event.isDirectionInvertedFromDevice ? event.scrollingDeltaY : -event.scrollingDeltaY
			} else if tracking, phase == .changed || phase == .began {
				let moved = fingers(event.scrollingDeltaX, event)
				travel += moved
				recent = Array((recent + [moved]).suffix(4))
				follow(swipe)
			}

			if pulling {
				if pull > 36 {
					pulling = false
					if collapse?() == true { swallowMomentum = true; return true }
				}
				if ends { pulling = false }
				return false
			}
			guard tracking else { return false }
			watchdog?.cancel()
			if ends {
				tracking = false
				swallowMomentum = true
				release(swipe, cancelled: phase == .cancelled)
			} else {
				let item = DispatchWorkItem { [weak self] in
					guard let self, self.tracking, let swipe = self.swipe else { return }
					self.tracking = false
					self.inGesture = false
					self.release(swipe, cancelled: false)
				}
				watchdog = item
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: item)
			}
			return true
		}

		/// Which way the fingers went, whichever way scrolling is set to run.
		private func fingers(_ deltaX: CGFloat, _ event: NSEvent) -> CGFloat {
			let raw = event.isDirectionInvertedFromDevice ? deltaX : -deltaX
			return Preferences.shared.invertPageSwipe ? -raw : raw
		}

		/// A turn or spring back whose end never came: put the pages back where they rest, so
		/// it can't hold every swipe after it.
		private func recoverStaleSettle(_ swipe: PageSwipe) {
			guard swipe.settling, swipe.genieFrom == nil, let since = swipe.settlingSince,
				Date().timeIntervalSince(since) > 1.2 else { return }
			var still = Transaction(); still.disablesAnimations = true
			withTransaction(still) {
				swipe.drag = 0
				swipe.neighbour = nil
				swipe.side = 0
				swipe.pastHalf = false
				swipe.settling = false
			}
		}

		/// The pages under the fingers.
		private func follow(_ swipe: PageSwipe) {
			// Fingers to the left bring the next page in from the right, as on a phone.
			let side = travel < 0 ? 1 : -1
			let neighbour = travel == 0 ? nil : beside?(side)
			if reduceMotion {
				// No sliding: the page turns once the fingers have gone far enough.
				if let neighbour, abs(travel) > 90, !pastHalf {
					pastHalf = true
					TrackpadHaptics.tap(.firm)
					turn?(neighbour)
				}
				return
			}
			if swipe.neighbour != neighbour || swipe.side != side {
				swipe.neighbour = neighbour
				swipe.side = neighbour == nil ? 0 : side
			}
			guard neighbour != nil else {
				swipe.drag = PageSwipe.rubber(travel)
				// The page has given most of what it will at the end: a bump, once.
				if !bumped, abs(swipe.drag) > 30 {
					bumped = true
					TrackpadHaptics.tap(.medium)
				}
				return
			}
			swipe.drag = max(-swipe.width, min(swipe.width, travel * PageSwipe.gain))
			if !started, abs(swipe.drag) > 10 {
				started = true
				TrackpadHaptics.tap(.light)
			}
			let past = abs(swipe.drag) > swipe.width * PageSwipe.turnAt
			if past != pastHalf {
				pastHalf = past
				tapped = true
				// The firm one: from here letting go turns the page, and back past it, it won't.
				TrackpadHaptics.tap(.firm)
				swipe.pastHalf = past
			}
		}

		/// Letting go: past halfway, or flicked towards the next page, it turns; otherwise it
		/// goes back. Either way from where the fingers left it, on a spring.
		private func release(_ swipe: PageSwipe, cancelled: Bool) {
			guard !reduceMotion else { return }
			let speed = recent.isEmpty ? 0 : recent.reduce(0, +) / CGFloat(recent.count)
			let flicked = abs(speed) > 9 && (speed < 0) == (swipe.drag < 0)
			if !cancelled, let neighbour = swipe.neighbour, abs(swipe.drag) > swipe.width * PageSwipe.turnAt || flicked {
				if !tapped { TrackpadHaptics.tap(.firm) }
				swipe.pastHalf = true
				let end = -CGFloat(swipe.side) * swipe.width
				swipe.settling = true
				withAnimation(.spring(response: 0.34, dampingFraction: 0.92)) {
					swipe.drag = end
				} completion: { [weak self] in
					self?.turn?(neighbour)
					swipe.settling = false
					// And one as it lands.
					TrackpadHaptics.tap(.medium)
				}
			} else {
				swipe.settling = true
				swipe.pastHalf = false
				withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
					swipe.drag = 0
				} completion: {
					swipe.neighbour = nil
					swipe.side = 0
					swipe.settling = false
				}
			}
		}

		/// A carousel or other sideways scroller under the fingers keeps the swipe.
		private func scrollsSideways(at point: NSPoint, in window: NSWindow) -> Bool {
			var view = window.contentView?.hitTest(window.contentView?.convert(point, from: nil) ?? point)
			while let current = view {
				if let scroll = current as? NSScrollView, let document = scroll.documentView,
					document.frame.width > scroll.contentView.bounds.width + 1 { return true }
				view = current.superview
			}
			return false
		}
	}
}

/// The page's icon and name in the toolbar while the sidebar is folded away, and inside a page
/// always, as "App Lock › Safari", since nothing else then says where this is. It slides with
/// the pages, and the next name takes the old one's place as the pages pass halfway.
struct PageTitleStrip: View {
	let current: PlaceLabel
	let neighbour: PlaceLabel?
	let swipe: PageSwipe
	/// Through a swipe or a click the pages' own progress; growing out of an icon or back into
	/// it, the genie's.
	private var progress: CGFloat {
		swipe.genieFrom == nil ? swipe.progress : (swipe.genieClosing ? 1 - swipe.genie : swipe.genie)
	}
	private var side: Int { swipe.side }
	/// Further in while the sidebar is out, so the breadcrumb starts on the page, not across its edge.
	var leading: CGFloat = 20
	/// The sidebar already says which page this is: only a page inside one gets a name here, and
	/// it comes and goes with the pages rather than all at once at the end.
	var hidesTopLevel = false
	let back: () -> Void
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	/// How far the next name has taken over: nothing until the pages are a third of the way,
	/// all of it by two thirds, eased, so it changes under the fingers rather than on a timer, and
	/// is half done at halfway, where the firm tap is.
	private var handover: CGFloat {
		guard neighbour != nil else { return 0 }
		let t = max(0, min(1, (abs(progress) - 0.3) / 0.4))
		return t * t * (3 - 2 * t)
	}

	var body: some View {
		let taken = handover
		ZStack(alignment: .leading) {
			// The old name drifts out the way the pages go, fading and softening.
			label(current)
				.offset(x: -CGFloat(side) * 18 * taken)
				.opacity(visibility(current) * (1 - taken))
				.blur(radius: reduceMotion ? 0 : 3 * taken)
				.allowsHitTesting(visibility(current) > 0)
				// Its own identity, so a page changed from the sidebar fades one name out and the
				// next in, rather than the new name showing and then fading.
				.id(Self.key(current))
				.transition(.opacity)
			// The new one comes from the side the next page comes from, into the old one's place.
			if let neighbour {
				label(neighbour)
					.offset(x: CGFloat(side) * 18 * (1 - taken))
					.opacity(visibility(neighbour) * taken)
					.blur(radius: reduceMotion ? 0 : 3 * (1 - taken))
					.allowsHitTesting(false)
			}
		}
		// A turn finished by the pages swaps these in a step with animations off, where both look
		// the same; only a change made elsewhere, like the sidebar, fades.
		.animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: Self.key(current))
		.frame(width: 360, alignment: .leading)
		.mask {
			LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.02),
				.init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
				startPoint: .leading, endPoint: .trailing)
		}
	}

	private func visibility(_ place: PlaceLabel) -> Double { hidesTopLevel && !place.inside ? 0 : 1 }

	private static func key(_ place: PlaceLabel) -> String { "\(place.pane.rawValue)|\(place.inside)|\(place.title)" }

	@ViewBuilder
	private func label(_ shown: PlaceLabel) -> some View {
		HStack(spacing: 8) {
			if shown.inside {
				// The page it's in, quieter, and a way back to it.
				Button(action: back) {
					HStack(spacing: 8) {
						PaneArtwork(pane: shown.pane, dark: colorScheme == .dark)
						Text(shown.pane.title).foregroundStyle(.secondary)
					}
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.help(tr("Back to \(shown.pane.title)", "返回\(shown.pane.title)"))
				Image(systemName: "chevron.forward")
					.font(.system(size: 11, weight: .semibold))
					.foregroundStyle(.tertiary)
				if let icon = shown.icon, shown.isPhoto {
					// A face's picture is a photo of someone: as it is, in a circle.
					Image(nsImage: icon).resizable().scaledToFill()
						.frame(width: 22, height: 22)
						.clipShape(Circle())
				} else if let icon = shown.icon {
					LookIcon(icon: icon)
						.aspectRatio(contentMode: .fill)
						.frame(width: 22, height: 22)
						.clipShape(.rect(cornerRadius: 6.4, style: .continuous))
				}
				Text(shown.title)
			} else {
				PaneArtwork(pane: shown.pane, dark: colorScheme == .dark)
				Text(shown.title)
			}
		}
		.font(.system(size: 15, weight: .semibold))
		.lineLimit(1)
		// Whole names: the strip's own fade takes a long one at its end rather than "App L…".
		.fixedSize()
		.padding(.leading, leading)
		.accessibilityElement(children: .contain)
		.accessibilityAddTraits(.isHeader)
	}
}

/// One page's place while the pages move: grown out of an icon, its card, how far across, and
/// how soft. Reads the swipe itself, so following the fingers redraws this and not the page.
struct SwipePlacement: ViewModifier {
	let swipe: PageSwipe
	let isCurrent: Bool
	let isStage: Bool
	let size: CGSize
	let radius: CGFloat
	let reduceMotion: Bool

	func body(content: Content) -> some View {
		let growing = swipe.genieFrom != nil
		content
			.modifier(GenieGrow(active: (swipe.genieClosing ? isCurrent : !isCurrent) && growing,
				from: swipe.genieFrom ?? .zero, in: size, progress: swipe.genie, radius: radius))
			// Each page its own card, rounded as the panel is, so side by side under a swipe they
			// hug with the window's rim between them, as the sidebar and the page do.
			.background { if !isStage { SettingsPanelGround() } }
			.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
			.offset(x: growing ? 0 : CGFloat(isCurrent ? 0 : swipe.side) * (size.width + SettingsView.pageGap) + swipe.drag)
			.blur(radius: reduceMotion || swipe.neighbour == nil ? 0
				// Growing out of an icon it clears as it grows; the page under it stays as it is.
				: growing ? (isCurrent ? 0 : 6 * (1 - min(1, swipe.genie)))
				: swipe.blur(leaving: isCurrent))
	}
}

/// A page growing out of a frame on the page under it, as a window comes out of the Dock: tall
/// and narrow first, widening as it rises, its corners settling to the page's own.
struct GenieGrow: ViewModifier, Animatable {
	let active: Bool
	let from: CGRect
	let `in`: CGSize
	var progress: CGFloat
	let radius: CGFloat

	/// Animated through every frame, so the narrow-then-wide shape follows the spring rather than
	/// SwiftUI blending only its first and last sizes.
	var animatableData: CGFloat {
		get { progress }
		set { progress = newValue }
	}

	func body(content: Content) -> some View {
		if active {
			// The page leaves the icon going up, as a window comes out of the Dock: its foot travels
			// from the icon to its place while it rises, it grows taller before it grows wide, and a
			// tilt keeps it narrow where it leaves the icon and wide where it's headed, straightening
			// as it opens. Closing runs the same path backwards, down into the icon.
			let p = max(0, min(1, progress))
			let rise = 1 - pow(1 - p, 2.2)
			let widen = pow(p, 1.5)
			let w = max(1, self.in.width), h = max(1, self.in.height)
			let tall = max(from.height / h, rise)
			let wide = max(from.width / w, widen)
			content
				.clipShape(RoundedRectangle(cornerRadius: radius + (1 - p) * 40, style: .continuous))
				.rotation3DEffect(.degrees(Double(1 - p) * 38), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.55)
				.scaleEffect(x: wide, y: tall, anchor: .bottom)
				.offset(x: (from.midX - w / 2) * (1 - widen), y: (from.midY - h) * (1 - rise))
				.opacity(min(1, Double(p) * 3))
		} else {
			content
		}
	}
}

/// Marks something that scrolls sideways, so a page swipe never starts over it.
struct SidewaysScrollZone: ViewModifier {
	@State private var id = UUID()
	@State private var zone = PageSwipe.SidewaysZone()
	func body(content: Content) -> some View {
		content
			.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
				zone.frame = $0
				PageSwipe.sidewaysZones[id] = zone
			}
			.onScrollGeometryChange(for: [Bool].self) { geometry in
				[geometry.contentOffset.x > 1,
					geometry.contentOffset.x + geometry.containerSize.width < geometry.contentSize.width - 1]
			} action: { _, more in
				zone.moreBefore = more[0]
				zone.moreAfter = more[1]
				PageSwipe.sidewaysZones[id] = zone
			}
			.onDisappear { PageSwipe.sidewaysZones[id] = nil }
	}
}
