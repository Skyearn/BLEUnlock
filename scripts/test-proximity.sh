#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcrun swiftc -swift-version 5 BLEUnlock/ProximityEvidence.swift BLEUnlock/PresenceWakePolicy.swift Tests/main.swift -o build/proximity-tests
build/proximity-tests
xcrun swiftc -swift-version 5 BLEUnlock/TriggerLog.swift Tests/TriggerLog/main.swift -o build/trigger-log-tests
build/trigger-log-tests
