import Foundation

struct Faceprint: Equatable {
	var values: [Float]
	var source: String
	static func normalized(_ values: [Float], source: String) -> Faceprint? {
		let norm = sqrt(values.reduce(Float(0)) { $0 + $1 * $1 })
		guard !source.isEmpty, norm.isFinite, norm > 0 else { return nil }
		return Faceprint(values: values.map { $0 / norm }, source: source)
	}
}

struct FaceSample {
	var boundingBox = CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)
	var quality: Float = 0.8
	var hasQualityMeasurement = true
	var pose = FacePose.zero
}

protocol FaceEmbedder {
	var identifier: String { get }
	var usesCosineSimilarity: Bool { get }
	var matchThreshold: Float { get }
	func embed(_ sample: FaceSample) -> Faceprint?
	func similarity(_ first: Faceprint, _ second: Faceprint) -> Float
	func embedUpperFace(_ sample: FaceSample) -> Faceprint?
}

final class FixtureEmbedder: FaceEmbedder {
	let identifier = "fixture-embedder"
	let usesCosineSimilarity = true
	let matchThreshold: Float = 0.5
	var values: [Float]? = [1, 0]
	var calls = 0
	func embed(_ sample: FaceSample) -> Faceprint? {
		calls += 1
		return values.map { Faceprint(values: $0, source: identifier) }
	}
	func similarity(_ first: Faceprint, _ second: Faceprint) -> Float {
		zip(first.values, second.values).reduce(0) { $0 + $1.0 * $1.1 }
	}
	func embedUpperFace(_ sample: FaceSample) -> Faceprint? { Faceprint(values: [1, 0], source: identifier) }
}

@main
@MainActor
enum EnrollmentTests {
	static var checks = 0
	static func check(_ condition: @autoclosure () -> Bool, _ description: String) {
		precondition(condition(), description)
		checks += 1
	}

	static func main() async {
		let embedder = FixtureEmbedder()
		let model = EnrollmentModel(embedder: embedder)
		let frontal = FaceSample()
		var timestamp = ContinuousClock.now
		func feed(_ sample: FaceSample?, count: Int = 1, crowded: Bool = false) {
			for _ in 0..<count {
				timestamp = timestamp.advanced(by: .milliseconds(50))
				model.consume(sample, multipleFaces: crowded, capturedAt: timestamp)
			}
		}

		feed(frontal, count: 2)
		model.consume(frontal, capturedAt: timestamp)
		check(model.phase == .positioning && embedder.calls == 0, "Require distinct stable frames before embedding")
		var blurred = frontal
		blurred.quality = 0.34
		feed(blurred)
		feed(frontal, count: 2)
		check(embedder.calls == 0, "Quality rejection resets the stable run")
		embedder.values = nil
		feed(frontal)
		check(model.captureStatus == .embeddingUnavailable && model.prints.isEmpty, "Missing embedding adds no progress")
		embedder.values = [1, 0]
		feed(frontal, count: 3)
		check(model.phase == .capturing && model.prints.count == 1, "Capture first frontal anchor after retry")
		feed(frontal, count: 3)
		check(model.prints.count == 2 && model.captureTitle == "Turn slightly left", "Progress guides the first shallow turn")
		let savedCalls = embedder.calls
		var right = frontal
		right.pose.yaw = -0.23
		feed(right, count: 12)
		check(model.prints.count == 2 && embedder.calls == savedCalls, "Wrong turn does not run inference")
		var left = frontal
		left.pose.yaw = 0.23
		for value: Double in [.nan, .infinity, -.infinity] {
			for axis in 0..<3 {
				var malformed = left
				if axis == 0 { malformed.pose.yaw = value }
				if axis == 1 { malformed.pose.pitch = value }
				if axis == 2 { malformed.pose.roll = value }
				feed(malformed)
				check(model.captureStatus == .invalidMeasurements && !model.isEngaged, "Malformed reported pose is rejected")
			}
		}
		for quality: Float in [.nan, .infinity, -1, 0, 0.34, 1.1] {
			var malformed = left
			malformed.quality = quality
			feed(malformed, count: 3)
		}
		var small = left
		small.boundingBox.size.height = 0.05
		feed(small)
		check(model.captureStatus == .tooSmall, "A small face gets its own guidance")
		feed(left, count: 5, crowded: true)
		check(model.captureStatus == .multipleFaces && model.prints.count == 2 && embedder.calls == savedCalls,
			"Blurred, small and crowded frames cannot add evidence")
		embedder.values = [0, 1]
		feed(left, count: 3)
		check(model.captureStatus == .inconsistentFace && model.prints.count == 2, "Identity switch cannot add a template")
		feed(nil)
		check(model.captureStatus == .noFace && model.progress == 0.25, "Brief absence keeps accepted templates")
		embedder.values = [1, 0]
		left.pose.pitch = .nan
		left.pose.pitchSource = .unavailable
		feed(left, count: 9)
		check(model.prints.count == 5 && model.captureTitle == "Turn slightly right", "A shallow left turn works without a pitch measurement")
		feed(left, count: 12)
		check(model.phase != .complete && model.prints.count == 5, "One side cannot substitute for both")
		feed(right, count: 9)
		check(model.phase == .complete && model.prints.count == 8 && model.upperPrints.count == 8, "Frontal and two shallow turns complete with eight samples")
		check(model.progress == 1 && model.covered.allSatisfy { $0 }, "Completion fills the progress ring")
		let completedPrints = model.prints
		feed(nil)
		feed(right)
		check(model.prints == completedPrints, "Completion is immutable")
		model.reset()
		check(model.phase == .positioning && model.prints.isEmpty && model.upperPrints.isEmpty && model.progress == 0,
			"Reset clears evidence and progress")
		print("PASS: \(checks) enrollment checks using synthetic poses and embeddings")
		await SetupLifecycleTests.run()
	}
}
