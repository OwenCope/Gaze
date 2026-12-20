// Makes the DMG's Applications shortcut: a Finder alias to /Applications wearing Gaze's folder
// icon. An alias, not a symlink, because only an alias can carry an icon of its own; Finder
// still takes a drop on it as a drop into /Applications.
//
// swift applications-alias.swift <alias path> <icon png>
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 3, let icon = NSImage(contentsOfFile: arguments[2]) else {
	FileHandle.standardError.write(Data("usage: applications-alias.swift <alias path> <icon png>\n".utf8))
	exit(2)
}
let alias = URL(fileURLWithPath: arguments[1])
let target = URL(fileURLWithPath: "/Applications", isDirectory: true)
do {
	let bookmark = try target.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
	try URL.writeBookmarkData(bookmark, to: alias)
} catch {
	FileHandle.standardError.write(Data("Couldn't write the alias: \(error)\n".utf8))
	exit(1)
}
// The icon goes on the alias file itself (its resource fork), never on /Applications.
guard NSWorkspace.shared.setIcon(icon, forFile: alias.path, options: []) else {
	FileHandle.standardError.write(Data("Couldn't set the alias's icon\n".utf8))
	exit(1)
}
