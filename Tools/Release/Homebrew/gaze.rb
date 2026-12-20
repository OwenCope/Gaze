# Homebrew cask for Gaze. Lives in a tap repository named `homebrew-gaze`
# (github.com/OwenCope/homebrew-gaze, file Casks/gaze.rb), so people install with:
#
#     brew install --cask owencope/gaze/gaze
#
# From 1.0 Gaze is signed with a Developer ID and notarized, so macOS opens it
# without any extra step. The disk image's visible item is the Install Gaze
# app; Gaze itself sits in the image's hidden .gaze folder, which is what this
# installs into Applications.
cask "gaze" do
  version "1.0"
  sha256 "fae7104a56924566233966e3b673b9e1d109e96007028dc7eddd654bbc6f3c95"

  url "https://github.com/OwenCope/Gaze/releases/download/v#{version}/Gaze.dmg"
  name "Gaze"
  desc "Face ID-style face unlock"
  homepage "https://gazeunlock.com/"

  auto_updates true
  depends_on macos: :tahoe

  app ".gaze/Gaze.app", target: "Gaze.app"

  uninstall quit: "com.gazeunlock.Gaze"

  zap trash: [
    "~/Library/Application Support/Gaze",
    "~/Library/Preferences/com.gazeunlock.Gaze.plist",
  ]
end
