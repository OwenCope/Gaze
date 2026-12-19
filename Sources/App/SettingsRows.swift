import AppKit
import ObjectiveC
import SwiftUI

/// A titled group of rows.
///
/// Sentence case, not caps. Uppercased letterspaced headers are an iOS convention that
/// macOS dropped in Ventura.
private struct NativeSettingsFormKey: EnvironmentKey {
	static let defaultValue = false
}

/// True for the control at the end of a settings row.
private struct SettingsRowControlKey: EnvironmentKey {
	static let defaultValue = false
}

private struct SettingsGroupFillKey: EnvironmentKey {
	static let defaultValue = Theme.settingsGroupFill
}

extension EnvironmentValues {
	var nativeSettingsForm: Bool {
		get { self[NativeSettingsFormKey.self] }
		set { self[NativeSettingsFormKey.self] = newValue }
	}
	var settingsRowControl: Bool {
		get { self[SettingsRowControlKey.self] }
		set { self[SettingsRowControlKey.self] = newValue }
	}
	var settingsGroupFill: Color {
		get { self[SettingsGroupFillKey.self] }
		set { self[SettingsGroupFillKey.self] = newValue }
	}
}

struct SettingsSection<Content: View>: View {
	@Environment(\.nativeSettingsForm) private var nativeForm
	@Environment(\.settingsGroupFill) private var groupFill
	@Environment(\.colorSchemeContrast) private var contrast
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency

	let title: String?
	var footer: String?
	var info: String?
	@ViewBuilder var content: Content

	init(title: String? = nil, footer: String? = nil, info: String? = nil, @ViewBuilder content: () -> Content) {
		self.title = title
		self.footer = footer
		self.info = info
		self.content = content()
	}

	var body: some View {
		if nativeForm {
			Section {
				content
			} header: {
				sectionHeader
			} footer: {
				if let footer, !footer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { Text(footer) }
			}
		} else {
			legacyBody
		}
	}

	private var legacyBody: some View {
		VStack(alignment: .leading, spacing: 7) {
			sectionHeader
				.padding(.horizontal, Theme.rowInset)

			VStack(spacing: 0) {
				content
			}
			.glassSurface(fill: reduceTransparency ? Color(nsColor: .controlBackgroundColor) : groupFill)
			.overlay {
				// The fill is the edge. A line as well is only for those who asked for more contrast.
				if contrast == .increased {
					RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
						.strokeBorder(Color.primary.opacity(0.45), lineWidth: 1)
						.allowsHitTesting(false)
				}
			}

			if let footer, !footer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				Text(footer)
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
					.fixedSize(horizontal: false, vertical: true)
					.padding(.horizontal, Theme.rowInset)
			}
		}
	}

	@ViewBuilder private var sectionHeader: some View {
		if let title {
			HStack {
				Text(title)
					.font(Typography.groupTitle)
					.foregroundStyle(Theme.label)
					.accessibilityAddTraits(.isHeader)
				if let info, !info.isEmpty {
					Spacer()
					InfoButton(title: tr("About \(title)", "关于\(title)"), opensOnHover: true) {
						Text(info)
					}
				}
			}
		}
	}
}

/// Hairline between rows, inset to line up with the labels rather than the group edge.
struct RowDivider: View {
	@Environment(\.nativeSettingsForm) private var nativeForm
	@Environment(\.displayScale) private var displayScale
	@Environment(\.colorSchemeContrast) private var contrast
	var inset: CGFloat = Theme.rowInset

	var body: some View {
		if !nativeForm {
			Rectangle()
				.fill(contrast == .increased ? Color.primary.opacity(0.4) : Theme.separator)
				.frame(height: contrast == .increased ? 1 : 1 / displayScale)
				.padding(.horizontal, inset)
				.accessibilityHidden(true)
		}
	}
}

// MARK: - Rows

/// A row with a title, optional explanation, and trailing control.
struct SettingRow<Trailing: View>: View {
	@Environment(\.nativeSettingsForm) private var nativeForm

	let title: String
	var detail: String?
	/// Reserve leading symbols for rows reporting a state.
	var symbol: String?
	var symbolTint: Color?
	var portrait: NSImage?
	var isEnabled = true
	@ViewBuilder var trailing: Trailing

	var body: some View {
		if nativeForm {
			LabeledContent {
				trailing
			} label: {
				HStack(spacing: 10) {
					if let portrait {
						Image(nsImage: portrait)
							.resizable()
							.scaledToFit()
							.frame(width: 26, height: 26)
							.accessibilityHidden(true)
					}
					VStack(alignment: .leading, spacing: 3) {
						Text(title)
						if let detail {
							Text(detail).font(.callout).foregroundStyle(.secondary)
								.fixedSize(horizontal: false, vertical: true)
						}
					}
				}
			}
			.disabled(!isEnabled)
		} else {
			legacyBody
		}
	}

	private var legacyBody: some View {
		HStack(spacing: 12) {
			if let portrait {
				// Rounded square, not a circle. Half of these are app icons, and macOS app
				// icons are squircles — circling them crops the artwork its designer chose.
				Image(nsImage: portrait)
					.resizable()
					.interpolation(.high)
					.aspectRatio(contentMode: .fill)
					.frame(width: 26, height: 26)
					.clipShape(.rect(cornerRadius: 6, style: .continuous))
					.opacity(isEnabled ? 1 : 0.45)
					.accessibilityHidden(true)
			} else if let symbol, let symbolTint {
				Image(systemName: symbol)
					.foregroundStyle(symbolTint)
					.accessibilityHidden(true)
			}
			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.font(Typography.row)
					.foregroundStyle(isEnabled ? Theme.label : Theme.tertiaryLabel)
					.fixedSize(horizontal: false, vertical: true)
				if let detail {
					Text(detail)
						.font(Typography.detail)
						.foregroundStyle(Theme.secondaryLabel)
						.fixedSize(horizontal: false, vertical: true)
				}
			}
			Spacer(minLength: 8)
			trailing
				.environment(\.settingsRowControl, true)
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 10)
		.frame(minHeight: 42)
	}
}

/// A switch row.
struct SettingToggle: View {
	@Environment(\.nativeSettingsForm) private var nativeForm

	let title: String
	var detail: String?
	var symbol: String?
	var symbolTint: Color?
	var portrait: NSImage?
	var isEnabled = true
	@Binding var isOn: Bool

	var body: some View {
		if nativeForm {
			Toggle(isOn: $isOn) {
				Text(title)
				if let detail { Text(detail) }
			}
			.disabled(!isEnabled)
		} else {
			legacyBody
		}
	}

	private var legacyBody: some View {
		SettingRow(
			title: title, detail: detail, symbol: symbol, symbolTint: symbolTint,
			portrait: portrait,
			isEnabled: isEnabled
		) {
			Toggle(title, isOn: $isOn)
				.labelsHidden()
				.accessibilityLabel(title)
				.accessibilityHint(detail ?? "")
				.toggleStyle(.switch)
				.controlSize(.small)
				.disabled(!isEnabled)
		}
	}
}

/// A short status line — readiness, lockout, warnings.
///
/// Plain text with a small coloured symbol, not a tinted banner. Full-width colour bars
/// inside a group shout at a volume the message rarely earns.
///
/// Named for what it is. It was `StatusPill`, and it has never been a pill — the same file
/// held a real capsule-backed pill in the recognition test, so the two names were the wrong
/// way round.
struct StatusLine: View {

	enum Kind {
		case ok, warning, error

		var tint: Color {
			switch self {
			case .ok: return Theme.faceID
			case .warning: return Theme.warning
			case .error: return Theme.danger
			}
		}

		var symbol: String {
			switch self {
			case .ok: return "checkmark.circle.fill"
			case .warning: return "exclamationmark.triangle.fill"
			case .error: return "xmark.circle.fill"
			}
		}

		/// Colour is the only thing separating these three on screen, which is no separation
		/// at all for a colour-blind user. Spoken, the severity has to be said.
		var accessibilityPrefix: String {
			switch self {
			case .ok: return ""
			case .warning: return tr("Warning: ", "警告：")
			case .error: return tr("Problem: ", "问题：")
			}
		}
	}

	let kind: Kind
	let message: String
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		HStack(alignment: .firstTextBaseline, spacing: 7) {
			Image(systemName: kind.symbol)
				.font(Typography.caption)
				.foregroundStyle(kind.tint)
				// The readiness line flips between warning and error as unlock setup
				// changes underneath it, so the glyph rolls over rather than cutting.
				.contentTransition(.symbolEffect(.replace.downUp))
			Text(message)
				.font(Typography.detail)
				.foregroundStyle(Theme.secondaryLabel)
				.fixedSize(horizontal: false, vertical: true)
			Spacer(minLength: 0)
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 9)
		.background(Color.primary.opacity(0.025))
		// The symbol is decoration for a message that already says it; without this,
		// VoiceOver reads "checkmark circle fill" before every status line.
		.accessibilityElement(children: .combine)
		.accessibilityLabel(Text(kind.accessibilityPrefix + message))
		.symbolEffectsRemoved(reduceMotion)
	}
}

/// A text field matching the group's surface.
struct SettingsField: View {
	let placeholder: String
	@Binding var text: String
	var isSecure = true

	var body: some View {
		Group {
			if isSecure {
				SecureField(placeholder, text: $text)
			} else {
				TextField(placeholder, text: $text)
			}
		}
		.textFieldStyle(.plain)
		.font(Typography.row)
		.padding(.horizontal, 14)
		.padding(.vertical, 7)
		// The system's glass, in a capsule — the same treatment `GlassField` gives the field
		// on the setup screen.
		//
		// This drew its own well: a rounded rectangle at radius 8, filled darker than the
		// group behind it, with a hairline round the edge. Two problems. It was the one
		// control in the window still hand-drawn, so on macOS 26 it sat in a row between a
		// real glass button and a real glass popup looking like neither; and it was the only
		// text field in the app that was not a capsule, so the password field in Settings and
		// the password field in setup — the same field, asking the same question — had
		// different shapes.
		//
		// `.glassEffect` is the real material, with the system's own focus ring, so there is
		// nothing left here to approximate.
		.glassEffect(.regular, in: .capsule)
	}
}

/// A choice from a list: a quiet capsule holding the value, which opens as a glass menu with
/// the chosen row over the button.
///
/// One type for every "pick one of a list" row, so they share a size, a type scale and a menu.
/// The capsule has a floor on its width and grows for a longer value instead of clipping it.
struct SettingsChoiceMenu<Value: Hashable>: View {
	let title: String
	let values: [Value]
	@Binding var selection: Value
	/// An SF Symbol for each choice, when a picture says it faster than the word.
	var symbol: ((Value) -> String)?
	let label: (Value) -> String

	var body: some View {
		GlassMenuButton(title: title, value: label(selection)) {
			values.enumerated().map { index, value in
				GlassMenuItem(id: index, title: label(value), symbol: symbol?(value), isChosen: value == selection) { selection = value }
			}
		} label: {
			SettingsMenuLabel(label(selection))
		}
		.buttonStyle(.bordered)
		.buttonBorderShape(.capsule)
		.controlSize(.large)
		.fixedSize()
	}
}

/// One of a few, all visible at once: Apple's segmented control.
///
/// On macOS 27 it is the glass one, whose thumb lifts into a lens and can be dragged across.
/// macOS 26 has only the plain one.
struct SettingsSegments<Value: Hashable>: View {
	let title: String
	let values: [Value]
	@Binding var selection: Value
	var width: CGFloat = 250
	let label: (Value) -> String

	var body: some View {
		let picker = Picker(title, selection: $selection) {
			ForEach(values, id: \.self) { Text(label($0)).tag($0) }
		}
		Group {
			if #available(macOS 27.0, *) {
				picker.pickerStyle(.tabs)
			} else {
				picker.pickerStyle(.segmented)
			}
		}
		.labelsHidden()
		.controlSize(.large)
		.buttonSizing(.flexible)
		.frame(width: width, alignment: .trailing)
		.accessibilityLabel(title)
	}
}

/// The label inside a row's menu button: the value, and the mark that says there are others.
struct SettingsMenuLabel: View {
	let title: String
	init(_ title: String) { self.title = title }

	var body: some View {
		HStack(spacing: 8) {
			Text(title)
				.font(Typography.row)
				.lineLimit(1)
				.frame(minWidth: 64, alignment: .leading)
			Image(systemName: "chevron.up.chevron.down")
				.font(.system(size: 9.5, weight: .semibold))
				.foregroundStyle(Theme.secondaryLabel)
				.accessibilityHidden(true)
		}
	}
}

/// The shared expandable-row treatment for the native `DisclosureGroup`s.
///
/// Label styling lives in `Theme.disclosureLabel(_:)`; this modifier carries the native
/// disclosure tint and the row padding. Inside a native `Form` it applies neither padding:
/// the form owns row insets there, and adding its own would double them.
struct SettingsDisclosureRowStyle: ViewModifier {
	@Environment(\.nativeSettingsForm) private var nativeForm

	func body(content: Content) -> some View {
		content
			.tint(Theme.secondaryLabel)
			.padding(.horizontal, nativeForm ? 0 : Theme.rowInset)
			.padding(.vertical, nativeForm ? 0 : 14)
	}
}

extension Theme {
	/// An expandable row's label: the row type scale in the primary label colour.
	static func disclosureLabel(_ title: String) -> some View {
		Text(title)
			.font(Typography.row)
			.foregroundStyle(Theme.label)
	}
}

extension View {
	func settingsDisclosureRow() -> some View {
		modifier(SettingsDisclosureRowStyle())
	}
}

/// A small ⓘ that opens a popover.
///
/// For the explanation that is too long to sit in a row's subtitle but too important to leave
/// in a file on GitHub. A footer under the group would hold it, but a footer is read by
/// nobody who has already decided — this is read by the person hesitating.
struct InfoButton<Content: View>: View {

	let title: String
	var opensOnHover = false
	@ViewBuilder var content: Content

	@State private var isShowing = false
	@State private var buttonHovered = false
	@State private var popoverHovered = false
	@State private var pinned = false
	@FocusState private var buttonFocused: Bool
	@FocusState private var popoverFocused: Bool
	// Keyboard focus and VoiceOver focus are separate systems; the popover needs both.
	@AccessibilityFocusState private var popoverVoiceOverFocused: Bool

	var body: some View {
		Button {
			if pinned {
				pinned = false
				isShowing = false
			} else {
				pinned = true
				isShowing = true
			}
		} label: {
			Image(systemName: "info.circle")
				.font(Typography.control)
				.foregroundStyle(Theme.secondaryLabel)
				.frame(minWidth: 22, minHeight: 22)
				.contentShape(.circle)
		}
		.buttonStyle(.plain)
		.help(title)
		.accessibilityLabel(title)
		.focused($buttonFocused)
		.onHover { buttonHovered = $0 }
		.popover(isPresented: $isShowing, arrowEdge: .bottom) {
			VStack(alignment: .leading, spacing: 10) {
				Text(title)
					.font(Typography.groupTitle)
					.foregroundStyle(Theme.label)
				content
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
					.fixedSize(horizontal: false, vertical: true)
			}
			.multilineTextAlignment(.leading)
			.padding(16)
			.frame(width: 300)
			// Focusable so keyboard and VoiceOver users can reach the explanation, but
			// without the ring macOS draws around a focusable container — a blue box
			// around a paragraph of help text reads as an error, not as focus.
			.focusable()
			.focusEffectDisabled()
			.focused($popoverFocused)
			.accessibilityElement(children: .combine)
			.accessibilityFocused($popoverVoiceOverFocused)
			.onHover { popoverHovered = $0 }
		}
		.task(id: buttonHovered || popoverHovered) {
			guard opensOnHover else { return }
			let hovering = buttonHovered || popoverHovered
			do { try await Task.sleep(for: .milliseconds(hovering ? 350 : 250)) }
			catch { return }
			guard !pinned else { return }
			isShowing = hovering
		}
		.onChange(of: isShowing) { _, shown in
			// Escape and outside-clicks dismiss via the binding, so focus is restored here rather than in key handling.
			if shown { popoverFocused = true; popoverVoiceOverFocused = true } else {
				let hadFocus = popoverFocused
				pinned = false; popoverHovered = false
				if hadFocus { buttonFocused = true }
			}
		}
		.onDisappear { isShowing = false; pinned = false }
	}
}
