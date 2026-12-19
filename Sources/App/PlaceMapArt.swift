import SwiftUI

/// A drawn map: streets, a few blocks, the spot and how far around it counts, in Gaze's colour.
///
/// Drawn rather than fetched. A map picture of where you are is a request to a map server with
/// your location in it, and Places promises your location never leaves this Mac; a drawing
/// also reads at any size, from a sidebar-row square to the hero. Each place gets its own
/// streets, made from its coordinates, so two places never look the same.
struct PlaceMapArt: View {
	/// What the streets are made from; the same seed always draws the same streets.
	var seed: UInt64
	/// The radius ring's diameter as a share of the width; nil draws none.
	var ring: CGFloat? = nil
	var showsDot = true
	/// Where the dot is, from the centre, as a share of the size.
	var dotOffset: CGSize = .zero
	var dotColour: Color = .accentColor
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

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
				// The ground: Gaze's colour, deep, lighter at the top like glass lit from above.
				Color(white: dark ? 0.07 : 0.9)
				LinearGradient(colors: [Color.accentColor.opacity(dark ? 0.42 : 0.3), Color.accentColor.opacity(dark ? 0.14 : 0.1)],
					startPoint: .top, endPoint: .bottom)
				Canvas { context, size in Self.drawStreets(seed: seed, in: size, ink: dark ? .white : .black, context: &context) }
				// A soft fall-off at the edges, so the streets fade rather than stop.
				RadialGradient(colors: [.clear, .black.opacity(dark ? 0.35 : 0.12)], center: .center,
					startRadius: min(size.width, size.height) * 0.3, endRadius: max(size.width, size.height) * 0.75)

				if let ring {
					let diameter = size.width * ring
					Circle().fill(Color.accentColor.opacity(0.16))
						.overlay(Circle().strokeBorder(Color.accentColor.opacity(0.75), lineWidth: max(1, size.width / 220)))
						.frame(width: diameter, height: diameter)
				}
				if showsDot {
					let dot = max(7, min(18, size.width * 0.05))
					ZStack {
						// The halo, and a ring that keeps leaving it, as a location dot breathes.
						Circle().fill(dotColour.opacity(0.22)).frame(width: dot * 4.2, height: dot * 4.2)
						if !reduceMotion, size.width > 120 {
							Circle().strokeBorder(dotColour.opacity(0.5), lineWidth: 1.5)
								.frame(width: dot * 4.2, height: dot * 4.2)
								.phaseAnimator([false, true]) { view, out in
									view.scaleEffect(out ? 1.6 : 0.6).opacity(out ? 0 : 0.9)
								} animation: { out in out ? .easeOut(duration: 1.8) : .linear(duration: 0.01) }
						}
						Circle().fill(dotColour)
							.overlay(Circle().strokeBorder(.white, lineWidth: max(1.5, dot * 0.2)))
							.frame(width: dot, height: dot)
							.shadow(color: .black.opacity(0.3), radius: 3, y: 1)
					}
					.offset(x: dotOffset.width * size.width, y: dotOffset.height * size.height)
				}
			}
			.frame(width: size.width, height: size.height)
		}
		.accessibilityHidden(true)
	}

	/// Streets on a slightly turned grid, a few of them avenues, one road curving across, and
	/// the odd block drawn as a dashed outline.
	private static func drawStreets(seed: UInt64, in size: CGSize, ink: Color, context: inout GraphicsContext) {
		var random = SplitMix(seed: seed)
		let scale = max(0.35, min(1.3, size.width / 320))
		let span = max(size.width, size.height) * 1.6
		let centre = CGPoint(x: size.width / 2, y: size.height / 2)
		context.translateBy(x: centre.x, y: centre.y)
		context.rotate(by: .radians(random.next(in: -0.45...0.45)))

		var columns: [CGFloat] = []
		var x = -span / 2
		while x < span / 2 { columns.append(x); x += random.next(in: 30...58) * scale }
		var rows: [CGFloat] = []
		var y = -span / 2
		while y < span / 2 { rows.append(y); y += random.next(in: 30...58) * scale }

		// Blocks first, under the streets.
		for (i, left) in columns.dropLast().enumerated() {
			for (j, top) in rows.dropLast().enumerated() where random.next(in: 0...1) < 0.1 {
				let block = CGRect(x: left, y: top, width: columns[i + 1] - left, height: rows[j + 1] - top).insetBy(dx: 5 * scale, dy: 5 * scale)
				guard block.width > 6, block.height > 6 else { continue }
				context.stroke(Path(roundedRect: block, cornerRadius: 4 * scale),
					with: .color(ink.opacity(0.16)), style: StrokeStyle(lineWidth: max(0.6, 1.1 * scale), dash: [3 * scale, 3.5 * scale]))
			}
		}
		for (index, column) in columns.enumerated() {
			let avenue = index % 4 == 1
			var line = Path(); line.move(to: CGPoint(x: column, y: -span / 2)); line.addLine(to: CGPoint(x: column, y: span / 2))
			context.stroke(line, with: .color(ink.opacity(avenue ? 0.2 : 0.1)), lineWidth: (avenue ? 2.6 : 1) * scale)
		}
		for (index, row) in rows.enumerated() {
			let avenue = index % 3 == 2
			var line = Path(); line.move(to: CGPoint(x: -span / 2, y: row)); line.addLine(to: CGPoint(x: span / 2, y: row))
			context.stroke(line, with: .color(ink.opacity(avenue ? 0.2 : 0.1)), lineWidth: (avenue ? 2.6 : 1) * scale)
		}
		// One road that ignores the grid.
		var road = Path()
		let bend = random.next(in: -0.35...0.35) * span
		road.move(to: CGPoint(x: -span / 2, y: random.next(in: -0.3...0.3) * span))
		road.addQuadCurve(to: CGPoint(x: span / 2, y: random.next(in: -0.3...0.3) * span), control: CGPoint(x: 0, y: bend))
		context.stroke(road, with: .color(ink.opacity(0.22)), style: StrokeStyle(lineWidth: 5 * scale, lineCap: .round))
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
