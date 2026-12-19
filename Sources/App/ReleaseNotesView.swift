import SwiftUI

/// Release notes rendered as structure instead of raw Markdown.
struct ReleaseNotesView: View {
	let markdown: String

	var body: some View {
		VStack(alignment: .leading, spacing: 7) {
			ForEach(blocks.indices, id: \.self) { index in
				blockView(blocks[index])
			}
		}
	}

	private enum Block {
		case headline(String)
		case subhead(String)
		case bullet(String)
		case code(String)
		case image(alt: String, url: URL?)
		case paragraph(String)
	}

	/// One block per line; a trailing Install section is the app itself, so it is dropped.
	private var blocks: [Block] {
		var result: [Block] = []
		var code: [String] = []
		var inCode = false
		for rawLine in markdown.components(separatedBy: "\n") {
			let line = rawLine.trimmingCharacters(in: .whitespaces)
			if line.hasPrefix("```") {
				if inCode {
					result.append(.code(code.joined(separator: "\n")))
					code = []
				}
				inCode.toggle()
				continue
			}
			if inCode {
				code.append(rawLine)
				continue
			}
			if line.isEmpty { continue }
			// The page's own heading: its icon and download button are GitHub's, and the card
			// already has both. The picture of what changed is worth keeping.
			if let tag = Self.layoutTag(line) {
				if tag == "img" || tag == "p", let picture = releasePicture(line) { result.append(picture) }
				continue
			}
			if line == "## Install" || line.hasPrefix("## Install ") { break }
			if line.hasPrefix("### ") {
				result.append(.subhead(String(line.dropFirst(4))))
			} else if line.hasPrefix("## ") {
				result.append(.headline(String(line.dropFirst(3))))
			} else if line.hasPrefix("- ") {
				result.append(.bullet(String(line.dropFirst(2))))
			} else if let image = parseImage(line) {
				result.append(image)
			} else {
				result.append(.paragraph(line))
			}
		}
		if inCode, !code.isEmpty { result.append(.code(code.joined(separator: "\n"))) }
		return result
	}

	/// The HTML element a line starts with, for the few that only lay out a release page.
	private static func layoutTag(_ line: String) -> String? {
		guard let match = line.wholeMatch(of: #/</?(div|p|img|h1|br|a)\b.*/#) else { return nil }
		return String(match.1)
	}

	private func releasePicture(_ line: String) -> Block? {
		guard let source = line.firstMatch(of: #/<img[^>]*src="([^"]+)"/#), source.1.hasPrefix("https://raw.githubusercontent.com/OwenCope/Gaze/"),
			source.1.contains("/release-"), let url = URL(string: String(source.1))
		else { return nil }
		let alt = line.firstMatch(of: #/alt="([^"]*)"/#).map { String($0.1) } ?? ""
		return .image(alt: alt, url: url)
	}

	private func parseImage(_ line: String) -> Block? {
		guard line.hasPrefix("!["),
			let close = line.firstIndex(of: "]"),
			line[line.index(after: close)...].hasPrefix("("),
			line.hasSuffix(")")
		else { return nil }
		let alt = String(line[line.index(line.startIndex, offsetBy: 2)..<close])
		let urlText = String(line[line.index(after: close)...].dropFirst().dropLast())
		return .image(alt: alt, url: URL(string: urlText))
	}

	@ViewBuilder
	private func blockView(_ block: Block) -> some View {
		switch block {
		case .headline(let text):
			styledLine(text)
				.font(.title3.weight(.bold))
				.foregroundStyle(Theme.label)
		case .subhead(let text):
			styledLine(text)
				.font(Typography.row.weight(.semibold))
				.foregroundStyle(Theme.label)
				.padding(.top, 8)
		case .bullet(let text):
			HStack(alignment: .firstTextBaseline, spacing: 9) {
				Circle()
					.fill(Theme.secondaryLabel)
					.frame(width: 4, height: 4)
					.offset(y: -3)
					.accessibilityHidden(true)
				styledLine(text)
					.font(Typography.row)
					.foregroundStyle(Theme.secondaryLabel)
					.fixedSize(horizontal: false, vertical: true)
			}
		case .code(let text):
			Text(text)
				.font(.system(.body, design: .monospaced))
				.padding(8)
				.frame(maxWidth: .infinity, alignment: .leading)
				.background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12)))
		case .image(let alt, let url):
			if let url {
				AsyncImage(url: url) { phase in
					switch phase {
					case .success(let image):
						image.resizable().scaledToFit()
							.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
							.padding(.bottom, 10)
					// Offline, or the picture has gone: the words are enough without a grey box.
					case .failure: EmptyView()
					default:
						RoundedRectangle(cornerRadius: 14, style: .continuous)
							.fill(Color.secondary.opacity(0.12))
							.frame(height: 120)
					}
				}
				.frame(maxWidth: .infinity)
				.accessibilityLabel(alt)
			}
		case .paragraph(let text):
			styledLine(text)
				.font(Typography.detail)
				.foregroundStyle(Theme.secondaryLabel)
		}
	}

	private func styledLine(_ line: String) -> Text {
		if let attributed = try? AttributedString(
			markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
		{
			return Text(attributed)
		}
		return Text(line)
	}
}
