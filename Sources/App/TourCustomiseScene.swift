import SwiftUI

/// Make it yours: the walkthrough's page for Gaze's colour and its corners. The same controls as
/// Appearance, working for real, over a live picture of what they change: the Dock icon in the
/// colour (as the unlock animation will be) and a small window whose corners follow the switch.
struct TourCustomiseScene: View {
	@Bindable private var settings = Preferences.shared
	@Environment(\.colorScheme) private var colorScheme

	private var colour: Color {
		AppColour.color(for: settings.appColour) ?? Color(nsColor: .controlAccentColor)
	}

	var body: some View {
		VStack(spacing: 22) {
			HStack(spacing: 34) {
				// The Dock icon, which follows the colour while Gaze runs.
				Image(nsImage: NSApp.applicationIconImage)
					.resizable().interpolation(.high)
					.frame(width: 112, height: 112)
					.id(settings.appColour)
					.transition(.opacity)
				miniWindow
			}
			.animation(.smooth(duration: 0.4), value: settings.appColour)

			VStack(spacing: 0) {
				HStack {
					Text(tr("Colour", "颜色")).font(.system(size: 13, weight: .medium))
					Spacer(minLength: 16)
					AppColourSwitcher(selection: $settings.appColour)
				}
				.padding(.horizontal, 16).padding(.vertical, 12)
				Divider().padding(.horizontal, 16)
				HStack {
					VStack(alignment: .leading, spacing: 1) {
						Text(tr("Concentric corners", "同心圆角")).font(.system(size: 13, weight: .medium))
						Text(tr("Panels follow the window's curve", "面板跟随窗口的弧度")).font(.system(size: 11)).foregroundStyle(.secondary)
					}
					Spacer(minLength: 16)
					Toggle(tr("Concentric corners", "同心圆角"), isOn: Binding(get: { settings.concentricCorners }, set: { on in
						withAnimation(.timingCurve(0.65, 0, 0.35, 1, duration: WindowCorners.Host.easeDuration)) { settings.concentricCorners = on }
					}))
					.toggleStyle(.switch)
					.labelsHidden()
				}
				.padding(.horizontal, 16).padding(.vertical, 12)
			}
			.frame(width: 470)
			.background {
				Color.clear.glassEffect(.regular.tint(colorScheme == .dark ? .black.opacity(0.35) : .white.opacity(0.5)),
					in: RoundedRectangle(cornerRadius: settings.concentricCorners ? 24 : 12, style: .continuous))
			}
		}
		.accessibilityElement(children: .contain)
	}

	/// A small Settings window: its sidebar in the colour, a selected row, and a panel, all
	/// with the corners the switch picks.
	private var miniWindow: some View {
		let concentric = settings.concentricCorners
		let outer: CGFloat = concentric ? 22 : 10
		return HStack(spacing: 6) {
			VStack(alignment: .leading, spacing: 6) {
				HStack(spacing: 4) {
					ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.9)).frame(width: 7, height: 7) }
				}
				.padding(.bottom, 4)
				RoundedRectangle(cornerRadius: concentric ? 9 : 4, style: .continuous).fill(colour.opacity(0.85)).frame(height: 18)
				ForEach(0..<3, id: \.self) { _ in
					RoundedRectangle(cornerRadius: 3).fill(.primary.opacity(0.18)).frame(width: 52, height: 6).padding(.leading, 6)
				}
				Spacer(minLength: 0)
			}
			.padding(10)
			.frame(width: 86)
			.background(colour.opacity(0.22), in: RoundedRectangle(cornerRadius: outer - 4, style: .continuous))
			VStack(alignment: .leading, spacing: 7) {
				RoundedRectangle(cornerRadius: concentric ? 12 : 5, style: .continuous).fill(.primary.opacity(0.1)).frame(height: 34)
				RoundedRectangle(cornerRadius: concentric ? 12 : 5, style: .continuous).fill(.primary.opacity(0.1)).frame(height: 46)
				Spacer(minLength: 0)
			}
			.padding(10)
			.frame(maxWidth: .infinity)
			.background(.background.opacity(0.85), in: RoundedRectangle(cornerRadius: outer - 4, style: .continuous))
		}
		.padding(4)
		.frame(width: 250, height: 150)
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: outer, style: .continuous))
		.shadow(color: .black.opacity(0.2), radius: 14, y: 8)
	}
}
