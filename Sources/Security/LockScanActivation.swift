import Foundation

struct LockScanActivation {
	enum Trigger: String, Equatable {
		case lock = "Screen locked"
		case wake = "Woke to a locked screen"
		case lockUIShown = "Lock screen UI shown"
		case saverDismissed = "Screen saver dismissed"
	}

	enum Result: Equatable { case waiting, finished, expired(Trigger), start(Trigger) }

	private static let readinessWindow: Duration = .seconds(5)
	private static let duplicateWindow: Duration = .seconds(3)
	private var pending: (trigger: Trigger, deadline: ContinuousClock.Instant)?
	private var lastStart: ContinuousClock.Instant?
	private var slept = false
	private var observedDisplayAsleep = false
	private var observedLockUIHidden = false

	mutating func signal(_ trigger: Trigger, at now: ContinuousClock.Instant) {
		if let lastStart, lastStart.duration(to: now) < Self.duplicateWindow { return }
		let trigger = trigger == .lock && slept ? .wake : trigger
		if let pending, now < pending.deadline {
			if trigger != .lock { self.pending?.trigger = trigger }
		} else {
			pending = (trigger, now.advanced(by: Self.readinessWindow))
		}
	}

	mutating func poll(at now: ContinuousClock.Instant, verifiedLock: Bool, displayAwake: Bool, saverRunning: Bool) -> Result {
		guard let pending else { return .finished }
		guard now < pending.deadline else { self.pending = nil; return .expired(pending.trigger) }
		guard verifiedLock, displayAwake, !saverRunning else { return .waiting }
		self.pending = nil
		slept = false
		observedDisplayAsleep = false
		observedLockUIHidden = false
		lastStart = now
		return .start(pending.trigger)
	}

	mutating func reset() { self = Self() }

	mutating func displaySlept() {
		reset()
		slept = true
		observedDisplayAsleep = true
		observedLockUIHidden = true
	}

	mutating func observeDisplay(awake: Bool) -> Bool {
		let woke = awake && observedDisplayAsleep
		observedDisplayAsleep = !awake
		if !awake {
			slept = true
			lastStart = nil
		}
		return woke
	}

	mutating func screenSaverStarted() {
		pending = nil
		lastStart = nil
		observedLockUIHidden = true
	}

	mutating func lockUIHidden() {
		pending = nil
		lastStart = nil
		observedLockUIHidden = true
	}

	mutating func observeLockUI(shown: Bool) -> Bool {
		let woke = shown && observedLockUIHidden
		observedLockUIHidden = !shown
		if !shown {
			lastStart = nil
		}
		return woke
	}
}

enum LockCameraRecovery {
	@MainActor
	static func discover<Selection>(waiting: Bool, now: () -> ContinuousClock.Instant = { .now },
		pause: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
		isCurrent: () -> Bool, probe: () -> Selection?) async -> Selection? {
		let deadline = now().advanced(by: .seconds(6))
		while !Task.isCancelled, isCurrent() {
			if let selected = probe() { return selected }
			guard waiting, now() < deadline else { return nil }
			do { try await pause(.milliseconds(250)) } catch { return nil }
		}
		return nil
	}

	static func retryDelay(after index: Int, waking: Bool) -> Duration? {
		switch (index, waking) {
		case (0, true): return .milliseconds(350)
		case (1, true), (0, false): return .seconds(1)
		default: return nil
		}
	}
}

struct LateUSBCameraRecovery<Session: Equatable> {
	private var pending: (session: Session, deadline: ContinuousClock.Instant)?

	mutating func arm(session: Session, wakeStarted: ContinuousClock.Instant) {
		pending = (session, wakeStarted.advanced(by: .seconds(30)))
	}

	mutating func consume(at now: ContinuousClock.Instant, session: Session?, enrolledUSB: Bool) -> Bool {
		guard let pending else { return false }
		guard now < pending.deadline, pending.session == session else {
			reset()
			return false
		}
		guard enrolledUSB else { return false }
		reset()
		return true
	}

	mutating func reset() { pending = nil }
}
