import CoreGraphics
import CoreVideo
import Foundation

// Synthetic checks for the two passive deny cues. No camera, no models: buffers are
// painted by hand (achromatic fills, so the BGRA/RGBA channel order is irrelevant)
// and the face rect is centred, so the top-left Core Graphics origin and Vision's
// lower-left origin agree.

func denyBuffer(width: Int, height: Int, grey: CGFloat) -> CVPixelBuffer {
	var buffer: CVPixelBuffer?
	precondition(
		CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
			== kCVReturnSuccess && buffer != nil, "synthetic buffer must allocate")
	let locked = buffer!
	CVPixelBufferLockBaseAddress(locked, [])
	defer { CVPixelBufferUnlockBaseAddress(locked, []) }
	guard
		let context = CGContext(
			data: CVPixelBufferGetBaseAddress(locked), width: width, height: height,
			bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(locked),
			space: CGColorSpaceCreateDeviceRGB(),
			bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
				| CGBitmapInfo.byteOrder32Little.rawValue)
	else { preconditionFailure("synthetic bitmap must allocate") }
	context.setFillColor(red: grey, green: grey, blue: grey, alpha: 1)
	context.fill(CGRect(x: 0, y: 0, width: width, height: height))
	return locked
}

func denyPaintRect(_ buffer: CVPixelBuffer, _ rect: CGRect, grey: CGFloat) {
	CVPixelBufferLockBaseAddress(buffer, [])
	defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
	guard
		let context = CGContext(
			data: CVPixelBufferGetBaseAddress(buffer),
			width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
			bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
			space: CGColorSpaceCreateDeviceRGB(),
			bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
				| CGBitmapInfo.byteOrder32Little.rawValue)
	else { preconditionFailure("synthetic bitmap must allocate") }
	context.setFillColor(red: grey, green: grey, blue: grey, alpha: 1)
	context.fill(rect)
}

@main
enum CueDenyTests {
	static func main() {
		var checks = 0
		// A large bright rectangle enclosing the face covers the whole face box and
		// fires the bezel cue after 3 cumulative frames.
		var bezel = DeviceBezelGate()
		let spoof = denyBuffer(width: 224, height: 224, grey: 0.5)
		denyPaintRect(spoof, CGRect(x: 20, y: 20, width: 184, height: 184), grey: 1)
		let face = CGRect(x: 70, y: 70, width: 84, height: 84)
		precondition(DeviceBezelGate.measure(crop: spoof, faceRect: face) >= DeviceBezelGate.fireLevel,
			"enclosing rectangle must cover the face box")
		precondition(!bezel.record(frame: spoof, faceRect: face), "first cue frame must not fire")
		precondition(!bezel.record(frame: spoof, faceRect: face), "second cue frame must not fire")
		precondition(bezel.record(frame: spoof, faceRect: face), "bezel cue must fire on the third frame")
		checks += 4
		var replay = ReplayBorderHold()
		let coverage = DeviceBezelGate.replayBorder(crop: spoof, faceRect: face)
		precondition(replay.consume(coverage) == .suspect)
		precondition(replay.consume(coverage) == .suspect)
		precondition(replay.consume(0) == .clear)
		precondition(replay.consume(coverage) == .suspect)
		precondition(replay.consume(coverage) == .suspect)
		precondition(replay.consume(coverage) == .blocked)
		precondition(replay.consume(nil) == .unavailable)
		precondition(replay.consume(coverage) == .suspect)
		checks += 8
		// The outline of the owner's own head: a face-sized rectangle around the face.
		var outlineBezel = DeviceBezelGate()
		let outline = denyBuffer(width: 224, height: 224, grey: 0.5)
		denyPaintRect(outline, CGRect(x: 64, y: 64, width: 96, height: 96), grey: 1)
		for _ in 0..<4 {
			precondition(!outlineBezel.record(frame: outline, faceRect: face), "a head-sized outline must not fire the bezel cue")
		}

		// A door frame or window behind the owner runs off the edge of the view.
		var backgroundBezel = DeviceBezelGate()
		let background = denyBuffer(width: 224, height: 224, grey: 0.5)
		denyPaintRect(background, CGRect(x: 0, y: 30, width: 190, height: 194), grey: 1)
		for _ in 0..<4 {
			precondition(!backgroundBezel.record(frame: background, faceRect: face), "a rectangle running off the view must not fire the bezel cue")
		}

		// A rectangle beside the face (a second person, a door frame) that clips a
		// corner of the face box never counts, however many frames it stays.
		var besideBezel = DeviceBezelGate()
		let beside = denyBuffer(width: 224, height: 224, grey: 0.5)
		denyPaintRect(beside, CGRect(x: 124, y: 10, width: 96, height: 150), grey: 1)
		for _ in 0..<5 {
			precondition(!besideBezel.record(frame: beside, faceRect: face), "a rectangle beside the face must not fire the bezel cue")
		}
		checks += 1
		// A flat mid-grey face fires neither cue.
		var quietBezel = DeviceBezelGate()
		var quietGlare = GlareCue()
		let flat = denyBuffer(width: 224, height: 224, grey: 0.5)
		for _ in 0..<3 {
			precondition(!quietBezel.record(frame: flat, faceRect: face), "flat grey must not count a bezel frame")
			precondition(!quietGlare.record(frame: flat, faceRect: face), "flat grey must not count a glare frame")
			checks += 2
		}
		precondition(!quietBezel.fired && !quietGlare.fired, "flat grey must fire neither cue")
		checks += 1
		// Below 50 px of face the glare cue abstains, however bright the face is.
		var small = GlareCue()
		let bright = denyBuffer(width: 224, height: 224, grey: 1)
		let tinyFace = CGRect(x: 92, y: 92, width: 40, height: 40)
		for _ in 0..<3 {
			precondition(!small.record(frame: bright, faceRect: tinyFace), "sub-50px face must abstain")
			checks += 1
		}
		precondition(!small.fired && small.confidence == 0, "sub-50px face must leave the cue unfired at zero confidence")
		checks += 1
		// A dark face with a small bright reflection (a dim room lit by the laptop
		// screen) never counts a glare frame: below minimumFaceLuma the cue abstains.
		var dim = GlareCue()
		let dark = denyBuffer(width: 224, height: 224, grey: 0.15)
		let dimFace = CGRect(x: 37, y: 37, width: 150, height: 150)
		denyPaintRect(dark, CGRect(x: 100, y: 100, width: 30, height: 30), grey: 1)
		for _ in 0..<5 {
			precondition(!dim.record(frame: dark, faceRect: dimFace), "a dim face with a bright reflection must not count a glare frame")
			checks += 1
		}
		precondition(!dim.fired && dim.confidence == 0, "a dim face must leave the cue unfired at zero confidence")
		checks += 1
		print("PASS: \(checks) deny-cue checks; synthetic inputs only.")
	}
}
