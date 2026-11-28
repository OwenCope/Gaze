// Adapted from Glance by Jonathan Zhou, MIT licence, https://github.com/jonnyoo/glance

import Foundation
import IOKit
import IOKit.hid
import os

/// Filters raw IOKit HID input values on the lock screen into anonymous activity counts.
struct LockScreenHIDActivityFilter {
	private static let genericDesktopPage: UInt32 = 0x01
	private static let keyboardUsagePage: UInt32 = 0x07
	private static let buttonUsagePage: UInt32 = 0x09
	private static let pointerXUsage: UInt32 = 0x30
	private static let pointerYUsage: UInt32 = 0x31
	private static let wheelUsage: UInt32 = 0x38
	private static let pointerMoveThreshold: UInt64 = 6
	private static let pointerDecayWindow: Duration = .seconds(1)

	private var pointerTravel: UInt64 = 0
	private var lastPointerMoveAt: ContinuousClock.Instant?

	mutating func record(usagePage: UInt32, usage: UInt32, integerValue: Int, isRelative: Bool,
		at now: ContinuousClock.Instant) -> Bool {
		switch usagePage {
		case Self.keyboardUsagePage:
			return integerValue == 1 && (0x04...0xE7).contains(usage)
		case Self.buttonUsagePage:
			return integerValue == 1 && (1...32).contains(usage)
		case Self.genericDesktopPage:
			if usage == Self.wheelUsage {
				return integerValue != 0
			}
			guard isRelative, usage == Self.pointerXUsage || usage == Self.pointerYUsage, integerValue != 0 else {
				return false
			}
			if let last = lastPointerMoveAt, last.duration(to: now) >= Self.pointerDecayWindow {
				pointerTravel = 0
			}
			lastPointerMoveAt = now
			let delta = UInt64(integerValue.magnitude)
			let (sum, overflow) = pointerTravel.addingReportingOverflow(delta)
			pointerTravel = overflow ? UInt64.max : sum
			if pointerTravel >= Self.pointerMoveThreshold {
				pointerTravel = 0
				return true
			}
			return false
		default:
			return false
		}
	}

	mutating func reset() {
		pointerTravel = 0
		lastPointerMoveAt = nil
	}
}

/// Notices keyboard and pointer activity on the lock screen, so pressing any key
/// or moving/clicking the mouse can restart a scan.
///
/// Raw IOKit HID reads: Secure Event Input swallows keyboard taps there.
/// Only runs while the screen is locked — LockWatcher starts it with the lock and stops
/// it with the unlock. Only an anonymous activity counter is incremented (never key codes),
/// and a missing grant fails closed to a no-op rather than prompting.
@MainActor
final class ShiftKeyMonitor {
	private static let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "ShiftKeyMonitor")

	private var manager: IOHIDManager?
	private var filter = LockScreenHIDActivityFilter()

	private(set) var activityCount = 0

	/// Input Monitoring, which IOKit needs to see HID events under Secure Event Input.
	nonisolated static var isAllowed: Bool {
		IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
	}

	/// Asks once with macOS's prompt; called from Settings, never the lock screen.
	/// Returns whether access is granted now.
	@discardableResult
	nonisolated static func requestAccess() -> Bool {
		IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
	}

	/// Idempotent. Fails closed when Input Monitoring isn't granted — never prompts.
	func start() {
		guard manager == nil else { return }
		activityCount = 0
		filter.reset()
		guard Self.isAllowed else {
			Self.logger.notice("Input Monitoring is off; polling CGEvent pointer and key counters to retry a scan.")
			return
		}

		let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
		// Physical keyboards, mice, and pointers (Generic Desktop page).
		let matching: [[String: Int]] = [
			[kIOHIDDeviceUsagePageKey: 0x01, kIOHIDDeviceUsageKey: 0x06],
			[kIOHIDDeviceUsagePageKey: 0x01, kIOHIDDeviceUsageKey: 0x02],
			[kIOHIDDeviceUsagePageKey: 0x01, kIOHIDDeviceUsageKey: 0x01],
		]
		IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)

		// Capture-less C callback; self rides the context pointer. passUnretained is safe:
		// LockWatcher owns this and always stops (unregistering) before it can go away.
		let context = Unmanaged.passUnretained(self).toOpaque()
		IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
			guard let context else { return }
			let element = IOHIDValueGetElement(value)
			let usagePage = IOHIDElementGetUsagePage(element)
			let usage = IOHIDElementGetUsage(element)
			let integerValue = IOHIDValueGetIntegerValue(value)
			let isRelative = IOHIDElementIsRelative(element)
			let monitor = Unmanaged<ShiftKeyMonitor>.fromOpaque(context).takeUnretainedValue()
			MainActor.assumeIsolated {
				if monitor.filter.record(usagePage: usagePage, usage: usage,
					integerValue: integerValue, isRelative: isRelative, at: .now) {
					monitor.activityCount += 1
				}
			}
		}, context)

		IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
		guard IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
			Self.logger.error("HID activity monitor failed to open; falling back to CGEvent polling.")
			IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
			return
		}
		Self.logger.notice("Listening for keyboard and pointer activity on the lock screen.")
		self.manager = manager
	}

	/// Idempotent.
	func stop() {
		guard let manager else { return }
		activityCount = 0
		filter.reset()
		IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
		IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
		self.manager = nil
	}
}
