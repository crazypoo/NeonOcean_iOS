#!/usr/bin/env bash
# Foundation-only source tests. Never replaces the Apple-hosted XCTest gate.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
command -v swift >/dev/null || { echo "Swift 6.2+ required." >&2; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/Sources/NeonOcean_iOS" "$work/Tests/NeonOceanTests"
for name in NOProtocolV1 NOTransactionV1 NOSceneV1 NOOTAV1 NOFeedingV1 NODeviceCommand NODeviceContract NOBindingV1 NOLifeModels NOEcologyModels NORecoveryPolicy NOGraphicsV1 NOEcologySettingsV1 NOCombatV1 NOOceanBootstrap NOWorlds; do
  cp "$root/NeonOcean_iOS/Infrastructure/Protocol/$name.swift" "$work/Sources/NeonOcean_iOS/"
done
for name in NOProtocolV1Tests NOTransactionV1Tests NOSceneV1Tests NOOTAV1Tests NOFeedingV1Tests NOLifeCommandTests NOLifeModelTests NOEcologyTests NORecoveryPolicyTests NOGraphicsV1Tests NOOceanBootstrapTests NOWorldsTests; do
  cp "$root/NeonOceanTests/$name.swift" "$work/Tests/NeonOceanTests/"
done
cat > "$work/Package.swift" <<'EOF'
// swift-tools-version: 6.2
import PackageDescription
let package = Package(name:"NeonOceanProtocolChecks",platforms:[.macOS(.v13)],targets:[
    .target(name:"NeonOcean_iOS",swiftSettings:[.defaultIsolation(MainActor.self)]),
    .testTarget(name:"NeonOceanTests",dependencies:["NeonOcean_iOS"],swiftSettings:[.defaultIsolation(MainActor.self)])
])
EOF
swift --version
NEON_VISUAL_RESOURCE_ROOT="$root/NeonOcean_iOS/Resources" swift test --package-path "$work"
echo "Foundation-only gate passed."
# Compile the actual shared UIKit renderer against Apple's simulator SDK, without
# PTools or the full project. This is a typecheck, not a hardware rendering test.
if [[ "$(uname -s)" == Darwin ]]; then
  sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
  {
    echo "import UIKit"
    sed -n '/^\/\/\/ One shared renderer for creator preview/,$p' "$root/NeonOcean_iOS/Features/MarineLife/NOLifePresentation.swift"
  } > "$work/VisualPreview.swift"
  grep -q 'enum NONeonPreview' "$work/VisualPreview.swift"
  xcrun --sdk iphonesimulator swiftc -typecheck -swift-version 6 -default-isolation MainActor \
    -sdk "$sdk" -target arm64-apple-ios17.0-simulator \
    "$work"/Sources/NeonOcean_iOS/*.swift "$work/VisualPreview.swift"
  echo "UIKit visual renderer typecheck: PASS"
fi
echo "Full Xcode/PTools build and real BLE/visual hardware remain separate gates."
