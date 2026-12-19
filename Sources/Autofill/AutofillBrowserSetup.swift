import AppKit
import Foundation
import os

/// Connects Gaze to Chrome and the browsers built on it.
///
/// A browser extension may talk to a program on the Mac only through a "native messaging
/// host": a small manifest in the browser's folder naming the program and the one
/// extension allowed to start it. Gaze writes that manifest for each browser it finds; the
/// program is `GazeAutofillHost` inside Gaze.app, which carries one request to Gaze and
/// one answer back.
enum AutofillBrowserSetup {

	/// The name the extension asks for, and the extension allowed to ask.
	static let hostName = "com.gazeunlock.autofill"
	static let extensionID = "kjmcbemhgobahdcioeicogibicbgmfml"

	struct Browser {
		let name: String
		let bundleID: String
		/// Under `~/Library/Application Support`.
		let folder: String
		/// Where the browser lists its extensions.
		let extensionsPage: String
	}

	static let browsers = [
		Browser(name: "Google Chrome", bundleID: "com.google.Chrome", folder: "Google/Chrome", extensionsPage: "chrome://extensions"),
		Browser(name: "Chrome Beta", bundleID: "com.google.Chrome.beta", folder: "Google/Chrome Beta", extensionsPage: "chrome://extensions"),
		Browser(name: "Arc", bundleID: "company.thebrowser.Browser", folder: "Arc/User Data", extensionsPage: "arc://extensions"),
		Browser(name: "Microsoft Edge", bundleID: "com.microsoft.edgemac", folder: "Microsoft Edge", extensionsPage: "edge://extensions"),
		Browser(name: "Brave", bundleID: "com.brave.Browser", folder: "BraveSoftware/Brave-Browser", extensionsPage: "brave://extensions"),
		Browser(name: "Vivaldi", bundleID: "com.vivaldi.Vivaldi", folder: "Vivaldi", extensionsPage: "vivaldi://extensions"),
		Browser(name: "Chromium", bundleID: "org.chromium.Chromium", folder: "Chromium", extensionsPage: "chrome://extensions"),
		Browser(name: "BrowserOS", bundleID: "com.browseros.BrowserClaw", folder: "BrowserOS", extensionsPage: "chrome://extensions"),
		Browser(name: "Aside", bundleID: "at.studio.AsideBrowser", folder: "Aside", extensionsPage: "chrome://extensions"),
		Browser(name: "Radian", bundleID: "studio.lustral.browser", folder: "Radian/RadianKit", extensionsPage: "chrome://extensions"),
	]

	private static let logger = Logger(subsystem: "com.gazeunlock.Gaze", category: "Autofill")

	static var hostProgram: URL {
		Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/GazeAutofillHost")
	}

	static var extensionFolder: URL? {
		Bundle.main.resourceURL?.appendingPathComponent("Autofill Extension", isDirectory: true)
	}

	static var installedBrowsers: [Browser] {
		browsers.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
	}

	/// The manifest a browser reads. Only the one extension may start the host.
	static func manifest() throws -> Data {
		let object: [String: Any] = [
			"name": hostName,
			"description": "Gaze Autofill",
			"path": hostProgram.path,
			"type": "stdio",
			"allowed_origins": ["chrome-extension://\(extensionID)/"],
		]
		return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
	}

	/// Writes the manifest into every installed browser's folder. Returns the browsers done.
	@discardableResult
	static func installHosts(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [Browser] {
		guard FileManager.default.isExecutableFile(atPath: hostProgram.path), let data = try? manifest() else { return [] }
		var done: [Browser] = []
		for browser in installedBrowsers {
			let folder = home.appendingPathComponent("Library/Application Support")
				.appendingPathComponent(browser.folder).appendingPathComponent("NativeMessagingHosts", isDirectory: true)
			do {
				try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
				try data.write(to: folder.appendingPathComponent(hostName + ".json"), options: .atomic)
				done.append(browser)
			} catch {
				logger.error("Could not connect Gaze to \(browser.name, privacy: .public).")
			}
		}
		return done
	}

	/// Removes the manifests, so no browser can start the host while Autofill is off.
	static func removeHosts(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
		for browser in browsers {
			let file = home.appendingPathComponent("Library/Application Support").appendingPathComponent(browser.folder)
				.appendingPathComponent("NativeMessagingHosts/\(hostName).json")
			try? FileManager.default.removeItem(at: file)
		}
	}

	/// Connects the browsers, then shows the extension's folder and the browser's extensions
	/// page, where it is added with Load Unpacked.
	@MainActor
	static func begin() {
		let connected = installHosts()
		if let folder = extensionFolder {
			NSWorkspace.shared.activateFileViewerSelecting([folder])
		}
		guard let browser = connected.first ?? installedBrowsers.first,
			let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID),
			let page = URL(string: browser.extensionsPage) else { return }
		NSWorkspace.shared.open([page], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
	}
}
