import SwiftUI

/// The theme choices, each shown as the settings window wearing it.
///
/// Auto is the light and the dark one together, split along a 45° line. The parent owns the
/// value through `selection`; this view only assigns it on button activation.
struct ThemePreviewPicker: View {
	@Binding var selection: Preferences.AppTheme

	init(selection: Binding<Preferences.AppTheme>) {
		_selection = selection
	}

	private static let order: [Preferences.AppTheme] = [.light, .dark, .system]

	var body: some View {
		HStack(spacing: 14) {
			ForEach(Self.order, id: \.self) { theme in
				let isSelected = theme == selection
				Button { selection = theme } label: {
					VStack(spacing: 7) {
						ThemePreviewThumbnail(theme: theme, isSelected: isSelected)
						Text(theme.title)
							.font(Typography.control.weight(isSelected ? .semibold : .regular))
							.foregroundStyle(isSelected ? Theme.label : Theme.secondaryLabel)
							.lineLimit(1)
							.minimumScaleFactor(0.85)
					}
					.frame(maxWidth: .infinity)
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.accessibilityLabel(theme.title)
				.accessibilityAddTraits(isSelected ? .isSelected : [])
			}
		}
	}
}

/// The real Settings window, photographed in each theme.
private struct ThemePreviewThumbnail: View {
	let theme: Preferences.AppTheme
	let isSelected: Bool
	@Environment(\.concentricCorners) private var concentric

	private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.thumbnailRadius(concentric), style: .continuous) }

	var body: some View {
		preview
			.aspectRatio(8 / 5, contentMode: .fit)
			.clipShape(shape)
			.padding(4)
			.overlay {
				RoundedRectangle(cornerRadius: Theme.thumbnailRingRadius(concentric), style: .continuous)
					.strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2.5)
			}
			.accessibilityHidden(true)
	}

	@ViewBuilder private var preview: some View {
		switch theme {
		case .light: ThemePicture(dark: false)
		case .dark: ThemePicture(dark: true)
		case .system:
			ThemePicture(dark: false).overlay { ThemePicture(dark: true).mask { DiagonalHalf() } }
		}
	}
}

///
/// The window is a photograph with its glass left clear. The desktop under it is the one on this
/// Mac: sharp around the window, blurred where the sidebar's glass lies over it.
private struct ThemePicture: View {
	let dark: Bool
	@State private var desktop = DesktopWallpaper.shared

	private static let windows: [Bool: NSImage] = Dictionary(uniqueKeysWithValues: [false, true].compactMap { dark in
		Bundle.main.url(forResource: dark ? "theme-dark" : "theme-light", withExtension: "png", subdirectory: "Art")
			.flatMap(NSImage.init(contentsOf:)).map { (dark, $0) }
	})

	/// The picture is 640 by 400. Its window starts at 70, 58 and runs off the other two sides.
	private static let width: CGFloat = 640
	private static let corner = CGPoint(x: 70, y: 58)
	/// The window's corner in the picture, drawn here as the edge of the glass over the desk, so
	/// it follows Concentric corners with the real window: its 32 points, or the plain 18.
	private static var radius: CGFloat { 42 * Theme.windowRadius / 32 }

	var body: some View {
		GeometryReader { proxy in
			let k = proxy.size.width / Self.width
			ZStack(alignment: .topLeading) {
				desk(proxy.size)
				desk(proxy.size)
					.blur(radius: 26 * k, opaque: true)
					.mask(alignment: .topLeading) {
						RoundedRectangle(cornerRadius: Self.radius * k, style: .continuous)
							.frame(width: proxy.size.width * 1.5, height: proxy.size.height * 1.5)
							.offset(x: Self.corner.x * k, y: Self.corner.y * k)
					}
				if let window = Self.windows[dark] {
					Image(nsImage: window).resizable().interpolation(.high)
				}
			}
			.frame(width: proxy.size.width, height: proxy.size.height)
			.clipped()
		}
	}

	@ViewBuilder private func desk(_ size: CGSize) -> some View {
		if let tile = dark ? desktop.darkTile : desktop.lightTile {
			Image(nsImage: tile).resizable().interpolation(.high).scaledToFill()
				.frame(width: size.width, height: size.height).clipped()
		} else {
			Color(white: dark ? 0.16 : 0.82)
		}
	}
}

/// Everything below and right of a 45° line through the middle.
private struct DiagonalHalf: Shape {
	func path(in rect: CGRect) -> Path {
		let reach = rect.height / 2
		return Path { path in
			path.move(to: CGPoint(x: rect.midX + reach, y: rect.minY))
			path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
			path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
			path.addLine(to: CGPoint(x: rect.midX - reach, y: rect.maxY))
			path.closeSubpath()
		}
	}
}
