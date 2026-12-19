import AppKit
import CoreLocation
import CoreWLAN
import Foundation
import Observation

/// A place where face unlock may run: a point and how far around it counts.
struct TrustedPlace: Codable, Identifiable, Equatable, Sendable {
	var id = UUID()
	var name: String
	var latitude: Double
	var longitude: Double
	/// Metres.
	var radius: Double

	var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}

/// Places: face unlock only at the places and on the networks you trust.
///
/// Off, it changes nothing. On, Gaze unlocks only on a trusted Wi-Fi network or inside a
/// trusted place's radius; anywhere else it stands aside and the Mac asks for its password as
/// it always did. It can only ever make unlocking stricter, never easier, so a missing location
/// or an unknown network counts as untrusted.
///
/// Location is asked for once, when Places is turned on: macOS also needs it to say which
/// Wi-Fi network this is. Nothing about where you are leaves the Mac.
@Observable @MainActor
final class PlacesGuard: NSObject, CLLocationManagerDelegate {
	static let shared = PlacesGuard()

	private let defaults = UserDefaults.standard
	private enum Key {
		static let enabled = "placesEnabled"
		static let places = "placesTrusted"
		static let networks = "placesTrustedNetworks"
	}

	var isEnabled: Bool {
		didSet {
			defaults.set(isEnabled, forKey: Key.enabled)
			if isEnabled { requestAccessIfNeeded(); refresh() }
		}
	}
	var places: [TrustedPlace] {
		didSet { defaults.set(try? JSONEncoder().encode(places), forKey: Key.places) }
	}
	var networks: [String] {
		didSet { defaults.set(networks, forKey: Key.networks) }
	}

	/// Where the Mac is, as last told, and the Wi-Fi network it is on.
	private(set) var location: CLLocation?
	private(set) var network: String?
	private(set) var authorization: CLAuthorizationStatus

	@ObservationIgnored private let manager = CLLocationManager()
	@ObservationIgnored private var timer: Timer?

	override private init() {
		isEnabled = defaults.bool(forKey: Key.enabled)
		places = (defaults.data(forKey: Key.places)).flatMap { try? JSONDecoder().decode([TrustedPlace].self, from: $0) } ?? []
		networks = defaults.stringArray(forKey: Key.networks) ?? []
		authorization = manager.authorizationStatus
		super.init()
		manager.delegate = self
		manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
	}

	/// Starts keeping track: now, and every few minutes while Places is on.
	func start() {
		refresh()
		// Checked again the moment the Mac locks or wakes, when it is most likely to have moved.
		DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { PlacesGuard.shared.refresh() }
		}
		NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
			MainActor.assumeIsolated { PlacesGuard.shared.refresh() }
		}
		timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
			MainActor.assumeIsolated { PlacesGuard.shared.refresh() }
		}
	}

	// MARK: - The rule

	/// Whether face unlock may run here.
	var allowsUnlock: Bool { !isEnabled || isTrustedHere }

	/// On a trusted network, or inside a trusted place.
	var isTrustedHere: Bool { trustedNetworkHere != nil || trustedPlaceHere != nil }

	/// Read live each time, never from the last check: the Mac may have moved since.
	var trustedNetworkHere: String? {
		guard let live = CWWiFiClient.shared().interface()?.ssid(), networks.contains(live) else { return nil }
		return live
	}

	var trustedPlaceHere: TrustedPlace? {
		// Only a recent fix: one from before the lid closed says nothing about where it opened.
		guard let location, Date().timeIntervalSince(location.timestamp) < 10 * 60 else { return nil }
		// The fix's own uncertainty counts against it, not for it: a vague fix on the edge of a
		// place is not inside it.
		return places.first { $0.location.distance(from: location) + location.horizontalAccuracy <= $0.radius + 50 }
	}

	/// What the menu bar and Settings say about here.
	var hereDescription: String? {
		if let place = trustedPlaceHere { return place.name }
		if let network = trustedNetworkHere { return network }
		return network
	}

	// MARK: - Changing what is trusted

	func trustCurrentNetwork() {
		guard let network, !networks.contains(network) else { return }
		networks.append(network)
	}

	func forget(network: String) { networks.removeAll { $0 == network } }

	func addCurrentLocation(name: String, radius: Double) {
		guard let location else { return }
		places.append(TrustedPlace(name: name, latitude: location.coordinate.latitude,
			longitude: location.coordinate.longitude, radius: radius))
	}

	func forget(place: TrustedPlace) { places.removeAll { $0.id == place.id } }

	// MARK: - Finding out where this is

	func refresh() {
		network = CWWiFiClient.shared().interface()?.ssid()
		guard isEnabled, authorization == .authorizedAlways || authorization == .authorized else { return }
		manager.requestLocation()
	}

	func requestAccessIfNeeded() {
		if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
	}

	nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
		let status = manager.authorizationStatus
		Task { @MainActor in
			self.authorization = status
			self.refresh()
		}
	}

	nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
		guard let latest = locations.last else { return }
		Task { @MainActor in self.location = latest }
	}

	nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
