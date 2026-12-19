# Architecture review, 2026-12-19

Survey: `codebase-check/survey.py`. Seven files are past the 1,000-line "act" mark; the most-changed files this month (Preferences, SettingsView, NotchCapsuleController, LockWatcher, GazeApp) are mostly the same ones. Every card below is a behaviour-preserving refactor: no feature changes mixed in, it builds after every step, and each step is proven unchanged before the next.

## Settings, one file per page  [Strong]

Files: Sources/App/SettingsView.swift (5,125 lines; the `SettingsView` struct alone is 2,760 lines, plus about 40 private types)
Signal: file over 1,000 lines; one change (Places, Concentric corners) touched the same file in five places.
Problem: every page's settings are computed properties of one struct, so App Lock's stage, the About page, the colour switcher and the swipe paging all live in one file. Finding where "Concentric corners" is drawn means searching 5,000 lines, and every edit recompiles all of it.
Proposal: the same views, moved, as extensions of `SettingsView` in files named for the page they draw:

```
SettingsPane.swift            SettingsPane, SettingsPlace, PlaceLabel
SettingsView.swift            the window: sidebar, toolbar, paging, search (~900 lines)
SettingsView+Unlock.swift     hero, faces, unlock options (FaceRow, AddFaceRow, TrackpadSwipeToRemove)
SettingsView+Security.swift   movements, security, permissions (MovementCards)
AppLockStage.swift            the stage, AppLockIcon, AppLockDockIcon, AppLockTile, AppLockTour
AppearanceSettings.swift      appearance section, AppColour, AppColourWash, AppColourSwitcher
GeneralSettings.swift         updates, behaviour, walkthrough, ScanTriggerChoices
AboutSettings.swift           SettingsAboutPane, SettingsCreditsPane, CreditLink, AboutDesk, DeskBlur
PageSwipe.swift               PageSwipe, PageSwipeCatcher, PageTitleStrip, GenieGrow, SidewaysScrollZone
```

Members other files need lose `private` (they stay inside the module).
Benefits: each page's code in one place; smaller compiles; a page can be read whole.
Proof of same behaviour: build; SettingsUX, Toolbar, SettingsSearch, SettingsLaunch, SettingsInteraction suites (SettingsUX reads SettingsView.swift for its checks: it will read the Settings files together); screenshots of all eight pages in light and dark compared pixel for pixel before and after.
Plan: one step per file moved (nine steps).

## Theme: tokens apart from the parts  [Strong]

Files: Sources/App/Theme.swift (1,669 lines)
Signal: file over 1,000 lines.
Problem: the colour and size tokens share a file with window glass, window corners, the settings rows, buttons, menus and glass panels. Changing a row means scrolling past the window code and the other way round.
Proposal:

```
Theme.swift          Theme, Typography (tokens only, ~450 lines)
WindowChrome.swift   WindowGlass, ClearWindowGlass, VibrantBackground, WindowCorners, TitlebarDrop, KeyablePlainWindow
SettingsRows.swift   SettingsSection, RowDivider, SettingRow, SettingToggle, StatusLine, SettingsField, SettingsChoiceMenu, SettingsSegments, InfoButton
GazeButton.swift     GazeButtonProminence, GazeButtonModifier
GazeGlassPanel.swift GazeGlassPanel and its finish and rims
```

Benefits: tokens readable at a glance; each part next to its own kind.
Proof of same behaviour: build; the same suites and screenshots as above.
Plan: one step per new file (four steps).

## The notch panel, one file per shape  [Worth exploring]

Files: Sources/LockScreen/NotchCapsule.swift (1,677 lines)
Signal: file over 1,000 lines; this week's bugs (Floating too small under a notch, the padlock beside the Notch tab, the return into the notch) were all in shape-specific layout inside one view.
Problem: the notch drop, the ear flank, Floating and the island are four bodies and four layouts as private members of one 1,200-line view. Floating's layout can only be checked by rendering.
Proposal: `NotchCapsuleModel.swift`; the metrics and animation constants in `NotchPanelMetrics.swift`; Floating's layout as a plain function of plain values, tested directly:

```swift
struct FloatingLayout: Equatable {
	static func make(expanded: Bool, phase: Phase, form: IslandForm, hasNotch: Bool,
		cutout: NotchMetrics.Cutout?, notchInset: CGFloat, cutoutWidth: CGFloat) -> FloatingLayout
}
```

and each shape's body in its own extension file.
Benefits: a layout bug becomes a failing test instead of a screenshot; changing one shape cannot move another.
Proof of same behaviour: Notch and NotchController suites; panel films (`SEQ`) of every shape and style before and after, frame for frame.
Plan: model and metrics out; then Floating's layout as a tested function; then one shape per step.

## Launch wiring and the menu bar out of GazeApp  [Worth exploring]

Files: Sources/App/GazeApp.swift (1,197 lines)
Signal: file over 1,000 lines; the menu bar redesign is next.
Problem: the app's scenes, AppServices (320 lines), the app delegate's launch wiring (230), the menu bar menu (140) and the fix for SwiftUI's invisible menu bar window share one file.
Proposal: `AppServices.swift`, `AppDelegate.swift`, `MenuBar.swift` (MenuBarContent, LanguageMenu, MenuBarVisibility, GazeStatusItemLabel, the invisible-window fix). GazeApp.swift keeps the scenes.
Benefits: the menu bar redesign happens in one small file.
Proof of same behaviour: build; Toolbar and SettingsLaunch suites; the menu opened and compared.
Plan: three steps.

## LockWatcher's decision as a plain type  [Worth exploring, security path]

Files: Sources/Security/LockWatcher.swift (2,168 lines)
Signal: file over 1,000 lines; Places added a fifth rule to two places in it.
Problem: whether a scan may start (enrolled, not paused, Places, lockout, screen saver, execution policy) is written out twice, inline, in a 2,000-line class.
Proposal: `UnlockEligibility.decide(_ facts: Facts) -> Decision` taking plain values and returning allow or the reason it refused, used at both sites and tested on its own. Matching, anti-spoof, movements and the input guard are not touched.
Benefits: one place for the rule; every refusal reason tested.
Proof of same behaviour: Hardening, LockScreenSecurity, AdminPrompt and AppLock suites; a table test of the old and new rule over every combination of the facts.
Plan: two steps (add the type with its tests; move both sites to it).

## Shared test stand-ins  [Speculative]

Files: Tests/*/ (FaceSample, SecureVault, BiometricGate, FaceEmbedder each redefined in 3 or 4 test folders)
Problem: the copies can drift from the real types and from each other.
Proposal: one set in Tests/Support, included by each suite's run.sh.

## Top recommendation

Settings, one file per page, then Theme. Both are pure moves with the biggest relief and the least risk, and every later card is easier after them.

## Considered, not recommended now

- AutoFillPromptApproval.swift (1,074): prompt matching that was just hardened and is pinned by the ProductBoundary suite; splitting it buys little and risks the boundary.
- AutofillPage.swift (1,068): one page, cohesive.
- ThirdParty/TourKit: a vendored copy; kept as it came.
