import Foundation

/// Limits camera checks during an uninterrupted period without input.
struct PresenceCheckSchedule {
	static let idleRequired: TimeInterval = 20
	private var lastRequiredIdle: TimeInterval?
	private var nextCheck: ContinuousClock.Instant?

	mutating func permits(idleSeconds: TimeInterval, requiredIdle: TimeInterval = Self.idleRequired,
		at now: ContinuousClock.Instant) -> Bool {
		guard idleSeconds.isFinite, idleSeconds >= 0,
			requiredIdle.isFinite, requiredIdle >= 0 else { return false }
		if lastRequiredIdle != requiredIdle {
			lastRequiredIdle = requiredIdle
			nextCheck = nil
		}
		guard idleSeconds >= requiredIdle else {
			nextCheck = nil
			return false
		}
		return nextCheck.map { now >= $0 } ?? true
	}

	/// Schedules the next check one full wait interval after this one, so a
	/// present face keeps the loop going without restarting the idle wait.
	mutating func finished(at now: ContinuousClock.Instant) {
		let delay = lastRequiredIdle ?? Self.idleRequired
		nextCheck = now.advanced(by: .seconds(delay.isFinite && delay > 0 ? delay : Self.idleRequired))
	}
}
