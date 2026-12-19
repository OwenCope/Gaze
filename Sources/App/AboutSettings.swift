import AVFoundation
import AppKit
import ApplicationServices
import CoreImage
import FinderSync
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// The Credits pane: the people whose work this is built on.
///
/// Its own pane rather than a group tucked under About.
///
/// Not ceremony: nearly everything specific about this app came from someone else — the
/// recognition model, and most of what the settings window looks like. A line at the
/// bottom of an About page is not where you put that.
///
/// Split out of `SettingsView` so the settings hotspot stays navigable; renders exactly
/// what `creditsSection` rendered. Static rows only, so it takes no store or updates.
struct SettingsCreditsPane: View {
	var body: some View {
		VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
			// One glyph per row, not the app's name on a capsule.
			//
			// Each of these was a filled button labelled with the app it opens — "Sapphire",
			// "DynamicLake", "Atoll" — which went wrong twice over. The name was already the
			// first word of the row's own subtitle, so the button restated it; and because
			// the three names are different lengths, the three capsules were different
			// widths, leaving a ragged right edge down a group whose rows are otherwise
			// identical in shape. Three mismatched pills is what the eye catches first.
			//
			// They all do the same thing — open a link — so they take the same control, at
			// the same width, and the row's text says which link it is. The name moves to
			// the tooltip and the accessibility label, where a control's purpose belongs.
			// Kept in step with `credits.ts` on the site, which is the list that gets maintained.
			// People without a public page (nautey) get no link rather than an invented one.
			SettingsSection(
				title: tr("Thanks to", "感谢"),
				footer: tr(
					"One borrowed model, one app that showed the way, and the people who made it better.",
					"一个借来的模型，一个指明方向的应用，以及让它变得更好的人们。")
			) {
				creditRow(
					name: "Harsh Vardhan Goswami",
					detail: tr(
						"Gave Gaze an API key for OpenAI's GPT-6 Astra, which powered much of its development",
						"为 Gaze 提供了 OpenAI GPT-6 Astra 的 API 密钥，其开发中的很大一部分由此驱动"),
					symbol: "person.fill",
					link: "https://github.com/theboringhumane",
					linkName: tr("Harsh Vardhan Goswami on GitHub", "Harsh Vardhan Goswami 的 GitHub 主页"),
					app: .init(
						name: "TheBoringNotch", what: tr("The open-source notch app for Mac.", "面向 Mac 的开源刘海应用。"),
						icon: "app-boringnotch", href: "https://github.com/TheBoredTeam/boring.notch"))

				RowDivider()
				// The recognition model is InsightFace's ArcFace. It was credited to Sapphire,
				// which bundles the same model, but the model and its licence are InsightFace's.
				creditRow(
					name: "deepinsight",
					detail: tr(
						"Made the ArcFace model this app recognises faces with (weights for non-commercial use)",
						"制作了本应用用于面容识别的 ArcFace 模型（权重仅限非商业使用）"),
					symbol: "brain.head.profile",
					link: "https://github.com/deepinsight/insightface",
					linkName: tr("InsightFace on GitHub", "InsightFace 的 GitHub 主页"),
					app: nil)

				RowDivider()
				creditRow(
					name: "cshariq",
					detail: tr("The Core ML build of that model, from Sapphire", "该模型的 Core ML 版本，来自 Sapphire"),
					symbol: "cpu",
					link: "https://github.com/cshariq",
					linkName: tr("cshariq on GitHub", "cshariq 的 GitHub 主页"),
					app: .init(
						name: "Sapphire", what: tr("The notch, reimagined.", "重新构想的刘海。"),
						icon: "app-sapphire", href: "https://sapphire-app.tech/"))

				RowDivider()
				creditRow(
					name: "Aviorrok",
					detail: tr(
						"The notch panel and this window both follow its lead",
						"刘海面板和这个窗口都沿用了它的做法"),
					symbol: "macbook",
					link: nil, linkName: nil,
					app: .init(
						name: "DynamicLake", what: tr("Dynamic Island for Mac.", "Mac 上的灵动岛。"),
						icon: "app-dynamiclake", href: "https://dynamiclake.com"))

				RowDivider()
				creditRow(
					name: "Vanilla",
					detail: tr("Built the anti-spoofing pipeline", "构建了防欺骗处理流程"),
					symbol: "eye.slash.fill",
					link: "https://github.com/howjin",
					linkName: tr("Vanilla on GitHub", "Vanilla 的 GitHub 主页"),
					app: nil)

				RowDivider()
				creditRow(
					name: "Benteltje",
					detail: tr(
						"A big helper: the Face ID unlock animation, the camera picker, and panels on every display",
						"出了大力：Face ID 解锁动画、相机选择器，以及在每个显示器上显示的面板"),
					symbol: "sparkles",
					link: "https://github.com/Benteltje",
					linkName: tr("Benteltje on GitHub", "Benteltje 的 GitHub 主页"),
					app: nil)

				RowDivider()
				creditRow(
					name: "Unxnown",
					detail: tr("Helped develop Gaze and set up the Discord", "协助开发 Gaze 并搭建了 Discord"),
					symbol: "bubble.left.and.bubble.right.fill",
					link: "https://github.com/UnxnownYT",
					linkName: tr("Unxnown on GitHub", "Unxnown 的 GitHub 主页"),
					app: .init(
						name: "WallX", what: nil,
						icon: "app-wallx", href: "https://github.com/UnxnownYT/WallX"))

				RowDivider()
				// Atoll is his, and belongs here — under him, labelled as his app.
				//
				// It was removed from this pane earlier for a good reason and the wrong one.
				// The good reason: Gaze is not built on Atoll, so it cannot be the *credit* —
				// he is credited for ideas and feedback, which is what he actually gave.
				// The wrong one: dropping the app entirely, when the question "who is this
				// person" has an obvious answer that a reader would want.
				creditRow(
					name: "DanFQ",
					detail: tr(
						"Ideas for the app, and a great deal of feedback on it",
						"为应用提供了想法，并给出了大量反馈"),
					symbol: "lightbulb.fill",
					link: "https://github.com/danfq",
					linkName: tr("DanFQ on GitHub", "DanFQ 的 GitHub 主页"),
					app: .init(
						name: "Atoll", what: nil,
						icon: "app-atoll", href: "https://getatoll.app"))

				RowDivider()
				creditRow(
					name: "nautey",
					// "…on the macOS beta" was in the site's copy and does not survive the trip
					// into a credits row: it reads as a detail about his machine rather than
					// as a thing he did. What he does is find the breakages first.
					detail: tr(
						"Moderates the Discord, and finds what's broken before anyone else",
						"管理 Discord，并且总能最先发现问题"),
					symbol: "checkmark.seal.fill",
					link: nil, linkName: nil,
					app: nil)

				RowDivider()
				creditRow(
					name: "Jonathan Zhou",
					detail: tr("The Space-to-retry approach, from Glance (MIT), and the ideas behind the edge light, Floating going back into the notch, and Places",
						"来自 Glance（MIT）的空格键重试方案，以及边缘补光、浮动面板收回刘海和地点功能的灵感"),
					symbol: "keyboard",
					link: "https://github.com/jonnyoo/glance",
					linkName: tr("Glance on GitHub", "Glance 的 GitHub 主页"),
					app: .init(
						name: "Glance", what: nil,
						icon: "app-glance", href: "https://tryglance.app"))
			}

			// Plain text, not a group. An empty card with a caption under it is a group that
			// forgot to have any rows.
			//
			// This was headed "And everyone who said what was wrong", over a paragraph
			// listing everything the Discord had criticised — the settings layout, light
			// mode, "what this app should not claim about itself" — ending "most of it was
			// right".
			//
			// Which is the app talking about itself, at length, in the one section that
			// exists to talk about other people. A reader learns nothing about the Discord
			// from it; they learn that the author feels sheepish. Thanks are for the people
			// who gave the feedback, not an inventory of the feedback.
			VStack(alignment: .leading, spacing: 6) {
				Text(tr("And the Discord", "以及 Discord"))
					.font(Typography.groupTitle)
					.foregroundStyle(Theme.label)
				Text(
					tr(
						"Every screenshot in this app was picked apart by people there before it shipped. Most of what they said was right, and most of it is in here.",
						"这个应用里的每一张截图在发布之前都被那里的人仔细挑过毛病。他们说的多数都对，而且多数已经改进在这里了。")
				)
				.font(Typography.detail)
				.foregroundStyle(Theme.secondaryLabel)
				.fixedSize(horizontal: false, vertical: true)
			}
			.padding(.horizontal, 4)
		}
	}

	/// Somebody's own picture, or their app's icon, from the bundle.
	///
	/// Nil is a normal answer, not a failure: the row falls back to its glyph, so a checkout
	/// without `Resources/Credits` still builds and still reads correctly. That matches how
	/// the setup card art behaves, and it is why nothing here throws.
	private func creditPortrait(_ name: String) -> NSImage? {
		guard
			let url = Bundle.main.url(
				forResource: name.lowercased(), withExtension: "png", subdirectory: "Credits")
		else { return nil }
		return NSImage(contentsOf: url)
	}

	/// An app one of the credited people made.
	struct CreditApp {
		let name: String
		/// The app's own one-line description, in its author's words — and nil when nobody
		/// has written one.
		///
		/// Optional because `credits.ts` only carries a description for the two apps Gaze is
		/// actually built on. WallX is listed there as something Unxnown made, with a name,
		/// an icon and a link and no words. Inventing a line for it would be writing someone
		/// else's product description for them, which is how this pane got into trouble the
		/// first time.
		let what: String?
		/// Bundled icon, named `app-<something>` so a person's portrait and an app's icon
		/// cannot collide in the same folder.
		let icon: String
		let href: String
	}

	/// One credited person: their picture, what they did, and links to them and to their app.
	///
	/// The person is the credit; the app is a fact about the person, so it is a small labelled
	/// chip beside them rather than a second row that read like a second person.
	private func creditRow(
		name: String, detail: String, symbol: String,
		link: String?, linkName: String?, app: CreditApp?
	) -> some View {
		HStack(spacing: 12) {
			Group {
				if let portrait = creditPortrait(name) {
					Image(nsImage: portrait).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
				} else {
					Image(systemName: symbol)
						.font(.system(size: 14, weight: .semibold))
						.foregroundStyle(Theme.secondaryLabel)
						.frame(maxWidth: .infinity, maxHeight: .infinity)
						.background(Color.primary.opacity(0.07))
				}
			}
			.frame(width: 36, height: 36)
			.clipShape(Circle())
			.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: 2) {
				Text(name)
					.font(Typography.row.weight(.semibold))
					.foregroundStyle(Theme.label)
				Text(detail)
					.font(Typography.detail)
					.foregroundStyle(Theme.secondaryLabel)
					.fixedSize(horizontal: false, vertical: true)
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			if let app { appChip(app) }
			if let link, let linkName {
				CreditLink(label: linkName) { Self.open(link) } content: {
					Image(systemName: "arrow.up.forward")
						.font(.system(size: 11, weight: .bold))
						.frame(width: 28, height: 28)
				}
			}
		}
		.padding(.horizontal, Theme.rowInset)
		.padding(.vertical, 11)
		.accessibilityElement(children: .contain)
	}

	private func appChip(_ app: CreditApp) -> some View {
		CreditLink(label: tr("Open \(app.name)", "打开 \(app.name)")) { Self.open(app.href) } content: {
			HStack(spacing: 6) {
				if let icon = creditPortrait(app.icon) {
					Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
						.frame(width: 18, height: 18)
						.clipShape(.rect(cornerRadius: 5, style: .continuous))
				}
				Text(app.name)
					.font(Typography.detail.weight(.medium))
					.lineLimit(1)
				Image(systemName: "arrow.up.forward")
					.font(.system(size: 8, weight: .bold))
					.foregroundStyle(Theme.secondaryLabel)
			}
			.padding(.leading, 6)
			.padding(.trailing, 10)
			.frame(height: 28)
		}
		.help(app.what ?? app.name)
	}

	private static func open(_ address: String) {
		guard let url = URL(string: address) else { return }
		NSWorkspace.shared.open(url)
	}
}

/// The About pane: version facts, links out, and the plain-language disclaimer.
///
/// Split out of `SettingsView` so the settings hotspot stays navigable; renders exactly
/// what `aboutSection` rendered. `store` and `updates` are shared reference types, so
/// plain `let`s observe the same instances the settings window holds.
struct SettingsAboutPane: View {
	let store: FaceEnrollmentStore
	let updates: RepoRevealHelper
	@State private var savingDiagnostics = false

	/// The Mac in the header: how much under real size, how far down from the card's top
	/// edge, and how far its lid leans back, in degrees.
	private static let macScale: CGFloat = 0.72
	private static let macDrop: CGFloat = 30
	private static let macLean: Double = 12

	var body: some View {
		VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
			SettingsSection {
				// The header is the top of a Mac standing on this Mac's own desktop, a little
				// under real size and leaning back, with Gaze's panel at the camera and the name
				// on the screen under it.
				ZStack(alignment: .top) {
					AboutDesk()
					// Tall enough that, shrunk and lowered, its screen still runs past the card's
					// foot: a shorter one ended in a hard line across the header.
					MacTopUnlock(height: (330 - Self.macDrop) / Self.macScale + 4)
						.scaleEffect(Self.macScale, anchor: .top)
						.rotation3DEffect(.degrees(Self.macLean), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.4)
						.padding(.top, Self.macDrop)
						.shadow(color: .black.opacity(0.32), radius: 16, y: 8)
					LinearGradient(stops: [.init(color: .clear, location: 0.4), .init(color: .black.opacity(0.55), location: 1)],
						startPoint: .top, endPoint: .bottom)
						.allowsHitTesting(false)
					VStack(spacing: 2) {
						Spacer(minLength: 0)
						Text("Gaze")
							.font(.title.weight(.bold))
							.foregroundStyle(.white)
							.accessibilityAddTraits(.isHeader)
						Text(tr("Version \(updates.currentVersion)", "版本 \(updates.currentVersion)"))
							.font(Typography.row)
							.foregroundStyle(.white.opacity(0.82))
						// The routes out of the app. "Gaze isn't working" with nowhere in the app to say
						// so is how a bug becomes a person quietly giving up.
						HStack(spacing: 8) {
							link(tr("Website", "网站"), symbol: "safari", url: "https://gazeunlock.com")
							link(tr("Release notes", "发布说明"), symbol: "sparkles", url: "https://gazeunlock.com/releases")
							// The Discord, not the issue tracker: it is where somebody answers.
							link(tr("Get help", "获取帮助"), symbol: "bubble.left.and.bubble.right", url: "https://discord.gg/BFgKT5YJH")
						}
						.padding(.top, 14)
					}
					.padding(.bottom, 22)
					.environment(\.colorScheme, .dark)
				}
				// Takes the width it is given: the Mac in it is wider than most windows, and without a
				// minimum of zero it widened the whole page and cut both sides off.
				.frame(minWidth: 0, maxWidth: .infinity)
				.frame(height: 330)
				.clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
			}

			SettingsSection(title: tr("On this Mac", "在这台 Mac 上")) {
				SettingRow(
					title: tr("Recognition", "识别"),
					detail: tr("Runs here. No picture of you leaves this Mac.", "在本机运行。你的照片不会离开这台 Mac。")
				) {
					Text("ArcFace")
						.font(Typography.control)
						.foregroundStyle(Theme.secondaryLabel)
				}
				RowDivider(inset: Theme.rowInset)
				SettingRow(
					title: tr("Diagnostics", "诊断"),
					detail: tr(
						"A report to send when something isn’t working. Never your password or photos.",
						"出现问题时可发送的报告。绝不包含你的密码或照片。")
				) {
					Button(savingDiagnostics ? tr("Saving…", "正在保存…") : tr("Save to Desktop", "保存到桌面")) {
						savingDiagnostics = true
						Task {
							if let url = try? await GazeDiagnostics.save() {
								NSWorkspace.shared.activateFileViewerSelecting([url])
							}
							savingDiagnostics = false
						}
					}
					.gazeButton()
					.disabled(savingDiagnostics)
					.fixedSize()
				}
			}

			if updates.repositoryURL != nil {
				SettingsSection(
					title: tr("Source build", "源码构建"),
					footer: tr("For source builds, review and rebuild in your trusted checkout.", "对于源码构建，请在你信任的代码检出中检查并重新构建。")
				) {
					SettingRow(
						title: tr("Source folder", "源码文件夹"),
						symbol: "folder"
					) {
						Button(tr("Open Source Folder", "打开源码文件夹")) { updates.revealRepository() }
							.gazeButton()
					}
				}
			}

			if let donationURL {
				SettingsSection(
					title: tr("Support", "支持"),
					footer: tr(
						"Gaze is free and always will be. This only exists for anyone who wants to.",
						"Gaze 是免费的，并且永远免费。这一项只为那些想支持的人而存在。")
				) {
					SettingRow(
						title: tr("Buy me a coffee", "请我喝杯咖啡"),
						detail: tr("Opens in your browser", "在浏览器中打开"),
						symbol: "heart.fill", symbolTint: Theme.danger
					) {
						Button(tr("Open", "打开")) { NSWorkspace.shared.open(donationURL) }
							.gazeButton()
					}
				}
			}

			// Said plainly, and said here rather than in a README nobody opens.
			//
			// atmos raised it in the server: the name invites people to assume this is what
			// an iPhone does, and it isn't. The built-in camera has no depth sensor, so the
			// honest version of this app's security claim has to be on its face.
			//
			// Text, not a row with a warning triangle. An orange hazard icon reads as
			// something having gone wrong; this is a permanent, unalarming fact about how the
			// hardware works, and dressing it as an error is its own kind of dishonesty.
			SettingsSection(title: tr("What this is", "这是什么")) {
				// Headed by what this *is*, not by whose trademark it is not.
				//
				// It read "Not Apple's Face ID", which made a registered mark the largest
				// words in the pane and defined the app by a comparison to something it was
				// never trying to be. Leading with the plain description is both more useful
				// to a reader and a smaller target: the honest sentence is "a facial
				// recognition app for Mac", and the Face ID paragraph stays because the
				// difference is worth knowing — as the second thing said, not the first.
				VStack(alignment: .leading, spacing: 8) {
				Text(
					tr(
						"Gaze is a facial recognition app for Mac. It matches the face at your built-in camera against the one you enrolled, and types your login password when they agree.",
						"Gaze 是一款面向 Mac 的面容识别应用。它会将内置摄像头拍到的面容与你录入的面容进行比对，两者一致时自动输入你的登录密码。")
				)
				.font(Typography.detail)
				.foregroundStyle(Theme.secondaryLabel)
				.fixedSize(horizontal: false, vertical: true)

				Text(
					tr(
						"It is not Apple's Face ID, and not connected to Apple. Face ID uses a TrueDepth camera that measures the shape of your face with infrared dots; Macs have no such sensor. Gaze sees a flat image from an ordinary camera, so it cannot tell a face from a good photograph of one the way an iPhone can.",
						"它不是 Apple 的 Face ID，也与 Apple 无关。Face ID 使用 TrueDepth 相机，通过红外点阵测量你面部的形状；Mac 没有这样的传感器。Gaze 看到的只是普通相机拍摄的平面图像，因此无法像 iPhone 那样区分真实面容与一张足够好的照片。")
				)
				.font(Typography.detail)
				.foregroundStyle(Theme.secondaryLabel)
				.fixedSize(horizontal: false, vertical: true)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				.padding(.horizontal, Theme.rowInset)
				.padding(.vertical, 13)
			}
		}
	}

	/// One way out of the app, as a piece of glass on the picture.
	private func link(_ title: String, symbol: String, url: String) -> some View {
		Button {
			guard let link = URL(string: url) else { return }
			NSWorkspace.shared.open(link)
		} label: {
			Label(title, systemImage: symbol)
		}
		.buttonStyle(.glass)
		// Clear glass on the photo whatever the app's colour: tinted, they turned into solid slabs.
		.tint(nil)
		.buttonBorderShape(.capsule)
		.controlSize(.large)
		.help(tr("Open \(title)", "打开 \(title)"))
	}

	/// Where donations go, or nil while there is nowhere to send them.
	///
	/// The row does not appear until this is set. A Support button that opens a
	/// page which does not exist is worse than no button, and this way the app
	/// ships with the feature dormant rather than broken.
	///
	/// A link out, never a form. Taking card details inside a Mac app means a
	/// merchant agreement and PCI obligations for a tip jar; every indie app
	/// sends you to a page that already handles that properly.
	private var donationURL: URL? { nil }
}

/// A link in the credits: a soft capsule that brightens under the pointer.
struct CreditLink<Content: View>: View {
	let label: String
	let action: () -> Void
	@ViewBuilder let content: Content
	@State private var hovered = false

	var body: some View {
		Button(action: action) {
			content
				.foregroundStyle(Theme.label)
				.background(Capsule().fill(Color.primary.opacity(hovered ? 0.13 : 0.07)))
				.contentShape(Capsule())
		}
		.buttonStyle(.plain)
		.onHover { hovered = $0 }
		.animation(.easeOut(duration: 0.12), value: hovered)
		.help(label)
		.accessibilityLabel(label)
	}
}
