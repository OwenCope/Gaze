import Foundation
import UserNotifications

/// Tells the user, once, that the saved password stopped working. Settings says the
/// same, but nobody opens Settings to find out why the lock screen went quiet.
enum StalePasswordNotice {
	static func post() {
		guard Bundle.main.bundleURL.pathExtension == "app" else { return }
		let content = UNMutableNotificationContent()
		content.title = tr("Your Mac password changed", "你的 Mac 密码已更改")
		content.body = tr(
			"Gaze can’t unlock until you save the new one. Open Gaze Settings, then choose Change next to Account password.",
			"在保存新密码之前 Gaze 无法解锁。请打开 Gaze 设置，然后在“账户密码”旁选择“更改”。")
		let request = UNNotificationRequest(identifier: "gaze-stale-password", content: content, trigger: nil)
		let center = UNUserNotificationCenter.current()
		center.requestAuthorization(options: [.alert]) { granted, _ in
			guard granted else { return }
			center.add(request)
		}
	}
}
