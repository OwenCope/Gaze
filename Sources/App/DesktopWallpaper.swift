import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreServices
import ImageIO
import Observation
import SwiftUI
import UniformTypeIdentifiers
import os

struct WallpaperLoadGate {
	struct Request: Equatable, Sendable {
		let url: URL
		let generation: UInt64
	}

	private var generation: UInt64 = 0
	private var loadedURL: URL?
	private(set) var pendingRequest: Request?
	private var retryAfter: [URL: Date] = [:]

	mutating func request(for url: URL, now: Date) -> Request? {
		guard pendingRequest?.url != url else { return nil }
		// Returning to the cached image must invalidate work for a different desktop.
		pendingRequest = nil
		guard loadedURL != url else { return nil }
		retryAfter = retryAfter.filter { $0.value > now }
		guard retryAfter[url] == nil else { return nil }
		generation &+= 1
		let request = Request(url: url, generation: generation)
		pendingRequest = request
		return request
	}

	mutating func complete(_ request: Request, succeeded: Bool, now: Date) -> Bool {
		guard pendingRequest == request else { return false }
		pendingRequest = nil
		if succeeded {
			loadedURL = request.url
			retryAfter.removeValue(forKey: request.url)
		} else {
			loadedURL = nil
			retryAfter[request.url] = now.addingTimeInterval(10)
		}
		return true
	}

	mutating func reset() {
		generation &+= 1
		loadedURL = nil
		pendingRequest = nil
		retryAfter.removeAll()
	}
}

/// Watches one directory with FSEvents and runs the handler on a serial queue. Owned by
/// `DesktopWallpaper`, so the stream stops and releases when the monitor deallocates.
private final class WallpaperStoreMonitor {
	private let stream: FSEventStreamRef
	private let contextInfo: UnsafeMutableRawPointer

	init?(directory: URL, onChange: @escaping () -> Void) {
		let info = Unmanaged.passRetained(WallpaperStoreChangeBox(onChange)).toOpaque()
		var context = FSEventStreamContext(
			version: 0, info: info, retain: nil, release: nil, copyDescription: nil)
		let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
			guard let info else { return }
			Unmanaged<WallpaperStoreChangeBox>.fromOpaque(info).takeUnretainedValue().run()
		}
		guard
			let stream = FSEventStreamCreate(
				nil, callback, &context, [directory.path] as CFArray,
				FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5,
				UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot))
		else {
			Unmanaged<WallpaperStoreChangeBox>.fromOpaque(info).release()
			return nil
		}
		FSEventStreamSetDispatchQueue(
			stream, DispatchQueue(label: "com.gazeunlock.Gaze.wallpaperStoreWatcher"))
		guard FSEventStreamStart(stream) else {
			FSEventStreamStop(stream)
			FSEventStreamRelease(stream)
			Unmanaged<WallpaperStoreChangeBox>.fromOpaque(info).release()
			return nil
		}
		self.stream = stream
		self.contextInfo = info
	}

	deinit {
		FSEventStreamStop(stream)
		FSEventStreamRelease(stream)
		Unmanaged<WallpaperStoreChangeBox>.fromOpaque(contextInfo).release()
	}
}

private final class WallpaperStoreChangeBox {
	let run: () -> Void
	init(_ run: @escaping () -> Void) { self.run = run }
}

/// The desktop picture, blurred, as a background for Gaze's own windows.
///
/// Settings sitting on the user's own wallpaper is what makes a window feel like part of
/// the machine rather than a rectangle dropped on top of it — it is why the Siri panel and
/// Notification Centre read as macOS. A fixed grey behind glass is glass over nothing.
///
/// Blurred with Core Image at a reduced size rather than SwiftUI's `.blur`. Three reasons,
/// all of which showed up in practice:
///
///   - a 6K wallpaper blurred live is a 6K image blurred on every frame the window draws;
///     downsampling to window size first makes it a rounding error, and a blur of a
///     downsample is visually identical to a downsample of a blur.
///   - `.blur` fades out at the edges of its own bounds, so the corners of the window go
///     pale. `CIAffineClamp` extends the image first, which is the fix.
///   - the result is cached, so switching panes does not re-blur anything.
@Observable
@MainActor
final class DesktopWallpaper {

	static let shared = DesktopWallpaper()

	private(set) var image: NSImage?
	/// The same picture small, as it looks in each appearance. A light-and-dark wallpaper has
	/// two; any other is the same in both.
	private(set) var lightTile: NSImage?
	private(set) var darkTile: NSImage?

	private let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "Wallpaper")
	@ObservationIgnored private var loadGate = WallpaperLoadGate()
	@ObservationIgnored private var loadTask: Task<Void, Never>?
	@ObservationIgnored private var reportedUnresolvedURL = false
	@ObservationIgnored private var storeMonitor: WallpaperStoreMonitor?

	private init() {
		load()

		// The desktop picture changes when the user picks a new one, and — with per-space
		// wallpapers — when they switch spaces. Neither posts a "wallpaper changed"
		// notification, so this watches the two things that do happen alongside it.
		let center = NSWorkspace.shared.notificationCenter
		center.addObserver(
			forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
		) { [weak self] _ in
			MainActor.assumeIsolated { self?.load() }
		}
		NotificationCenter.default.addObserver(
			forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
		) { [weak self] _ in
			MainActor.assumeIsolated { self?.load() }
		}

		// A picture with a light and a dark version shows the one for the appearance. Turning
		// Dark Mode on or off changes which, with the same file set, so the URL check above
		// never noticed: the desk stayed on the day picture at night. Read it again.
		DistributedNotificationCenter.default().addObserver(
			forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main
		) { [weak self] _ in
			MainActor.assumeIsolated {
				guard let self else { return }
				// The picture showing stays until the other version is ready.
				self.loadGate.reset()
				self.load()
			}
		}

		// Event-driven invalidation for the wallpaper store. The 2s poll below stays as
		// the fallback for anything the stream misses.
		startStoreMonitor()

		// And a slow poll, because neither of those fires for the common case: changing
		// the desktop picture in System Settings while a Gaze window is already open and
		// frontmost. Two seconds is imperceptible as a delay and costs a string compare —
		// `load()` returns immediately unless the URL actually changed.
		Task { [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(for: .seconds(2))
				guard let self else { return }
				self.load()
			}
		}
	}

	/// Reload if the desktop picture has actually changed.
	func load() {
		guard let url = Self.currentWallpaperURL() else {
			loadTask?.cancel()
			loadTask = nil
			loadGate.reset()
			// A desktop with no picture of itself shows the plain ground, not the last picture.
			if Self.desktopHasNoPicture, image != nil {
				image = nil
				lightTile = nil
				darkTile = nil
			}
			// The picture already showing stays: a lookup that fails for a moment (a full-screen
			// Space, the screen waking) blanked every desk and preview to grey until the next one.
			if !reportedUnresolvedURL {
				logger.notice("Could not resolve the desktop picture; keeping the last one.")
				reportedUnresolvedURL = true
			}
			return
		}
		reportedUnresolvedURL = false
		guard let request = loadGate.request(for: url, now: .now) else {
			if loadGate.pendingRequest == nil {
				loadTask?.cancel()
				loadTask = nil
			}
			return
		}

		loadTask?.cancel()
		loadTask = Task(priority: .utility) { [weak self] in
			let data = await Self.blurred(contentsOf: request.url)
			guard !Task.isCancelled, let self,
				self.loadGate.pendingRequest == request else { return }
			let blurred = data.flatMap { NSImage(data: $0) }
			let tiles = await Self.tiles(contentsOf: request.url)
			guard !Task.isCancelled, self.loadGate.pendingRequest == request else { return }
			guard self.loadGate.complete(request, succeeded: blurred != nil, now: .now)
			else { return }
			self.loadTask = nil
			guard let blurred else {
				// Keep the last picture that worked rather than going grey: a desktop file that
				// was moved or deleted after it was set can't be read, but the desk still had a
				// picture a moment ago.
				self.logger.notice("Could not decode the desktop picture; keeping the last one.")
				return
			}
			self.image = blurred
			self.lightTile = tiles.light.map { NSImage(cgImage: $0, size: .zero) }
			self.darkTile = tiles.dark.map { NSImage(cgImage: $0, size: .zero) }
		}
	}

	/// Watches the wallpaper store directory and reloads on any change. The event only
	/// drops the mtime cache and reloads — a failed parse leaves the statics alone so the
	/// next read retries, with the 2s poll as the backstop for events arriving mid-write.
	private func startStoreMonitor() {
		guard storeMonitor == nil, let directory = Self.wallpaperStoreDirectory() else { return }
		// `shared` never deallocates and owns the monitor, so the unretained owner
		// outlives the stream; the box holds no retain, so there is no cycle either way.
		let owner = Unmanaged.passUnretained(self).toOpaque()
		storeMonitor = WallpaperStoreMonitor(directory: directory) {
			Task { @MainActor in
				Unmanaged<DesktopWallpaper>.fromOpaque(owner).takeUnretainedValue()
					.storeDidChange()
			}
		}
		if storeMonitor == nil {
			logger.notice("Wallpaper store watcher failed to start; relying on the poll.")
		}
	}

	private func storeDidChange() {
		Self.lastIndexMtime = nil
		Self.lastAerialResult = nil
		load()
	}

	nonisolated private static func wallpaperStoreDirectory() -> URL? {
		FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)
			.first?.appendingPathComponent("Application Support/com.apple.wallpaper/Store")
	}

	// MARK: - Finding the wallpaper

	/// Where the desktop picture actually is.
	///
	/// `NSWorkspace.desktopImageURL` is the obvious answer and it is wrong for a large and
	/// growing share of Macs. It only knows about *image* wallpapers; set a dynamic aerial —
	/// which is what macOS offers first — and it quietly hands back Apple's stock default
	/// instead of saying it does not know. That is how this shipped showing a Golden Gate
	/// photograph to someone whose desktop was a completely different picture: not a bug in
	/// the drawing, a wrong answer accepted as a right one.
	///
	/// So the aerial case is resolved first, from the wallpaper store, and the image API is
	/// only trusted when the store says the wallpaper really is an image.
	private static func currentWallpaperURL() -> URL? {
		if let aerial = aerialThumbnailURL() { return aerial }
		if let drawn = extensionPictureURL() { return drawn }
		// A desktop drawn live with no picture of itself (the Macintosh one): there is nothing
		// true to show, and macOS's placeholder is someone else's photo.
		if desktopHasNoPicture { return nil }
		guard let screen = NSScreen.main ?? NSScreen.screens.first
		else { return nil }
		return NSWorkspace.shared.desktopImageURL(for: screen)
	}

	/// A desktop drawn by a wallpaper extension, like macOS Tahoe's own: macOS reports a
	/// placeholder for those (DefaultDesktop.heic, a picture of the Golden Gate), so the
	/// extension's own picture is used instead, the dark one in Dark Mode.
	nonisolated(unsafe) private static var extensionPictures: [String: (light: URL?, dark: URL?)] = [:]
	/// Set when the desktop comes from an extension that has no picture of itself.
	nonisolated(unsafe) static var desktopHasNoPicture = false

	nonisolated private static func extensionPictureURL() -> URL? {
		desktopHasNoPicture = false
		guard let support = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
			.appendingPathComponent("Application Support/com.apple.wallpaper/Store/Index.plist"),
			let data = try? Data(contentsOf: support),
			let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
		else { return nil }
		// The main display's own choice, else the one for all of them.
		var place: [String: Any]?
		if let uuid = CGDisplayCreateUUIDFromDisplayID(CGMainDisplayID())?.takeRetainedValue(),
			let key = CFUUIDCreateString(nil, uuid) as String? {
			place = (root["Displays"] as? [String: Any])?[key] as? [String: Any]
		}
		place = place ?? root["AllSpacesAndDisplays"] as? [String: Any]
		let entry = (place?["Desktop"] ?? place?["Linked"]) as? [String: Any]
		guard let provider = ((entry?["Content"] as? [String: Any])?["Choices"] as? [[String: Any]])?.first?["Provider"] as? String,
			provider != "com.apple.wallpaper.choice.image", provider != "com.apple.wallpaper.choice.aerials"
		else { return nil }
		let pictures = extensionPictures[provider] ?? findExtensionPictures(provider)
		extensionPictures[provider] = pictures
		if pictures.light == nil, pictures.dark == nil { desktopHasNoPicture = true; return nil }
		let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
		return dark ? (pictures.dark ?? pictures.light) : (pictures.light ?? pictures.dark)
	}

	/// The light and dark pictures inside the extension that draws `provider`: its full ones
	/// (Tahoe's), else its thumbnails (Sequoia draws itself live and ships only those; blurred
	/// as heavily as this is, a thumbnail is the same picture). An extension whose pictures are
	/// only pieces of a scene (the Macintosh one) gives none, and macOS's answer is used.
	nonisolated private static func findExtensionPictures(_ provider: String) -> (light: URL?, dark: URL?) {
		let folder = URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions")
		let bundles = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
		let names = [provider, provider.replacingOccurrences(of: ".choice.", with: ".extension.")]
		guard let bundle = bundles.first(where: { Bundle(url: $0)?.bundleIdentifier.map(names.contains) == true }),
			let resources = Bundle(url: bundle)?.resourceURL,
			let files = try? FileManager.default.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil)
		else { return (nil, nil) }
		let pictures = files.filter { ["heic", "jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
		func named(_ word: String, thumbnail: Bool) -> URL? {
			pictures.first {
				let name = $0.lastPathComponent.lowercased()
				return name.contains(word) && name.contains("thumbnail") == thumbnail
			}
		}
		let plain = pictures.first { $0.deletingPathExtension().lastPathComponent.lowercased() == "thumbnail" }
		let light = named("light", thumbnail: false) ?? named("light", thumbnail: true) ?? plain
		let dark = named("dark", thumbnail: false) ?? named("dark", thumbnail: true) ?? plain
		return (light, dark)
	}

	/// The still that macOS keeps for the aerial currently set as the desktop.
	///
	/// It is small — a couple of hundred pixels — which would be useless for anything but
	/// this. Everything here is blurred to within an inch of its life before it is drawn, so
	/// the source resolution stops mattering: a heavy Gaussian of a 214px still and of a 6K
	/// frame are the same picture. The alternative was capturing the wallpaper window, which
	/// means asking for Screen Recording, and that is an outrageous thing to prompt for in
	/// order to draw a background.
	// Only ever touched from `load()`, which runs on the main actor; the `nonisolated`
	// below is for the caller's sake, not for background use.
	nonisolated(unsafe) private static var lastIndexMtime: Date?
	nonisolated(unsafe) private static var lastAerialResult: URL?

	nonisolated private static func aerialThumbnailURL() -> URL? {
		let support = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)
			.first?.appendingPathComponent("Application Support/com.apple.wallpaper")
		guard let support else { return nil }

		let store = support.appendingPathComponent("Store/Index.plist")
		// The 2s poll re-reads this plist from disk; skip the parse when it is unchanged.
		let mtime = (try? FileManager.default.attributesOfItem(atPath: store.path))?[
			.modificationDate] as? Date
		if let mtime, mtime == lastIndexMtime {
			if let cached = lastAerialResult,
				FileManager.default.fileExists(atPath: cached.path)
			{
				return cached
			}
			if lastAerialResult == nil { return nil }
		}
		guard let data = try? Data(contentsOf: store),
			let root = try? PropertyListSerialization.propertyList(from: data, format: nil)
				as? [String: Any]
		else { return nil }

		for assetID in aerialAssetIDs(in: root) {
			let thumbnail = support
				.appendingPathComponent("aerials/thumbnails")
				.appendingPathComponent("\(assetID).png")
			if FileManager.default.fileExists(atPath: thumbnail.path) {
				lastIndexMtime = mtime
				lastAerialResult = thumbnail
				return thumbnail
			}
		}
		lastIndexMtime = mtime
		lastAerialResult = nil
		return nil
	}

	/// The aerials set as the *desktop*, most specific first. Empty when the desktop is a picture.
	///
	/// Each place in the store has a "Desktop" and an "Idle" entry, and Idle is the screen
	/// saver. Reading it here showed people their screen saver and called it their wallpaper:
	/// macOS turns a moving one on by default, so anyone with a photo on the desktop got it.
	/// "Linked" is one choice used for both.
	nonisolated static func aerialAssetIDs(in root: [String: Any]) -> [String] {
		var places = (root["Displays"] as? [String: Any] ?? [:]).sorted { $0.key < $1.key }.map(\.value)
		if let all = root["AllSpacesAndDisplays"] { places.append(all) }
		return places.flatMap { place -> [String] in
			let place = place as? [String: Any] ?? [:]
			let entry = (place["Desktop"] ?? place["Linked"]) as? [String: Any]
			let choices = (entry?["Content"] as? [String: Any])?["Choices"] as? [[String: Any]] ?? []
			return choices.compactMap { choice in
				guard choice["Provider"] as? String == "com.apple.wallpaper.choice.aerials",
					let data = choice["Configuration"] as? Data,
					let configuration = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
				else { return nil }
				return configuration["assetID"] as? String
			}
		}
	}

	/// The frame of a light-and-dark picture that suits the appearance, 0 for any other file.
	nonisolated static func frameIndex(of source: CGImageSource, dark: Bool) -> Int {
		guard CGImageSourceGetCount(source) > 1,
			let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
			let text = CGImageMetadataCopyStringValueWithPath(metadata, nil, "apple_desktop:apr" as CFString) as String?,
			let data = Data(base64Encoded: text),
			let frames = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Int],
			let index = frames[dark ? "d" : "l"], index < CGImageSourceGetCount(source)
		else { return 0 }
		return index
	}

	@concurrent private static func tiles(contentsOf url: URL) async -> (light: CGImage?, dark: CGImage?) {
		guard let file = CGImageSourceCreateWithURL(url as CFURL, nil) else { return (nil, nil) }
		func tile(_ index: Int) -> CGImage? {
			CGImageSourceCreateThumbnailAtIndex(file, index, [
				kCGImageSourceCreateThumbnailFromImageAlways: true,
				kCGImageSourceCreateThumbnailWithTransform: true,
				kCGImageSourceThumbnailMaxPixelSize: 900,
			] as CFDictionary)
		}
		return (tile(frameIndex(of: file, dark: false)), tile(frameIndex(of: file, dark: true)))
	}

	// MARK: - Drawing

	/// Loads and scales, and blurs only what has to be. Nil for anything that isn't an image.
	///
	/// The one place this is shown is the panel preview, where a real picture should look like
	/// the real desktop. An aerial's still is a couple of hundred pixels wide, so that one is
	/// blurred: enlarged and sharp it would only be blocks.
	///
	/// Not every desktop picture is a file this can open: a Sonoma-and-later dynamic
	/// wallpaper is a `.madesktop` bundle, and the aerials are video. `CIImage` simply
	/// fails on those, which is the right outcome — the caller keeps its flat ground rather
	/// than showing something wrong.
	@concurrent private static func blurred(contentsOf url: URL) async -> Data? {
		let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
		guard !Task.isCancelled, let file = CGImageSourceCreateWithURL(url as CFURL, nil),
			let picture = CGImageSourceCreateThumbnailAtIndex(file, frameIndex(of: file, dark: dark), [
				kCGImageSourceCreateThumbnailFromImageAlways: true,
				kCGImageSourceCreateThumbnailWithTransform: true,
				kCGImageSourceThumbnailMaxPixelSize: 2000,
			] as CFDictionary)
		else { return nil }
		let source = CIImage(cgImage: picture)
		guard !Task.isCancelled, !source.extent.isEmpty, !source.extent.isInfinite else { return nil }

		// Wide enough to stay sharp behind a resized window, small enough that the blur is
		// cheap. The blur radius is scaled with it so the result looks the same whatever
		// the original resolution was — a fixed radius on a 6K image is a faint haze and on
		// a 1080p one is soup.
		// Scaled *to* a target rather than only down to it: an aerial thumbnail is a couple
		// of hundred pixels wide and has to come up, a desktop photograph is 6K and has to
		// go down. Both end at the same width, which is what lets one blur radius suit both.
		let targetWidth: CGFloat = 1400
		let scale = targetWidth / source.extent.width
		let scaled = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))

		let clamp = CIFilter.affineClamp()
		clamp.inputImage = scaled
		clamp.transform = .identity

		let blur = CIFilter.gaussianBlur()
		blur.inputImage = clamp.outputImage
		blur.radius = 34

		// The colour stays.
		//
		// This was desaturated to 0.35 to stop Liquid Glass controls refracting the
		// wallpaper into cyan and yellow fringes — a real effect, and the fix was aimed at
		// the wrong window. The fringing was in *Settings*, and Settings does not draw this
		// at all any more: it is `.behindWindow` glass over the actual desktop, so nothing
		// here could ever have changed it. The only thing the desaturation reached was the
		// setup flow, where it turned a wallpaper already sitting under an 0.80 scrim into
		// a featureless grey smear — the exact synthetic-gradient look this backdrop exists
		// to avoid. A blurred photograph of the user's own desktop is the one thing on that
		// screen that could not have been generated.
		guard !Task.isCancelled,
			let output = source.extent.width >= 900 ? scaled : blur.outputImage?.cropped(to: scaled.extent)
		else { return nil }
		let context = CIContext(options: [.useSoftwareRenderer: false])
		guard !Task.isCancelled,
			let cgImage = context.createCGImage(output, from: scaled.extent)
		else { return nil }

		guard !Task.isCancelled else { return nil }
		let data = NSMutableData()
		guard let destination = CGImageDestinationCreateWithData(
			data, UTType.png.identifier as CFString, 1, nil
		) else { return nil }
		CGImageDestinationAddImage(destination, cgImage, nil)
		guard !Task.isCancelled, CGImageDestinationFinalize(destination), !Task.isCancelled
		else { return nil }
		return Data(referencing: data)
	}
}
