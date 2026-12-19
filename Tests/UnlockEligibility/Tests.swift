// Every combination of the four facts: the new rule allows exactly when the old inline
// expressions did (both of LockWatcher's sites used the same four), and names the first refusal.
@main enum Checks {
	static func main() {
		var checked = 0
		for bits in 0..<16 {
			let f = UnlockEligibility.Facts(lockoutAllows: bits & 1 != 0, paused: bits & 2 != 0,
				placesAllow: bits & 4 != 0, policyPermits: bits & 8 != 0)
			// The expression LockWatcher used, verbatim in meaning: lockout.mayAttempt() &&
			// !isPaused && placesAllowUnlock() && permitsScanning(...)
			let old = f.lockoutAllows && !f.paused && f.placesAllow && f.policyPermits
			precondition(UnlockEligibility.allows(f) == old, "rule differs at \(f)")
			let expected: UnlockEligibility.Refusal? = !f.lockoutAllows ? .lockedOut : f.paused ? .paused
				: !f.placesAllow ? .untrustedPlace : !f.policyPermits ? .policy : nil
			precondition(UnlockEligibility.refusal(f) == expected, "reason differs at \(f)")
			checked += 1
		}
		print("PASS: \(checked) combinations; the shared rule allows exactly as LockWatcher's inline checks did")
	}
}
