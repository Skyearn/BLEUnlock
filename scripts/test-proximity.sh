#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcrun swiftc -swift-version 5 BLEUnlock/ProximityEvidence.swift BLEUnlock/PresenceWakePolicy.swift Tests/main.swift -o build/proximity-tests
build/proximity-tests
xcrun swiftc -swift-version 5 BLEUnlock/Diagnostics.swift Tests/Diagnostics/main.swift -o build/diagnostics-tests
build/diagnostics-tests
