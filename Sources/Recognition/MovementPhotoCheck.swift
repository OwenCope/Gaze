import CoreGraphics
import CoreVideo
import Foundation

/// The photo check by movement for one face check: keeps the frame a turn or nod was asked
/// from, and judges the frame at the height of the movement against it (`BackgroundMotionCheck`).
/// Shared by the lock screen and approvals, so both refuse a picture the same way.
///
/// Only turns and nods: those are the movements a photo in the hand can fake. The work runs off
/// the main actor; a movement costs one person cut-out and a few milliseconds of comparing.
@MainActor
final class MovementPhotoCheck {

	private var backdrop: Task<BackgroundMotionCheck.Snapshot?, Never>?

	static func applies(to action: LivenessChallenge.Action) -> Bool {
		action == .turnLeft || action == .turnRight || action == .nod
	}

	/// A movement was just asked for: keep the frame it starts from.
	func start(_ action: LivenessChallenge.Action, from sample: FaceSample) {
		backdrop = nil
		guard Self.applies(to: action) else { return }
		let frame = Frame(buffer: sample.pixelBuffer, face: sample.boundingBox)
		backdrop = Task.detached(priority: .userInitiated) {
			BackgroundMotionCheck.snapshot(of: frame.buffer, face: frame.face)
		}
	}

	/// The movement has reached its height. Nil when there was nothing to compare, which, like
	/// `.unknown`, never refuses anyone.
	func verdict(at sample: FaceSample) async -> BackgroundMotionCheck.Verdict? {
		guard let backdrop else { return nil }
		self.backdrop = nil
		let frame = Frame(buffer: sample.pixelBuffer, face: sample.boundingBox)
		return await Task.detached(priority: .userInitiated) { () -> BackgroundMotionCheck.Verdict in
			guard let before = await backdrop.value,
				let after = BackgroundMotionCheck.snapshot(of: frame.buffer, face: frame.face, segmentsPerson: false)
			else { return .unknown("no frame to compare") }
			return BackgroundMotionCheck.compare(before, after)
		}.value
	}

	func clear() { backdrop = nil }

	/// A frame handed off the main actor. The buffer is only read.
	private struct Frame: @unchecked Sendable {
		let buffer: CVPixelBuffer
		let face: CGRect
	}
}
