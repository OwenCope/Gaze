import AppKit
import SwiftUI

/// General's Updates: one row while there is nothing to do, and the new version in full when
/// there is.
///
/// The button that starts an update is also its progress bar. A separate bar meant the thing
/// just clicked disappeared, and something else turned up to be watched instead.
struct UpdatesCard<Desk: View>: View {
	let version: String
	let releases: ReleaseUpdateChecker
	/// The desktop picture behind the new version's icon.
	@ViewBuilder let desk: Desk

	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	var body: some View {
		SettingsSection(title: tr("Updates", "更新")) {
			if let release {
				offer(release)
			} else {
				standing
			}
		}
		.animation(reduceMotion ? nil : .smooth(duration: 0.35), value: release)
	}

	// MARK: - Nothing to install

	private var standing: some View {
		HStack(spacing: 14) {
			GazeTile(symbol: failed ? "exclamationmark" : nil, tint: failed ? Theme.warning : nil)
			VStack(alignment: .leading, spacing: 2) {
				Text(title).font(Typography.heroTitle).foregroundStyle(Theme.label)
				Text(detail).font(Typography.detail).foregroundStyle(Theme.secondaryLabel)
					.fixedSize(horizontal: false, vertical: true)
			}
			.contentTransition(.opacity)
			Spacer(minLength: 12)
			Button(checkTitle) { Task { await releases.check() } }
				.gazeButton()
				.environment(\.settingsRowControl, true)
				.fixedSize()
				.disabled(releases.state == .checking)
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 14)
	}

	private var failed: Bool {
		if case .failed = releases.state { true } else { false }
	}

	private var title: String {
		switch releases.state {
		case .checking: tr("Checking for updates", "正在检查更新")
		case .upToDate: tr("Gaze is up to date", "Gaze 已是最新版本")
		case .failed: tr("Couldn’t check for updates", "无法检查更新")
		default: "Gaze"
		}
	}

	private var detail: String {
		// The raw answer from the server stays in the log, not on screen.
		if case .failed = releases.state { return tr("Check your connection, then try again.", "请检查网络连接，然后重试。") }
		return tr("Version \(version)", "版本 \(version)")
	}

	private var checkTitle: String {
		switch releases.state {
		case .checking: tr("Checking…", "正在检查…")
		case .failed: tr("Retry", "重试")
		default: tr("Check for Updates", "检查更新")
		}
	}

	// MARK: - A new version

	private var release: ReleaseUpdateChecker.Release? {
		if case .available(let release) = releases.state { release } else { nil }
	}

	private func number(of release: ReleaseUpdateChecker.Release) -> String {
		release.tag.hasPrefix("v") ? String(release.tag.dropFirst()) : release.tag
	}

	private func offer(_ release: ReleaseUpdateChecker.Release) -> some View {
		let number = number(of: release)
		return VStack(spacing: 0) {
			GazeStage(title: "Gaze \(number)", detail: summary(of: release, number: number),
				squareBelow: hasNotes(release),
				art: { GazeTile(side: 92).shadow(color: .black.opacity(0.25), radius: 14, y: 8) }, desk: { desk }) {
				action(for: release)
			}
			.overlay(alignment: .topTrailing) { checkAgain.padding(12) }

			if hasNotes(release) {
				ReleaseNotesView(markdown: release.notes)
					.frame(maxWidth: .infinity, alignment: .leading)
					.textSelection(.enabled)
					.padding(.horizontal, 20)
					.padding(.vertical, 18)
			}
		}
	}

	private func hasNotes(_ release: ReleaseUpdateChecker.Release) -> Bool {
		!release.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	/// The release's own line when it has one, or the step it takes.
	private func summary(of release: ReleaseUpdateChecker.Release, number: String) -> String {
		release.name.isEmpty || release.name == "Gaze \(number)"
			? tr("You have \(version)", "当前版本 \(version)") : release.name
	}

	@ViewBuilder private func action(for release: ReleaseUpdateChecker.Release) -> some View {
		if release.downloadURL == nil {
			Button(tr("View Release", "查看发布说明")) { releases.openDownload() }
				.buttonStyle(.glass)
				.buttonBorderShape(.capsule)
				.controlSize(.large)
		} else {
			VStack(spacing: 10) {
				InstallButton(state: releases.installer.state) { releases.install() }
				if case .failed(let message) = releases.installer.state {
					Text(message)
						.font(Typography.detail)
						.foregroundStyle(.white)
						.multilineTextAlignment(.center)
					Button(tr("Download", "下载")) { releases.openDownload() }
						.buttonStyle(.glass)
						.buttonBorderShape(.capsule)
				} else {
					Text(tr("Gaze restarts. Your faces and settings stay.", "Gaze 会重新启动。你的面容和设置都会保留。"))
						.font(Typography.detail)
						.foregroundStyle(.white.opacity(0.72))
				}
			}
		}
	}

	/// A newer build may have shipped since this one was found.
	private var checkAgain: some View {
		Button { Task { await releases.check() } } label: {
			Label(releases.isRechecking ? tr("Checking…", "正在检查…") : tr("Check Again", "重新检查"),
				systemImage: "arrow.clockwise")
				.labelStyle(.iconOnly)
				.symbolEffect(.rotate, isActive: releases.isRechecking && !reduceMotion)
		}
		.buttonStyle(.glass)
		.buttonBorderShape(.circle)
		.disabled(releases.isRechecking || isBusy)
		.help(tr("Check Again", "重新检查"))
	}

	private var isBusy: Bool {
		switch releases.installer.state {
		case .downloading, .installing: true
		case .idle, .failed: false
		}
	}
}

/// Gaze over a blurred desktop: how About opens, and how a new version arrives.
struct GazeStage<Art: View, Desk: View, Actions: View>: View {
	let title: String
	let detail: String
	/// Something follows in the same card, so only the top corners are round.
	var squareBelow = false
	/// The picture is shown as it is, with only the foot darkened for the words.
	var sharp = false
	@ViewBuilder let art: Art
	@ViewBuilder let desk: Desk
	@ViewBuilder let actions: Actions

	var body: some View {
		VStack(spacing: 0) {
			art
			Text(title)
				.font(.title.weight(.bold))
				.foregroundStyle(.white)
				.padding(.top, 10)
				.accessibilityAddTraits(.isHeader)
			Text(detail)
				.font(Typography.row)
				.foregroundStyle(.white.opacity(0.82))
				.multilineTextAlignment(.center)
				.padding(.top, 2)
			actions
				.padding(.top, 16)
		}
		.frame(maxWidth: .infinity)
		.padding(.horizontal, 24)
		.padding(.top, 26)
		.padding(.bottom, 24)
		.background {
			desk
				.overlay {
					if sharp {
						LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.62), location: 1)],
							startPoint: .top, endPoint: .bottom)
					} else {
						Color.black.opacity(0.34)
					}
				}
				.background(Color(white: 0.2))
		}
		.environment(\.colorScheme, .dark)
		.clipShape(UnevenRoundedRectangle(
			topLeadingRadius: Theme.cornerRadius, bottomLeadingRadius: squareBelow ? 0 : Theme.cornerRadius,
			bottomTrailingRadius: squareBelow ? 0 : Theme.cornerRadius, topTrailingRadius: Theme.cornerRadius, style: .continuous))
	}
}

/// Install, then the download filling it, then the moment before the restart: one capsule.
struct InstallButton: View {
	let state: UpdateInstaller.State
	let action: () -> Void

	@State private var hovered = false
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	private static let size = CGSize(width: 208, height: 38)

	var body: some View {
		let arrow = hovered && filled == nil && !reduceMotion
		Button(action: action) {
			ZStack {
				Capsule().fill(.tint.opacity(filled == nil ? 1 : 0.34))
				Capsule().fill(.tint)
					.frame(width: Self.size.width)
					.offset(x: -Self.size.width * (1 - (filled ?? 1)))
					.opacity(filled == nil ? 0 : 1)
				Group {
					Text(label)
						.monospacedDigit()
						.contentTransition(.numericText())
						.opacity(arrow ? 0 : 1)
						.blur(radius: arrow ? 8 : 0)
					Image(systemName: "arrow.down")
						.opacity(arrow ? 1 : 0)
						.blur(radius: arrow ? 0 : 8)
						.accessibilityHidden(true)
				}
				.font(.system(size: 14, weight: .semibold))
				.foregroundStyle(.white)
			}
			.frame(width: Self.size.width, height: Self.size.height)
			.clipShape(Capsule())
			.contentShape(Capsule())
		}
		.buttonStyle(InstallPress())
		.disabled(filled != nil)
		.onHover { hovered = $0 }
		.animation(reduceMotion ? nil : .smooth(duration: 0.3), value: filled)
		.animation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.34), value: arrow)
		.accessibilityLabel(label)
	}

	/// How much of the capsule is filled, or nil while it is a button.
	private var filled: Double? {
		switch state {
		case .idle, .failed: nil
		case .downloading(let fraction): min(1, max(0.06, fraction))
		case .installing: 1
		}
	}

	private var label: String {
		switch state {
		case .idle: tr("Install", "安装")
		case .failed: tr("Try Again", "重试")
		case .downloading(let fraction) where fraction < 0.99: tr("Downloading \(Int((fraction * 100).rounded()))%", "正在下载 \(Int((fraction * 100).rounded()))%")
		case .downloading, .installing: tr("Installing…", "正在安装…")
		}
	}
}

/// Gives a little under the pointer. A disabled button keeps its colour: it is showing progress.
private struct InstallPress: ButtonStyle {
	func makeBody(configuration: Configuration) -> some View {
		configuration.label
			.scaleEffect(configuration.isPressed ? 0.97 : 1)
			.animation(.easeOut(duration: 0.12), value: configuration.isPressed)
	}
}
