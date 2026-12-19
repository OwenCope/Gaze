import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// The photo check, done by the movement itself.
///
/// When a real head turns or nods, the face moves and the wall beside it stays where it is.
/// A printed photo, or a phone, tilted or moved to fake that movement can't do it: the
/// background in the picture is part of the same flat sheet as the face, so it moves with it.
/// This compares a frame from when the movement was asked for with one at the height of the
/// movement, and looks at the background just beside and above the head.
///
/// It only ever refuses on evidence. A plain wall with nothing to follow, a face that barely
/// moved, or a frame it can't read all come back as `unknown`, and the scan carries on: the
/// classifier this replaced turned the owner away against a white wall within a few frames,
/// every time.
///
/// Deliberately free of `FaceSample`, so the regression suite can drive it with synthetic frames.
enum BackgroundMotionCheck {

	enum Verdict: Equatable, Sendable {
		/// The face moved and the background beside it stayed.
		case live
		/// The background beside the head moved with the face, as a picture's does.
		case picture(ratio: Float)
		/// Not enough to go on; never a reason to refuse.
		case unknown(String)
	}

	/// One frame, small and grey, with where the face was and which pixels are a person.
	struct Snapshot: Sendable {
		let width: Int
		let height: Int
		/// Brightness, rows from the top.
		let luma: [UInt8]
		/// Where a person is, the same size; nil when segmentation wasn't available.
		let person: [Bool]?
		/// The face box in pixels of this snapshot, rows from the top.
		let face: CGRect
	}

	/// Frames are looked at this wide: enough detail to follow a wall's texture, few enough
	/// pixels to compare in a few milliseconds.
	static let analysisWidth = 192
	/// Background patches, and how far one may have moved between the two frames.
	static let patch = 8
	static let searchRadius = 12
	/// Below this much texture a patch can't say where it went.
	static let minimumTexture: Float = 6
	/// Fewer textured background patches than this and the check doesn't decide.
	static let minimumPatches = 10
	/// The face must have moved at least this far, in analysis pixels, to judge the background.
	static let minimumFaceMotion: Float = 2
	/// Background that moves at least this share of the face's movement moved with it. A real
	/// wall stays near zero; a tilted photo's background moves about as far as the face.
	static let pictureRatio: Float = 0.5
	/// ...and at least this far, so a pixel of jitter on a short movement isn't called a picture.
	static let minimumBackgroundMotion: Float = 1.5

	// MARK: - Taking a snapshot

	/// A small grey copy of a BGRA frame. `face` is Vision's normalised box, origin bottom left.
	static func snapshot(of buffer: CVPixelBuffer, face: CGRect, segmentsPerson: Bool = true) -> Snapshot? {
		guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA else { return nil }
		let sourceWidth = CVPixelBufferGetWidth(buffer), sourceHeight = CVPixelBufferGetHeight(buffer)
		guard sourceWidth > 0, sourceHeight > 0 else { return nil }
		let width = min(analysisWidth, sourceWidth)
		let height = max(1, Int((Double(sourceHeight) * Double(width) / Double(sourceWidth)).rounded()))
		var luma = [UInt8](repeating: 0, count: width * height)
		CVPixelBufferLockBaseAddress(buffer, .readOnly)
		defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
		guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
		let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
		let pixels = base.assumingMemoryBound(to: UInt8.self)
		let stepX = Double(sourceWidth) / Double(width), stepY = Double(sourceHeight) / Double(height)
		for y in 0..<height {
			let sy = min(sourceHeight - 1, Int((Double(y) + 0.5) * stepY))
			let row = pixels + sy * rowBytes
			for x in 0..<width {
				let sx = min(sourceWidth - 1, Int((Double(x) + 0.5) * stepX))
				let p = row + sx * 4
				// BGRA to brightness.
				let value = (29 * Int(p[0]) + 150 * Int(p[1]) + 77 * Int(p[2])) >> 8
				luma[y * width + x] = UInt8(min(255, value))
			}
		}
		let faceBox = CGRect(x: face.minX * CGFloat(width), y: (1 - face.maxY) * CGFloat(height),
			width: face.width * CGFloat(width), height: face.height * CGFloat(height))
		let person = segmentsPerson ? personMask(of: buffer, width: width, height: height) : nil
		return Snapshot(width: width, height: height, luma: luma, person: person, face: faceBox)
	}

	/// Which pixels are a person, at the snapshot's size. A person in a photo counts too,
	/// which is what lets the photo's own background show up as background.
	private static func personMask(of buffer: CVPixelBuffer, width: Int, height: Int) -> [Bool]? {
		let request = VNGeneratePersonSegmentationRequest()
		request.qualityLevel = .balanced
		request.outputPixelFormat = kCVPixelFormatType_OneComponent8
		let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
		guard (try? handler.perform([request])) != nil,
			let mask = request.results?.first?.pixelBuffer else { return nil }
		CVPixelBufferLockBaseAddress(mask, .readOnly)
		defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
		guard let base = CVPixelBufferGetBaseAddress(mask) else { return nil }
		let maskWidth = CVPixelBufferGetWidth(mask), maskHeight = CVPixelBufferGetHeight(mask)
		let rowBytes = CVPixelBufferGetBytesPerRow(mask)
		let pixels = base.assumingMemoryBound(to: UInt8.self)
		var out = [Bool](repeating: false, count: width * height)
		for y in 0..<height {
			let my = min(maskHeight - 1, y * maskHeight / height)
			for x in 0..<width {
				let mx = min(maskWidth - 1, x * maskWidth / width)
				out[y * width + x] = pixels[my * rowBytes + mx] > 96
			}
		}
		return out
	}

	// MARK: - Comparing

	/// Whether the background beside the head moved with the face between the two frames.
	static func compare(_ before: Snapshot, _ after: Snapshot) -> Verdict {
		guard before.width == after.width, before.height == after.height else { return .unknown("frame size changed") }
		let face = before.face
		guard face.width >= 8, face.height >= 8 else { return .unknown("face too small") }

		// How far the face itself went.
		let faceShifts = shifts(in: face.insetBy(dx: face.width * 0.15, dy: face.height * 0.15),
			before: before, after: after, skipPerson: false)
		guard let faceMotion = median(faceShifts.map(\.length)) else { return .unknown("face has no detail") }
		guard faceMotion >= minimumFaceMotion else { return .unknown("face barely moved") }

		// The background just beside and above the head: wide of the face, up past the hair,
		// down to the chin. Below that is shoulders and body, which move with a nod.
		let ring = CGRect(x: face.minX - face.width * 1.1, y: face.minY - face.height * 0.9,
			width: face.width * 3.2, height: face.height * 1.9)
		// The head itself, generously, in case segmentation misses hair or an ear.
		let head = CGRect(x: face.minX - face.width * 0.35, y: face.minY - face.height * 0.6,
			width: face.width * 1.7, height: face.height * 1.6)
		let backgroundShifts = shifts(in: ring, before: before, after: after, skipPerson: true, excluding: head)
		guard backgroundShifts.count >= minimumPatches,
			let backgroundMotion = median(backgroundShifts.map(\.length))
		else { return .unknown("nothing to follow behind the face") }

		let ratio = backgroundMotion / faceMotion
		if backgroundMotion >= minimumBackgroundMotion, ratio >= pictureRatio {
			return .picture(ratio: ratio)
		}
		return .live
	}

	private struct Shift { let dx: Float; let dy: Float; var length: Float { (dx * dx + dy * dy).squareRoot() } }

	/// Where each textured patch in `area` went, by the best mean-removed match nearby.
	private static func shifts(in area: CGRect, before: Snapshot, after: Snapshot, skipPerson: Bool,
		excluding: CGRect? = nil) -> [Shift] {
		let w = before.width, h = before.height
		let margin = searchRadius + 1
		let x0 = max(margin, Int(area.minX)), x1 = min(w - patch - margin, Int(area.maxX) - patch)
		let y0 = max(margin, Int(area.minY)), y1 = min(h - patch - margin, Int(area.maxY) - patch)
		guard x0 <= x1, y0 <= y1 else { return [] }
		var out: [Shift] = []
		var y = y0
		while y <= y1 {
			var x = x0
			while x <= x1 {
				defer { x += patch }
				let centre = CGPoint(x: x + patch / 2, y: y + patch / 2)
				if let excluding, excluding.contains(centre) { continue }
				if skipPerson, let person = before.person, isPerson(person, x: x, y: y, width: w) { continue }
				guard texture(before.luma, x: x, y: y, width: w) >= minimumTexture else { continue }
				if let shift = bestShift(before: before.luma, after: after.luma, x: x, y: y, width: w) {
					out.append(shift)
				}
			}
			y += patch
		}
		return out
	}

	/// Any person pixel in the patch, or just around it, keeps it out of the background.
	private static func isPerson(_ person: [Bool], x: Int, y: Int, width: Int) -> Bool {
		let height = person.count / width
		for py in stride(from: max(0, y - 2), to: min(height, y + patch + 2), by: 2) {
			for px in stride(from: max(0, x - 2), to: min(width, x + patch + 2), by: 2) where person[py * width + px] {
				return true
			}
		}
		return false
	}

	/// Mean absolute difference from the patch's own mean: how much there is to follow.
	private static func texture(_ luma: [UInt8], x: Int, y: Int, width: Int) -> Float {
		var sum = 0
		for py in y..<(y + patch) { for px in x..<(x + patch) { sum += Int(luma[py * width + px]) } }
		let mean = Float(sum) / Float(patch * patch)
		var spread: Float = 0
		for py in y..<(y + patch) { for px in x..<(x + patch) { spread += abs(Float(luma[py * width + px]) - mean) } }
		return spread / Float(patch * patch)
	}

	/// The offset within the search radius where the patch matches best, brightness changes
	/// aside. Nil when nowhere matches well: a patch that changed rather than moved.
	private static func bestShift(before: [UInt8], after: [UInt8], x: Int, y: Int, width: Int) -> Shift? {
		var reference = [Float](repeating: 0, count: patch * patch)
		var refMean: Float = 0
		for py in 0..<patch { for px in 0..<patch {
			let v = Float(before[(y + py) * width + x + px]); reference[py * patch + px] = v; refMean += v
		} }
		refMean /= Float(patch * patch)
		var best = Float.greatestFiniteMagnitude, bestDX = 0, bestDY = 0
		var atZero = Float.greatestFiniteMagnitude
		for dy in -searchRadius...searchRadius {
			for dx in -searchRadius...searchRadius {
				var mean: Float = 0
				for py in 0..<patch { for px in 0..<patch { mean += Float(after[(y + dy + py) * width + x + dx + px]) } }
				mean /= Float(patch * patch)
				var cost: Float = 0
				for py in 0..<patch { for px in 0..<patch {
					let a = Float(after[(y + dy + py) * width + x + dx + px]) - mean
					cost += abs(a - (reference[py * patch + px] - refMean))
				} }
				if dx == 0 && dy == 0 { atZero = cost }
				// Ties go to the smaller movement, so a flat patch reads as still.
				if cost < best - 0.5 || (abs(cost - best) <= 0.5 && dx * dx + dy * dy < bestDX * bestDX + bestDY * bestDY) {
					best = cost; bestDX = dx; bestDY = dy
				}
			}
		}
		let perPixel = best / Float(patch * patch)
		guard perPixel <= 18 else { return nil }
		// Staying put matching almost as well as moving is staying put.
		if atZero <= best * 1.08 { return Shift(dx: 0, dy: 0) }
		return Shift(dx: Float(bestDX), dy: Float(bestDY))
	}

	private static func median(_ values: [Float]) -> Float? {
		guard !values.isEmpty else { return nil }
		let sorted = values.sorted()
		return sorted[sorted.count / 2]
	}
}
