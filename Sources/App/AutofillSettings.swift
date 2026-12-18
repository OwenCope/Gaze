import AppKit
import ApplicationServices
import SwiftUI

/// The Passwords pane: approve Apple's own password prompts after a face check.
struct PasswordAutofillSection: View {
	let store: FaceEnrollmentStore
	let onStorePassword: () -> Void
	let onRevokePassword: () -> Void
	let onOpenUnlock: () -> Void

	@State private var settings = Preferences.shared
	@State private var hasStoredPassword = PasswordVault.hasPassword
	@State private var passwordIsStale = PasswordVault.isStale
	@State private var accessibilityGranted = AXIsProcessTrusted()
	@State private var refreshRevision = 0

	private static let relative: RelativeDateTimeFormatter = {
		let formatter = RelativeDateTimeFormatter()
		formatter.unitsStyle = .full
		return formatter
	}()

	var body: some View {
		let _ = refreshRevision

		SettingsSection(
			title: "Apple Password Prompts",
			footer: "Gaze never reads or saves the logins in Apple Passwords. It only enters your Mac account password into Apple's own password prompts after a face check, so macOS authenticates or fills the saved login itself.",
			info: "Covers Apple AutoFill, Touch ID fallback, passkey sign-in, System Settings permissions, and administrator prompts. On Touch ID prompts Gaze presses Use Password if it is there; otherwise it fills the password field and presses the prompt's button."
		) {
			SettingToggle(
				title: "Use my face for every Apple password prompt",
				detail: "Covers Apple AutoFill, Touch ID fallback, passkey sign-in, System Settings permissions and administrator prompts. Gaze fills your Mac password after a face check.",
				symbol: "faceid",
				isOn: Binding(
					get: { settings.approveAutoFillPrompts && settings.approveAdminPrompts },
					set: { on in
						guard on else {
							settings.approveAutoFillPrompts = false
							settings.approveAdminPrompts = false
							return
						}
						Task { @MainActor in
							if await BiometricGate.require(.approveAutoFillPrompts) {
								settings.approveAutoFillPrompts = true
								settings.approveAdminPrompts = true
							}
						}
					}))

			RowDivider()
			SettingToggle(
				title: "Approve AutoFill and app password prompts with my face",
				detail: "Apple AutoFill, Touch ID fallback and passkey sign-in prompts",
				symbol: "key.fill",
				isOn: Binding(
					get: { settings.approveAutoFillPrompts },
					set: { on in
						guard on else { settings.approveAutoFillPrompts = false; return }
						Task { @MainActor in
							if await BiometricGate.require(.approveAutoFillPrompts) {
								settings.approveAutoFillPrompts = true
							}
						}
					}))

			RowDivider()
			SettingRow(
				title: "Account password",
				detail: accountPasswordDetail,
				symbol: "lock.fill",
				symbolTint: hasStoredPassword && !passwordIsStale ? nil : Theme.warning
			) {
				if hasStoredPassword && !passwordIsStale {
					HStack(spacing: 6) {
						Label("Stored", systemImage: "checkmark.circle.fill")
							.font(.system(.callout, weight: .medium))
							.foregroundStyle(Theme.faceID)
						Button("Change") { onStorePassword() }
							.gazeButton()
							.fixedSize()
						Button("Revoke", role: .destructive) { onRevokePassword() }
							.gazeButton()
							.fixedSize()
					}
				} else {
					Button(hasStoredPassword ? "Change Password…" : "Store Password…") { onStorePassword() }
						.gazeButton(.standard, size: .small)
						.fixedSize()
				}
			}

			RowDivider()
			SettingRow(
				title: "Face check",
				detail: faceCheckDetail,
				symbol: "faceid",
				symbolTint: faceCheckReady ? nil : Theme.warning
			) {
				if faceCheckReady {
					Label("Ready", systemImage: "checkmark.circle.fill")
						.font(.system(.callout, weight: .medium))
						.foregroundStyle(Theme.faceID)
				} else {
					Button("Open Unlock") { onOpenUnlock() }
						.gazeButton(.standard, size: .small)
						.fixedSize()
				}
			}

			RowDivider()
			SettingRow(
				title: "Accessibility",
				detail: accessibilityGranted
					? "Allowed — Gaze can see and fill Apple's password prompts"
					: "Needed before Gaze can see or fill Apple's password prompts",
				symbol: "hand.raised.fill",
				symbolTint: accessibilityGranted ? nil : Theme.warning
			) {
				if !accessibilityGranted {
					Button("Open Settings") {
						NSWorkspace.shared.open(
							URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
					}
					.gazeButton(.standard, size: .small)
					.fixedSize()
				}
			}
		}

		diagnosticsSection
			.onAppear { refreshExternalState() }
			.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshExternalState() }
	}

	// MARK: - Status

	private var faceCheckReady: Bool {
		let allowExternal = Preferences.shared.allowExternalCamera
		let available = CameraDevice.candidates(allowExternal: allowExternal).map(\.uniqueID)
		return store.isEnrolled && !store.isCorrupted
			&& !store.unlockCameras(allowExternal: allowExternal, available: available).isEmpty
	}

	private var accountPasswordDetail: String {
		if hasStoredPassword && passwordIsStale {
			return "No longer matches your Mac account. Store it again before Gaze can fill Apple's password prompts."
		}
		if hasStoredPassword {
			return "Stored encrypted on this Mac and never synced. Gaze types it only into Apple's password prompts after a face check."
		}
		return "Not stored. Add your Mac account password before Gaze can fill Apple's password prompts."
	}

	private var faceCheckDetail: String {
		if faceCheckReady {
			return "Ready — Gaze asks for your face before filling a prompt"
		}
		return "Add a face in Unlock before Gaze can fill Apple's AutoFill prompt"
	}

	// MARK: - Diagnostics

	@ViewBuilder
	private var diagnosticsSection: some View {
		SettingsSection(
			title: "Last Attempt",
			info: "Shows why the last Apple password prompt worked or stopped. Gaze never shows or logs the password itself."
		) {
			if let last = AutoFillPromptApproval.lastOutcome {
				SettingRow(
					title: last.outcome.summary,
					detail: Self.relative.localizedString(for: last.at, relativeTo: Date()),
					symbol: last.outcome.isSuccess ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
					symbolTint: last.outcome.isSuccess ? nil : Theme.warning
				) {
					EmptyView()
				}
			} else {
				SettingRow(
					title: "Nothing tried yet",
					detail: "Use a password box that offers Apple Passwords AutoFill",
					symbol: "clock"
				) {
					EmptyView()
				}
			}
		}
	}

	// MARK: - Actions

	private func refreshExternalState() {
		hasStoredPassword = PasswordVault.hasPassword
		passwordIsStale = PasswordVault.isStale
		accessibilityGranted = AXIsProcessTrusted()
		refreshRevision &+= 1
	}
}
