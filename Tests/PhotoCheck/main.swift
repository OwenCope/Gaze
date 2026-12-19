import CoreGraphics
import Foundation

let W = 192, H = 108

func noise(_ seed: Int) -> [UInt8] {
	var g = UInt64(seed) &* 6364136223846793005 &+ 1442695040888963407
	return (0..<(W * H)).map { _ in g = g &* 6364136223846793005 &+ 1442695040888963407; return UInt8(60 + (g >> 33) % 140) }
}
// A textured "world" bigger than the frame, so shifting reveals texture rather than edges.
func blocky(_ base: [UInt8]) -> [UInt8] {
	var out = base
	for y in 0..<H { for x in 0..<W { out[y * W + x] = base[(y / 3) * W + x / 3] } }
	return out
}
let wall = blocky(noise(7))
let faceTex = blocky(noise(99))
let face = CGRect(x: 80, y: 30, width: 32, height: 32)

func frame(background: [UInt8], bgShift: (Int, Int), faceShift: (Int, Int), brighten: Int = 0, flat: Bool = false) -> [UInt8] {
	var out = [UInt8](repeating: 200, count: W * H)
	for y in 0..<H { for x in 0..<W {
		if !flat {
			let sx = min(W - 1, max(0, x - bgShift.0)), sy = min(H - 1, max(0, y - bgShift.1))
			out[y * W + x] = background[sy * W + sx]
		}
		// Face and body: a person-shaped block.
		let fx = x - faceShift.0, fy = y - faceShift.1
		if fx >= Int(face.minX), fx < Int(face.maxX), fy >= Int(face.minY), fy < H { out[y * W + x] = faceTex[fy * W + fx] }
		out[y * W + x] = UInt8(min(255, Int(out[y * W + x]) + brighten))
	} }
	return out
}
func mask(shift: (Int, Int) = (0, 0)) -> [Bool] {
	var m = [Bool](repeating: false, count: W * H)
	for y in 0..<H { for x in 0..<W {
		let fx = x - shift.0, fy = y - shift.1
		m[y * W + x] = fx >= Int(face.minX) - 2 && fx < Int(face.maxX) + 2 && fy >= Int(face.minY) - 4
	} }
	return m
}
func snap(_ luma: [UInt8], _ person: [Bool]?) -> BackgroundMotionCheck.Snapshot {
	.init(width: W, height: H, luma: luma, person: person, face: face)
}
var failures = 0
func expect(_ name: String, _ v: BackgroundMotionCheck.Verdict, _ ok: (BackgroundMotionCheck.Verdict) -> Bool) {
	print(ok(v) ? "PASS" : "FAIL", name, v); if !ok(v) { failures += 1 }
}
let t0 = Date()
let realBefore = snap(frame(background: wall, bgShift: (0, 0), faceShift: (0, 0)), mask())
expect("real turn: face moves, wall stays", BackgroundMotionCheck.compare(realBefore,
	snap(frame(background: wall, bgShift: (0, 0), faceShift: (5, 0)), nil))) { $0 == .live }
expect("tilted picture: background moves with the face", BackgroundMotionCheck.compare(realBefore,
	snap(frame(background: wall, bgShift: (5, 0), faceShift: (5, 0)), nil))) { if case .picture = $0 { return true }; return false }
expect("nodded picture", BackgroundMotionCheck.compare(realBefore,
	snap(frame(background: wall, bgShift: (0, 4), faceShift: (0, 4)), nil))) { if case .picture = $0 { return true }; return false }
let flatBefore = snap(frame(background: wall, bgShift: (0, 0), faceShift: (0, 0), flat: true), mask())
expect("plain white wall: can't tell, never refuses", BackgroundMotionCheck.compare(flatBefore,
	snap(frame(background: wall, bgShift: (0, 0), faceShift: (5, 0), flat: true), nil))) { if case .unknown = $0 { return true }; return false }
expect("face didn't move: can't tell", BackgroundMotionCheck.compare(realBefore,
	snap(frame(background: wall, bgShift: (0, 0), faceShift: (0, 0)), nil))) { if case .unknown = $0 { return true }; return false }
expect("real turn while exposure changes", BackgroundMotionCheck.compare(realBefore,
	snap(frame(background: wall, bgShift: (0, 0), faceShift: (5, 0), brighten: 25), nil))) { $0 == .live }
print(String(format: "6 comparisons in %.0f ms", Date().timeIntervalSince(t0) * 1000))
exit(failures == 0 ? 0 : 1)
