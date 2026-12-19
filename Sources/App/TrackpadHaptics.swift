import AppKit
import IOKit

/// Taps from the Force Touch trackpad, at three strengths.
///
/// The public API, `NSHapticFeedbackManager`, has three patterns and all of them are light.
/// The trackpad's actuator can tap a good deal harder; Apple's MultitouchSupport drives it,
/// the way apps such as HapticKey do. That framework is private, so it is looked up when first
/// needed, and if any part of it is missing, or there is no Force Touch trackpad, every tap falls
/// back to the nearest public pattern rather than doing nothing.
@MainActor
enum TrackpadHaptics {
	enum Strength {
		/// Something has started to move.
		case light
		/// Something has landed, or reached an end.
		case medium
		/// A threshold: from here letting go does something.
		case firm
	}

	static func tap(_ strength: Strength) {
		if Actuator.shared?.actuate(strength) == true { return }
		let pattern: NSHapticFeedbackManager.FeedbackPattern = switch strength {
		case .light: .alignment
		case .medium: .generic
		case .firm: .levelChange
		}
		NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
	}

	/// The built-in trackpad's actuator, opened once and kept.
	private final class Actuator {
		private typealias Create = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
		private typealias Open = @convention(c) (CFTypeRef) -> Int32
		private typealias Actuate = @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32

		@MainActor static let shared: Actuator? = Actuator()

		private let actuator: CFTypeRef
		private let actuate: Actuate

		private init?() {
			guard let framework = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY),
				let createSymbol = dlsym(framework, "MTActuatorCreateFromDeviceID"),
				let openSymbol = dlsym(framework, "MTActuatorOpen"),
				let actuateSymbol = dlsym(framework, "MTActuatorActuate"),
				let device = Self.trackpadID(),
				let actuator = unsafeBitCast(createSymbol, to: Create.self)(device)?.takeRetainedValue(),
				unsafeBitCast(openSymbol, to: Open.self)(actuator) == 0
			else { return nil }
			self.actuator = actuator
			self.actuate = unsafeBitCast(actuateSymbol, to: Actuate.self)
		}

		/// The actuation IDs HapticKey uses: 3 a light tap, 4 a medium one, 6 the firm click.
		func actuate(_ strength: Strength) -> Bool {
			let id: Int32 = switch strength {
			case .light: 3
			case .medium: 4
			case .firm: 6
			}
			return actuate(actuator, id, 0, 1.0, 2.0) == 0
		}

		/// The first multitouch device with an ID: the built-in trackpad on a MacBook.
		private static func trackpadID() -> UInt64? {
			var iterator: io_iterator_t = 0
			guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &iterator) == KERN_SUCCESS
			else { return nil }
			defer { IOObjectRelease(iterator) }
			while true {
				let service = IOIteratorNext(iterator)
				guard service != 0 else { return nil }
				defer { IOObjectRelease(service) }
				if let id = IORegistryEntryCreateCFProperty(service, "Multitouch ID" as CFString, kCFAllocatorDefault, 0)?
					.takeRetainedValue() as? NSNumber {
					return id.uint64Value
				}
			}
		}
	}
}
