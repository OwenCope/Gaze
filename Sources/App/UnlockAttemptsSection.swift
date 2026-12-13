import SwiftUI

/// The recent history of looks at the lock screen: what happened, how long an
/// unlock took, and — when asked — a photo of who was there.
struct UnlockAttemptsSection: View {

	private static let relative: RelativeDateTimeFormatter = {
		let formatter = RelativeDateTimeFormatter()
		formatter.unitsStyle = .full
		// "now" rather than "in 0 seconds" for an attempt that just happened.
		formatter.dateTimeStyle = .named
		return formatter
	}()

	@Bindable private var log = UnlockAttemptLog.shared
	@State private var enlarged: UnlockAttempt?
	@State private var showsAttempts = false

	var body: some View {
		SettingsSection(title: tr("Unlock Attempts", "解锁记录"),
			footer: tr("Photos delete themselves after 30 days.", "照片会在 30 天后自动删除。")) {
			SettingRow(title: tr("Take photos", "拍摄照片"),
				detail: tr("Photos stay on this Mac", "照片仅保存在这台 Mac 上"),
				symbol: "camera.viewfinder") {
				SettingsChoiceMenu(title: tr("Take photos", "拍摄照片"),
					valueLabel: log.photoPolicy.title,
					selection: $log.photoPolicy) {
					ForEach(UnlockAttemptLog.PhotoPolicy.allCases, id: \.self) { policy in
						Text(policy.title).tag(policy)
					}
				}
			}

			let summary = UnlockAttemptSummary(attempts: log.attempts, now: Date())
			if summary.total > 0 {
				RowDivider()
				summaryLine(summary)
				if let tip = summary.tip {
					RowDivider()
					StatusLine(kind: .ok, message: tip)
				}
			}

			let recent = Array(log.attempts.prefix(10))
			RowDivider()
			if recent.isEmpty {
				SettingRow(title: tr("No attempts yet", "暂无解锁记录"),
					detail: tr("Lock your Mac and look at it. Attempts show up here.",
						"锁定 Mac 并看一眼。记录会显示在这里。"),
					symbol: "clock.arrow.circlepath") { EmptyView() }
			} else {
				// Collapsed by default: the list is for when something went wrong, not
				// something to scroll past every time. A row like its neighbours, so the
				// title lines up with theirs instead of sitting under a disclosure arrow.
				Button {
					withAnimation(.snappy) { showsAttempts.toggle() }
				} label: {
					SettingRow(title: tr("Recent attempts", "最近的记录"), symbol: "clock.arrow.circlepath") {
						HStack(spacing: 8) {
							Text("\(log.attempts.count)")
								.font(Typography.detail.monospacedDigit())
								.foregroundStyle(Theme.secondaryLabel)
							Image(systemName: "chevron.right")
								.font(.footnote.weight(.semibold))
								.foregroundStyle(Theme.secondaryLabel)
								.rotationEffect(.degrees(showsAttempts ? 90 : 0))
						}
					}
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.accessibilityValue(showsAttempts ? tr("Expanded", "已展开") : tr("Collapsed", "已折叠"))
				if showsAttempts {
					ForEach(AttemptGroup.allCases, id: \.self) { group in
						let attempts = recent.filter { group.contains($0.result) }
						if !attempts.isEmpty {
							RowDivider()
							groupHeader(group.title)
							ForEach(attempts) { attempt in
								RowDivider()
								attemptRow(attempt)
							}
						}
					}
					RowDivider()
					SettingRow(title: tr("Delete All", "全部删除"), symbol: "trash") {
						Button(tr("Delete All", "全部删除")) { log.deleteAll() }
							.gazeButton()
					}
				}
			}
		}
	}

	@ViewBuilder
	private func attemptRow(_ attempt: UnlockAttempt) -> some View {
		if let image = log.photo(for: attempt) {
			Button {
				enlarged = attempt
			} label: {
				SettingRow(title: Self.title(for: attempt), detail: Self.detail(for: attempt),
					portrait: image) { EmptyView() }
					.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			// A popover, not a sheet: clicking anywhere outside it, or the close button,
			// or Escape puts it away.
			.popover(isPresented: Binding(
				get: { enlarged?.id == attempt.id },
				set: { if !$0 { enlarged = nil } }
			), arrowEdge: .trailing) {
				Image(nsImage: image)
					.resizable()
					.aspectRatio(contentMode: .fit)
					.frame(width: 480)
					.clipShape(.rect(cornerRadius: 10, style: .continuous))
					.overlay(alignment: .topTrailing) {
						Button {
							enlarged = nil
						} label: {
							Image(systemName: "xmark")
								.font(.system(size: 11, weight: .bold))
								.frame(width: 26, height: 26)
						}
						.buttonStyle(.glass)
						.buttonBorderShape(.circle)
						.keyboardShortcut(.cancelAction)
						.accessibilityLabel(tr("Close photo", "关闭照片"))
						.padding(8)
					}
					.padding(12)
			}
		} else {
			SettingRow(title: Self.title(for: attempt), detail: Self.detail(for: attempt),
				symbol: Self.symbol(for: attempt)) {
				EmptyView()
			}
		}
	}

	/// One line for the last 7 days, in the section's secondary style.
	private func summaryLine(_ summary: UnlockAttemptSummary) -> some View {
		let tries = summary.total == 1
			? tr("1 attempt this week", "本周 1 次尝试")
			: tr("\(summary.total) attempts this week", "本周 \(summary.total) 次尝试")
		let percent = Int((Double(summary.gazeUnlocked) * 100 / Double(summary.total)).rounded())
		var line = tr("\(tries) · \(percent)% unlocked by Gaze", "\(tries) · \(percent)% 由 Gaze 解锁")
		if let median = summary.medianGazeDuration {
			line += tr(" · typically \(String(format: "%.1f", median)) s",
				" · 通常 \(String(format: "%.1f", median)) 秒")
		}
		return Text(line)
			.font(Typography.detail)
			.foregroundStyle(Theme.secondaryLabel)
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(.horizontal, Theme.rowInset)
			.padding(.vertical, 8)
	}

	/// One caption per non-empty group, in the section's own caption style.
	private func groupHeader(_ title: String) -> some View {
		Text(title)
			.font(Typography.caption)
			.foregroundStyle(Theme.secondaryLabel)
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(.horizontal, Theme.rowInset)
			.padding(.vertical, 8)
	}

	/// Three groups for the ten most recent attempts. Old closedWithoutUnlocking
	/// logs read as opened another way.
	private enum AttemptGroup: String, CaseIterable {
		case gaze
		case anotherWay
		case notUnlocked

		var title: String {
			switch self {
			case .gaze: return tr("Unlocked with Gaze", "用 Gaze 解锁")
			case .anotherWay: return tr("Opened another way", "以其他方式打开")
			case .notUnlocked: return tr("Not unlocked", "未解锁")
			}
		}

		func contains(_ result: UnlockAttempt.Result) -> Bool {
			switch result {
			case .unlocked: return self == .gaze
			case .openedAnotherWay, .closedWithoutUnlocking: return self == .anotherWay
			case .notRecognised, .unknownFace, .spoofRejected, .leftLocked: return self == .notUnlocked
			}
		}
	}

	private static func title(for attempt: UnlockAttempt) -> String {
		switch attempt.result {
		case .unlocked: return tr("Unlocked", "已解锁")
		case .notRecognised: return tr("Not recognised", "未识别")
		case .unknownFace: return tr("Unknown face", "未知面容")
		case .spoofRejected: return tr("Photo or screen blocked", "已拦截照片或屏幕")
		case .openedAnotherWay, .closedWithoutUnlocking: return tr("Opened with password or Touch ID", "用密码或 Touch ID 打开")
		case .leftLocked: return tr("Left locked", "保持锁定")
		}
	}

	private static func symbol(for attempt: UnlockAttempt) -> String {
		switch attempt.result {
		case .unlocked: return "checkmark.circle"
		case .openedAnotherWay, .closedWithoutUnlocking: return "key"
		case .notRecognised, .unknownFace, .spoofRejected: return "xmark.circle"
		case .leftLocked: return "lock.circle"
		}
	}

	private static func detail(for attempt: UnlockAttempt) -> String? {
		let when = relative.localizedString(for: min(attempt.date, Date()), relativeTo: Date())
		if attempt.result == .unlocked, let duration = attempt.duration {
			// The per-stage timings stay in Save Diagnostics; here, one number.
			return tr("\(when) · in \(String(format: "%.1f", duration)) s",
				"\(when) · 用时 \(String(format: "%.1f", duration)) 秒")
		}
		if let reason = attempt.reason {
			return "\(when) · \(Self.reasonText(reason))"
		}
		return when
	}

	private static func reasonText(_ reason: UnlockAttempt.Reason) -> String {
		switch reason {
		case .tooDark: return tr("Too dark or blurry", "太暗或太模糊")
		case .tooFar: return tr("Too far away", "距离太远")
		case .faceTurned: return tr("Face turned away", "脸转向别处")
		case .noFace: return tr("No face seen", "没有看到人脸")
		case .differentPerson: return tr("Someone else", "其他人")
		case .movementTimedOut: return tr("Movement not seen in time", "未能及时看到动作")
		case .photoOrScreen: return tr("Looked like a photo or screen", "看起来像照片或屏幕")
		}
	}
}
