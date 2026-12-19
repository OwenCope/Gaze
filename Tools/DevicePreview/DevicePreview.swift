import AppKit
import SwiftUI

/// Gaze Device Preview: makes Gaze's pictures show another Mac, or a second monitor, without
/// changing Macs. It writes two keys into Gaze's preferences and tells Gaze; Gaze's lids in
/// About, the walkthrough and the Appearance preview redraw at once. Pictures only: nothing
/// Gaze does to unlock reads these keys.
@main
struct DevicePreviewApp: App {
	var body: some Scene {
		Window("Gaze Device Preview", id: "preview") {
			DevicePreviewView()
				.frame(width: 460)
				.fixedSize(horizontal: false, vertical: true)
		}
		.windowResizability(.contentSize)
		.windowStyle(.hiddenTitleBar)
	}
}

/// One kind of Mac the tool can pretend to be.
struct MacKind: Identifiable, Hashable {
	let id: String
	let name: String
	let detail: String
	/// The tool's name for it before the colour: "air", "pro", "proled", "neo", or a whole name.
	let key: String
	let colours: [Finish]
	/// The larger size's key ("air15", "pro16"), when there is one.
	var largeKey: String?
	var sizes: (small: String, large: String)?

	static func == (a: MacKind, b: MacKind) -> Bool { a.id == b.id }
	func hash(into hasher: inout Hasher) { hasher.combine(id) }

	static let all: [MacKind] = [
		MacKind(id: "air", name: "MacBook Air", detail: "M2 to M5, with a notch", key: "air",
			colours: [.midnight, .silver, .starlight, .skyBlue], largeKey: "air15", sizes: ("13\"", "15\"")),
		MacKind(id: "air-2020", name: "MacBook Air (M1)", detail: "No notch, a deeper bezel", key: "air-2020", colours: []),
		MacKind(id: "pro", name: "MacBook Pro", detail: "14\" and 16\", with a notch", key: "pro",
			colours: [.spaceBlack, .silver], largeKey: "pro16", sizes: ("14\"", "16\"")),
		MacKind(id: "proled", name: "MacBook Pro PROLED", detail: "The camera in an island", key: "proled",
			colours: [.spaceBlack, .silver], largeKey: "proled16", sizes: ("14\"", "16\"")),
		MacKind(id: "pro-13", name: "MacBook Pro 13\"", detail: "No notch", key: "pro-13", colours: []),
		MacKind(id: "neo", name: "MacBook Neo", detail: "The camera in the bezel", key: "neo",
			colours: [.silver, .blush, .citrus, .indigo]),
	]
}

struct Finish: Hashable {
	let key: String
	let name: String
	let colour: Color

	static let midnight = Finish(key: "midnight", name: "Midnight", colour: Color(red: 0.18, green: 0.21, blue: 0.26))
	static let silver = Finish(key: "silver", name: "Silver", colour: Color(red: 0.89, green: 0.89, blue: 0.9))
	static let starlight = Finish(key: "starlight", name: "Starlight", colour: Color(red: 0.94, green: 0.89, blue: 0.83))
	static let skyBlue = Finish(key: "sky-blue", name: "Sky Blue", colour: Color(red: 0.75, green: 0.83, blue: 0.9))
	static let spaceBlack = Finish(key: "space-black", name: "Space Black", colour: Color(red: 0.18, green: 0.18, blue: 0.19))
	static let blush = Finish(key: "blush", name: "Blush", colour: Color(red: 0.95, green: 0.79, blue: 0.77))
	static let citrus = Finish(key: "citrus", name: "Citrus", colour: Color(red: 0.91, green: 0.89, blue: 0.48))
	static let indigo = Finish(key: "indigo", name: "Indigo", colour: Color(red: 0.29, green: 0.31, blue: 0.56))
}

/// Gaze's preferences, written the way another app's must be, and Gaze told.
enum GazePreferences {
	static let app = "com.gazeunlock.Gaze" as CFString
	static let changed = Notification.Name("com.gazeunlock.Gaze.devicePreviewChanged")

	static func read(_ key: String) -> String? {
		CFPreferencesAppSynchronize(app)
		return CFPreferencesCopyAppValue(key as CFString, app) as? String
	}

	static func write(_ key: String, _ value: String?) {
		CFPreferencesSetAppValue(key as CFString, value as CFString?, app)
		CFPreferencesAppSynchronize(app)
		DistributedNotificationCenter.default().postNotificationName(changed, object: nil, userInfo: nil, deliverImmediately: true)
	}
}

struct DevicePreviewView: View {
	@State private var kind: MacKind? = nil
	@State private var finish: Finish? = nil
	@State private var large = false
	@State private var screen = "auto"

	var body: some View {
		VStack(alignment: .leading, spacing: 18) {
			VStack(alignment: .leading, spacing: 4) {
				Text("Device Preview").font(.system(size: 22, weight: .bold))
				Text("Shows Gaze's pictures as another Mac would. Unlocking is never affected.")
					.font(.system(size: 12.5)).foregroundStyle(.secondary)
			}
			.padding(.top, 8)

			FramePreview(file: previewFile)
				.frame(height: 120)
				.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

			group(title: "Screen") {
				Picker("Screen", selection: $screen) {
					Text("Where Gaze is").tag("auto")
					Text("This Mac").tag("builtIn")
					Text("Second monitor").tag("external")
				}
				.pickerStyle(.segmented)
				.labelsHidden()
				.padding(12)
			}

			group(title: "Mac") {
				VStack(spacing: 0) {
					row(nil, name: "This Mac", detail: "What Gaze reads from the Mac itself")
					ForEach(MacKind.all) { kind in
						Divider().padding(.leading, 52)
						row(kind, name: kind.name, detail: kind.detail)
					}
				}
			}

			HStack {
				Button("Use my real Mac") {
					kind = nil; finish = nil; large = false; screen = "auto"
					save()
				}
				.buttonStyle(.glass)
				Spacer()
				Text("Changes show in Gaze at once.").font(.system(size: 11.5)).foregroundStyle(.secondary)
			}
		}
		.padding(22)
		.onAppear(perform: load)
		.onChange(of: screen) { save() }
	}

	@ViewBuilder private func group<Content: View>(title: String, @ViewBuilder _ content: () -> Content) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			Text(title).font(.system(size: 13, weight: .semibold)).padding(.leading, 4)
			content()
				.background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
		}
	}

	private func row(_ option: MacKind?, name: String, detail: String) -> some View {
		let chosen = option == kind
		return HStack(spacing: 12) {
			Image(systemName: option == nil ? "laptopcomputer.and.arrow.down" : "laptopcomputer")
				.font(.system(size: 17, weight: .medium))
				.foregroundStyle(chosen ? Color.white : Color.primary)
				.frame(width: 30, height: 30)
				.background(chosen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
			VStack(alignment: .leading, spacing: 1) {
				Text(name).font(.system(size: 13, weight: chosen ? .semibold : .regular))
				Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
			}
			Spacer(minLength: 8)
			if let option, chosen {
				if let sizes = option.sizes {
					Picker("Size", selection: $large) {
						Text(sizes.small).tag(false)
						Text(sizes.large).tag(true)
					}
					.pickerStyle(.segmented).labelsHidden().fixedSize()
					.onChange(of: large) { save() }
				}
				HStack(spacing: 6) {
					ForEach(option.colours, id: \.self) { colour in
						Circle().fill(colour.colour)
							.overlay(Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 0.5))
							.frame(width: 18, height: 18)
							.padding(3)
							.overlay(Circle().strokeBorder(Color.accentColor, lineWidth: finish == colour ? 2 : 0))
							.help(colour.name)
							.onTapGesture { finish = colour; save() }
					}
				}
			}
			if chosen {
				Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.accentColor)
			}
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 9)
		.contentShape(Rectangle())
		.onTapGesture {
			kind = option
			finish = option?.colours.first
			large = false
			save()
		}
	}

	/// The tool's name for the choice, as Gaze reads it.
	private var modelValue: String? {
		guard let kind else { return nil }
		let key = large ? (kind.largeKey ?? kind.key) : kind.key
		guard let finish, !kind.colours.isEmpty else { return key }
		return "\(key):\(finish.key)"
	}

	/// The picture Gaze will draw for the choice.
	private var previewFile: String? {
		if screen == "external" { return "lid-studio-display-dark" }
		guard let kind else { return nil }
		let colour = finish?.key ?? "silver"
		switch kind.id {
		case "air": return "lid-air-\(colour)"
		case "air-2020": return "lid-air-2020"
		case "pro": return "lid-pro-\(colour)"
		case "proled": return colour == "silver" ? "device-macbook-top-proled-silver" : "device-macbook-top-proled"
		case "pro-13": return "lid-pro-13"
		case "neo": return "lid-neo-\(colour)"
		default: return nil
		}
	}

	private func save() {
		GazePreferences.write("previewMacModel", modelValue)
		GazePreferences.write("previewScreen", screen == "auto" ? nil : screen)
	}

	private func load() {
		screen = GazePreferences.read("previewScreen") ?? "auto"
		guard let value = GazePreferences.read("previewMacModel") else { return }
		let parts = value.split(separator: ":").map(String.init)
		let key = parts.first ?? ""
		kind = MacKind.all.first { $0.key == key || $0.largeKey == key }
		large = kind?.largeKey == key
		finish = parts.count > 1 ? kind?.colours.first { $0.key == parts[1] } : kind?.colours.first
	}
}

/// The top of the chosen Mac or display, as Gaze draws it, over a wallpaper-blue screen.
struct FramePreview: View {
	let file: String?

	var body: some View {
		ZStack(alignment: .top) {
			LinearGradient(colors: [Color(red: 0.36, green: 0.55, blue: 0.85), Color(red: 0.12, green: 0.25, blue: 0.6)],
				startPoint: .top, endPoint: .bottom)
			if let file, let url = Bundle.main.url(forResource: file, withExtension: "png", subdirectory: "Art"),
				let image = NSImage(contentsOf: url) {
				// The middle of the top, at a size you can see: the frame's edge, its camera or
				// notch, and the screen's start.
				Image(nsImage: image).resizable().interpolation(.high)
					.frame(width: 1000 * 0.62, height: 450 * 0.62)
					.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
					.clipped()
					.id(file)
					.transition(.opacity)
			} else {
				VStack(spacing: 6) {
					Image(systemName: "laptopcomputer").font(.system(size: 30, weight: .light))
					Text("This Mac, as Gaze sees it").font(.system(size: 12, weight: .medium))
				}
				.foregroundStyle(.white.opacity(0.85))
				.frame(maxHeight: .infinity)
			}
		}
		.animation(.smooth(duration: 0.3), value: file)
	}
}
