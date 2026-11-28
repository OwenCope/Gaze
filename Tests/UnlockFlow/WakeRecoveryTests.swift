import Foundation

@main
@MainActor
enum WakeRecoveryTests {
	static func main() async {
		let start = ContinuousClock.now
		var activation = LockScanActivation()
		activation.signal(.wake, at: start)
		precondition(activation.poll(at: start, verifiedLock: false, displayAwake: false, saverRunning: false) == .waiting)
		let displayWake = start.advanced(by: .milliseconds(300))
		activation.signal(.wake, at: displayWake)
		precondition(activation.poll(at: displayWake, verifiedLock: false, displayAwake: true, saverRunning: false) == .waiting)
		let lockReady = displayWake.advanced(by: .milliseconds(500))
		precondition(activation.poll(at: lockReady, verifiedLock: true, displayAwake: true, saverRunning: false) == .start(.wake))
		activation.signal(.lock, at: lockReady)
		precondition(activation.poll(at: lockReady, verifiedLock: true, displayAwake: true, saverRunning: false) == .finished)

		activation.reset()
		activation.signal(.lock, at: start)
		precondition(activation.poll(at: start, verifiedLock: true, displayAwake: true, saverRunning: false) == .start(.lock))
		activation.displaySlept()
		activation.signal(.lock, at: displayWake)
		precondition(activation.poll(at: displayWake, verifiedLock: true, displayAwake: true, saverRunning: false) == .start(.wake))
		activation.reset()
		activation.signal(.wake, at: start)
		precondition(activation.poll(at: start, verifiedLock: true, displayAwake: true, saverRunning: true) == .waiting)
		activation.signal(.saverDismissed, at: displayWake)
		precondition(activation.poll(at: displayWake, verifiedLock: true, displayAwake: true, saverRunning: false) == .start(.saverDismissed))
		activation.reset()
		activation.signal(.wake, at: start)
		activation.reset()
		precondition(activation.poll(at: lockReady, verifiedLock: true, displayAwake: true, saverRunning: false) == .finished)
		activation.signal(.wake, at: start)
		precondition(activation.poll(at: start.advanced(by: .seconds(5)), verifiedLock: true, displayAwake: true, saverRunning: false) == .expired(.wake))
		displayWakeFallback(at: start)

		var now = start
		var probes = 0
		let pinned = "enrolled-usb"
		let camera = await LockCameraRecovery.discover(waiting: true, now: { now },
			pause: { now = now.advanced(by: $0) }, isCurrent: { true }) {
				probes += 1
				let available = probes >= 5 ? ["other-camera", pinned] : ["other-camera"]
				return available.first { $0 == pinned }
			}
		precondition(camera == pinned && probes == 5)

		now = start
		probes = 0
		let missing: String? = await LockCameraRecovery.discover(waiting: true, now: { now },
			pause: { now = now.advanced(by: $0) }, isCurrent: { true }) {
				probes += 1
				return nil
			}
		precondition(missing == nil && probes == 25 && start.duration(to: now) == .seconds(6))

		probes = 0
		var verified = true
		let invalidated = await LockCameraRecovery.discover(waiting: true, now: { start }, pause: { _ in verified = false },
			isCurrent: { verified }) {
				probes += 1
				return probes > 1 ? pinned : nil
			}
		precondition(invalidated == nil && probes == 1)
		let manual: String? = await LockCameraRecovery.discover(waiting: false, pause: { _ in preconditionFailure("Unexpected wait") },
			isCurrent: { true }, probe: { nil })
		precondition(manual == nil)
		precondition(LockCameraRecovery.retryDelay(after: 0, waking: true) == .milliseconds(350))
		precondition(LockCameraRecovery.retryDelay(after: 1, waking: true) == .seconds(1))
		precondition(LockCameraRecovery.retryDelay(after: 2, waking: true) == nil)
		precondition(LockCameraRecovery.retryDelay(after: 1, waking: false) == nil)

		var lateUSB = LateUSBCameraRecovery<String>()
		let resumed = start.advanced(by: .seconds(8))
		lateUSB.arm(session: "locked", wakeStarted: start)
		precondition(!lateUSB.consume(at: resumed, session: "locked", enrolledUSB: false))
		precondition(lateUSB.consume(at: resumed, session: "locked", enrolledUSB: true))
		precondition(!lateUSB.consume(at: resumed, session: "locked", enrolledUSB: true))
		for (session, time) in [("different", resumed), (nil, resumed), ("locked", start.advanced(by: .seconds(30)))] {
			lateUSB.arm(session: "locked", wakeStarted: start)
			precondition(!lateUSB.consume(at: time, session: session, enrolledUSB: true))
			precondition(!lateUSB.consume(at: resumed, session: "locked", enrolledUSB: true))
		}
		print("PASS: lock and display wake ordering, saver, deduplication, expiry, late USB discovery, invalidation and retry limits")
		lockUIShownTransitions(at: start)
		hidActivityFilterTests(at: start)
		activityRetries(at: start)
	}

	private static func lockUIShownTransitions(at start: ContinuousClock.Instant) {
		var activation = LockScanActivation()
		activation.screenSaverStarted()
		activation.signal(.lock, at: start)
		precondition(activation.poll(at: start.advanced(by: .milliseconds(500)),
			verifiedLock: true, displayAwake: true, saverRunning: true) == .waiting)
		precondition(activation.poll(at: start.advanced(by: .seconds(5)),
			verifiedLock: true, displayAwake: true, saverRunning: true) == .expired(.lock))

		let uiShownAt = start.advanced(by: .seconds(60))
		activation.signal(.lockUIShown, at: uiShownAt)
		precondition(activation.poll(at: uiShownAt,
			verifiedLock: true, displayAwake: true, saverRunning: false) == .start(.lockUIShown))
		precondition(!activation.observeLockUI(shown: true))

		activation.screenSaverStarted()
		precondition(activation.observeLockUI(shown: true))
		precondition(!activation.observeLockUI(shown: true))

		precondition(!activation.observeLockUI(shown: false))
		precondition(activation.observeLockUI(shown: true))
		precondition(!activation.observeLockUI(shown: true))

		activation.lockUIHidden()
		precondition(activation.observeLockUI(shown: true))
		precondition(!activation.observeLockUI(shown: true))

		activation.reset()
		activation.signal(.lock, at: start)
		precondition(activation.poll(at: start, verifiedLock: true, displayAwake: true, saverRunning: false) == .start(.lock))
		activation.signal(.lockUIShown, at: start.advanced(by: .milliseconds(500)))
		precondition(activation.poll(at: start.advanced(by: .milliseconds(500)),
			verifiedLock: true, displayAwake: true, saverRunning: false) == .finished)
		print("PASS: screen saver to lock UI transition, notify fallback, and duplicate suppression")
	}

	private static func hidActivityFilterTests(at start: ContinuousClock.Instant) {
		var filter = LockScreenHIDActivityFilter()

		for key: UInt32 in [0x04, 0x28, 0x2C, 0xE1, 0xE7] {
			precondition(filter.record(usagePage: 0x07, usage: key, integerValue: 1, isRelative: false, at: start))
			precondition(!filter.record(usagePage: 0x07, usage: key, integerValue: 0, isRelative: false, at: start))
		}
		for invalidKey: UInt32 in [0x00, 0x01, 0x03, 0xE8] {
			precondition(!filter.record(usagePage: 0x07, usage: invalidKey, integerValue: 1, isRelative: false, at: start))
		}

		for button: UInt32 in [1, 2, 3] {
			precondition(filter.record(usagePage: 0x09, usage: button, integerValue: 1, isRelative: false, at: start))
			precondition(!filter.record(usagePage: 0x09, usage: button, integerValue: 0, isRelative: false, at: start))
		}
		for invalidButton: UInt32 in [0, 33] {
			precondition(!filter.record(usagePage: 0x09, usage: invalidButton, integerValue: 1, isRelative: false, at: start))
		}

		precondition(filter.record(usagePage: 0x01, usage: 0x38, integerValue: -1, isRelative: true, at: start))
		precondition(filter.record(usagePage: 0x01, usage: 0x38, integerValue: 1, isRelative: true, at: start))
		precondition(!filter.record(usagePage: 0x01, usage: 0x38, integerValue: 0, isRelative: true, at: start))

		for tick in 0..<8 {
			let now = start.advanced(by: .seconds(tick))
			precondition(!filter.record(usagePage: 0x01, usage: 0x30, integerValue: tick.isMultiple(of: 2) ? 1 : -1, isRelative: true, at: now))
		}
		precondition(!filter.record(usagePage: 0x01, usage: 0x30, integerValue: 10, isRelative: false, at: start.advanced(by: .seconds(10))))
		precondition(!filter.record(usagePage: 0x01, usage: 0x30, integerValue: 3, isRelative: true, at: start.advanced(by: .seconds(10))))
		precondition(filter.record(usagePage: 0x01, usage: 0x31, integerValue: -3, isRelative: true, at: start.advanced(by: .seconds(10)).advanced(by: .milliseconds(100))))

		precondition(!filter.record(usagePage: 0x01, usage: 0x30, integerValue: 4, isRelative: true, at: start.advanced(by: .seconds(11))))
		filter.reset()
		precondition(!filter.record(usagePage: 0x01, usage: 0x30, integerValue: 4, isRelative: true, at: start.advanced(by: .seconds(11)).advanced(by: .milliseconds(50))))
		print("PASS: HID keyboard, mouse button, wheel, and relative pointer threshold filter")
	}

	private static func displayWakeFallback(at start: ContinuousClock.Instant) {
		var activation = LockScanActivation()
		activation.signal(.lock, at: start)
		precondition(activation.poll(at: start, verifiedLock: true, displayAwake: true, saverRunning: false) == .start(.lock))
		precondition(!activation.observeDisplay(awake: true))
		precondition(!activation.observeDisplay(awake: false))
		precondition(!activation.observeDisplay(awake: false))
		precondition(activation.observeDisplay(awake: true))
		precondition(!activation.observeDisplay(awake: true))
		let wake = start.advanced(by: .seconds(2))
		activation.signal(.wake, at: wake)
		precondition(activation.poll(at: wake, verifiedLock: false, displayAwake: true, saverRunning: false) == .waiting)
		precondition(activation.poll(at: wake, verifiedLock: true, displayAwake: true, saverRunning: true) == .waiting)
		precondition(activation.poll(at: wake, verifiedLock: true, displayAwake: true, saverRunning: false) == .start(.wake))
		activation.signal(.wake, at: wake)
		precondition(activation.poll(at: wake, verifiedLock: true, displayAwake: true, saverRunning: false) == .finished)
		activation.displaySlept()
		precondition(activation.observeDisplay(awake: true))
		activation.displaySlept()
		activation.reset()
		precondition(!activation.observeDisplay(awake: true))
		print("PASS: missing wake notification fallback, lock verification and deduplication")
	}

	private static func activityRetries(at start: ContinuousClock.Instant) {
		let idlePointer = LockScreenPointerSnapshot(hidMoves: 100, sessionMoves: 50, location: .zero)
		var retry = LockScreenActivityRetry(pointer: idlePointer, inputEvents: 0)
		func poll(_ milliseconds: Int, clicks: UInt32 = 0, sessionClicks: UInt32 = 0,
			secondaryClicks: UInt32 = 0, scrolls: UInt32 = 0, keys: UInt32 = 0, flags: UInt32 = 0,
			pointer: UInt32 = 100, sessionMoves: UInt32 = 50, offset: CGFloat = 0,
			inputEvents: Int = 0, held: Bool = false, eligible: Bool = true) -> LockScreenActivityRetry.Result {
			retry.poll(at: start.advanced(by: .milliseconds(milliseconds)), eligible: eligible,
				pointer: .init(hidMoves: pointer, sessionMoves: sessionMoves, location: .init(x: offset, y: 0),
					hidClicks: clicks, sessionClicks: sessionClicks,
					hidSecondaryClicks: secondaryClicks, hidScrolls: scrolls, hidKeys: keys, hidFlags: flags),
				inputEvents: inputEvents, primaryButtonDown: held)
		}

		precondition(poll(10_000) == .waiting)
		precondition(poll(10_200, pointer: 101) == .waiting)
		precondition(poll(10_400, clicks: 1, pointer: 103) == .waiting)
		precondition(poll(10_600, clicks: 2, pointer: 104) == .waiting)
		precondition(poll(11_000, clicks: 2, pointer: 105, held: true) == .waiting)
		precondition(poll(11_200, clicks: 2, pointer: 106) == .waiting)
		precondition(poll(11_300, clicks: 2, pointer: 106) == .start)
		precondition(poll(11_500, clicks: 2, pointer: 107) == .stopped)

		retry = LockScreenActivityRetry(pointer: idlePointer, inputEvents: 0)
		precondition(poll(0, clicks: 1) == .waiting)
		precondition(poll(300, clicks: 1) == .start)
		retry = LockScreenActivityRetry(pointer: idlePointer, inputEvents: 0)
		precondition(poll(0, sessionClicks: 1) == .waiting)
		precondition(poll(300, sessionClicks: 1) == .start)
		retry = LockScreenActivityRetry(pointer: idlePointer, inputEvents: 0)
		precondition(poll(0, secondaryClicks: 1) == .waiting)
		precondition(poll(300, secondaryClicks: 1) == .start)
		retry = LockScreenActivityRetry(pointer: idlePointer, inputEvents: 0)
		precondition(poll(0, scrolls: 1) == .waiting)
		precondition(poll(300, scrolls: 1) == .start)
		retry = LockScreenActivityRetry(pointer: idlePointer, inputEvents: 0)
		precondition(poll(0, keys: 1) == .waiting)
		precondition(poll(300, keys: 1) == .start)
		retry = LockScreenActivityRetry(pointer: idlePointer, inputEvents: 0)
		precondition(poll(0, flags: 1) == .waiting)
		precondition(poll(300, flags: 1) == .start)
		retry = LockScreenActivityRetry(pointer: idlePointer, inputEvents: 0)
		precondition(poll(0, offset: 5) == .waiting)
		precondition(poll(300, offset: 5) == .start)
		retry = LockScreenActivityRetry(pointer: idlePointer, inputEvents: 0)
		precondition(poll(0, sessionMoves: 51) == .waiting)
		precondition(poll(300, sessionMoves: 51) == .start)
		retry = LockScreenActivityRetry(pointer: idlePointer, inputEvents: 0)
		precondition(poll(0, inputEvents: 1) == .waiting)
		precondition(poll(300, inputEvents: 2) == .start)
		retry = LockScreenActivityRetry(pointer: idlePointer, inputEvents: 0)
		precondition(poll(0, clicks: 1) == .waiting)
		precondition(poll(300, clicks: 1, eligible: false) == .stopped)
		precondition(poll(500, clicks: 1) == .stopped)
		print("PASS: idle timeout recovery, independent pointer/click/scroll/key signals, HID events and lock invalidation")
	}
}
