// Install Gaze: the window inside Gaze's DMG, drawn 1:1 from Owen's design.
//
// Finder's own DMG window can't put colour behind its traffic lights, colour its labels or drop
// the shortcut arrow from a folder, so the DMG holds this small app instead: Gaze's real icon on
// the amber field, his cream loop arrow, and the white folder. Drag Gaze onto Applications (or
// press Return) and it is copied into /Applications, signature and all; then Open Gaze.
//
// It installs nothing else and asks for nothing. It reads only the Gaze.app on its own disk, and
// clears that copy's download flag only when it's signed by the same developer as this installer.

import AppKit
import Security
import SwiftUI

@main
enum InstallGaze {
	@MainActor static func main() {
		// `--render <png> [ready|needsQuit|installed|failed]` draws the window offscreen and quits:
		// for checking the design without opening anything on screen.
		let arguments = CommandLine.arguments
		if let index = arguments.firstIndex(of: "--render"), index + 1 < arguments.count {
			let state: Installer.State = switch arguments.dropFirst(index + 2).first {
			case "needsQuit": .needsQuit
			case "installed": .installed
			case "failed": .failed("Couldn’t copy Gaze into Applications. Drag it there in Finder instead.")
			default: .ready
			}
			let renderer = ImageRenderer(content: InstallerView(state: state)
				.frame(width: Layout.window.width, height: Layout.window.height))
			renderer.scale = 2
			if let image = renderer.cgImage {
				let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
				try? data?.write(to: URL(fileURLWithPath: arguments[index + 1]))
			}
			exit(0)
		}
		let app = NSApplication.shared
		let delegate = Delegate()
		app.delegate = delegate
		app.setActivationPolicy(.regular)
		app.mainMenu = Delegate.menu()
		app.run()
	}
}

@MainActor
final class Delegate: NSObject, NSApplicationDelegate {
	private var window: NSWindow?

	func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

	/// The window is the design, edge to edge: the field runs under the title bar and behind the
	/// traffic lights, and the window is exactly as tall as the design, so nothing shows below it.
	func applicationDidFinishLaunching(_ notification: Notification) {
		let window = NSWindow(
			contentRect: NSRect(origin: .zero, size: Layout.window),
			styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
			backing: .buffered, defer: false)
		window.title = Installer.title
		window.titleVisibility = .hidden
		window.titlebarAppearsTransparent = true
		window.isMovableByWindowBackground = true
		let host = NSHostingView(rootView: InstallerView()
			.frame(width: Layout.window.width, height: Layout.window.height)
			.ignoresSafeArea())
		host.sizingOptions = []
		window.contentView = host
		window.setContentSize(Layout.window)
		self.window = window
		if let out = ProcessInfo.processInfo.environment["INSTALLER_WINDOW_SHOT"] {
			// For checking the real window's frame: off screen, captured by its own number.
			window.setFrameOrigin(NSPoint(x: -6000, y: 200))
			window.orderFrontRegardless()
			DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
				typealias Shot = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
				let shot = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), to: Shot.self)
				if let image = shot(.null, 1 << 3, UInt32(window.windowNumber), 1 | 8)?.takeRetainedValue() {
					try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
				}
				exit(0)
			}
			return
		}
		window.center()
		window.makeKeyAndOrderFront(nil)
		NSApp.activate()
	}

	/// Install Gaze's menu: hide, quit, close the window.
	static func menu() -> NSMenu {
		let bar = NSMenu()
		let appItem = NSMenuItem()
		bar.addItem(appItem)
		let appMenu = NSMenu()
		appMenu.addItem(withTitle: "Hide Install Gaze", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
		appMenu.addItem(.separator())
		appMenu.addItem(withTitle: "Quit Install Gaze", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
		appItem.submenu = appMenu
		let windowItem = NSMenuItem()
		bar.addItem(windowItem)
		let windowMenu = NSMenu(title: "Window")
		windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
		windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
		windowItem.submenu = windowMenu
		return bar
	}
}

/// Every place on the window, in points from its top-left corner, measured from the mockup.
enum Layout {
	static let window = CGSize(width: 500, height: 728)
	static let title = CGPoint(x: 106, y: 26)
	static let gaze = CGPoint(x: 140, y: 150)
	static let gazeLabel = CGPoint(x: 140, y: 245)
	static let words = CGPoint(x: 456, y: 202)
	/// The arrow's picture, margins included, where the mockup crop it was lifted from sits.
	static let arrow = CGRect(x: 165, y: 272, width: 121, height: 197)
	static let folder = CGPoint(x: 362, y: 574)
	static let folderLabel = CGPoint(x: 362, y: 661)
	/// Icons are drawn the way Finder draws them: the whole 1024 canvas, margin included.
	static let icon: CGFloat = 196
	/// How near the folder a drop counts.
	static let dropRadius: CGFloat = 120
}

enum Palette {
	static let ink = Color(red: 0x3D / 255, green: 0x23 / 255, blue: 0x0A / 255)
	static let label = Color(red: 0x43 / 255, green: 0x2A / 255, blue: 0x0E / 255)
	static let title = Color(red: 0x37 / 255, green: 0x15 / 255, blue: 0x05 / 255)
	static let cream = Color(red: 0xFD / 255, green: 0xF5 / 255, blue: 0xDF / 255)
}

// MARK: - Installing

@MainActor @Observable
final class Installer {
	static let title = "Gaze \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")"

	enum State: Equatable {
		case ready
		case needsQuit
		case installing
		case installed
		case failed(String)
	}

	var state: State = .ready

	/// The Gaze.app on the disk with this installer: in the hidden `.gaze` folder the DMG keeps
	/// it in, or beside it, or inside it.
	let source: URL? = {
		let disk = Bundle.main.bundleURL.deletingLastPathComponent()
		for candidate in [disk.appendingPathComponent(".gaze/Gaze.app"), disk.appendingPathComponent("Gaze.app")]
		where FileManager.default.fileExists(atPath: candidate.path) {
			return candidate
		}
		let inside = Bundle.main.resourceURL?.appendingPathComponent("Gaze.app")
		return inside.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
	}()

	let destination = URL(fileURLWithPath: "/Applications/Gaze.app")

	/// Gaze's real icon, as a plain picture. The icon itself is drawn live in Liquid Glass, and
	/// drawn that way inside this view it greyed out everything around it.
	@ObservationIgnored lazy var gazeIcon: NSImage = {
		let live = source.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(named: NSImage.applicationIconName)!
		let side = 512
		guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
			samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
		else { return live }
		NSGraphicsContext.saveGraphicsState()
		NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
		live.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
		NSGraphicsContext.restoreGraphicsState()
		let flat = NSImage(size: NSSize(width: side / 2, height: side / 2))
		flat.addRepresentation(rep)
		return flat
	}()

	private var running: NSRunningApplication? {
		NSRunningApplication.runningApplications(withBundleIdentifier: "com.gazeunlock.Gaze")
			.first { $0.bundleURL?.standardizedFileURL == destination.standardizedFileURL }
	}

	func install() {
		guard state == .ready || state == .needsQuit || isFailed else { return }
		guard let source else {
			state = .failed("Gaze isn’t on this disk. Download it again.")
			return
		}
		// Replacing Gaze while it runs would pull its files out from under it: it quits first.
		if running != nil {
			state = .needsQuit
			return
		}
		state = .installing
		let destination = destination
		Task.detached(priority: .userInitiated) {
			let result: String? = await Self.copy(source, to: destination)
			await MainActor.run {
				if let result { self.state = .failed(result) } else { self.state = .installed }
			}
		}
	}

	/// Asks Gaze to quit. Gaze may ask for your password first, if you've told it to.
	func quitGaze() {
		running?.terminate()
		Task {
			for _ in 0..<60 {
				try? await Task.sleep(for: .milliseconds(500))
				if running == nil {
					state = .ready
					install()
					return
				}
			}
		}
	}

	func openGaze() {
		NSWorkspace.shared.openApplication(at: destination, configuration: NSWorkspace.OpenConfiguration()) { _, _ in
			Task { @MainActor in NSApp.terminate(nil) }
		}
	}

	private var isFailed: Bool {
		if case .failed = state { return true }
		return false
	}

	/// The copy, off the main thread: an older Gaze goes to the Trash first, so nothing is lost.
	nonisolated private static func copy(_ source: URL, to destination: URL) async -> String? {
		let files = FileManager.default
		do {
			if files.fileExists(atPath: destination.path) {
				try files.trashItem(at: destination, resultingItemURL: nil)
			}
			try files.copyItem(at: source, to: destination)
			clearDownloadFlag(destination)
			return nil
		} catch {
			return "Couldn’t copy Gaze into Applications. Drag it there in Finder instead."
		}
	}

	/// You already let this installer open, from this disk, so Gaze copied from the same disk
	/// shouldn't stop you a second time. The "downloaded from the internet" flag comes off the
	/// copy only when it is intact and signed by the same developer as this installer; anything
	/// else keeps it, and macOS checks it as usual.
	nonisolated private static func clearDownloadFlag(_ app: URL) {
		guard let installed = teamIdentifier(of: app, verify: true),
			let installer = teamIdentifier(of: Bundle.main.bundleURL, verify: false),
			installed == installer else { return }
		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
		process.arguments = ["-dr", "com.apple.quarantine", app.path]
		try? process.run()
		process.waitUntilExit()
	}

	/// The Team ID a bundle is signed with; with `verify`, only if its signature checks out.
	nonisolated private static func teamIdentifier(of bundle: URL, verify: Bool) -> String? {
		var code: SecStaticCode?
		guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code else { return nil }
		if verify, SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), nil) != errSecSuccess {
			return nil
		}
		var info: CFDictionary?
		guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
			let values = info as? [String: Any] else { return nil }
		return values[kSecCodeInfoTeamIdentifier as String] as? String
	}
}

// MARK: - The window

struct InstallerView: View {
	@State private var installer: Installer
	@State private var drag: CGSize = .zero
	@State private var dragging = false
	@State private var overFolder = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var installed: Bool { installer.state == .installed }

	init(state: Installer.State = .ready) {
		let installer = Installer()
		installer.state = state
		_installer = State(initialValue: installer)
	}

	var body: some View {
		ZStack(alignment: .topLeading) {
			Image(nsImage: Self.image("field"))
				.resizable()
				.frame(width: Layout.window.width, height: Layout.window.height)

			Text(Installer.title)
				.font(.system(size: 15, weight: .medium))
				.foregroundStyle(Palette.title)
				.position(x: Layout.title.x + 40, y: Layout.title.y)
				.accessibilityHidden(true)

			// The cream loop from Gaze down to the folder; it goes once Gaze is in.
			Image(nsImage: Self.image("arrow"))
				.resizable()
				.frame(width: Layout.arrow.width, height: Layout.arrow.height)
				.position(x: Layout.arrow.midX, y: Layout.arrow.midY)
				.opacity(installed || installer.state == .installing ? 0 : 1)
				.accessibilityHidden(true)

			words
				.frame(width: 240, alignment: .trailing)
				.position(x: Layout.words.x - 120, y: Layout.words.y + 58)

			folder
			gaze
		}
		.frame(width: Layout.window.width, height: Layout.window.height)
		.animation(reduceMotion ? nil : .smooth(duration: 0.45), value: installer.state)
		.background {
			// Return installs, for anyone not dragging.
			Button("") { installer.install() }
				.keyboardShortcut(.defaultAction)
				.opacity(0)
				.accessibilityHidden(true)
		}
	}

	// MARK: Words

	@ViewBuilder private var words: some View {
		VStack(alignment: .trailing, spacing: 10) {
			switch installer.state {
			case .ready, .installing:
				heading(["A new", "version.", "A new", "Look"])
			case .needsQuit:
				heading(["Quit Gaze", "to update it"])
				pill("Quit Gaze") { installer.quitGaze() }
			case .installed:
				heading(["Gaze is in", "Applications."])
				pill("Open Gaze") { installer.openGaze() }
			case .failed(let reason):
				heading(["Not yet"])
				Text(reason)
					.font(.system(size: 13, weight: .medium))
					.foregroundStyle(Palette.ink)
					.multilineTextAlignment(.trailing)
					.fixedSize(horizontal: false, vertical: true)
				pill("Try Again") { installer.install() }
			}
		}
		.transition(.opacity)
	}

	private func heading(_ lines: [String]) -> some View {
		VStack(alignment: .trailing, spacing: -4) {
			ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
				Text(line)
			}
		}
		.font(.system(size: 26, weight: .bold))
		.foregroundStyle(Palette.ink)
		.multilineTextAlignment(.trailing)
		.accessibilityElement(children: .combine)
	}

	private func pill(_ title: String, action: @escaping () -> Void) -> some View {
		// Cream, like the arrow: the one thing to press, in the design's own colour.
		Button(action: action) {
			Text(title)
				.font(.system(size: 15, weight: .semibold))
				.foregroundStyle(Palette.ink)
				.padding(.horizontal, 18)
				.padding(.vertical, 9)
				.background(Palette.cream, in: Capsule())
				.shadow(color: Palette.ink.opacity(0.18), radius: 8, y: 3)
		}
		.buttonStyle(.plain)
	}

	// MARK: Icons

	private var hidden: Bool { installed || installer.state == .installing }

	/// Gaze and its name travel together, as Finder's icons do; the name hides while dragging.
	private var gaze: some View {
		ZStack(alignment: .topLeading) {
			Image(nsImage: installer.gazeIcon)
				.resizable()
				.frame(width: Layout.icon, height: Layout.icon)
				.scaleEffect(hidden ? 0.2 : (dragging ? 1.04 : 1))
				.shadow(color: .black.opacity(dragging ? 0.22 : 0), radius: 18, y: 10)
				.contentShape(Rectangle().inset(by: 30))
				.gesture(dragGesture)
				.onTapGesture(count: 2) { installer.install() }
				.position(Layout.gaze)
				.accessibilityElement()
				.accessibilityLabel("Gaze")
				.accessibilityHint("Installs Gaze in Applications")
				.accessibilityAddTraits(.isButton)
				.accessibilityAction { installer.install() }
			Text("Gaze")
				.font(.system(size: 16))
				.foregroundStyle(Palette.label)
				.opacity(dragging ? 0 : 1)
				.position(Layout.gazeLabel)
				.accessibilityHidden(true)
		}
		.offset(installed ? folderOffset : drag)
		.opacity(hidden ? 0 : 1)
	}

	private var folder: some View {
		ZStack(alignment: .topLeading) {
			Image(nsImage: Self.image("folder"))
				.resizable()
				.frame(width: Layout.icon, height: Layout.icon)
				.scaleEffect(overFolder ? 1.08 : 1)
				.animation(.spring(response: 0.35, dampingFraction: 0.6), value: overFolder)
				.contentShape(Rectangle().inset(by: 20))
				.onTapGesture(count: 2) { installer.install() }
				.position(Layout.folder)
				.accessibilityElement()
				.accessibilityLabel("Applications")
			Text("Applications")
				.font(.system(size: 16))
				.foregroundStyle(Palette.label)
				.position(Layout.folderLabel)
				.accessibilityHidden(true)
		}
	}

	private var folderOffset: CGSize {
		CGSize(width: Layout.folder.x - Layout.gaze.x, height: Layout.folder.y - Layout.gaze.y)
	}

	private var dragGesture: some Gesture {
		DragGesture(minimumDistance: 2)
			.onChanged { value in
				dragging = true
				drag = value.translation
				let at = CGPoint(x: Layout.gaze.x + value.translation.width, y: Layout.gaze.y + value.translation.height)
				overFolder = hypot(at.x - Layout.folder.x, at.y - Layout.folder.y) < Layout.dropRadius
			}
			.onEnded { _ in
				dragging = false
				if overFolder {
					overFolder = false
					drag = folderOffset
					installer.install()
					if installer.state != .installing && installer.state != .installed {
						withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { drag = .zero }
					}
				} else {
					withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { drag = .zero }
				}
			}
	}

	// MARK: Pictures

	private static func image(_ name: String) -> NSImage {
		guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
			let image = NSImage(contentsOf: url) else { return NSImage() }
		return image
	}
}
