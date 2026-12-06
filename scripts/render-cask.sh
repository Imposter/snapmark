#!/bin/bash
# Prints the Homebrew cask for a SnapMark release.
#   scripts/render-cask.sh <version> <dmg-sha256> [owner/repo]
set -euo pipefail

VERSION="${1:?usage: render-cask.sh <version> <sha256> [owner/repo]}"
VERSION="${VERSION#v}"
SHA256="${2:?missing sha256}"
REPO="${3:-Imposter/snapmark}"

[[ "$SHA256" =~ ^[0-9a-f]{64}$ ]] || { echo "invalid sha256: $SHA256" >&2; exit 1; }

cat <<EOF
cask "snapmark" do
  version "${VERSION}"
  sha256 "${SHA256}"

  url "https://github.com/${REPO}/releases/download/v#{version}/SnapMark-#{version}.dmg"
  name "SnapMark"
  desc "Native screenshot and markup tool in the spirit of Flameshot"
  homepage "https://github.com/${REPO}"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "SnapMark.app"

  uninstall quit: "app.snapmark.SnapMark"

  zap trash: [
    "~/Library/Preferences/app.snapmark.SnapMark.plist",
    "~/Library/Saved Application State/app.snapmark.SnapMark.savedState",
  ]

  caveats <<~EOS
    SnapMark isn't notarized yet, so the first launch shows
    "Apple could not verify SnapMark". To open it, once:
      1. Click Done in that dialog.
      2. Open System Settings → Privacy & Security, scroll down and
         click Open Anyway next to SnapMark, then confirm.

    Then allow it under System Settings → Privacy & Security →
    Screen & System Audio Recording, and press ⇧⌘2 to capture.
  EOS
end
EOF
