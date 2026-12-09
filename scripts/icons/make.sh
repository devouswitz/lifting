#!/bin/sh
# Draws the app icon and its alternates into Resources/Assets.xcassets from Sources/LiftingApp/AppIcons.swift.
set -e
cd "$(dirname "$0")/../.."
out="${TMPDIR:-/tmp}/setform-icons"
xcrun swiftc -O scripts/icons/main.swift Sources/LiftingApp/AppIcons.swift -o "$out"
"$out" Resources/Assets.xcassets
