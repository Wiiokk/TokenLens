#!/bin/bash
# Swift Testing works with Command Line Tools; no XCTest / full Xcode dependency.
set -euo pipefail
cd "$(dirname "$0")"
SWIFT_COMPILER="$(xcrun --find swiftc)"
TESTING_PLUGIN="$(dirname "$SWIFT_COMPILER")/../lib/swift/host/plugins/testing/libTestingMacros.dylib"
TEST_FLAGS=()
# Some CLT releases ship the macro library but do not auto-discover it.
if [[ -f "$TESTING_PLUGIN" ]]; then
    TEST_FLAGS=(-Xswiftc -load-plugin-library -Xswiftc "$TESTING_PLUGIN")
fi
swift test --disable-xctest --enable-swift-testing "${TEST_FLAGS[@]}" "$@"
