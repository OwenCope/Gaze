import AppKit
import ApplicationServices
import SwiftUI

struct SetupPermissionStatus: Equatable {
	var accessibility: Bool
	var keyboardEvents: Bool
	var isReady: Bool { accessibility && keyboardEvents }

	static var current: Self {
		#if PRODUCT_CAPTURE
		// Product captures photograph a finished setup; only the capture tool's build sets this.
		if ProductCaptureDemo.isOn { return Self(accessibility: true, keyboardEvents: true) }
		#endif
		return Self(accessibility: AXIsProcessTrusted(), keyboardEvents: CGPreflightPostEventAccess())
	}
}

struct SetupPermissionStep: View {
	var position: SetupPosition?
	var onContinue: () -> Void
	var onSkip: () -> Void
	var onBack: (() -> Void)?
	var onClose: (() -> Void)? = nil
	@State private var status = SetupPermissionStatus(accessibility: false, keyboardEvents: false)
	@State private var settingsError: String?
	@State private var settingsOpened = false
	@State private var showRelaunch = false

	static var isOutsideApplications: Bool {
		let path = Bundle.main.bundleURL.path
		if path.contains("/build/") { return false }
		if path.contains("/AppTranslocation/") { return true }
		if path.hasPrefix("/Volumes/") { return true }
		if path.hasPrefix("/Applications/") { return false }
		let homeApps = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications").path
		if path == homeApps || path.hasPrefix(homeApps + "/") { return false }
		return true
	}

	var body: some View {
		SetupPermissionContent(
			position: position, status: status, settingsError: settingsError,
			showRelaunch: showRelaunch,
			onContinue: onContinue, onSkip: onSkip, onBack: onBack, onClose: onClose,
			onOpenSettings: openSettings,
			onRevealApp: { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) },
			onRelaunch: relaunchForPermission
		)
		.onAppear { refresh() }
		.onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
			refresh()
			guard settingsOpened else { return }
			settingsOpened = false
			showRelaunch = false
			Task { @MainActor in
				try? await Task.sleep(for: .seconds(4))
				if !SetupPermissionStatus.current.isReady { showRelaunch = true }
			}
		}
		.task {
			var delaySeconds = 1.0
			while !Task.isCancelled {
				do { try await Task.sleep(for: .seconds(delaySeconds)) }
				catch { return }
				refresh()
				if status.isReady { return }
				delaySeconds = min(delaySeconds * 2, 8)
			}
		}
	}

	private func refresh() {
		guard !CommandLine.arguments.contains("--preview-ungranted") else { return }
		status = .current
		if status.isReady { showRelaunch = false }
	}

	private func openSettings() {
		settingsOpened = true
		showRelaunch = false
		let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
		_ = AXIsProcessTrustedWithOptions(options)
		guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
			settingsError = tr("Open System Settings → Privacy & Security → Accessibility.",
				"请打开“系统设置”→“隐私与安全性”→“辅助功能”。")
			return
		}
		settingsError = NSWorkspace.shared.open(url) ? nil
			: tr("Open System Settings → Privacy & Security → Accessibility.",
				"请打开“系统设置”→“隐私与安全性”→“辅助功能”。")
		refresh()
	}

	private func relaunchForPermission() {
		let bundlePath = Bundle.main.bundleURL.path
		let inner = "sleep 0.6; /usr/bin/open -n \(Self.shQuote(bundlePath)) --args --setup-step=permission"
		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/bin/bash")
		process.arguments = ["-c", "nohup /bin/bash -c \(Self.shQuote(inner)) >/dev/null 2>&1 &"]
		try? process.run()
		NSApp.terminate(nil)
	}

	private static func shQuote(_ value: String) -> String {
		"'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
	}
}

struct SetupPermissionContent: View {
	var position: SetupPosition?
	let status: SetupPermissionStatus
	var settingsError: String?
	var showRelaunch = false
	var onContinue: () -> Void
	var onSkip: () -> Void
	var onBack: (() -> Void)?
	var onClose: (() -> Void)? = nil
	var onOpenSettings: () -> Void
	var onRevealApp: () -> Void
	var onRelaunch: () -> Void = {}

	private var page: TourPage {
		TourPage(
			imageName: "Art/tour-backdrop.png",
			imageBundle: .main,
			title: status.isReady
				? LocalizedStringKey(tr("Gaze has permission", "Gaze 已获得权限"))
				: LocalizedStringKey(tr("Allow Gaze to enter your password", "允许 Gaze 输入你的密码")),
			description: status.isReady
				? LocalizedStringKey(tr("macOS has confirmed access. You can continue.",
					"macOS 已确认授权，你可以继续了。"))
				: LocalizedStringKey(tr("Lets Gaze type your password at the lock screen, only after it recognises you.",
					"让 Gaze 在锁屏界面替你输入密码，而且只在认出你之后。"))
		)
	}

	@State private var spaceAllowed = SpaceKeyMonitor.isAllowed

	private var primaryTitle: String {
		status.isReady ? tr("Continue", "继续") : tr("Open System Settings", "打开系统设置")
	}

	private var primaryAction: () -> Void { status.isReady ? onContinue : onOpenSettings }

	private var statusBlock: some View {
		VStack(spacing: 6) {
			if !status.isReady, SetupPermissionStep.isOutsideApplications {
				StatusLine(kind: .warning,
					message: tr("Gaze is running from outside Applications. Move it to Applications, then open it from there.",
						"Gaze 正在“应用程序”文件夹之外运行。请把它移到“应用程序”，再从那里打开。"))
			}
			if !status.isReady {
				Button(SetupPermissionStep.isOutsideApplications
					? tr("Show Gaze in Finder", "在访达中显示 Gaze")
					: tr("Already on, or not listed? Show Gaze in Finder", "已经打开，或列表里找不到？在访达中显示 Gaze"),
					action: onRevealApp)
					.buttonStyle(.link).font(.system(size: 12))
			}
			if showRelaunch, !status.isReady {
				Button(tr("Set Up Later", "稍后设置"), action: onSkip)
					.buttonStyle(.link).font(.system(size: 12))
			}
			// Optional, and only once the required access is on: Space on the lock
			// screen needs Input Monitoring, and setup was the only place nobody asked.
			if status.isReady && !spaceAllowed {
				Button(tr("Also let Space retry a scan", "同时允许用空格键重试扫描")) {
					if !SpaceKeyMonitor.requestAccess(),
						let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
						NSWorkspace.shared.open(url)
					}
					spaceAllowed = SpaceKeyMonitor.isAllowed
				}
				.buttonStyle(.link).font(.system(size: 12))
			}
			if let settingsError {
				Text(settingsError)
					.font(.system(size: 12)).foregroundStyle(Theme.setupSecondary)
					.fixedSize(horizontal: false, vertical: true)
			}
		}
		.frame(maxWidth: 400)
	}

	var body: some View {
		TourSlideshowView(
			pages: [page],
			width: GazeTourSizing.panelWidth,
			continueButtonTitle: "\(primaryTitle)",
			finishButtonTitle: "\(primaryTitle)",
			onFinish: primaryAction,
			onClose: onClose ?? onSkip,
			pageMedia: { _ in AnyView(SetupAccessibilityDemo(isReady: status.isReady)) },
			pageAccessory: { _ in AnyView(statusBlock) },
			secondaryButtonTitle: status.isReady ? nil
				: LocalizedStringKey(showRelaunch
					? tr("Quit and Reopen", "退出并重新打开")
					: tr("Set Up Later", "稍后设置")),
			onSecondary: status.isReady ? nil : (showRelaunch ? onRelaunch : onSkip),
			footer: position.map { AnyView(SetupProgress(position: $0)) },
			onBack: onBack
		)
		.frame(width: GazeTourSizing.panelWidth, height: GazeTourSizing.panelHeight)
	}
}

