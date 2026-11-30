#!/bin/bash
# Runs the VideoReviewerCore unit tests on the iOS simulator.
#
# `swift test` on the Mac host can't build Core (it uses iOS-only APIs), and
# the Xcode project has no test target. So this copies Package.swift, Sources
# and Tests into a temporary folder without an Xcode project, where xcodebuild
# treats it as a Swift package, and runs the tests there.
#
# Usage: ios/scripts/test-core.sh [simulator-name]   (default: iPhone 17)
set -euo pipefail

IOS_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SIM_NAME="${1:-iPhone 17}"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

cp "$IOS_DIR/Package.swift" "$WORK_DIR/"
cp -R "$IOS_DIR/Sources" "$IOS_DIR/Tests" "$WORK_DIR/"

cd "$WORK_DIR"
xcodebuild test \
    -scheme VideoReviewer \
    -destination "platform=iOS Simulator,name=$SIM_NAME"
