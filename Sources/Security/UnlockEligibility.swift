/// Whether Gaze may look for a face at all: the rule LockWatcher's two checks (may a scan start,
/// and is a running scan still current) share, in one place, from plain facts, with the reason
/// it refuses.
///
/// Each check adds its own conditions on top (being enrolled, the screen saver, the session
/// and the settings a scan started with); this is only what they have in common. Every fact is
/// a plain value read before deciding, so the rule can be checked on its own, every combination.
enum UnlockEligibility {
	struct Facts: Equatable, Sendable {
		/// Not locked out after too many rejected faces.
		var lockoutAllows: Bool
		/// Paused from the menu bar.
		var paused: Bool
		/// Places is off, or this Mac is somewhere trusted.
		var placesAllow: Bool
		/// The build's execution policy lets it scan with the unlock settings chosen.
		var policyPermits: Bool
	}

	enum Refusal: String, Equatable, Sendable {
		case lockedOut, paused, untrustedPlace, policy
	}

	/// Nil when a scan may run; otherwise the first reason it may not.
	static func refusal(_ facts: Facts) -> Refusal? {
		if !facts.lockoutAllows { return .lockedOut }
		if facts.paused { return .paused }
		if !facts.placesAllow { return .untrustedPlace }
		if !facts.policyPermits { return .policy }
		return nil
	}

	static func allows(_ facts: Facts) -> Bool { refusal(facts) == nil }
}
