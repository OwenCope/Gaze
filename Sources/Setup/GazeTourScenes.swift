import AppKit
import SwiftUI

/// The unlock mark doing one thing, in a loop: the same drawing the lock screen uses.
struct UnlockMark: View {
	let motion: GazeFaceMotion
	var paused = false
	@State private var playback: GazeLessonPlayback?
	/// When the face was accepted: from there the brackets fold into the circle and the tick
	/// draws in, as on the lock screen, every time round the lesson's loop.
	@State private var acceptedAt: Double?
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		TimelineView(.animation(minimumInterval: 1.0 / 60, paused: paused || reduceMotion)) { context in
			let time = context.date.timeIntervalSinceReferenceDate
			var pose = reduceMotion ? GazeCompanionPose(face: motion.stillPose)
				: playback?.pose(at: time) ?? GazeCompanionPose()
			// Looking about only moves the head; blinks and mouths are for the prompts that ask.
			let _ = motion == .scanning ? { pose.face.eyesOpen = 1; pose.face.mouthOpen = 0 }() : ()
			// Held a beat as the face, folded, held as the tick, unfolded, then round again.
			let done = acceptedAt.map { start -> Double in
				if reduceMotion { return 10 }
				let beat = (time - start).truncatingRemainder(dividingBy: 3.2)
				return beat < 2.6 ? beat - 0.5 : 0.6 - (beat - 2.6) * 2.2
			}
			NativeGlyph(face: pose.face, tint: Preferences.shared.unlockAnimationColour.glyphTint,
				morph: done.map { min(1, max(0, $0 / 0.34)) } ?? 0,
				tick: done.map { min(1, max(0, ($0 - 0.26) / 0.3)) } ?? 0)
		}
		.onChange(of: motion, initial: true) { _, motion in
			let now = Date.timeIntervalSinceReferenceDate
			if playback == nil { playback = GazeLessonPlayback(motion: motion, at: now) } else { playback?.select(motion, at: now) }
			acceptedAt = motion == .accepted ? now : nil
		}
		.accessibilityHidden(true)
	}
}

/// A black tile like an app icon, for one mark.
struct TourTile<Content: View>: View {
	var side: CGFloat = 188
	@ViewBuilder let content: Content
	@Environment(\.colorScheme) private var colorScheme
	@Environment(\.accessibilityReduceTransparency) private var reduceTransparency

	/// Glass, like the window it sits in: dark in Dark Mode, light in Light Mode, with the
	/// desk behind it bending through. A solid black slab read as a hole in the picture.
	var body: some View {
		let shape = RoundedRectangle(cornerRadius: side * 0.26, style: .continuous)
		let dark = colorScheme == .dark
		content
			.frame(width: side, height: side)
			.background {
				if reduceTransparency {
					shape.fill(dark ? Color(white: 0.1) : Color(white: 0.96))
				} else {
					// Dark glass, really dark: lightly tinted, the desk's orange turned it brown.
					Color.clear.glassEffect(.regular.tint(dark ? .black.opacity(0.66) : .white.opacity(0.5)), in: shape)
				}
			}
	}
}

/// The card's top is the top of a Mac, at its real size, with Gaze unlocking it.
struct TourUnlockScene: View {
	// A little smaller and lower than real size, so the lid's top edge shows against the
	// backdrop and the Mac reads as a Mac rather than as the card's own top.
	var body: some View { MacTopUnlock(height: 460).tourFraming() }
}

/// The walkthrough's one scene after the welcome: this Mac, its own lid over its own wallpaper.
/// It never moves from page to page; only what is on its screen changes, blurring out and in,
/// so the walkthrough reads as one place rather than a stack of pictures.
struct TourMacStage: View {
	/// The walkthrough's page: 1 unlock, 2 moves, 3 approvals, 4 passwords, 5 apps, 6 away, 7 places, 8 you.
	let page: Int
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		ZStack(alignment: .top) {
			MacTopUnlock(height: 460, sequence: sequence).tourFraming()
			ZStack {
				onScreen
					.id(page)
					.transition(reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace))
			}
			// On the Mac's screen, under the panel's reach.
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.padding(.top, 96)
		}
		.animation(reduceMotion ? nil : .smooth(duration: 0.45), value: page)
	}

	private var sequence: MacTopUnlock.Sequence {
		switch page {
		case 1, 3, 4: .unlock
		case 2: .movements
		default: .rest
		}
	}

	@ViewBuilder private var onScreen: some View {
		switch page {
		// Beside the panel rather than under it, so the scan and what it answers read as
		// one moment side by side, both whole on the strip of screen that shows.
		case 3: TourApprovalCard().scaleEffect(0.7).offset(x: 196, y: 18)
		case 4: TourSignInCard().scaleEffect(0.66).offset(x: 196, y: 22)
		case 5: TourAppsScene().scaleEffect(0.82)
		case 6: TourAwayScene()
		case 7: TourPlacesScene().scaleEffect(0.74).offset(y: 14)
		case 8: TourWelcomeScene().scaleEffect(0.82)
		default: Color.clear
		}
	}

}

/// The rhythm of the panel's unlock sequence above: it looks for 2.4 s after a 1 s wait,
/// ticks, then rests. The cards below fill in on the tick, so the two read as one event.
private enum TourBeat {
	static let tick: Double = 3.4
	static let loop: Double = 7.4
}

/// A password field's dots arriving one by one, the way macOS fills one.
private struct TourPasswordDots: View {
	let count: Int
	var body: some View {
		HStack(spacing: 4) {
			ForEach(0..<9, id: \.self) { index in
				Circle().fill(.primary).frame(width: 6, height: 6)
					.opacity(index < count ? 1 : 0)
					.scaleEffect(index < count ? 1 : 0.4)
			}
		}
	}
}

/// A text field as macOS draws one: a soft rounded well, a placeholder until it has something.
private struct TourTextField<Content: View>: View {
	let placeholder: String
	let isEmpty: Bool
	var highlighted = false
	@ViewBuilder let content: Content
	var body: some View {
		ZStack(alignment: .leading) {
			Text(placeholder).foregroundStyle(.tertiary).opacity(isEmpty ? 1 : 0)
			content
		}
		.font(.system(size: 12))
		.padding(.horizontal, 10)
		.frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
		.background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
		.overlay {
			RoundedRectangle(cornerRadius: 9, style: .continuous)
				.strokeBorder(Color.accentColor.opacity(highlighted ? 0.8 : 0), lineWidth: 2)
		}
	}
}

/// A button as an alert draws one: a capsule across its share of the width.
private struct TourAlertButton: View {
	let title: String
	var prominent = false
	var pressed = false
	var body: some View {
		Text(title)
			.font(.system(size: 12, weight: .medium))
			.foregroundStyle(prominent ? Color.white : Color.primary)
			.frame(maxWidth: .infinity, minHeight: 28)
			.background(prominent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(0.1)), in: Capsule())
			.brightness(pressed ? -0.12 : 0)
			.scaleEffect(pressed ? 0.96 : 1)
	}
}

/// Approve with a look: macOS's own password dialog over the desktop, and the password going
/// in on its own as the panel above ticks; then it closes, as it does when it's allowed.
struct TourApprovalCard: View {
	@State private var shown = false
	@State private var filled = 0
	@State private var pressed = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.colorScheme) private var colorScheme

	private static let settingsIcon = NSWorkspace.shared.icon(forFile: "/System/Applications/System Settings.app")

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			ZStack(alignment: .bottomTrailing) {
				Image(nsImage: Self.settingsIcon).resizable().interpolation(.high).frame(width: 52, height: 52)
				Image(systemName: "lock.fill")
					.font(.system(size: 9, weight: .bold))
					.foregroundStyle(.white)
					.frame(width: 20, height: 20)
					.background(Color(white: 0.18), in: Circle())
					.overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5))
					.offset(x: 3, y: 3)
			}
			VStack(alignment: .leading, spacing: 4) {
				Text(tr("System Settings", "系统设置")).font(.system(size: 13, weight: .bold))
				Text(tr("System Settings is trying to modify your settings. Enter your password to allow this.",
					"“系统设置”正在尝试修改你的设置。输入密码以允许此操作。"))
					.font(.system(size: 11)).foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			TourTextField(placeholder: tr("Password", "密码"), isEmpty: filled == 0, highlighted: true) {
				HStack {
					TourPasswordDots(count: filled)
					Spacer(minLength: 0)
					Image(systemName: "faceid")
						.font(.system(size: 13, weight: .semibold))
						.foregroundStyle(.green)
						.opacity(filled > 0 ? 1 : 0)
						.scaleEffect(filled > 0 ? 1 : 0.5)
				}
			}
			HStack(spacing: 8) {
				TourAlertButton(title: tr("Cancel", "取消"))
				TourAlertButton(title: tr("Modify Settings", "修改设置"), prominent: true, pressed: pressed)
			}
			.padding(.top, 2)
		}
		.padding(20)
		.frame(width: 272)
		.background {
			Color.clear.glassEffect(.regular.tint(colorScheme == .dark ? .black.opacity(0.42) : .white.opacity(0.6)),
				in: RoundedRectangle(cornerRadius: 26, style: .continuous))
		}
		.opacity(shown ? 1 : 0)
		.scaleEffect(shown ? 1 : 0.94)
		.blur(radius: shown ? 0 : 6)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(tr("An administrator password prompt, filled after a face check.", "管理员密码提示，在面容验证后自动填入。"))
		.task { await loop() }
	}

	private func loop() async {
		guard !reduceMotion else { shown = true; filled = 9; return }
		do {
			while true {
				filled = 0; pressed = false
				withAnimation(.smooth(duration: 0.45)) { shown = true }
				try await Task.sleep(for: .seconds(TourBeat.tick))
				for count in 1...9 {
					withAnimation(.snappy(duration: 0.16)) { filled = count }
					try await Task.sleep(for: .seconds(0.04))
				}
				try await Task.sleep(for: .seconds(0.35))
				withAnimation(.snappy(duration: 0.14)) { pressed = true }
				try await Task.sleep(for: .seconds(0.16))
				withAnimation(.smooth(duration: 0.4)) { shown = false; pressed = false }
				try await Task.sleep(for: .seconds(max(0.5, TourBeat.loop - TourBeat.tick - 1.05)))
			}
		} catch {}
	}
}

/// Passwords, filled for you: a browser window on a sign-in page. Gaze offers the login under
/// the email field, and as the panel ticks both fields fill and the page signs in.
struct TourSignInCard: View {
	@State private var offered = false
	@State private var filled = false
	@State private var pressed = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.colorScheme) private var colorScheme

	private var email: String { "\(MacAccount.firstName.lowercased())@icloud.com" }

	var body: some View {
		VStack(spacing: 0) {
			// The window's bar: its three buttons and the address.
			ZStack {
				HStack(spacing: 7) {
					ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18), Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) {
						Circle().fill($0).frame(width: 11, height: 11)
					}
					Spacer()
				}
				HStack(spacing: 5) {
					Image(systemName: "lock.fill").font(.system(size: 9, weight: .semibold))
					Text("icloud.com").font(.system(size: 11, weight: .medium))
				}
				.foregroundStyle(.secondary)
				.frame(width: 160, height: 24)
				.background(.primary.opacity(0.07), in: Capsule())
			}
			.padding(.horizontal, 14)
			.frame(height: 42)

			// The page.
			VStack(spacing: 10) {
				Text(tr("Sign in", "登录")).font(.system(size: 17, weight: .bold))
					.padding(.bottom, 2)
				TourTextField(placeholder: tr("Email", "电子邮件"), isEmpty: !filled, highlighted: offered && !filled) {
					Text(filled ? email : "").foregroundStyle(.primary)
				}
				.overlay(alignment: .top) { suggestion.offset(y: 33).zIndex(1) }
				.zIndex(1)
				TourTextField(placeholder: tr("Password", "密码"), isEmpty: !filled) {
					TourPasswordDots(count: filled ? 9 : 0)
				}
				TourAlertButton(title: tr("Continue", "继续"), prominent: true, pressed: pressed)
					.padding(.top, 4)
			}
			.padding(.horizontal, 26)
			.padding(.vertical, 20)
			.frame(maxWidth: .infinity)
			.background(colorScheme == .dark ? Color(white: 0.13) : .white)
		}
		.frame(width: 330)
		.background(colorScheme == .dark ? Color(white: 0.2) : Color(white: 0.95))
		.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
		.overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
		.shadow(color: .black.opacity(0.28), radius: 24, y: 12)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(tr("A website's sign-in, filled after a face check.", "网站登录表单，在面容验证后自动填写。"))
		.task { await loop() }
	}

	/// Gaze's offer under the email field: the login, and the face it waits for.
	private var suggestion: some View {
		HStack(spacing: 9) {
			Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 24, height: 24)
			VStack(alignment: .leading, spacing: 1) {
				Text(email).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.primary)
				Text(tr("Fill with Gaze", "用 Gaze 填充")).font(.system(size: 10)).foregroundStyle(.secondary)
			}
			Spacer(minLength: 6)
			Image(systemName: "faceid").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.accentColor)
		}
		.padding(.horizontal, 10)
		.frame(height: 42)
		.frame(maxWidth: .infinity)
		.background {
			Color.clear.glassEffect(.regular.tint(colorScheme == .dark ? .black.opacity(0.3) : .white.opacity(0.7)),
				in: RoundedRectangle(cornerRadius: 12, style: .continuous))
		}
		.shadow(color: .black.opacity(0.18), radius: 10, y: 5)
		.opacity(offered ? 1 : 0)
		.offset(y: offered ? 0 : -6)
		.allowsHitTesting(false)
	}

	private func loop() async {
		guard !reduceMotion else { filled = true; return }
		do {
			while true {
				filled = false; pressed = false
				try await Task.sleep(for: .seconds(1.0))
				withAnimation(.smooth(duration: 0.35)) { offered = true }
				try await Task.sleep(for: .seconds(TourBeat.tick - 1.0))
				withAnimation(.smooth(duration: 0.3)) { offered = false; filled = true }
				try await Task.sleep(for: .seconds(0.5))
				withAnimation(.snappy(duration: 0.14)) { pressed = true }
				try await Task.sleep(for: .seconds(0.18))
				withAnimation(.snappy(duration: 0.2)) { pressed = false }
				try await Task.sleep(for: .seconds(max(0.5, TourBeat.loop - TourBeat.tick - 0.68)))
			}
		} catch {}
	}
}

/// Only where you trust: a drawn map with a trusted place on it. The Mac walks out of it and
/// Gaze pauses; it comes back and Gaze is on again.
struct TourPlacesScene: View {
	@State private var away = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		ZStack(alignment: .bottomLeading) {
			PlaceMapArt(seed: 42, ring: 0.36, dotOffset: away ? CGSize(width: 0.3, height: 0.18) : .zero)
				.frame(width: 520, height: 300)
			HStack(spacing: 8) {
				Image(systemName: away ? "pause.circle.fill" : "checkmark.circle.fill")
					.font(.system(size: 17, weight: .semibold))
					.symbolRenderingMode(.palette)
					.foregroundStyle(.white, away ? Color.orange : Color.green)
					.contentTransition(.symbolEffect(.replace))
				VStack(alignment: .leading, spacing: 1) {
					Text(away ? tr("Paused here", "在此处暂停") : tr("Gaze is active here", "Gaze 在此处启用"))
						.font(.system(size: 14, weight: .semibold))
					Text(away ? tr("Café Wi-Fi isn't trusted", "咖啡店 Wi-Fi 未被信任") : tr("Home", "家"))
						.font(.system(size: 12)).foregroundStyle(.secondary)
				}
				.contentTransition(.opacity)
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 9)
			.glassEffect(.regular, in: .capsule)
			.padding(16)
		}
		.environment(\.colorScheme, .dark)
		.clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
		.shadow(color: .black.opacity(0.25), radius: 20, y: 10)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(tr("A map: Gaze is on at home, and pauses when the Mac leaves.", "地图：Gaze 在家时启用，Mac 离开时暂停。"))
		.task {
			guard !reduceMotion else { return }
			do {
				while true {
					try await Task.sleep(for: .seconds(2.2))
					withAnimation(.smooth(duration: 1.1)) { away = true }
					try await Task.sleep(for: .seconds(2.6))
					withAnimation(.smooth(duration: 1.1)) { away = false }
				}
			} catch {}
		}
	}
}

/// Locks when you leave: the screen goes dark and locks as you walk away, and wakes again.
struct TourAwayScene: View {
	@State private var away = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		ZStack {
			// The Mac's screen dimming, over the whole of it that shows.
			Color.black.opacity(away ? 0.72 : 0)
				.padding(.top, -60)
			VStack(spacing: 8) {
				Image(systemName: away ? "lock.fill" : "figure.walk")
					.font(.system(size: 34, weight: .semibold))
					.foregroundStyle(.white)
					.contentTransition(.symbolEffect(.replace))
				Text(away ? tr("Locked when you left", "你离开时已锁定") : tr("Stepping away", "正在离开"))
					.font(.system(size: 13, weight: .semibold))
					.foregroundStyle(.white.opacity(0.85))
					.contentTransition(.opacity)
			}
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(tr("The Mac locking itself as you walk away.", "你离开时 Mac 自动锁定。"))
		.task {
			guard !reduceMotion else { away = true; return }
			do {
				while true {
					try await Task.sleep(for: .seconds(1.6))
					withAnimation(.smooth(duration: 0.9)) { away = true }
					try await Task.sleep(for: .seconds(2.6))
					withAnimation(.smooth(duration: 0.6)) { away = false }
				}
			} catch {}
		}
	}
}

private extension View {
	/// Every tour Mac at one size and place: a little under real size and lowered, so the lid's
	/// top edge shows against the desk and Back and Close sit on the desk above it, clear of
	/// the lid.
	func tourFraming() -> some View {
		scaleEffect(0.84, anchor: .top).padding(.top, 58)
	}
}

/// The same Mac, with Gaze asking for the movements it asks for at the lock screen.
struct TourMovementsScene: View {
	var body: some View { MacTopUnlock(height: 460, sequence: .movements).tourFraming() }
}

/// The face, and then the lock it is kept behind: one tile, one thing at a time.
struct TourPrivacyScene: View {
	@State private var locked = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		TourTile(side: 200) {
			ZStack {
				UnlockMark(motion: .scanning)
					.frame(width: 120, height: 120)
					.scaleEffect(locked ? 0.6 : 1)
					.opacity(locked ? 0 : 1)
					.blur(radius: locked ? 6 : 0)
				Image(systemName: "lock.fill")
					.font(.system(size: 78, weight: .semibold))
					.foregroundStyle(Preferences.shared.unlockAnimationColour.glyphTint)
					.scaleEffect(locked ? 1 : 1.4)
					.opacity(locked ? 1 : 0)
					.blur(radius: locked ? 0 : 6)
			}
		}
		.padding(.top, 36)
		.frame(maxHeight: .infinity, alignment: .top)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(tr("Your face, kept locked on this Mac.", "你的面容，锁在这台 Mac 上。"))
		.task {
			if reduceMotion { locked = true; return }
			do {
				while true {
					try await Task.sleep(for: .seconds(1.6))
					withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) { locked = true }
					try await Task.sleep(for: .seconds(2.4))
					withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { locked = false }
				}
			} catch {}
		}
	}
}

/// Real apps from this Mac, locked one after another, then one let open.
struct TourAppsScene: View {
	private enum Step: Int { case open, one, two, three, looking, let_ }
	@State private var step = Step.open
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	/// The Mac's own icon style (tinted, clear or dark), as App Lock draws icons; the app hands
	/// it over at launch so this scene doesn't pull Settings in with it.
	nonisolated(unsafe) static var iconStyle: ((NSImage, Bool) -> NSImage)?
	@Environment(\.colorScheme) private var colorScheme

	private static let icons: [NSImage] = ["com.apple.Notes", "com.apple.MobileSMS", "com.apple.Photos"].compactMap {
		NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0).map { NSWorkspace.shared.icon(forFile: $0.path) }
	}

	var body: some View {
		// As the App Lock page draws them: in the Mac's own icon style, on a glass dock, each
		// with the small dark glass disc that holds its padlock.
		HStack(spacing: 26) {
			ForEach(Self.icons.indices, id: \.self) { index in
				let locked = step.rawValue > index
				let opened = step == .let_ && index == 1
				let side: CGFloat = 132
				let badge = side * 0.36
				Image(nsImage: Self.iconStyle?(Self.icons[index], colorScheme == .dark) ?? Self.icons[index])
					.resizable().interpolation(.high)
					.frame(width: side, height: side)
					.shadow(color: .black.opacity(0.2), radius: side * 0.05, y: side * 0.025)
					.overlay(alignment: .bottomTrailing) {
						Image(systemName: opened ? "lock.open.fill" : "lock.fill")
							.contentTransition(.symbolEffect(.replace))
							.font(.system(size: badge * 0.46, weight: .semibold))
							.foregroundStyle(.white)
							.frame(width: badge, height: badge)
							.glassEffect(.regular.tint(opened ? Color.accentColor.opacity(0.6) : .black.opacity(0.35)), in: Circle())
							.environment(\.colorScheme, .dark)
							.scaleEffect(locked ? 1 : 0.3)
							.opacity(locked ? 1 : 0)
							.offset(x: badge * 0.25, y: badge * 0.2)
					}
					.offset(y: opened ? -10 : 0)
			}
		}
		.padding(.horizontal, 26)
		.padding(.vertical, 20)
		.background {
			Color.clear.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 40, style: .continuous))
		}
		.padding(.top, 20)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(tr("Three apps lock, and one opens for your face.", "三个应用被锁定，其中一个认出你的面容后打开。"))
		.task {
			if reduceMotion { step = .three; return }
			do {
				while true {
					try await Task.sleep(for: .seconds(0.7))
					for next in [Step.one, .two, .three] {
						withAnimation(.spring(response: 0.34, dampingFraction: 0.64)) { step = next }
						try await Task.sleep(for: .seconds(0.22))
					}
					try await Task.sleep(for: .seconds(1.5))
					withAnimation(.spring(response: 0.42, dampingFraction: 0.7)) { step = .let_ }
					try await Task.sleep(for: .seconds(2.2))
					withAnimation(.easeOut(duration: 0.3)) { step = .open }
				}
			} catch {}
		}
	}
}

/// The switch itself, off until somebody turns it on.
struct TourChoiceScene: View {
	@State private var isOn = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		HStack(spacing: 18) {
			GazeTile(side: 60, tint: isOn ? nil : .white.opacity(0.5))
			VStack(alignment: .leading, spacing: 3) {
				Text(tr("Unlock my Mac", "解锁我的 Mac"))
					.font(.system(size: 20, weight: .semibold))
					.foregroundStyle(.white)
				Text(isOn ? tr("With your face", "使用你的面容") : tr("Off", "已关闭"))
					.font(.system(size: 14))
					.foregroundStyle(.white.opacity(0.7))
					.contentTransition(.opacity)
			}
			Spacer(minLength: 0)
			Toggle(tr("Unlock my Mac", "解锁我的 Mac"), isOn: $isOn)
				.labelsHidden()
				.toggleStyle(.switch)
				.controlSize(.extraLarge)
				.tint(Color.accentColor)
		}
		.padding(.horizontal, 24)
		.frame(width: 440, height: 104)
		// Behind the row, not on it: glass applied to the row bent its own words into ghost
		// copies along its edges.
		.background {
			Color.clear.glassEffect(.clear.tint(.black.opacity(0.3)), in: RoundedRectangle(cornerRadius: 34, style: .continuous))
		}
		.padding(.top, 16)
		.allowsHitTesting(false)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(tr("The Unlock my Mac switch.", "“解锁我的 Mac”开关。"))
		.task {
			if reduceMotion { return }
			do {
				while true {
					try await Task.sleep(for: .seconds(1.4))
					withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) { isOn = true }
					try await Task.sleep(for: .seconds(2.6))
					withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) { isOn = false }
				}
			} catch {}
		}
	}
}

/// What the password is for: Gaze knows the face, then hands the password to macOS.
struct TourPasswordScene: View {
	var body: some View { MacTopUnlock(height: 460, sequence: .password).tourFraming() }
}

/// How setup went: the same tick, or the same shake, the lock screen gives.
struct TourResultScene: View {
	let failed: Bool
	@State private var landed = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		TourTile {
			NotchFaceMark(phase: !landed ? .scanning : failed ? .notRecognised : .success, usesNativeAnimation: true,
				colour: Preferences.shared.unlockAnimationColour)
				.frame(width: 104, height: 104)
		}
		.padding(.top, 16)
		.accessibilityHidden(true)
		.task {
			if !reduceMotion { do { try await Task.sleep(for: .seconds(0.5)) } catch { return } }
			landed = true
		}
	}
}

/// The first page: the person this Mac belongs to, by the picture and name its login window
/// uses, with Gaze's Face ID tile pinned to the picture.
struct TourWelcomeScene: View {
	var body: some View {
		VStack {
			Spacer(minLength: 0)
			portrait
				.frame(width: 150, height: 150)
				.clipShape(Circle())
				.shadow(color: .black.opacity(0.28), radius: 24, y: 12)
				.overlay(alignment: .bottomTrailing) {
					GazeTile(side: 50)
						.offset(x: 4, y: 4)
				}
				.accessibilityLabel(tr("Your account picture", "你的账户头像"))
			Spacer(minLength: 0)
		}
		.padding(.top, 30)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}

	@ViewBuilder private var portrait: some View {
		if let picture = MacAccount.picture {
			Image(nsImage: picture).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
		} else {
			// No account picture: the first letter of the name, as the login window draws it.
			ZStack {
				LinearGradient(colors: [Color(white: 0.62), Color(white: 0.42)], startPoint: .top, endPoint: .bottom)
				Text(String(MacAccount.firstName.prefix(1)).uppercased())
					.font(.system(size: 64, weight: .semibold, design: .rounded))
					.foregroundStyle(.white)
			}
		}
	}
}
