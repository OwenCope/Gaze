import Foundation
import Observation

@Observable
@MainActor
final class EnrollmentModel {

	static let segmentCount = 48
	private static let minimumQuality: Float = 0.35
	private static let sampleInterval: Duration = .milliseconds(150)
	private static let requiredPrints = 8

	private enum Direction {
		case center, left, right

		var title: String {
			switch self {
			case .center: return "Look straight at the camera"
			case .left: return "Turn slightly left"
			case .right: return "Turn slightly right"
			}
		}

		func accepts(yaw: Double) -> Bool {
			switch self {
			case .center: return abs(yaw) <= 0.16
			case .left: return (0.20...0.60).contains(yaw)
			case .right: return (-0.60 ... -0.20).contains(yaw)
			}
		}
	}

	enum Phase: Equatable { case positioning, capturing, complete }
	enum CaptureStatus: Equatable {
		case noFace, tooSmall, lowQuality, invalidMeasurements, embeddingUnavailable, inconsistentFace, multipleFaces, steady
	}

	private(set) var phase: Phase = .positioning
	private(set) var currentAngle: Double = 0
	private(set) var isEngaged = false
	private(set) var captureStatus: CaptureStatus = .noFace
	private(set) var prints: [Faceprint] = []
	private(set) var upperPrints: [Faceprint] = []

	private let embedder: FaceEmbedder
	private var lastCandidateAt: ContinuousClock.Instant?
	private var stableFrames = 0
	private var lastFrameAt: ContinuousClock.Instant?

	init(embedder: FaceEmbedder) {
		self.embedder = embedder
	}

	private var direction: Direction {
		switch prints.count {
		case 0..<2: return .center
		case 2..<5: return .left
		default: return .right
		}
	}

	var progress: Double { Double(prints.count) / Double(Self.requiredPrints) }
	var covered: [Bool] { (0..<Self.segmentCount).map { $0 < Int(progress * Double(Self.segmentCount)) } }

	var captureTitle: String {
		if phase == .complete { return "Scan complete" }
		switch captureStatus {
		case .noFace: return "Bring your face back into view"
		case .multipleFaces: return "Only one face in view, please"
		case .tooSmall: return "Move a little closer"
		case .lowQuality: return "Pause in brighter light"
		case .invalidMeasurements, .embeddingUnavailable: return "Hold your face toward the camera"
		case .inconsistentFace: return "Use the same face"
		case .steady: return direction.title
		}
	}

	var instruction: String {
		if phase == .complete { return "Confirm with Touch ID or your password to save this face." }
		switch captureStatus {
		case .noFace: return "Bring your face back into the circle. Your progress is kept."
		case .multipleFaces: return "Only the person being added should be in view."
		case .tooSmall: return "Move a little closer to the camera."
		case .lowQuality: return "Face a light and hold still for a moment."
		case .invalidMeasurements: return "Keep your head upright with both eyes visible."
		case .embeddingUnavailable: return "Gaze couldn’t save this sample. Hold still in even light."
		case .inconsistentFace: return "Keep the same person in view and turn only slightly."
		case .steady: return "Hold briefly when the ring starts filling."
		}
	}

	func consume(_ sample: FaceSample?, multipleFaces: Bool = false, capturedAt: ContinuousClock.Instant = .now) {
		guard phase != .complete, lastFrameAt.map({ capturedAt > $0 }) ?? true else { return }
		if let lastFrameAt, lastFrameAt.duration(to: capturedAt) > .milliseconds(500) { stableFrames = 0 }
		lastFrameAt = capturedAt
		isEngaged = false
		if multipleFaces { reject(.multipleFaces); return }
		guard let sample else { reject(.noFace); return }
		switch FrameQuality.rejection(sample) {
		case .invalidMeasurements: reject(.invalidMeasurements); return
		case .tooSmall: reject(.tooSmall); return
		case .tooBlurred: reject(.lowQuality); return
		case nil: break
		}
		guard !sample.hasQualityMeasurement || sample.quality >= Self.minimumQuality else { reject(.lowQuality); return }
		let pose = sample.pose
		guard pose.yawSource != .unavailable, pose.yaw.isFinite,
			(pose.pitchSource == .unavailable || pose.pitch.isFinite),
			(pose.rollSource == .unavailable || pose.roll.isFinite) else { reject(.invalidMeasurements); return }
		captureStatus = .steady
		currentAngle = atan2(-pose.yaw, pose.pitch.isFinite ? -pose.pitch : 0)
		guard direction.accepts(yaw: pose.yaw),
			pose.pitchSource != .vision || abs(pose.pitch) <= 0.35 else { stableFrames = 0; return }
		isEngaged = true
		stableFrames = min(stableFrames + 1, 3)
		guard stableFrames >= 3,
			lastCandidateAt.map({ $0.duration(to: capturedAt) >= Self.sampleInterval }) ?? true else { return }
		lastCandidateAt = capturedAt
		guard let candidate = validatedPrint(sample) else { return }
		let previousDirection = direction
		prints.append(candidate)
		if let upper = embedder.embedUpperFace(sample) { upperPrints.append(upper) }
		phase = prints.count == Self.requiredPrints ? .complete : .capturing
		if direction != previousDirection || phase == .complete { stableFrames = 0; isEngaged = false }
	}

	private func reject(_ status: CaptureStatus) {
		captureStatus = status
		stableFrames = 0
	}

	private func validatedPrint(_ sample: FaceSample) -> Faceprint? {
		guard let candidate = embedder.embed(sample), candidate.source == embedder.identifier,
			(1...4096).contains(candidate.values.count),
			prints.first.map({ $0.values.count == candidate.values.count }) ?? true,
			Faceprint.normalized(candidate.values, source: candidate.source) != nil else {
			captureStatus = .embeddingUnavailable
			return nil
		}
		if embedder.usesCosineSimilarity, let anchor = prints.first {
			let score = embedder.similarity(anchor, candidate)
			guard score.isFinite, score >= embedder.matchThreshold else {
				captureStatus = .inconsistentFace
				return nil
			}
		}
		return candidate
	}

	func reset() {
		phase = .positioning
		prints = []
		upperPrints = []
		lastCandidateAt = nil
		lastFrameAt = nil
		stableFrames = 0
		isEngaged = false
		currentAngle = 0
		captureStatus = .noFace
	}
}
