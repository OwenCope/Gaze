// Install Gaze: the window inside Gaze's DMG, drawn 1:1 from Owen's design.
//
// Finder's own DMG window can't put colour behind its traffic lights, colour its labels or drop
// the shortcut arrow from a folder, so the DMG holds this small app instead: Gaze's real icon on
// the amber field inside a white rim, his cream loop arrow, and the white folder. Drag Gaze onto
// Applications (or press Return) and it is copied into /Applications, signature and all.
//
// It installs nothing else. It reads only the Gaze.app on its own disk. On a standard account it
// asks for an administrator's name and password, as Finder does, and it clears the copy's
// download flag only when the copy is signed by the same developer as this installer.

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
			case "failed": .failed("Couldn’t copy Gaze into Applications.")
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

	/// The window is the design, edge to edge: a white rim, and the amber field inside it running
	/// under the title bar and behind the traffic lights. An empty unified toolbar gives the title
	/// bar the height that sets the traffic lights down onto the field, as in the mockup.
	func applicationDidFinishLaunching(_ notification: Notification) {
		let window = NSWindow(
			contentRect: NSRect(origin: .zero, size: Layout.window),
			styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
			backing: .buffered, defer: false)
		window.title = Installer.title
		window.titleVisibility = .hidden
		window.titlebarAppearsTransparent = true
		window.toolbar = NSToolbar(identifier: "install")
		window.toolbarStyle = .unified
		// Moved by its title bar only: dragging anywhere on it would fight Gaze's own drag.
		window.isMovableByWindowBackground = false
		// The window draws nothing of its own: the white shape, with its rounder corners, is the
		// design's, and the shadow follows it.
		window.isOpaque = false
		window.backgroundColor = .clear
		window.hasShadow = true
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
		window.invalidateShadow()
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

/// Every place in the design, in points, measured from Owen's mockup. Places on the field count
/// from the field's own top-left corner; the field sits inside the white rim.
enum Layout {
	static let rim: CGFloat = 11
	/// The white shape's corner, rounder than a window's own, as in the mockup; the field's
	/// corner sits inside it, the two curves parallel.
	static let windowCorner: CGFloat = 30
	static let fieldCorner: CGFloat = windowCorner - rim
	static let field = CGSize(width: 500, height: 728)
	static let window = CGSize(width: field.width + rim * 2, height: field.height + rim * 2)
	static let title = CGPoint(x: 146, y: 26)
	static let gaze = CGPoint(x: 140, y: 150)
	static let gazeLabel = CGPoint(x: 140, y: 245)
	/// The words' right edge, for the lines that replace them.
	static let wordsRight: CGFloat = 456
	static let wordsTop: CGFloat = 200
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
	static let cream = Color(red: 0xFD / 255, green: 0xF5 / 255, blue: 0xDF / 255)
	/// The mockup's words and names are the brown at about 85%, so the grain shows through.
	static let words = ink.opacity(0.85)
	static let label = ink.opacity(0.82)
}

/// The installer's pictures, read once: reading them again on every frame of a drag is what made
/// the drag lag.
@MainActor enum Pictures {
	static let field = load("field")
	static let arrow = load("arrow")
	static let folder = load("folder")

	private static func load(_ name: String) -> NSImage {
		guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
			let image = NSImage(contentsOf: url) else { return NSImage() }
		return image
	}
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
		let disk = Installer.realBundleURL.deletingLastPathComponent()
		for candidate in [disk.appendingPathComponent(".gaze/Gaze.app"), disk.appendingPathComponent("Gaze.app")]
		where FileManager.default.fileExists(atPath: candidate.path) {
			return candidate
		}
		let inside = Bundle.main.resourceURL?.appendingPathComponent("Gaze.app")
		return inside.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
	}()

	let destination = URL(fileURLWithPath: "/Applications/Gaze.app")

	/// Where this installer really is. A downloaded app run straight from its disk can be run by
	/// macOS from a hidden copy instead (App Translocation), where the Gaze beside it isn't; the
	/// Security framework knows the original.
	static let realBundleURL: URL = {
		typealias Original = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
		if let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
			let symbol = dlsym(security, "SecTranslocateCreateOriginalPathForURL"),
			let original = unsafeBitCast(symbol, to: Original.self)(Bundle.main.bundleURL as CFURL, nil)?.takeRetainedValue() {
			return original as URL
		}
		return Bundle.main.bundleURL
	}()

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
		switch state {
		case .installing, .installed: return
		default: break
		}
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
		let installerBundle = Bundle.main.bundleURL
		Task.detached(priority: .userInitiated) {
			let outcome = Self.copy(source, to: destination, installer: installerBundle)
			await MainActor.run {
				switch outcome {
				case .done: self.state = .installed
				case .cancelled: self.state = .ready
				case .failed(let reason): self.state = .failed(reason)
				}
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

	enum Outcome: Sendable {
		case done, cancelled
		case failed(String)
	}

	/// The copy, off the main thread. Where this account can write to Applications it copies
	/// directly, an older Gaze going to the Trash first. Where it can't (a standard account),
	/// macOS asks for an administrator's name and password, as Finder would, and the copy runs
	/// with that.
	nonisolated private static func copy(_ source: URL, to destination: URL, installer: URL) -> Outcome {
		// Cleared only for a copy that's intact and signed by the same developer as this installer.
		let clearFlag = sameDeveloper(source, installer)
		let files = FileManager.default
		if files.isWritableFile(atPath: destination.deletingLastPathComponent().path) {
			do {
				if files.fileExists(atPath: destination.path) {
					try files.trashItem(at: destination, resultingItemURL: nil)
				}
				try files.copyItem(at: source, to: destination)
				if clearFlag { run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", destination.path]) }
				return .done
			} catch {
				return .failed("Couldn’t copy Gaze into Applications: \(error.localizedDescription)")
			}
		}
		// The paths are this disk's and /Applications, quoted for the shell all the same.
		func quoted(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
		var command = "/bin/rm -rf \(quoted(destination.path)) && /usr/bin/ditto \(quoted(source.path)) \(quoted(destination.path))"
		command += " && /usr/sbin/chown -R \(getuid()):staff \(quoted(destination.path))"
		if clearFlag { command += " && /usr/bin/xattr -dr com.apple.quarantine \(quoted(destination.path))" }
		let script = "do shell script \"\(command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" "
			+ "with prompt \"Install Gaze needs an administrator to put Gaze in Applications.\" with administrator privileges"
		let (status, output) = run("/usr/bin/osascript", ["-e", script])
		if status == 0 { return .done }
		// -128 is "User canceled": nothing happened, so nothing failed.
		if output.contains("-128") { return .cancelled }
		return .failed("Couldn’t copy Gaze into Applications. \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
	}

	@discardableResult
	nonisolated private static func run(_ tool: String, _ arguments: [String]) -> (Int32, String) {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: tool)
		process.arguments = arguments
		let pipe = Pipe()
		process.standardError = pipe
		process.standardOutput = pipe
		do { try process.run() } catch { return (-1, error.localizedDescription) }
		let data = pipe.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		return (process.terminationStatus, String(decoding: data, as: UTF8.self))
	}

	/// Whether the Gaze on the disk is intact and signed by the same developer as this installer.
	nonisolated private static func sameDeveloper(_ app: URL, _ installer: URL) -> Bool {
		guard let a = teamIdentifier(of: app, verify: true), let b = teamIdentifier(of: installer, verify: false) else { return false }
		return a == b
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
	/// Whether the dragged icon is over the folder; set by the icon, read by the folder.
	@State private var overFolder = false
	/// The folder's little bounce as Gaze goes in.
	@State private var gulp = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	init(state: Installer.State = .ready) {
		let installer = Installer()
		installer.state = state
		_installer = State(initialValue: installer)
	}

	private var ready: Bool { installer.state == .ready }

	var body: some View {
		ZStack {
			RoundedRectangle(cornerRadius: Layout.windowCorner, style: .continuous)
				.fill(.white)
			field
				.frame(width: Layout.field.width, height: Layout.field.height)
				.clipShape(RoundedRectangle(cornerRadius: Layout.fieldCorner, style: .continuous))
		}
		.frame(width: Layout.window.width, height: Layout.window.height)
		.background {
			// Return installs, for anyone not dragging.
			Button("") { installer.install() }
				.keyboardShortcut(.defaultAction)
				.opacity(0)
				.accessibilityHidden(true)
		}
	}

	private var field: some View {
		ZStack(alignment: .topLeading) {
			Image(nsImage: Pictures.field)
				.resizable()
				.frame(width: Layout.field.width, height: Layout.field.height)

			Text(Installer.title)
				.font(.system(size: 16, weight: .medium))
				.foregroundStyle(Palette.words)
				.position(Layout.title)
				.accessibilityHidden(true)

			// The cream loop from Gaze down to the folder; it goes once Gaze is in.
			Image(nsImage: Pictures.arrow)
				.resizable()
				.frame(width: Layout.arrow.width, height: Layout.arrow.height)
				.position(x: Layout.arrow.midX, y: Layout.arrow.midY)
				.opacity(ready || installer.state == .needsQuit ? 1 : 0)
				.animation(.easeOut(duration: 0.3), value: installer.state)
				.accessibilityHidden(true)

			status
				.frame(width: 260, alignment: .trailing)
				.position(x: Layout.wordsRight - 130, y: Layout.wordsTop + 60)
				.animation(.easeOut(duration: 0.25), value: installer.state)

			folder

			GazeIcon(installer: installer, overFolder: $overFolder, onArrive: arrive)
		}
	}

	/// The folder takes Gaze with a small bounce.
	private func arrive() {
		guard !reduceMotion else { return }
		withAnimation(.spring(response: 0.25, dampingFraction: 0.5)) { gulp = true }
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
			withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) { gulp = false }
		}
	}

	// MARK: Words for each moment

	@ViewBuilder private var status: some View {
		switch installer.state {
		case .ready:
			EmptyView()
		case .installing:
			heading(["Putting Gaze", "in Applications"])
				.transition(.opacity)
		case .needsQuit:
			VStack(alignment: .trailing, spacing: 12) {
				heading(["Quit Gaze", "to update it"])
				pill("Quit Gaze") { installer.quitGaze() }
			}
			.transition(.opacity)
		case .installed:
			VStack(alignment: .trailing, spacing: 12) {
				heading(["Gaze is in", "Applications."])
				pill("Open Gaze") { installer.openGaze() }
			}
			.transition(.opacity)
		case .failed(let reason):
			VStack(alignment: .trailing, spacing: 10) {
				heading(["Not yet"])
				Text(reason)
					.font(.system(size: 13, weight: .medium))
					.foregroundStyle(Palette.words)
					.multilineTextAlignment(.trailing)
					.fixedSize(horizontal: false, vertical: true)
				pill("Try Again") { installer.install() }
			}
			.transition(.opacity)
		}
	}

	private func heading(_ lines: [String]) -> some View {
		VStack(alignment: .trailing, spacing: -5) {
			ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
				Text(line)
			}
		}
		.font(.system(size: 27, weight: .bold))
		.foregroundStyle(Palette.words)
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

	// MARK: The folder

	private var folder: some View {
		ZStack(alignment: .topLeading) {
			Image(nsImage: Pictures.folder)
				.resizable()
				.interpolation(.high)
				.frame(width: Layout.icon, height: Layout.icon)
				.scaleEffect(gulp ? 1.07 : (overFolder ? 1.05 : 1))
				.animation(.spring(response: 0.3, dampingFraction: 0.65), value: overFolder)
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
}

/// Gaze's icon and name, the one thing that moves. Its drag lives here, so a drag redraws only
/// the icon, not the whole window.
struct GazeIcon: View {
	let installer: Installer
	@Binding var overFolder: Bool
	let onArrive: () -> Void

	@State private var drag: CGSize = .zero
	@State private var dragging = false
	/// Gaze is inside the folder: drawn there, small and gone.
	@State private var inFolder = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private var toFolder: CGSize {
		CGSize(width: Layout.folder.x - Layout.gaze.x, height: Layout.folder.y - Layout.gaze.y)
	}

	var body: some View {
		ZStack(alignment: .topLeading) {
			Image(nsImage: installer.gazeIcon)
				.resizable()
				.interpolation(.high)
				.frame(width: Layout.icon, height: Layout.icon)
				.scaleEffect(inFolder ? 0.3 : (dragging ? 1.05 : 1))
				.contentShape(Rectangle().inset(by: 30))
				.gesture(dragGesture)
				.onTapGesture(count: 2) { send() }
				.position(Layout.gaze)
				.accessibilityElement()
				.accessibilityLabel("Gaze")
				.accessibilityHint("Installs Gaze in Applications")
				.accessibilityAddTraits(.isButton)
				.accessibilityAction { send() }
			Text("Gaze")
				.font(.system(size: 16))
				.foregroundStyle(Palette.label)
				.opacity(dragging || inFolder ? 0 : 1)
				.position(Layout.gazeLabel)
				.accessibilityHidden(true)
		}
		.offset(inFolder ? toFolder : drag)
		.opacity(inFolder ? 0 : 1)
		.onChange(of: installer.state) { _, state in
			switch state {
			case .installing, .installed:
				if !inFolder { send(start: false) }
			default:
				// Cancelled, refused or waiting for Gaze to quit: home again.
				if inFolder || drag != .zero { comeHome() }
			}
		}
	}

	private var dragGesture: some Gesture {
		// Measured on the screen, not on the icon: the icon moves as it's dragged, and measuring
		// against something that moves made the drag fight itself.
		DragGesture(minimumDistance: 1, coordinateSpace: .global)
			.onChanged { value in
				if !dragging { dragging = true }
				var transaction = Transaction()
				transaction.disablesAnimations = true
				withTransaction(transaction) { drag = value.translation }
				let at = CGPoint(x: Layout.gaze.x + value.translation.width, y: Layout.gaze.y + value.translation.height)
				let over = hypot(at.x - Layout.folder.x, at.y - Layout.folder.y) < Layout.dropRadius
				if over != overFolder { overFolder = over }
			}
			.onEnded { _ in
				dragging = false
				if overFolder {
					overFolder = false
					send()
				} else {
					comeHome()
				}
			}
	}

	/// Into the folder: Gaze is drawn down into it and shrinks away, then the folder bounces.
	private func send(start: Bool = true) {
		if reduceMotion {
			inFolder = true
		} else {
			withAnimation(.easeIn(duration: 0.32)) { inFolder = true }
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { onArrive() }
		}
		drag = .zero
		if start { installer.install() }
	}

	private func comeHome() {
		withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.78)) {
			inFolder = false
			drag = .zero
		}
	}
}
