import CoreImage
import CoreVideo
import Foundation
import Vision

struct FaceSample {
	let boundingBox: CGRect
	let landmarks: VNFaceLandmarks2D
	let pixelBuffer: CVPixelBuffer
}

@main
enum ReplayBorderBenchmark {
	static func main() throws {
		let directory = URL(fileURLWithPath: CommandLine.arguments[1])
		let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
			.filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path }
		let context = CIContext(options: [.cacheIntermediates: false])
		let side = 224
		let bounds = CGRect(x: 0, y: 0, width: side, height: side)
		var portraits = 0
		var portraitHits = 0
		var composites = 0
		var paperHits = 0
		var screenHits = 0
		var durations: [Double] = []
		for file in files {
			try autoreleasepool {
				guard let image = CIImage(contentsOf: file), let original = buffer(for: image.extent) else { return }
				context.render(image, to: original)
				let request = VNDetectFaceLandmarksRequest()
				try VNImageRequestHandler(cvPixelBuffer: original, options: [:]).perform([request])
				guard let observation = request.results?.max(by: { $0.boundingBox.height < $1.boundingBox.height }),
					let landmarks = observation.landmarks else { return }
				let sample = FaceSample(boundingBox: observation.boundingBox, landmarks: landmarks, pixelBuffer: original)
				guard let crop = FaceAligner.contextCrop(sample, side: side),
					let face = FaceAligner.contextFaceRect(sample, side: side) else { return }
				let start = ProcessInfo.processInfo.systemUptime
				guard let measured = DeviceBezelGate.replayBorder(crop: crop, faceRect: face) else { return }
				durations.append((ProcessInfo.processInfo.systemUptime - start) * 1_000)
				portraits += 1
				if measured >= DeviceBezelGate.fireLevel { portraitHits += 1 }
				let imageRect = face.insetBy(dx: -face.width * 0.20, dy: -face.height * 0.27).integral
				let borderRect = imageRect.insetBy(dx: -6, dy: -7)
				guard bounds.insetBy(dx: 10, dy: 10).contains(borderRect), let output = buffer(for: bounds) else { return }
				composites += 1
				let inset = CIImage(cvPixelBuffer: crop).cropped(to: imageRect)
				for screen in [false, true] {
					let outer = grey(screen ? 0.53 : 0.28).cropped(to: bounds)
					let border = grey(screen ? 0.02 : 0.96).cropped(to: borderRect)
					context.render(inset.composited(over: border).composited(over: outer), to: output)
					if (DeviceBezelGate.replayBorder(crop: output, faceRect: face) ?? 0) >= DeviceBezelGate.fireLevel {
						if screen { screenHits += 1 } else { paperHits += 1 }
					}
				}
			}
		}
		let timings = durations.sorted()
		guard !timings.isEmpty, composites > 0 else { throw CocoaError(.fileReadUnknown) }
		print("Ordinary portraits flagged: \(portraitHits)/\(portraits) evaluable (\(files.count) source files)")
		print("Synthetic paper borders detected: \(paperHits)/\(composites)")
		print("Synthetic screen borders detected: \(screenHits)/\(composites)")
		print(String(format: "Rectangle inference: p50 %.2f ms, p95 %.2f ms", timings[timings.count / 2], timings[Int(Double(timings.count - 1) * 0.95)]))
	}

	private static func grey(_ level: CGFloat) -> CIImage {
		CIImage(color: CIColor(red: level, green: level, blue: level))
	}

	private static func buffer(for size: CGRect) -> CVPixelBuffer? {
		var output: CVPixelBuffer?
		guard CVPixelBufferCreate(kCFAllocatorDefault, Int(size.width), Int(size.height),
			kCVPixelFormatType_32BGRA, nil, &output) == kCVReturnSuccess else { return nil }
		return output
	}
}
