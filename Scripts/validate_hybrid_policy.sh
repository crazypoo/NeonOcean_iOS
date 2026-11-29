#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/Sources/NeonOcean_iOS" "$work/Tests/NeonOceanTests"
for name in NOFeedingV1 NOTransactionV1; do
  cp "$root/NeonOcean_iOS/Infrastructure/Protocol/$name.swift" "$work/Sources/NeonOcean_iOS/"
done
cp "$root/NeonOceanTests/NOFeedingV1Tests.swift" "$work/Tests/NeonOceanTests/"
cat > "$work/Package.swift" <<'EOF'
// swift-tools-version: 6.2
import PackageDescription
let package = Package(name:"NeonOceanHybridPolicy",platforms:[.macOS(.v13)],targets:[
    .target(name:"NeonOcean_iOS",swiftSettings:[.defaultIsolation(MainActor.self)]),
    .testTarget(name:"NeonOceanTests",dependencies:["NeonOcean_iOS"],swiftSettings:[.defaultIsolation(MainActor.self)])
])
EOF
swift --version
swift test --package-path "$work"
