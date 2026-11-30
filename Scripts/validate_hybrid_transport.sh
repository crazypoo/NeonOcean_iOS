#!/usr/bin/env bash
# Apple-hosted isolated transport compile. Uses the exact public PTools source revision
# from the project's lockfile, no UIKit dependencies or generated stub transport.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/Sources/PToolsBluetooth" "$work/Sources/NeonOcean_iOS" "$work/Tests/NeonOceanTests"
rev="$(python3 - "$root/NeonOcean_iOS.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved" <<'PY'
import json,re,sys
p=next(p for p in json.load(open(sys.argv[1]))["pins"] if p["identity"]=="ptools")
rev=p["state"]["revision"]
assert re.fullmatch(r"[a-f0-9]{40}",rev)
print(rev)
PY
)"
curl --fail --silent --show-error --location --max-time 30 "https://raw.githubusercontent.com/crazypoo/PTools/$rev/PooToolsSource/PToolsBluetooth/PTBluetooth.swift" -o "$work/Sources/PToolsBluetooth/PTBluetooth.swift"
for name in NOProtocolV1 NOTransactionV1 NOTransactionLane NOSceneV1 NOOTAV1 NODeviceCommand NODeviceContract NOBindingV1 NOLifeModels NOEcologySettingsV1 NOGraphicsV1 NOOceanBootstrap NOWorlds NOEcologyModels; do
  cp "$root/NeonOcean_iOS/Infrastructure/Protocol/$name.swift" "$work/Sources/NeonOcean_iOS/"
done
cat > "$work/Tests/NeonOceanTests/TransportCompileSmokeTests.swift" <<'EOF'
import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class TransportCompileSmokeTests: XCTestCase {
    func testLiveCapabilityContract() throws {
        let raw = Data(#"{"protocolVersion":1,"supported":false,"transport":"webrtc","scope":"lan","codecs":["h264"],"audioSupported":false,"remoteAccess":false,"reason":"media_backend_unavailable"}"#.utf8)
        let cap = try NOLiveCapabilitiesV1.decode(raw)
        XCTAssertFalse(cap.supported)
        XCTAssertEqual(cap.reason,"media_backend_unavailable")
        let remote = Data(#"{"protocolVersion":1,"supported":true,"transport":"webrtc","scope":"lan","codecs":["h264"],"audioSupported":false,"remoteAccess":true}"#.utf8)
        XCTAssertThrowsError(try NOLiveCapabilitiesV1.decode(remote))
        XCTAssertThrowsError(try NOLiveCapabilitiesV1.decode(Data("{}".utf8)))
    }
    func testExactTicketPinAndMalformedLength() throws {
        let wire = Data([1,192,168,1,9,0x12,0x34] + Array(repeating:UInt8(0xAB),count:32) + Array(repeating:UInt8(0xCD),count:32))
        let ticket = try NOLANTicket.decode(wire)
        XCTAssertEqual(ticket.host,"192.168.1.9")
        XCTAssertEqual(ticket.port,4660)
        XCTAssertEqual(ticket.pin,Data(repeating:0xAB,count:32))
        XCTAssertEqual(ticket.token,String(repeating:"cd",count:32))
        XCTAssertThrowsError(try NOLANTicket.decode(Data([0])))
        XCTAssertThrowsError(try NOLANTicket.decode(Data(wire.dropLast())))
    }
}
EOF
cat > "$work/Package.swift" <<'EOF'
// swift-tools-version: 6.2
import PackageDescription
let package = Package(name:"NeonOceanTransportChecks",platforms:[.macOS(.v13)],targets:[
    .target(name:"PToolsBluetooth"),
    .target(name:"NeonOcean_iOS",dependencies:["PToolsBluetooth"],swiftSettings:[.defaultIsolation(MainActor.self)]),
    .testTarget(name:"NeonOceanTests",dependencies:["NeonOcean_iOS"],swiftSettings:[.defaultIsolation(MainActor.self)])
])
EOF
swift test --package-path "$work"
