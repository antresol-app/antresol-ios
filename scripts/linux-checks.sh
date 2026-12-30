#!/bin/sh
# What can be checked without Xcode, in a Swift container (.github/workflows/checks.yml):
# the syntax of every Swift file, and the design-system guard, which only reads the sources.
# The rest of the tests need Apple's frameworks: make apple-test on a Mac.
#
#   docker run --rm -v "$PWD":/repo swift:6.2-noble /repo/scripts/linux-checks.sh
set -eu
cd "$(dirname "$0")/.."

echo "== syntax"
find App Widgets AppTests UITests VaultKit -name '*.swift' -not -path '*/.build/*' -print0 |
	xargs -0 -n 1000 swiftc -frontend -parse -swift-version 6 -enable-bare-slash-regex

echo "== design system"
# a package with that one test beside the real sources: it finds them from its own path
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/VaultKit/Tests/VaultUITests"
cp -R App Widgets "$work/"
cp -R VaultKit/Sources "$work/VaultKit/"
cp VaultKit/Tests/VaultUITests/DesignSystemGuardTests.swift "$work/VaultKit/Tests/VaultUITests/"
cat > "$work/VaultKit/Package.swift" <<'P'
// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "Guards", targets: [.testTarget(name: "VaultUITests")])
P
swift test --package-path "$work/VaultKit"
