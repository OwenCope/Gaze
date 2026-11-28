import AppKit
import Foundation

struct LockScreenPointerSnapshot: Equatable {
	let hidMoves: UInt32
	let sessionMoves: UInt32
	let location: CGPoint
	var hidClicks: UInt32 = 0
	var sessionClicks: UInt32 = 0
	var hidSecondaryClicks: UInt32 = 0
	var sessionSecondaryClicks: UInt32 = 0
	var hidOtherClicks: UInt32 = 0
	var sessionOtherClicks: UInt32 = 0
	var hidScrolls: UInt32 = 0
	var sessionScrolls: UInt32 = 0
	var hidKeys: UInt32 = 0
	var sessionKeys: UInt32 = 0
	var hidFlags: UInt32 = 0
	var sessionFlags: UInt32 = 0

	@MainActor static func current() -> Self {
		Self(hidMoves: CGEventSource.counterForEventType(.hidSystemState, eventType: .mouseMoved),
			sessionMoves: CGEventSource.counterForEventType(.combinedSessionState, eventType: .mouseMoved),
			location: NSEvent.mouseLocation,
			hidClicks: CGEventSource.counterForEventType(.hidSystemState, eventType: .leftMouseDown),
			sessionClicks: CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown),
			hidSecondaryClicks: CGEventSource.counterForEventType(.hidSystemState, eventType: .rightMouseDown),
			sessionSecondaryClicks: CGEventSource.counterForEventType(.combinedSessionState, eventType: .rightMouseDown),
			hidOtherClicks: CGEventSource.counterForEventType(.hidSystemState, eventType: .otherMouseDown),
			sessionOtherClicks: CGEventSource.counterForEventType(.combinedSessionState, eventType: .otherMouseDown),
			hidScrolls: CGEventSource.counterForEventType(.hidSystemState, eventType: .scrollWheel),
			sessionScrolls: CGEventSource.counterForEventType(.combinedSessionState, eventType: .scrollWheel),
			hidKeys: CGEventSource.counterForEventType(.hidSystemState, eventType: .keyDown),
			sessionKeys: CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown),
			hidFlags: CGEventSource.counterForEventType(.hidSystemState, eventType: .flagsChanged),
			sessionFlags: CGEventSource.counterForEventType(.combinedSessionState, eventType: .flagsChanged))
	}

	static var primaryButtonDown: Bool {
		CGEventSource.buttonState(.hidSystemState, button: .left)
			|| CGEventSource.buttonState(.combinedSessionState, button: .left)
	}
	func hasPrimaryClick(since baseline: Self) -> Bool {
		hidClicks != baseline.hidClicks || sessionClicks != baseline.sessionClicks
	}
}

struct LockScreenActivityRetry {
	enum Result: Equatable {
		case waiting, stopped, start
	}

	private var pointer: LockScreenPointerSnapshot
	private let inputEvents: Int
	private var readyAt: ContinuousClock.Instant?
	private var finished = false

	init(pointer: LockScreenPointerSnapshot, inputEvents: Int) {
		self.pointer = pointer
		self.inputEvents = inputEvents
	}

	mutating func poll(at now: ContinuousClock.Instant, eligible: Bool,
		pointer: LockScreenPointerSnapshot, inputEvents: Int, primaryButtonDown: Bool) -> Result {
		guard !finished, eligible else { finished = true; return .stopped }
		if pointer.hasPrimaryClick(since: self.pointer) || primaryButtonDown {
			readyAt = now.advanced(by: .milliseconds(300))
		}
		if readyAt == nil, pointer != self.pointer || inputEvents != self.inputEvents {
			readyAt = now.advanced(by: .milliseconds(300))
		}
		self.pointer = pointer
		guard let readyAt, now >= readyAt, !primaryButtonDown else { return .waiting }
		finished = true
		return .start
	}
}
