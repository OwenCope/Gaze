import Darwin
import Foundation

// GazeAutofillHost: the browser's messenger to Gaze.
//
// A browser starts this program when Gaze's extension asks for a password, and only then:
// the manifest Gaze writes into the browser's folder names this program and allows only the
// one extension to start it. It carries one request to Gaze and one answer back, then ends.
// It never reads the vault and holds nothing: Gaze does the face check and decides.
//
// Before passing anything on it checks who it is talking to on both sides: that the program
// that started it is one of the browsers Gaze knows, signed by that browser's maker, and that
// the socket it reaches is answered by Gaze itself, signed by Gaze's own team.

let extensionOrigin = "chrome-extension://kjmcbemhgobahdcioeicogibicbgmfml/"
let maximumBytes = 65_536

/// Chrome's native messaging: a 4-byte length in this Mac's byte order, then UTF-8 JSON.
func readMessage() -> Data? {
	func readExactly(_ count: Int) -> Data? {
		var data = Data(count: count)
		var offset = 0
		let ok = data.withUnsafeMutableBytes { buffer -> Bool in
			while offset < count {
				let got = Darwin.read(STDIN_FILENO, buffer.baseAddress!.advanced(by: offset), count - offset)
				if got < 0 && errno == EINTR { continue }
				guard got > 0 else { return false }
				offset += got
			}
			return true
		}
		return ok ? data : nil
	}
	guard let header = readExactly(4) else { return nil }
	let length = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
	guard length > 0, length <= UInt32(maximumBytes) else { return nil }
	return readExactly(Int(length))
}

func writeMessage(_ data: Data) {
	var length = UInt32(data.count)
	let packet = withUnsafeBytes(of: &length) { Data($0) } + data
	packet.withUnsafeBytes { buffer in
		var offset = 0
		while offset < buffer.count {
			let written = Darwin.write(STDOUT_FILENO, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
			if written < 0 && errno == EINTR { continue }
			guard written > 0 else { return }
			offset += written
		}
	}
}

func reply(_ request: UUID, _ message: String) -> Never {
	if let data = try? JSONEncoder().encode(AutofillResponse.failure(request, message)) { writeMessage(data) }
	exit(0)
}

// The browser passes the calling extension's origin as the first argument.
guard CommandLine.arguments.dropFirst().first == extensionOrigin else { exit(1) }
guard let data = readMessage(), let request = try? JSONDecoder().decode(AutofillRequest.self, from: data) else { exit(1) }
do {
	try BrowserPeerTrust.verifyNativeBrowserParent()
} catch {
	reply(request.requestID, BrowserBridgeError.untrustedPeer.localizedDescription)
}
guard request.validatedHost() != nil else { reply(request.requestID, BrowserBridgeError.insecureOrigin.localizedDescription) }

let socketPath = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".gaze-browser/autofill.sock").path
let connection: BrowserSocket
do {
	connection = try BrowserSocket.connect(path: socketPath, peer: "com.gazeunlock.Gaze")
} catch {
	reply(request.requestID, "Gaze isn’t reachable. Open Gaze and turn on Autofill.")
}
do {
	try connection.send(request)
	let response = try connection.read(AutofillResponse.self)
	guard response.requestID == request.requestID else { reply(request.requestID, BrowserBridgeError.invalidRequest.localizedDescription) }
	writeMessage(try JSONEncoder().encode(response))
} catch {
	reply(request.requestID, BrowserBridgeError.cancelled.localizedDescription)
}
connection.close()
exit(0)
