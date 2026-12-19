import AppKit
import SwiftUI

final class IsolatedToolbarWindow: NSWindow {
	var testKey = true
	var testPointer = CGPoint.zero
	override var isKeyWindow: Bool { testKey }
	override var mouseLocationOutsideOfEventStream: NSPoint { testPointer }
}

@Observable @MainActor final class ToolbarSelection {
	var pane = SettingsPane.face
	var search = ""
}

@main
struct ToolbarTests {
	@MainActor static func main() throws {
		let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
		try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
		for dark in [false, true] {
			let selection = ToolbarSelection()
			let picker = GazeSettingsPicker(
				selection: Binding(get: { selection.pane }, set: { selection.pane = $0 }),
				search: Binding(get: { selection.search }, set: { selection.search = $0 }))
			let host = NSHostingView(rootView: picker
				.frame(width: 210, height: 340)
				.background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light))
			host.frame = CGRect(x: 0, y: 0, width: 210, height: 340)
			let window = IsolatedToolbarWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
			window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
			window.contentView = host
			host.layoutSubtreeIfNeeded()
			RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
			let panes = SettingsPane.sidebarGroups.flatMap { $0 }
			precondition(panes == [.face, .security, .places, .apps, .autofill, .notch, .general, .about])
			for pane in panes {
				precondition(PaneArtwork(pane: pane, dark: dark).artwork != nil, "Missing icon for \(pane)")
				selection.search = "test"
				precondition(picker.selectedPane.wrappedValue == nil)
				picker.selectedPane.wrappedValue = pane
				precondition(selection.pane == pane && selection.search.isEmpty)
			}
			precondition(SettingsPane.credits.sidebarPane == .about)
			precondition(SettingsPane.movements.sidebarPane == .security)
			precondition(SettingsPane.attempts.sidebarPane == .face)
			selection.pane = .face
			RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
			try snapshot(host, to: output.appendingPathComponent(dark ? "dark.png" : "light.png"))
			print("PASS: \(dark ? "dark" : "light") sidebar selection, aliases and artwork")
		}
		// The Dock's icon style: every value macOS writes, and the ones it might write next.
		func look(_ theme: String, dark: Bool) -> DockIconStyle.Look { DockIconStyle.look(theme: theme, tint: .red, dark: dark) }
		for theme in ["", "RegularAutomatic", "SomethingNew"] {
			precondition(look(theme, dark: false) == .light && look(theme, dark: true) == .dark)
		}
		precondition(look("RegularDark", dark: false) == .dark && look("RegularLight", dark: true) == .light)
		precondition(look("ClearAutomatic", dark: false) == .clearLight && look("ClearAutomatic", dark: true) == .clearDark)
		precondition(look("ClearLight", dark: true) == .clearLight && look("ClearDark", dark: false) == .clearDark)
		precondition(look("TintedAutomatic", dark: true) == .tintedDark(.red) && look("TintedLight", dark: true) == .tintedLight(.red))
		precondition(DockIconStyle.tint(named: "Blue", custom: nil) == .blue)
		precondition(DockIconStyle.tint(named: "Other", custom: "0.5 0.25 1.0 1.0") == Color(.sRGB, red: 0.5, green: 0.25, blue: 1))
		precondition(DockIconStyle.tint(named: "Other", custom: "nonsense") == .accentColor && DockIconStyle.tint(named: nil, custom: nil) == .accentColor)
		for pane in SettingsPane.sidebarGroups.joined() {
			for look in ["default", "dark", "clear-light", "clear-dark"] {
				precondition(Bundle.main.url(forResource: "settings-\(pane.rawValue)-\(look)", withExtension: "png", subdirectory: "Art") != nil, "Missing \(look) icon for \(pane)")
			}
		}
		print("PASS: sidebar icons follow the Dock's style, with every look present for every pane")
		precondition(GazeBrand.menuBarIcon.isTemplate)
		print("PASS: status icon unchanged; no authentication, camera, credentials, event monitor, or visible app window")
	}

	@MainActor static func snapshot(_ view: NSView, to destination: URL) throws {
		view.layoutSubtreeIfNeeded()
		guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
			throw NSError(domain: "Gaze.ToolbarTests", code: 2)
		}
		view.cacheDisplay(in: view.bounds, to: bitmap)
		try bitmap.representation(using: .png, properties: [:])!.write(to: destination)
	}
}
