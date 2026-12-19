import CoreLocation
import SwiftUI

/// Settings › Places: face unlock only on the networks and at the places you trust.
///
/// A map of where this Mac is, with what Gaze is doing here on it; the switch; the networks
/// you trust; the places you trust. Each place is a small map of itself.
struct PlacesSection: View {
	@State private var places = PlacesGuard.shared
	@State private var adding = false
	@Environment(\.concentricCorners) private var concentric

	var body: some View {
		VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
			PlacesHero(here: places.location, status: status, radius: Theme.thumbnailRadius(concentric) + 6)

			SettingsSection(info: tr("Gaze unlocks only on networks and at places you trust. Everywhere else your Mac asks for its password, as usual. Your location never leaves this Mac.",
				"Gaze 只在你信任的网络和地点解锁。在其他地方，Mac 会像平常一样要求输入密码。你的位置绝不会离开这台 Mac。")) {
				SettingToggle(title: tr("Only at places you trust", "仅在信任的地点"),
					detail: tr("Everywhere else, your Mac asks for its password", "在其他地方，Mac 会要求输入密码"),
					symbol: "location.fill", isOn: Binding(get: { places.isEnabled },
						set: { on in withAnimation(.smooth) { places.isEnabled = on } }))
			}

			if places.isEnabled {
				networks.transition(.opacity.combined(with: .move(edge: .top)))
				trustedPlaces.transition(.opacity.combined(with: .move(edge: .top)))
			}
		}
		.sheet(isPresented: $adding) { AddPlaceSheet(isPresented: $adding) }
	}

	// MARK: - Networks

	private var networks: some View {
		SettingsSection(title: tr("Networks", "网络")) {
			let current = places.network
			let others = places.networks.filter { $0 != current }
			if let current {
				let trusted = places.networks.contains(current)
				PlaceListRow(title: current,
					detail: trusted ? tr("Connected · Trusted", "已连接 · 已信任") : tr("Connected · Not trusted", "已连接 · 未信任"),
					trusted: trusted) {
					Image(systemName: "wifi").font(.system(size: 15, weight: .semibold))
				} trailing: {
					Button(trusted ? tr("Forget", "忘记") : tr("Trust", "信任")) {
						withAnimation(.smooth) { trusted ? places.forget(network: current) : places.trustCurrentNetwork() }
					}
					.gazeButton(trusted ? .standard : .primary).fixedSize()
				}
			} else if others.isEmpty {
				PlaceListRow(title: tr("Not on Wi-Fi", "未连接 Wi-Fi"),
					detail: tr("Join a network to trust it", "连接一个网络即可信任它"), trusted: false) {
					Image(systemName: "wifi.slash").font(.system(size: 15, weight: .semibold))
				} trailing: { EmptyView() }
			}
			ForEach(others, id: \.self) { network in
				RowDivider()
				PlaceListRow(title: network, detail: tr("Trusted", "已信任"), trusted: true) {
					Image(systemName: "wifi").font(.system(size: 15, weight: .semibold))
				} trailing: {
					Button(tr("Forget", "忘记")) { withAnimation(.smooth) { places.forget(network: network) } }
						.gazeButton().fixedSize()
				}
			}
		}
	}

	// MARK: - Places

	private var trustedPlaces: some View {
		SettingsSection(title: tr("Places", "地点")) {
			ForEach(places.places) { place in
				let isHere = places.trustedPlaceHere?.id == place.id
				PlaceListRow(title: place.name,
					detail: isHere ? tr("Within \(PlaceRadius.label(place.radius)) · You're here", "\(PlaceRadius.label(place.radius)) 内 · 你在这里")
						: tr("Within \(PlaceRadius.label(place.radius))", "\(PlaceRadius.label(place.radius)) 内"),
					trusted: isHere) {
					PlaceMap(latitude: place.latitude, longitude: place.longitude, radius: place.radius, span: 6)
				} trailing: {
					Button(tr("Forget", "忘记")) { withAnimation(.smooth) { places.forget(place: place) } }
						.gazeButton().fixedSize()
				}
				RowDivider()
			}
			PlaceListRow(title: tr("Add current location", "添加当前位置"), detail: locationDetail, trusted: false) {
				Image(systemName: "plus").font(.system(size: 15, weight: .semibold))
			} trailing: {
				Button(tr("Add…", "添加…")) { adding = true }
					.gazeButton(.primary).fixedSize()
					.disabled(places.location == nil)
			}
		}
	}

	// MARK: - Words

	private var status: PlacesHero.Status {
		guard places.isEnabled else { return .off }
		if let here = places.trustedPlaceHere?.name ?? places.trustedNetworkHere { return .active(here) }
		return .paused(places.network)
	}

	private var locationDetail: String {
		switch places.authorization {
		case .denied, .restricted:
			return tr("Allow Gaze in System Settings › Privacy & Security › Location Services", "请在“系统设置”›“隐私与安全性”›“定位服务”中允许 Gaze")
		case .notDetermined:
			return tr("Gaze will ask to use your location", "Gaze 会请求使用你的位置")
		default:
			return places.location == nil ? tr("Finding where this Mac is…", "正在确定这台 Mac 的位置…")
				: tr("Trust where this Mac is now", "信任这台 Mac 现在所在的位置")
		}
	}
}

/// The map of where this Mac is, and what Gaze is doing here in a glass badge on top.
private struct PlacesHero: View {
	enum Status: Equatable {
		case off, active(String), paused(String?)
	}

	let here: CLLocation?
	let status: Status
	let radius: CGFloat

	var body: some View {
		ZStack(alignment: .bottomLeading) {
			Group {
				if let here {
					PlaceMap(latitude: here.coordinate.latitude, longitude: here.coordinate.longitude,
						radius: 150, span: 10, showsDot: true)
				} else {
					PlaceMapArt(seed: 7, showsDot: false)
				}
			}
			.frame(height: 190)
			.frame(maxWidth: .infinity)
			.clipped()

			badge.padding(14)
		}
		.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
		.animation(.smooth, value: status)
		.accessibilityElement(children: .combine)
	}

	private var badge: some View {
		HStack(spacing: 8) {
			Image(systemName: symbol)
				.font(.system(size: 15, weight: .semibold))
				.symbolRenderingMode(.palette)
				.foregroundStyle(.white, colour)
				.contentTransition(.symbolEffect(.replace))
			VStack(alignment: .leading, spacing: 1) {
				Text(title).font(.system(size: 13, weight: .semibold))
				if let detail { Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary) }
			}
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 8)
		.glassEffect(.regular, in: .capsule)
		.environment(\.colorScheme, .dark)
	}

	private var symbol: String {
		switch status {
		case .off: "location.slash.circle.fill"
		case .active: "checkmark.circle.fill"
		case .paused: "pause.circle.fill"
		}
	}

	private var colour: Color {
		switch status {
		case .off: .gray
		case .active: .green
		case .paused: .orange
		}
	}

	private var title: String {
		switch status {
		case .off: tr("Places is off", "地点已关闭")
		case .active: tr("Gaze is active here", "Gaze 在此处启用")
		case .paused: tr("Paused here", "在此处暂停")
		}
	}

	private var detail: String? {
		switch status {
		case .off: tr("Gaze unlocks wherever your Mac is", "无论 Mac 在哪里，Gaze 都会解锁")
		case .active(let name): name
		case .paused(let network): network.map { tr("\($0) isn't trusted", "\($0) 未被信任") } ?? tr("Not a place you trust", "不是你信任的地点")
		}
	}
}

/// One row: a small square on the left (a map, or a glyph), the name and a line under it.
private struct PlaceListRow<Leading: View, Trailing: View>: View {
	let title: String
	let detail: String
	let trusted: Bool
	@ViewBuilder let leading: Leading
	@ViewBuilder let trailing: Trailing

	var body: some View {
		HStack(spacing: 12) {
			ZStack {
				RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.08))
				leading.foregroundStyle(trusted ? Color.green : Theme.secondaryLabel)
			}
			.frame(width: 40, height: 40)
			.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
			VStack(alignment: .leading, spacing: 2) {
				Text(title).font(Typography.row).foregroundStyle(Theme.label).lineLimit(1)
				Text(detail).font(Typography.detail).foregroundStyle(Theme.secondaryLabel).lineLimit(2)
			}
			Spacer(minLength: 8)
			trailing
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 10)
	}
}

/// The choices for how far around a place counts.
enum PlaceRadius {
	static let choices: [Double] = [50, 100, 250, 500, 1000]
	static func label(_ metres: Double) -> String {
		metres >= 1000 ? String(format: "%g km", metres / 1000) : "\(Int(metres)) m"
	}
}

/// A place's map: drawn, never fetched (see `PlaceMapArt`), with its radius to scale.
private struct PlaceMap: View {
	let latitude: Double
	let longitude: Double
	let radius: Double
	/// How many radii across the map shows.
	var span: Double = 4
	var showsDot = false

	var body: some View {
		let metres = max(300, radius * span)
		PlaceMapArt(seed: PlaceMapArt.seed(latitude: latitude, longitude: longitude),
			ring: CGFloat(radius * 2 / metres), showsDot: true)
	}
}

/// Add current location: the map of where the Mac is with the radius drawn on it, a name,
/// how far around it counts.
private struct AddPlaceSheet: View {
	@Binding var isPresented: Bool
	@State private var places = PlacesGuard.shared
	@State private var name = ""
	@State private var radius: Double = 100

	var body: some View {
		VStack(spacing: 18) {
			Group {
				if let location = places.location {
					PlaceMap(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
						radius: radius, span: 3.2, showsDot: true)
						.animation(.smooth, value: radius)
				} else {
					Color.primary.opacity(0.08)
				}
			}
			.frame(height: 170)
			.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

			Text(tr("Add current location", "添加当前位置"))
				.font(.title3.weight(.semibold))

			VStack(spacing: 0) {
				HStack {
					Text(tr("Name", "名称")).font(Typography.row)
					Spacer()
					TextField(tr("Home", "家"), text: $name)
						.textFieldStyle(.plain)
						.multilineTextAlignment(.trailing)
						.frame(maxWidth: 200)
				}
				.padding(.horizontal, 16).padding(.vertical, 13)
				RowDivider()
				VStack(alignment: .leading, spacing: 10) {
					Text(tr("Within", "范围")).font(Typography.row)
					SettingsSegments(title: tr("Within", "范围"), values: PlaceRadius.choices, selection: $radius, width: 316) {
						PlaceRadius.label($0)
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(.horizontal, 16).padding(.vertical, 13)
			}
			.background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

			VStack(spacing: 8) {
				Button {
					let trimmed = name.trimmingCharacters(in: .whitespaces)
					places.addCurrentLocation(name: trimmed.isEmpty ? tr("Location \(places.places.count + 1)", "位置 \(places.places.count + 1)") : trimmed,
						radius: radius)
					isPresented = false
				} label: {
					Text(tr("Trust this place", "信任这个地点")).frame(maxWidth: .infinity)
				}
				.keyboardShortcut(.defaultAction)
				.buttonStyle(.borderedProminent)
				.buttonBorderShape(.capsule)
				.controlSize(.extraLarge)
				.disabled(places.location == nil)

				Button(tr("Cancel", "取消")) { isPresented = false }
					.keyboardShortcut(.cancelAction)
					.buttonStyle(.plain)
					.foregroundStyle(Theme.secondaryLabel)
					.padding(.vertical, 4)
			}
		}
		.padding(22)
		.frame(width: 380)
	}
}
