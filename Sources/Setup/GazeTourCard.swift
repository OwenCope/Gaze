import AppKit
import SwiftUI

/// What is behind a page's scene: this Mac's own desktop, as it is or out of focus.
enum TourDesk {
	case sharp, blurred
}

/// The card every tour and setup screen is.
///
/// The same two things Settings is made of: the desktop picture, and a black page on top of it.
/// The scene plays on the desktop, the words and the one button sit on the page. Between pages
/// the desktop stays where it is and only goes in and out of focus, so moving on feels like
/// looking somewhere else rather than changing slides.
///
/// Takes the pages and callbacks TourKit's slideshow took, so each step kept its own logic.
struct GazeTourCard: View {
	let pages: [TourPage]
	var initialPageIndex = 0
	var continueButtonTitle: LocalizedStringKey
	var finishButtonTitle: LocalizedStringKey
	var onFinish: (() -> Void)?
	var onClose: (() -> Void)?
	var desk: (Int) -> TourDesk = { _ in .sharp }
	var sceneHeight: CGFloat = 384
	var pageMedia: ((Int) -> AnyView?)?
	var pageAccessory: ((Int) -> AnyView?)?
	var primaryEnabled = true
	var showsPrimaryButton = true
	var primaryHoverSymbol: String?
	var secondaryButtonTitle: LocalizedStringKey?
	var onSecondary: (() -> Void)?
	var footer: AnyView?
	var onBack: (() -> Void)?
	/// The words, the button and the controls wait while the picture has the stage to itself.
	var holdsPage = false
	/// Gaze's opening: the whole window first, then, once `introSettled`, the picture card's
	/// place and shape, so the opening becomes the first page's picture.
	var intro: AnyView?
	/// Pages drawn straight on the glass, with no picture card: the welcome page.
	var cardless: (Int) -> Bool = { _ in false }
	/// Pages that share a key share one picture, kept rather than replaced as they change, so
	/// it can change what it shows in place.
	var sceneKey: (Int) -> Int = { $0 }
	@State private var wallpaper = DesktopWallpaper.shared

	@State private var index: Int?
	@State private var movesBack = false
	@State private var hovered = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency
	@Environment(\.colorScheme) private var colorScheme

	private var current: Int { min(max(0, index ?? initialPageIndex), max(0, pages.count - 1)) }
	private var isLast: Bool { current >= pages.count - 1 }
	private static let radius: CGFloat = 32
	/// The window's glass all round the picture, as in Settings round its page.
	private static let rim: CGFloat = 8

	var body: some View {
		ZStack(alignment: .top) {
			// The picture is a card of its own inside the window's rim, its corners following
			// the window's. It and its controls are always dark-on-picture; the page below
			// lies straight on the glass and follows the theme.
			Group {
				TourDesktop(desk: desk(current))
				scene
			}
			.environment(\.colorScheme, .dark)
			.mask(alignment: .top) { pictureCard }
			.opacity(cardless(current) ? 0 : 1)
			if cardless(current), let media = pageMedia?(current) {
				media
					.frame(width: GazeTourSizing.panelWidth, height: sceneHeight)
					.transition(.opacity)
			}
			VStack(spacing: 0) {
				Color.clear.frame(height: sceneHeight)
				page
					.opacity(holdsPage ? 0 : 1)
					.offset(y: holdsPage ? 10 : 0)
					.allowsHitTesting(!holdsPage)
			}
			// Over the picture the controls are always the dark kind; on the bare glass of the
			// welcome page they follow the theme, or a white close button vanishes in Light Mode.
			controls.environment(\.colorScheme, cardless(current) ? colorScheme : .dark)
				.opacity(holdsPage ? 0 : 1)
				.allowsHitTesting(!holdsPage)
			if let intro {
				intro.frame(width: GazeTourSizing.panelWidth, height: GazeTourSizing.panelHeight)
			}
		}
		.frame(width: GazeTourSizing.panelWidth, height: GazeTourSizing.panelHeight)
		.background { windowGlass }
		.clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
		.animation(reduceMotion ? nil : Self.turn, value: current)
	}

	/// Where the picture shows: inside the rim on three sides, down to where the page starts.
	private var pictureCard: some View {
		RoundedRectangle(cornerRadius: Self.radius - Self.rim, style: .continuous)
			.padding([.horizontal, .top], Self.rim)
			.frame(width: GazeTourSizing.panelWidth, height: sceneHeight)
	}

	/// Dark glass in Dark Mode and light glass in Light Mode, with the desktop showing through.
	/// Solid under Reduce Transparency.
	@ViewBuilder private var windowGlass: some View {
		let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
		if reduceTransparency {
			shape.fill(colorScheme == .dark ? Color(white: 0.08) : Color(white: 0.96))
		} else {
			// Tinted with the desktop picture's own colour, so the window looks made for this desk.
			Color.clear.glassEffect(.regular.tint(WallpaperTint.glass(of: wallpaper.image, dark: colorScheme == .dark)), in: shape)
		}
	}

	/// One spring for the whole page turn.
	private static let turn = Animation.spring(response: 0.46, dampingFraction: 0.88)

	// MARK: - The scene

	private var scene: some View {
		ZStack {
			if let media = pageMedia?(current) {
				media
					.frame(width: GazeTourSizing.panelWidth, height: sceneHeight)
					.id(sceneKey(current))
					.transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))
			}
		}
		.frame(width: GazeTourSizing.panelWidth, height: sceneHeight)
		// Not cut off at its foot: a picture that runs on, like the Mac's screen, carries on
		// under the page's soft edge instead of the desk showing through there.
	}

	// MARK: - The page

	private var page: some View {
		VStack(spacing: 0) {
			ZStack {
				if let footer { footer } else if pages.count > 1 {
					TourDots(count: pages.count, current: current)
				}
			}
			.frame(height: 8)
			.padding(.top, 20)

			Spacer(minLength: 8)
			words
			if let accessory = pageAccessory?(current) { accessory.padding(.top, 16) }
			Spacer(minLength: 8)

			if showsPrimaryButton { primary } else { Color.clear.frame(height: 40) }
			if let secondaryButtonTitle, let onSecondary {
				Button(action: onSecondary) {
					Text(secondaryButtonTitle)
						.font(Typography.control)
						.foregroundStyle(.secondary)
						.padding(6)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.padding(.top, 6)
			}
		}
		.padding(.horizontal, 40)
		.padding(.bottom, 26)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}

	private var words: some View {
		let side: CGFloat = movesBack ? -1 : 1
		return ZStack {
			if pages.indices.contains(current) {
				VStack(spacing: 8) {
					Text(pages[current].title)
						.font(.system(size: 30, weight: .bold))
						.tracking(-0.4)
						.foregroundStyle(.primary)
						.accessibilityAddTraits(.isHeader)
					Text(pages[current].description)
						.font(.system(size: 15))
						.lineSpacing(3)
						.foregroundStyle(.secondary)
						.frame(maxWidth: 480)
				}
				.multilineTextAlignment(.center)
				.fixedSize(horizontal: false, vertical: true)
				.id(current)
				.transition(reduceMotion ? .opacity : .asymmetric(
					insertion: .opacity.combined(with: .offset(x: 28 * side)),
					removal: .opacity.combined(with: .offset(x: -28 * side))))
			}
		}
		.frame(maxWidth: .infinity)
	}

	private var primary: some View {
		Button(action: advance) {
			let morphed = hovered && primaryHoverSymbol != nil && !reduceMotion
			ZStack {
				Text(isLast ? finishButtonTitle : continueButtonTitle)
					.font(.system(size: 15, weight: .semibold))
					.opacity(morphed ? 0 : 1)
					.blur(radius: morphed ? 8 : 0)
				if let primaryHoverSymbol {
					Image(systemName: primaryHoverSymbol)
						.font(.system(size: 17, weight: .semibold))
						.opacity(morphed ? 1 : 0)
						.blur(radius: morphed ? 0 : 8)
						.accessibilityHidden(true)
				}
			}
			.frame(width: 200, height: 28)
			.animation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.34), value: hovered)
		}
		.onHover { hovered = $0 }
		.buttonStyle(.glassProminent)
		.tint(Color.accentColor)
		.buttonBorderShape(.capsule)
		.controlSize(.large)
		.keyboardShortcut(.defaultAction)
		.disabled(!primaryEnabled)
	}

	// MARK: - Back and close

	private var controls: some View {
		HStack {
			let canGoBack = onBack != nil || current > 0
			circle("chevron.left", label: tr("Back", "返回"), action: goBack)
				.opacity(canGoBack ? 1 : 0)
				.disabled(!canGoBack)
				.accessibilityHidden(!canGoBack)
			Spacer()
			if let onClose {
				circle("xmark", label: tr("Close", "关闭"), action: onClose)
					.accessibilityIdentifier("tour-close")
					.keyboardShortcut(.cancelAction)
			}
		}
		// The same inset from the picture's top as from its sides, so they sit in its corners.
		.padding(.horizontal, Self.rim + 12)
		.padding(.top, Self.rim + 12)
	}

	private func circle(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Image(systemName: symbol)
				.font(.system(size: 13, weight: .semibold))
				// The page's own ink: dark on the pale Welcome page, white over the pictures
				// (whose controls are dark). White on clear glass vanished on a pale window.
				.foregroundStyle(.primary)
				.frame(width: 24, height: 24)
		}
		.buttonStyle(.glass(.regular))
		.buttonBorderShape(.circle)
		.accessibilityLabel(label)
		.help(label)
	}

	// MARK: - Turning

	private func advance() {
		guard isLast else {
			movesBack = false
			index = current + 1
			return
		}
		if let onFinish { onFinish() } else { onClose?() }
	}

	private func goBack() {
		guard current > 0 else { onBack?(); return }
		movesBack = true
		index = current - 1
	}
}

/// This Mac's desktop picture behind the scene, with the top and bottom eased down so glass and
/// white marks have something to sit on whatever the picture is.
private struct TourDesktop: View {
	let desk: TourDesk
	@State private var wallpaper = DesktopWallpaper.shared
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency

	var body: some View {
		ZStack {
			if let image = wallpaper.image ?? wallpaper.darkTile {
				GeometryReader { proxy in
					Image(nsImage: image)
						.resizable()
						.scaledToFill()
						.frame(width: proxy.size.width, height: proxy.size.height)
						.blur(radius: desk == .blurred ? 30 : 0, opaque: true)
						.clipped()
				}
				Color.black.opacity(desk == .blurred ? 0.34 : 0.04)
			} else {
				if reduceTransparency {
					SetupBackdrop()
				} else {
					// No picture to read: most of Apple's wallpapers are drawn live, with no picture
					// file of themselves, and the panel was black on them. The real desktop behind
					// the window instead, blurred, so the panel still wears its colours.
					DesktopBehindWindow()
					Color.black.opacity(0.34)
				}
			}
		}
		.accessibilityHidden(true)
		.allowsHitTesting(false)
	}
}

/// The desktop behind the window, blurred by macOS itself: what the window sits on, whatever
/// draws it. Needs no picture of the wallpaper and no Screen Recording.
private struct DesktopBehindWindow: NSViewRepresentable {
	func makeNSView(context: Context) -> NSVisualEffectView {
		let view = NSVisualEffectView()
		view.blendingMode = .behindWindow
		view.material = .fullScreenUI
		view.state = .active
		return view
	}

	func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// Where a page is in its run: dots, with the current one drawn out long. In the text's own
/// colour, so they read on the white page and the black one.
struct TourDots: View {
	let count: Int
	let current: Int
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		HStack(spacing: 7) {
			ForEach(0..<count, id: \.self) { index in
				Capsule(style: .continuous)
					.fill(Color.primary.opacity(index == current ? 0.85 : 0.22))
					.frame(width: index == current ? 22 : 7, height: 7)
			}
		}
		.animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.86), value: current)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(tr("Page \(current + 1) of \(count)", "第 \(current + 1) 页，共 \(count) 页"))
	}
}
