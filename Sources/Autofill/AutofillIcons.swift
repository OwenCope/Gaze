import AppKit
import CoreImage
import CryptoKit
import SwiftUI
import os

/// A picture for each saved site: the site's own icon, as the site draws it, or the app's icon
/// when the site has an app on this Mac, or its letter.
///
/// Icons come from the site itself, over HTTPS with no cookies, never through a third party
/// that would learn the list of sites. The sharpest source wins: the site's SVG icon, then the
/// largest icon its web-app manifest or Apple touch icon offers, and only then the favicon.
/// Each is kept sealed with the logins, one record per site, since the set of icons is the
/// set of sites.
@MainActor
final class AutofillIcons: ObservableObject {

	static let shared = AutofillIcons()

	@Published private(set) var revision = 0
	/// Sites with an icon saved, sealed in one small list; the icons themselves are sealed one
	/// record each.
	private var known: Set<String> = []
	private var sources: [String: NSImage] = [:]
	private var tiles: [String: NSImage] = [:]
	private var fetching: Set<String> = []
	private var failed: Set<String> = []
	private let storage: AutofillStorage
	private static let listAccount = "autofill-icons"
	private static let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "Autofill")

	/// The size every tile is drawn at: crisp in the ring and at twice the size of a row.
	static let side: CGFloat = 512

	init(storage: AutofillStorage = .secureVault) {
		self.storage = storage
		if let data = try? storage.load(Self.listAccount), let list = try? JSONDecoder().decode([String].self, from: data) {
			known = Set(list)
		}
	}

	/// The record an icon is sealed under: named by a hash, so the record's name does not
	/// spell out the site.
	static func account(for site: String) -> String {
		"autofill-icon-" + SHA256.hash(data: Data(site.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
	}

	private func source(for site: String) -> NSImage? {
		if let image = sources[site] { return image }
		guard known.contains(site), let data = try? storage.load(Self.account(for: site)), let image = NSImage(data: data) else { return nil }
		sources[site] = image
		return image
	}

	/// Whether the login shows a real picture (its site's icon or its app's), not its letter.
	func hasPicture(for login: AutofillLogin) -> Bool {
		guard let site = login.sites.first else { return false }
		return known.contains(site) || Self.installedAppURL(named: AutofillLogin.friendlyName(of: site)) != nil
	}

	/// The tile for a login: square, its own rounded corners drawn in.
	func tile(for login: AutofillLogin) -> NSImage {
		let key = login.sites.first ?? "#" + login.displayTitle
		if let tile = tiles[key] { return tile }
		let tile: NSImage
		if let app = Self.installedApp(for: login) {
			tile = app
		} else if let site = login.sites.first, let favicon = source(for: site) {
			tile = Self.tile(favicon: favicon)
		} else {
			tile = Self.monogram(for: login)
		}
		tiles[key] = tile
		return tile
	}

	/// Fetches the icons not seen yet, a few at a time, and seals each as it arrives.
	func fetchMissing(for logins: [AutofillLogin]) {
		let wanted = Set(logins.compactMap(\.sites.first)).subtracting(known).subtracting(fetching).subtracting(failed)
			.filter { Self.installedAppURL(named: AutofillLogin.friendlyName(of: $0)) == nil }
		guard !wanted.isEmpty else { return }
		fetching.formUnion(wanted)
		Task {
			await withTaskGroup(of: (String, Data?).self) { group in
				var queue = Array(wanted)
				for _ in 0..<min(4, queue.count) {
					let site = queue.removeLast()
					group.addTask { (site, await Self.fetchIcon(site: site)) }
				}
				while let (site, data) = await group.next() {
					fetching.remove(site)
					if let data, (try? storage.store(data, Self.account(for: site))) != nil {
						known.insert(site)
						sources[site] = nil
						tiles[site] = nil
						revision += 1
					} else {
						failed.insert(site)
					}
					if !queue.isEmpty {
						let next = queue.removeLast()
						group.addTask { (next, await Self.fetchIcon(site: next)) }
					}
				}
			}
			persistList()
		}
	}

	/// Drops icons for sites no longer saved.
	func prune(keeping logins: [AutofillLogin]) {
		let keep = Set(logins.flatMap(\.sites))
		let gone = known.subtracting(keep)
		guard !gone.isEmpty else { return }
		for site in gone {
			try? storage.remove(Self.account(for: site))
			sources[site] = nil
			tiles[site] = nil
		}
		known.subtract(gone)
		persistList()
	}

	private func persistList() {
		guard let data = try? JSONEncoder().encode(known.sorted()) else { return }
		do { try storage.store(data, Self.listAccount) } catch { Self.logger.error("The list of site icons could not be saved.") }
	}

	// MARK: - Fetching

	private nonisolated static let session: URLSession = {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.httpCookieStorage = nil
		configuration.httpShouldSetCookies = false
		configuration.urlCache = nil
		configuration.timeoutIntervalForRequest = 6
		configuration.timeoutIntervalForResource = 10
		// A plain Safari identity: some sites send a bare page, with no icons named, to anything
		// that doesn't look like a browser. It says nothing about who is asking.
		configuration.httpAdditionalHeaders = [
			"Accept": "text/html,application/manifest+json,image/svg+xml,image/*;q=0.9",
			"User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
		]
		return URLSession(configuration: configuration)
	}()

	struct Candidate: Equatable {
		var url: URL
		/// Higher is sharper. A vector outranks any bitmap.
		var rank: Int
	}

	/// The site's sharpest icon, as SVG or as a PNG of at most 512 pixels.
	nonisolated static func fetchIcon(site: String) async -> Data? {
		guard let home = URL(string: "https://\(site)/") else { return nil }
		var candidates: [Candidate] = []
		var manifest: URL?
		if let html = await pageHead(home).flatMap({ String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .isoLatin1) }) {
			let found = iconLinks(in: html, base: home)
			candidates = found.icons
			manifest = found.manifest
		}
		if let manifest, isFetchable(manifest), let data = await download(manifest, limit: 256 * 1024) {
			candidates += manifestIcons(in: data, base: manifest)
		}
		candidates.append(Candidate(url: home.appendingPathComponent("apple-touch-icon.png"), rank: 180))
		candidates.append(Candidate(url: home.appendingPathComponent("favicon.ico"), rank: 16))
		var tried = Set<URL>()
		var best: (pixels: Int, png: Data)?
		for candidate in candidates.sorted(by: { $0.rank > $1.rank }) where isFetchable(candidate.url) && tried.insert(candidate.url).inserted {
			guard let data = await download(candidate.url, limit: 1024 * 1024), let image = NSImage(data: data), image.isValid else { continue }
			let bitmaps = image.representations.compactMap { $0 as? NSBitmapImageRep }
			if bitmaps.isEmpty, image.size.width > 0, data.count <= 256 * 1024 {
				// A vector: sharp at any size, kept as drawn.
				return data
			}
			let pixels = bitmaps.map(\.pixelsWide).max() ?? 0
			guard pixels >= 16, let png = png(image, side: CGFloat(min(512, pixels))) else { continue }
			if pixels >= 144 { return png }
			if pixels > (best?.pixels ?? 0) { best = (pixels, png) }
		}
		return best?.png
	}

	/// The start of a page, where its icons are named. Big pages are not read to the end.
	private nonisolated static func pageHead(_ url: URL, limit: Int = 384 * 1024) async -> Data? {
		var request = URLRequest(url: url)
		request.httpShouldHandleCookies = false
		guard let (bytes, response) = try? await session.bytes(for: request),
			let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), http.url?.scheme == "https" else { return nil }
		var data = Data()
		data.reserveCapacity(64 * 1024)
		do {
			for try await byte in bytes {
				data.append(byte)
				if data.count >= limit { break }
			}
		} catch {
			return data.isEmpty ? nil : data
		}
		return data
	}

	private nonisolated static func download(_ url: URL, limit: Int) async -> Data? {
		var request = URLRequest(url: url)
		request.httpShouldHandleCookies = false
		guard let (data, response) = try? await session.data(for: request),
			let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
			http.url?.scheme == "https", data.count <= limit else { return nil }
		return data
	}

	/// HTTPS only, and never this Mac or the local network.
	nonisolated static func isFetchable(_ url: URL) -> Bool {
		guard url.scheme == "https", let host = url.host?.lowercased(), host.contains(".") else { return false }
		if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".internal") { return false }
		let isAddress = host.allSatisfy { $0.isNumber || $0 == "." } || host.contains(":")
		return !isAddress
	}

	/// The icons a page names, sharpest first, and its web-app manifest if it has one.
	nonisolated static func iconLinks(in html: String, base: URL) -> (icons: [Candidate], manifest: URL?) {
		guard let tag = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive]) else { return ([], nil) }
		var icons: [Candidate] = []
		var manifest: URL?
		let head = String(html.prefix(300_000))
		for match in tag.matches(in: head, range: NSRange(head.startIndex..., in: head)) {
			guard let range = Range(match.range, in: head) else { continue }
			let text = String(head[range])
			guard let rel = attribute("rel", in: text)?.lowercased(), let href = attribute("href", in: text),
				let url = URL(string: href.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: base)?.absoluteURL else { continue }
			if rel.split(separator: " ").contains("manifest") { manifest = manifest ?? url; continue }
			// A mask icon is a one-colour silhouette for pinned tabs, not the site's icon.
			guard rel.contains("icon"), !rel.contains("mask-icon") else { continue }
			let type = attribute("type", in: text)?.lowercased() ?? ""
			let isVector = type.contains("svg") || url.path.lowercased().hasSuffix(".svg")
			let size = attribute("sizes", in: text).flatMap { Int($0.lowercased().split(separator: "x").first ?? "") } ?? (rel.contains("apple-touch-icon") ? 180 : 32)
			icons.append(Candidate(url: url, rank: isVector ? 100_000 : min(size, 1024)))
		}
		return (icons.sorted { $0.rank > $1.rank }, manifest)
	}

	/// The icons a web-app manifest lists.
	nonisolated static func manifestIcons(in data: Data, base: URL) -> [Candidate] {
		guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			let icons = object["icons"] as? [[String: Any]] else { return [] }
		return icons.compactMap { icon in
			guard let src = icon["src"] as? String, let url = URL(string: src, relativeTo: base)?.absoluteURL else { return nil }
			// Maskable icons are cropped by design; their logo sits small in a wide margin.
			if let purpose = icon["purpose"] as? String, purpose.contains("maskable"), !purpose.contains("any") { return nil }
			let type = (icon["type"] as? String ?? "").lowercased()
			if type.contains("svg") || url.path.lowercased().hasSuffix(".svg") { return Candidate(url: url, rank: 100_000) }
			let size = (icon["sizes"] as? String).flatMap { Int($0.lowercased().split(separator: "x").first ?? "") } ?? 0
			return Candidate(url: url, rank: min(size, 1024))
		}
	}

	private nonisolated static func attribute(_ name: String, in text: String) -> String? {
		let pattern = "\\b\(name)\\s*=\\s*(\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
			let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
		for group in 2...4 {
			if let range = Range(match.range(at: group), in: text) { return String(text[range]) }
		}
		return nil
	}

	private nonisolated static func png(_ image: NSImage, side: CGFloat) -> Data? {
		let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side), bitsPerSample: 8,
			samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
		guard let rep else { return nil }
		NSGraphicsContext.saveGraphicsState()
		NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
		NSGraphicsContext.current?.imageInterpolation = .high
		image.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .sourceOver, fraction: 1)
		NSGraphicsContext.restoreGraphicsState()
		return rep.representation(using: .png, properties: [:])
	}

	// MARK: - Letters and apps

	/// The favicon as the site draws it, in a rounded tile. An icon that is already a full square
	/// (most Apple touch icons) fills the tile; a logo on transparency stands on white, as the
	/// Passwords app shows them.
	static func tile(favicon: NSImage) -> NSImage {
		let side = Self.side
		let fullBleed = isFullBleed(favicon)
		return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
			guard let g = NSGraphicsContext.current?.cgContext else { return false }
			let shape = CGPath(roundedRect: rect, cornerWidth: side * 0.225, cornerHeight: side * 0.225, transform: nil)
			g.saveGState()
			g.addPath(shape)
			g.clip()
			NSGraphicsContext.current?.imageInterpolation = .high
			if fullBleed {
				favicon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
			} else {
				g.setFillColor(NSColor.white.cgColor)
				g.fill(rect)
				favicon.draw(in: rect.insetBy(dx: side * 0.19, dy: side * 0.19), from: .zero, operation: .sourceOver, fraction: 1)
			}
			g.restoreGState()
			// A hairline, so a white tile keeps its edge on a light page.
			g.addPath(CGPath(roundedRect: rect.insetBy(dx: side / 256, dy: side / 256), cornerWidth: side * 0.222, cornerHeight: side * 0.222, transform: nil))
			g.setLineWidth(side / 128)
			g.setStrokeColor(NSColor.black.withAlphaComponent(0.1).cgColor)
			g.strokePath()
			return true
		}
	}

	/// Whether the icon covers its whole square, corners included.
	private static func isFullBleed(_ image: NSImage) -> Bool {
		let n = 48
		var rgba = [UInt8](repeating: 0, count: n * n * 4)
		let ok = rgba.withUnsafeMutableBytes { buffer -> Bool in
			guard let context = CGContext(data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
				space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
			NSGraphicsContext.saveGraphicsState()
			NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
			image.draw(in: NSRect(x: 0, y: 0, width: n, height: n), from: .zero, operation: .copy, fraction: 1)
			NSGraphicsContext.restoreGraphicsState()
			return true
		}
		guard ok else { return false }
		let alpha = { (x: Int, y: Int) in rgba[(y * n + x) * 4 + 3] }
		var opaque = 0
		for y in 0..<n { for x in 0..<n where alpha(x, y) > 200 { opaque += 1 } }
		let corners = [alpha(2, 2), alpha(n - 3, 2), alpha(2, n - 3), alpha(n - 3, n - 3)].filter { $0 > 200 }.count
		return Double(opaque) / Double(n * n) > 0.9 && corners >= 3
	}

	/// The site's letter on its own colour, for a site with no icon.
	static func monogram(for login: AutofillLogin) -> NSImage {
		let key = login.sites.first ?? login.displayTitle.lowercased()
		let palette: [(NSColor, NSColor)] = [
			(NSColor(red: 0.36, green: 0.55, blue: 1.0, alpha: 1), NSColor(red: 0.2, green: 0.35, blue: 0.9, alpha: 1)),
			(NSColor(red: 0.98, green: 0.55, blue: 0.26, alpha: 1), NSColor(red: 0.92, green: 0.32, blue: 0.2, alpha: 1)),
			(NSColor(red: 0.32, green: 0.8, blue: 0.52, alpha: 1), NSColor(red: 0.12, green: 0.6, blue: 0.4, alpha: 1)),
			(NSColor(red: 0.75, green: 0.45, blue: 0.98, alpha: 1), NSColor(red: 0.5, green: 0.28, blue: 0.86, alpha: 1)),
			(NSColor(red: 1.0, green: 0.42, blue: 0.55, alpha: 1), NSColor(red: 0.86, green: 0.22, blue: 0.4, alpha: 1)),
			(NSColor(red: 0.25, green: 0.78, blue: 0.86, alpha: 1), NSColor(red: 0.1, green: 0.52, blue: 0.7, alpha: 1)),
			(NSColor(red: 0.55, green: 0.6, blue: 0.68, alpha: 1), NSColor(red: 0.36, green: 0.4, blue: 0.48, alpha: 1)),
		]
		let (top, bottom) = palette[Int(key.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value } % UInt32(palette.count))]
		let side = Self.side
		return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
			let tile = NSBezierPath(roundedRect: rect, xRadius: side * 0.225, yRadius: side * 0.225)
			NSGradient(starting: top, ending: bottom)?.draw(in: tile, angle: -90)
			let letter = login.monogram as NSString
			let font = NSFont.systemFont(ofSize: side * 0.46, weight: .semibold)
			let rounded = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: side * 0.46) } ?? font
			let attributes: [NSAttributedString.Key: Any] = [.font: rounded, .foregroundColor: NSColor.white]
			let size = letter.size(withAttributes: attributes)
			letter.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attributes)
			return true
		}
	}

	/// The app for a site, when it is installed: slack.com is Slack.
	static func installedApp(for login: AutofillLogin) -> NSImage? {
		guard let site = login.sites.first, let url = installedAppURL(named: AutofillLogin.friendlyName(of: site)) else { return nil }
		return NSWorkspace.shared.icon(forFile: url.path)
	}

	nonisolated static func installedAppURL(named name: String) -> URL? {
		guard name.count >= 3 else { return nil }
		for folder in ["/Applications", NSHomeDirectory() + "/Applications"] {
			let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".app")
			if FileManager.default.fileExists(atPath: url.path) { return url }
		}
		return nil
	}
}
