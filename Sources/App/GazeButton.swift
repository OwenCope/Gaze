import AppKit
import ObjectiveC
import SwiftUI

/// The app's push button.
///
/// The system's own button styles — `.bordered` for anything, `.borderedProminent` for the
/// one action a screen exists for — and nothing else. On macOS 26 these render as real
/// Liquid Glass, with the system's press, hover and focus behaviour for free; a hand-rolled
/// glass style could only ever approximate them, and the whole point is that a button here
/// reads as Apple's because it *is* Apple's.
///
/// No custom tint: buttons take the system accent, which keeps green reserved for the one
/// thing it means everywhere else in this app — *recognised*. A destructive button is a plain
/// `Button(role: .destructive)`, which the system already draws in red.
enum GazeButtonProminence {
	/// The action the screen exists for — at most one per screen. Filled (`.borderedProminent`).
	case primary
	/// Everything else. Bordered.
	case standard
}

extension View {
	/// Apply the app's standard push-button styling. `size` defaults to `.regular`; hero and
	/// setup actions take `.large`.
	func gazeButton(_ prominence: GazeButtonProminence = .standard, size: ControlSize = .regular)
		-> some View
	{
		modifier(GazeButtonModifier(prominence: prominence, size: size))
	}
}

/// Gives a row's control its natural width, or `minimum` if that is wider.
///
/// `frame(minWidth:)` cannot do this: a flexible button fills whatever it is offered, and a
/// fixed one never draws wider than its label.
private struct RowControlWidth: Layout {
	let minimum: CGFloat

	private func size(of subview: LayoutSubview) -> CGSize {
		let natural = subview.sizeThatFits(.unspecified)
		return subview.sizeThatFits(ProposedViewSize(width: max(minimum, natural.width), height: nil))
	}

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		subviews.first.map(size(of:)) ?? .zero
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
	}
}

struct GazeButtonModifier: ViewModifier {
	@Environment(\.nativeSettingsForm) private var nativeForm
	@Environment(\.settingsRowControl) private var rowControl
	let prominence: GazeButtonProminence
	let size: ControlSize

	@ViewBuilder func body(content: Content) -> some View {
		// A quiet button keeps ordinary text whatever the app's colour: tinted, a pale colour
		// left its label nearly invisible on its own pale capsule. The prominent one carries it.
		if prominence == .standard {
			styled(content).tint(nil)
		} else {
			styled(content)
		}
	}

	@ViewBuilder private func styled(_ content: Content) -> some View {
		if nativeForm {
			switch prominence {
			case .primary: content.buttonStyle(.borderedProminent).controlSize(size)
			case .standard: content.buttonStyle(.bordered).controlSize(size)
			}
		} else if rowControl, prominence == .standard {
			// At the end of a row: the same quiet capsule as a pop-up menu, at one width, so
			// the right edge of a group reads as a column.
			RowControlWidth(minimum: 112) {
				content
					.buttonStyle(.bordered)
					.buttonBorderShape(.capsule)
					.buttonSizing(.flexible)
					.controlSize(.large)
			}
		} else {
			legacyBody(content: content)
		}
	}

	private func legacyBody(content: Content) -> some View {
		Group {
			// `.glass` / `.glassProminent` are the Liquid Glass styles proper: a lensing,
			// refracting control rather than `.bordered`'s flat capsule with a glass-ish
			// fill. Same system press, hover and focus behaviour, same accent, and no
			// hand-rolled material — this is Apple's, which is the whole point.
			if #available(macOS 26.0, *) {
				switch prominence {
				case .primary: content.buttonStyle(.glassProminent)
				case .standard: content.buttonStyle(.glass)
				}
			} else {
				switch prominence {
				case .primary: content.buttonStyle(.borderedProminent)
				case .standard: content.buttonStyle(.bordered)
				}
			}
		}
		.controlSize(size)
		// Capsule, everywhere, stated once.
		//
		// `.glass` picks its own shape from the control's size, so a regular button came out
		// a rounded rectangle and a small one came out nearly a capsule — two shapes for the
		// same control, side by side in the same row on the credits and test panes. macOS 26
		// draws its own glass controls as capsules; matching that also means the app has one
		// button shape rather than a shape per size.
		.buttonBorderShape(.capsule)
	}
}
