import SwiftUI

/// A drawn map in Apple Maps' style: a slate ground, streets as fine lines, main roads as two
/// parallel lines, the odd block as a dashed outline, and the blue location dot with its halo.
///
/// Drawn rather than fetched. A map picture of where you are is a request to a map server with
/// your location in it, and Places promises your location never leaves this Mac; a drawing
/// also reads at any size, from a row's small square to the page's header. Each place gets its
/// own streets, made from its coordinates, so two places never look the same.
struct PlaceMapArt: View {
	/// What the streets are made from; the same seed always draws the same streets.
	var seed: UInt64
	/// The radius ring's diameter as a share of the width; nil draws none.
	var ring: CGFloat? = nil
	var showsDot = true
	/// Where the dot is, from the centre, as a share of the size.
	var dotOffset: CGSize = .zero
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	/// Apple's location blue.
	static let locationBlue = Color(red: 0.25, green: 0.53, blue: 1.0)

	static func seed(latitude: Double, longitude: Double) -> UInt64 {
		let a = UInt64(bitPattern: Int64((latitude * 10_000).rounded()))
		let b = UInt64(bitPattern: Int64((longitude * 10_000).rounded()))
		return a &* 0x9E37_79B9_7F4A_7C15 ^ b &* 0xC2B2_AE3D_27D4_EB4F
	}

	var body: some View {
		GeometryReader { proxy in
			let size = proxy.size
			let dark = colorScheme == .dark
			ZStack {
				// The ground: Maps' dark slate, lighter at the top; or its pale grey in Light Mode.
				LinearGradient(colors: dark
					? [Color(red: 0.31, green: 0.38, blue: 0.45), Color(red: 0.15, green: 0.24, blue: 0.32)]
					: [Color(red: 0.93, green: 0.94, blue: 0.95), Color(red: 0.87, green: 0.9, blue: 0.92)],
					startPoint: .top, endPoint: .bottom)
				Canvas { context, size in Self.drawStreets(seed: seed, in: size, dark: dark, context: &context) }

				if let ring {
					let diameter = size.width * ring
					Circle().fill(Self.locationBlue.opacity(0.12))
						.overlay(Circle().strokeBorder(Self.locationBlue.opacity(0.55), lineWidth: max(1, size.width / 260)))
						.frame(width: diameter, height: diameter)
				}
				if showsDot {
					let dot = max(8, min(22, size.width * 0.055))
					ZStack {
						// The halo, breathing slowly where there is room for it.
						Circle().fill(Self.locationBlue.opacity(dark ? 0.32 : 0.22))
							.frame(width: dot * 3.4, height: dot * 3.4)
							.phaseAnimator(reduceMotion || size.width < 120 ? [false] : [false, true]) { view, wide in
								view.scaleEffect(wide ? 1.12 : 0.94)
							} animation: { _ in .easeInOut(duration: 1.6) }
						// The dot: blue in a thick white ring, as Maps draws where you are.
						Circle().fill(.white)
							.frame(width: dot, height: dot)
							.shadow(color: .black.opacity(0.25), radius: dot * 0.15, y: dot * 0.06)
						Circle().fill(Self.locationBlue)
							.frame(width: dot * 0.64, height: dot * 0.64)
					}
					.offset(x: dotOffset.width * size.width, y: dotOffset.height * size.height)
				}
			}
			.frame(width: size.width, height: size.height)
		}
		.accessibilityHidden(true)
	}

	/// Avenues one way and streets across them at nearly a right angle, each a little off true;
	/// some streets stop at an avenue, as real ones do. Two main roads as parallel lines, one of
	/// them on a diagonal, and a few blocks drawn as dashed outlines.
	private static func drawStreets(seed: UInt64, in size: CGSize, dark: Bool, context: inout GraphicsContext) {
		var random = SplitMix(seed: seed)
		let scale = max(0.4, min(1.4, size.width / 360))
		let line = dark ? Color.white : Color(red: 0.55, green: 0.6, blue: 0.66)
		let ground = dark ? Color(red: 0.22, green: 0.3, blue: 0.38) : Color.white
		let span = max(size.width, size.height) * 1.5
		context.translateBy(x: size.width / 2, y: size.height / 2)
		context.rotate(by: .radians(random.next(in: -0.5...0.5)))

		var avenues: [CGFloat] = []
		var x = -span / 2 + random.next(in: 0...40) * scale
		while x < span / 2 { avenues.append(x); x += random.next(in: 46...92) * scale }
		var streets: [CGFloat] = []
		var y = -span / 2 + random.next(in: 0...40) * scale
		while y < span / 2 { streets.append(y); y += random.next(in: 34...70) * scale }
		let tilt = random.next(in: -0.06...0.06)

		// Blocks: dashed outlines in a few of the spaces between streets.
		for i in 0..<max(0, avenues.count - 1) {
			for j in 0..<max(0, streets.count - 1) where random.next(in: 0...1) < 0.09 {
				let cell = CGRect(x: avenues[i], y: streets[j], width: avenues[i + 1] - avenues[i], height: streets[j + 1] - streets[j])
				let block = cell.insetBy(dx: cell.width * 0.16, dy: cell.height * 0.16)
				guard block.width > 8 * scale, block.height > 8 * scale else { continue }
				context.stroke(Path(roundedRect: block, cornerRadius: 6 * scale), with: .color(line.opacity(dark ? 0.28 : 0.5)),
					style: StrokeStyle(lineWidth: max(0.7, 1.2 * scale), dash: [4 * scale, 4 * scale]))
			}
		}

		// Streets: fine lines, some of them only running between two avenues.
		let fine = StrokeStyle(lineWidth: max(0.6, 1.1 * scale), lineCap: .round)
		for a in avenues {
			var path = Path()
			path.move(to: CGPoint(x: a - span * tilt, y: -span / 2))
			path.addLine(to: CGPoint(x: a + span * tilt, y: span / 2))
			context.stroke(path, with: .color(line.opacity(dark ? 0.3 : 0.55)), style: fine)
		}
		for s in streets {
			var i = 0
			while i < avenues.count - 1 {
				let length = Int(random.next(in: 1...4.99))
				let end = min(avenues.count - 1, i + length)
				if random.next(in: 0...1) > 0.18 {
					var path = Path()
					path.move(to: CGPoint(x: avenues[i], y: s + (avenues[i]) * tilt * 0.4))
					path.addLine(to: CGPoint(x: avenues[end], y: s + (avenues[end]) * tilt * 0.4))
					context.stroke(path, with: .color(line.opacity(dark ? 0.3 : 0.55)), style: fine)
				}
				i = end
			}
		}

		// Main roads: two parallel lines with the ground between them.
		func road(_ path: Path, width: CGFloat) {
			context.stroke(path, with: .color(line.opacity(dark ? 0.42 : 0.7)), style: StrokeStyle(lineWidth: width + 2.2 * scale, lineCap: .butt))
			context.stroke(path, with: .color(ground.opacity(dark ? 0.95 : 1)), style: StrokeStyle(lineWidth: width, lineCap: .butt))
		}
		if avenues.count > 2 {
			let a = avenues[avenues.count / 2]
			var path = Path()
			path.move(to: CGPoint(x: a - span * tilt, y: -span / 2))
			path.addLine(to: CGPoint(x: a + span * tilt, y: span / 2))
			road(path, width: 6 * scale)
		}
		var diagonal = Path()
		let lean = random.next(in: 0.35...0.8) * (random.next(in: 0...1) < 0.5 ? -1 : 1)
		let offset = random.next(in: -0.2...0.2) * span
		diagonal.move(to: CGPoint(x: -span / 2, y: offset - span / 2 * lean))
		diagonal.addLine(to: CGPoint(x: span / 2, y: offset + span / 2 * lean))
		road(diagonal, width: 7 * scale)
	}
}

/// A small, steady random-number source, so a place's streets are the same every time.
private struct SplitMix {
	var state: UInt64
	init(seed: UInt64) { state = seed == 0 ? 0x1234_5678 : seed }
	mutating func next() -> UInt64 {
		state &+= 0x9E37_79B9_7F4A_7C15
		var z = state
		z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
		z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
		return z ^ (z >> 31)
	}
	mutating func next(in range: ClosedRange<CGFloat>) -> CGFloat {
		range.lowerBound + (range.upperBound - range.lowerBound) * CGFloat(Double(next() >> 11) / Double(1 << 53))
	}
}
