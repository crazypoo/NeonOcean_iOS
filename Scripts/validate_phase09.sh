#!/usr/bin/env bash
# Local QA only. No archive, export, upload, tag or release.
set -euo pipefail
cd "$(dirname "$0")/.."
project=NeonOcean_iOS.xcodeproj
scheme=NeonOcean_iOS
command -v xcodebuild >/dev/null || { echo "Apple SDK unavailable: host and hardware gates NOT passed." >&2; exit 2; }
: "${NEONOCEAN_TEST_DESTINATION:?Set a concrete installed iOS Simulator destination, e.g. platform=iOS Simulator,id=<UUID>}"
evidence="${NEONOCEAN_EVIDENCE_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/neonocean-qa.XXXXXX")}"
mkdir -p "$evidence"
evidence="$(cd "$evidence" && pwd)"
run="$(mktemp -d "$evidence/run.XXXXXX")"
echo "Local evidence: $run"
git rev-parse HEAD > "$run/revision.txt"
bash Scripts/validate_protocols.sh 2>&1 | tee "$run/protocol-tests.log"
xcodebuild -version > "$run/xcode.txt"
xcrun simctl list devices available > "$run/simulators.txt"
# Preflight validates and resolves PTools, then builds Debug/Release and runs hosted XCTest.
# Keep the actual generated lockfile, never edit it to make the gate pass.
NEONOCEAN_QA_RUN_DIR="$run" bash Scripts/validate_preflight.sh 2>&1 | tee "$run/preflight.log"
cp "$project/project.xcworkspace/xcshareddata/swiftpm/Package.resolved" "$run/Package.resolved"
# Unsigned device build checks iPhone SDK compilation, not installation/signing.
xcodebuild -project "$project" -scheme "$scheme" -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$run/DerivedData" \
  -disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO \
  -resultBundlePath "$run/DeviceBuild.xcresult" build 2>&1 | tee "$run/device-build.log"
echo "Host and unsigned device-build gates passed. Physical acceptance remains manual; see docs/PHASE_09.md."
