import AppKit
import SceneKit
import SwiftUI

/// The locked apps as a turning ring of thick icon tiles, standing like the pages of a
/// rolodex round an upright axis: edge on at the front, facing you at the sides, each one
/// turning as it comes round. Drawn by SceneKit, so the tiles have real edges and light.
///
/// With few apps the ring repeats them, so it reads as a ring rather than a gap. Off, it
/// slows to a stop and goes grey, as the apps it guards now open without asking.
struct AppLockRing: NSViewRepresentable {
	/// The locked apps' icons, in order. Empty draws nothing.
	let icons: [NSImage]
	var turning = true
	/// Seconds per turn.
	var period: Double = 36

	func makeNSView(context: Context) -> SCNView {
		let view = SCNView(frame: .zero)
		view.backgroundColor = .clear
		view.antialiasingMode = .multisampling4X
		view.allowsCameraControl = false
		view.isPlaying = true
		view.preferredFramesPerSecond = 60
		view.scene = context.coordinator.scene
		view.pointOfView = context.coordinator.camera
		return view
	}

	func updateNSView(_ view: SCNView, context: Context) {
		context.coordinator.update(icons: icons, turning: turning, period: period)
	}

	func makeCoordinator() -> Coordinator { Coordinator() }

	final class Coordinator: NSObject {
		let scene = SCNScene()
		let camera = SCNNode()
		private let ring = SCNNode()
		private var built: [NSImage] = []
		private var period: Double?
		private var turning: Bool?

		/// How many tiles stand in the ring, whatever the number of apps.
		private static let count = 28
		private static let radius: CGFloat = 1.17

		override init() {
			super.init()
			scene.background.contents = NSColor.clear
			let lens = SCNCamera()
			// Long lens keeps the sides nearly as tall as the nearest tiles.
			lens.fieldOfView = 6.2
			lens.zNear = 13
			// Clip behind the axis, allowing room for the last tile's bevel.
			lens.zFar = 16.16
			camera.camera = lens
			camera.position = SCNVector3(0, 0, 16)
			scene.rootNode.addChildNode(camera)

			scene.rootNode.addChildNode(ring)
		}

		@MainActor func update(icons: [NSImage], turning: Bool, period: Double) {
			let changed = !icons.elementsEqual(built, by: { $0 === $1 })
			guard changed || self.turning != turning || self.period != period else { return }
			if changed {
				built = icons
				rebuild(icons)
			}
			if self.turning != turning || self.period != period {
				self.turning = turning
				self.period = period
				move()
			}
			SCNTransaction.begin()
			SCNTransaction.animationDuration = changed ? 0 : 0.6
			for material in materials {
				material.multiply.contents = turning ? NSColor.white : NSColor(white: 0.62, alpha: 1)
			}
			ring.opacity = turning ? 1 : 0.85
			SCNTransaction.commit()
		}

		private var materials: [SCNMaterial] = []

		/// A few apps stand once each in a row facing front; enough to go round make the ring. A
		/// ring's cards stand edge-on at the front, so one app alone was a sliver.
		private static let fanLimit = 4
		private var isFan: Bool { !icons.isEmpty && icons.count <= Self.fanLimit }

		/// The ring turns; a fan sways a little either way, so every app stays in view.
		@MainActor private func move() {
			ring.removeAction(forKey: "turn")
			let duration = (period ?? 36) > 0 && (period ?? 36).isFinite ? (period ?? 36) : 36
			let pace = turning == false ? duration * 6 : duration
			if isFan {
				ring.eulerAngles = SCNVector3(0, 0, 0)
				let reach: CGFloat = 0.42
				let out = SCNAction.rotateBy(x: 0, y: reach, z: 0, duration: pace / 6)
				out.timingMode = .easeInEaseOut
				let back = SCNAction.rotateBy(x: 0, y: -reach, z: 0, duration: pace / 6)
				back.timingMode = .easeInEaseOut
				let start = SCNAction.rotateBy(x: 0, y: -reach / 2, z: 0, duration: pace / 12)
				start.timingMode = .easeInEaseOut
				ring.runAction(.sequence([start, .repeatForever(.sequence([out, back]))]), forKey: "turn")
			} else {
				ring.runAction(.repeatForever(.rotateBy(x: 0, y: -.pi * 2, z: 0, duration: pace)), forKey: "turn")
			}
		}

		/// Builds the tiles not yet built away from the main thread, then lays the ring out: built
		/// in a row as the page opened, they held the page up.
		@MainActor private func rebuild(_ icons: [NSImage]) {
			let missing = icons.filter { Self.tiles[ObjectIdentifier($0)]?.icon !== $0 }
			guard !missing.isEmpty else { layOut(icons); return }
			ring.opacity = 0
			nonisolated(unsafe) let pending = missing
			Task.detached(priority: .userInitiated) { [weak self] in
				nonisolated(unsafe) let built = pending.map { ($0, Self.tile($0)) }
				await MainActor.run {
					for (icon, geometry) in built { Self.tiles[ObjectIdentifier(icon)] = (icon, geometry) }
					guard let self, self.built.elementsEqual(icons, by: { $0 === $1 }) else { return }
					self.layOut(icons)
					SCNTransaction.begin()
					SCNTransaction.animationDuration = 0.35
					self.ring.opacity = self.turning == false ? 0.85 : 1
					SCNTransaction.commit()
				}
			}
		}

		@MainActor private func layOut(_ icons: [NSImage]) {
			ring.childNodes.forEach { $0.removeFromParentNode() }
			materials.removeAll()
			guard !icons.isEmpty else { return }
			// The same tiles at the same spacing however many apps there are: ninety crammed in
			// as thin stripes. More apps than tiles take turns, a tile changing while it is
			// hidden round the back.
			// One app shown twenty-eight times read as a bug: a few apps stand once each, side by
			// side at the ring's own spacing, facing front.
			self.icons = icons
			let count = isFan ? icons.count : Self.count
			nextIcon = count % icons.count
			ring.removeAction(forKey: "cycle")
			if icons.count > count {
				let step = (period ?? 36) / Double(count)
				ring.runAction(.repeatForever(.sequence([.wait(duration: step), .run { [weak self] _ in
					DispatchQueue.main.async { self?.cycleBackTile() }
				}])), forKey: "cycle")
			}
			var tiles = [ObjectIdentifier: SCNGeometry]()
			for index in 0..<count {
				let icon = icons[index % icons.count]
				let id = ObjectIdentifier(icon)
				if tiles[id] == nil {
					let geometry = Self.cachedTile(icon)
					tiles[id] = geometry
					materials.append(contentsOf: geometry.materials)
				}
				let tile = SCNNode(geometry: tiles[id])
				if isFan {
					// Face-on, side by side with a tile's gap between, centred on the turning axis.
					tile.position = SCNVector3((CGFloat(index) - CGFloat(count - 1) / 2) * 1.22, 0, 0.45)
					tile.eulerAngles = SCNVector3(0, 0, 0)
				} else {
					let angle = (CGFloat(index) + 0.5) / CGFloat(count) * .pi * 2
					tile.position = SCNVector3(Self.radius * sin(angle), 0, Self.radius * cos(angle))
					tile.eulerAngles = SCNVector3(0, angle + .pi / 2, 0)
				}
				ring.addChildNode(tile)
			}
			move()
		}

		private var icons: [NSImage] = []
		private var nextIcon = 0

		/// Gives the tile furthest round the back, out of sight, the next app's face.
		@MainActor private func cycleBackTile() {
			guard icons.count > Self.count,
				let back = ring.childNodes.min(by: { $0.presentation.worldPosition.z < $1.presentation.worldPosition.z })
			else { return }
			let geometry = Self.cachedTile(icons[nextIcon % icons.count])
			nextIcon += 1
			for material in geometry.materials where !materials.contains(material) {
				material.multiply.contents = turning == false ? NSColor(white: 0.62, alpha: 1) : NSColor.white
				materials.append(material)
			}
			back.geometry = geometry
		}

		/// Tiles already built, one per app icon, kept while the app runs: the ring is mounted
		/// again on every visit to the page, and building them is the costly part.
		@MainActor private static var tiles: [ObjectIdentifier: (icon: NSImage, geometry: SCNGeometry)] = [:]

		@MainActor private static func cachedTile(_ icon: NSImage) -> SCNGeometry {
			if let kept = tiles[ObjectIdentifier(icon)], kept.icon === icon { return kept.geometry }
			let geometry = tile(icon)
			tiles[ObjectIdentifier(icon)] = (icon, geometry)
			return geometry
		}

		/// A tile in the icon's own shape and size: its continuous-cornered square, the icon's art
		/// filling the face edge to edge, and a fully rounded rim in the colour of the icon's edge,
		/// as if the icon itself had been pushed out a little.
		private static func tile(_ icon: NSImage) -> SCNGeometry {
			let side: CGFloat = 1
			let rect = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
			let path = NSBezierPath(cgPath: RoundedRectangle(cornerRadius: side * 0.225, style: .continuous).path(in: rect).cgPath)
			path.flatness = 0.002
			// Thin, as a real icon pushed out would be: at 13% of its width it read as a block.
			let depth: CGFloat = 0.07
			let shape = SCNShape(path: path, extrusionDepth: depth)
			// A rounded rim rather than a cut bevel. Kept narrow: a full half-round folded in on
			// itself at the corners and framed the art with a band of rim.
			shape.chamferRadius = 0.012
			let art = filled(icon)
			let rim = edgeColour(icon)
			func face(mirrored: Bool) -> SCNMaterial {
				let material = SCNMaterial()
				material.diffuse.contents = art
				material.diffuse.mipFilter = .linear
				material.diffuse.maxAnisotropy = 8
				material.lightingModel = .constant
				material.shaderModifiers = [.surface: studio]
				if mirrored {
					// Seen from behind, so the icon reads the right way round on the far side too.
					material.diffuse.contentsTransform = SCNMatrix4Translate(SCNMatrix4MakeScale(-1, 1, 1), 1, 0, 0)
				}
				return material
			}
			let edge = SCNMaterial()
			edge.diffuse.contents = rim
			edge.lightingModel = .constant
			edge.shaderModifiers = [.surface: studio]
			// front, back, sides, front chamfer, back chamfer
			shape.materials = [face(mirrored: false), face(mirrored: true), edge, edge, edge]
			return shape
		}

		/// The icon's art at full resolution, its rounded square filling the whole face: app
		/// icons sit inside a margin of their own (about a tenth each side).
		private static func filled(_ icon: NSImage) -> NSImage {
			// Tiles stand under 100 points tall, so 512 is still sharp on a Retina screen.
			let side = 512
			var proposed = CGRect(x: 0, y: 0, width: side, height: side)
			guard let cg = icon.cgImage(forProposedRect: &proposed, context: nil, hints: nil),
				let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
					space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
			else { return icon }
			context.interpolationQuality = .high
			context.setFillColor(edgeColour(icon).cgColor)
			context.fill(CGRect(x: 0, y: 0, width: side, height: side))
			// The art's own rounded square, measured from its pixels, stretched to the face's
			// edges: an assumed margin left a band of rim round some icons, so the tile looked
			// wider than the icon it was.
			let body = opaqueBounds(of: cg)
			let scaleX = CGFloat(cg.width) / max(1, body.width), scaleY = CGFloat(cg.height) / max(1, body.height)
			let drawW = CGFloat(side) * scaleX, drawH = CGFloat(side) * scaleY
			let x = -body.minX / CGFloat(cg.width) * drawW
			// Core Graphics counts up from the bottom; the measure counts down from the top.
			let y = -(CGFloat(cg.height) - body.maxY) / CGFloat(cg.height) * drawH
			context.draw(cg, in: CGRect(x: x, y: y, width: drawW, height: drawH))
			guard let image = context.makeImage() else { return icon }
			return NSImage(cgImage: image, size: NSSize(width: side, height: side))
		}

		/// Where an icon's art actually is: the box round its solid pixels, top-down, in its own
		/// pixels. Falls back to the usual margin, about a tenth each side.
		private static func opaqueBounds(of image: CGImage) -> CGRect {
			let side = 256
			let fallback = CGRect(x: CGFloat(image.width) * 0.1, y: CGFloat(image.height) * 0.1,
				width: CGFloat(image.width) * 0.8, height: CGFloat(image.height) * 0.8)
			var alpha = [UInt8](repeating: 0, count: side * side)
			let found = alpha.withUnsafeMutableBytes { buffer -> CGRect? in
				guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
					bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
				else { return nil }
				context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
				let bytes = buffer.bindMemory(to: UInt8.self)
				var minX = side, minY = side, maxX = -1, maxY = -1
				for row in 0..<side {
					for column in 0..<side where bytes[row * side + column] > 160 {
						minX = min(minX, column); maxX = max(maxX, column)
						minY = min(minY, row); maxY = max(maxY, row)
					}
				}
				guard maxX > minX, maxY > minY else { return nil }
				// Rows come out top-down in this buffer.
				let unit = CGFloat(image.width) / CGFloat(side)
				return CGRect(x: CGFloat(minX) * unit, y: CGFloat(minY) * unit,
					width: CGFloat(maxX - minX + 1) * unit, height: CGFloat(maxY - minY + 1) * unit)
			}
			guard let found, found.width > CGFloat(image.width) * 0.5 else { return fallback }
			return found
		}

		// Broad overhead strip reflected by the bevel, with a soft fill on both faces.
		private static let studio = """
		#pragma body
		float3 n = normalize(_surface.normal);
		float strip = max(0.0, dot(n, normalize(float3(-0.18, 0.65, 0.74))));
		strip *= strip;
		strip *= strip;
		_surface.diffuse.rgb *= 0.98 + 0.11 * n.y;
		_surface.diffuse.rgb += 0.19 * strip * strip;
		"""

		/// The colour along the icon's own outer edge, just inside its rounded square: what the
		/// icon would be if it were pushed out into a tile. Messages' green, Photos' white,
		/// rather than the average of everything on its face.
		private static func edgeColour(_ icon: NSImage) -> NSColor {
			let side = 64
			guard let pixels = pixels(of: icon, side: side) else { return .gray }
			var r = 0.0, g = 0.0, b = 0.0, n = 0.0
			let inset = Int(Double(side) * 0.15)
			for i in stride(from: inset + 4, to: side - inset - 4, by: 2) {
				for (x, y) in [(i, inset), (i, side - 1 - inset), (inset, i), (side - 1 - inset, i)] {
					let o = (y * side + x) * 4
					let a = Double(pixels[o + 3])
					guard a > 200 else { continue }
					r += Double(pixels[o]) / a; g += Double(pixels[o + 1]) / a; b += Double(pixels[o + 2]) / a; n += 1
				}
			}
			guard n > 0 else { return averageColour(icon) }
			return NSColor(srgbRed: r / n, green: g / n, blue: b / n, alpha: 1)
		}

		private static func averageColour(_ icon: NSImage) -> NSColor {
			guard let pixel = pixels(of: icon, side: 1) else { return .gray }
			let alpha = max(1, CGFloat(pixel[3]))
			return NSColor(srgbRed: CGFloat(pixel[0]) / alpha, green: CGFloat(pixel[1]) / alpha,
				blue: CGFloat(pixel[2]) / alpha, alpha: 1)
		}

		/// The icon drawn into a square of RGBA bytes, the buffer alive for the whole drawing.
		private static func pixels(of icon: NSImage, side: Int) -> [UInt8]? {
			guard let cg = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
			var pixels = [UInt8](repeating: 0, count: side * side * 4)
			let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
				guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
					bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
					bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
				context.interpolationQuality = .medium
				context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
				return true
			}
			return drawn ? pixels : nil
		}
	}
}
