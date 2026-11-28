# PTools SwiftPM consumer validation

See [PTOOLS_SPM_INTEGRATION_PLAN.md](PTOOLS_SPM_INTEGRATION_PLAN.md) for current products and [NEONOCEAN_IOS_MASTER_PLAN.md](NEONOCEAN_IOS_MASTER_PLAN.md) for PRE-FLIGHT status. The app now uses PTools revision feea06632856c93cdee8ec589d3ca5d387b70a7a with ptools, PToolsBluetooth and PooToolsMotion. It uses Swift 6, programmatic UIKit and iOS 17 minimum.

Original Core-only revision d7e6bf1 was built successfully per user, and Package.resolved was committed at caf0e0d. The existing lock is intentionally retained as an input to the resolver, not a claim of resolution of the new revision. Xcode must regenerate it.

## Local Mac gate

```sh
xcodebuild -project NeonOcean_iOS.xcodeproj -scheme NeonOcean_iOS -showdestinations
NEONOCEAN_TEST_DESTINATION='platform=iOS Simulator,id=<available simulator UUID>' bash Scripts/validate_preflight.sh
```

Open the project and install on a real iPhone. Test PTools loading, scan actual Pi, start phone motion, stop, repeat, background/foreground. No mock device data. Scan does not yet pair/connect or send food; those are Phase 02/04. A valid scan response does not prove pairing or GATT communication. Actual iOS build/test/permissions/hardware status pending.

## Evidence

Swift 6.2.1 Linux isolated package using byte-identical NOProtocolV1.swift (blob db2348c704da8e7ed55334fb7c27b46301a056e5) and NOProtocolV1Tests.swift (blob 11341f11848c26743cc327e4b8f3e2f41966f539), with default MainActor isolation: 3 XCTest passed, 0 failures. No UIKit/CoreBluetooth/CoreMotion linked by this isolated test. Full Xcode target not executed: Linux has no xcodebuild. Static checks of JSON, package products, shared scheme, purpose strings and removal of Main storyboard performed.

Historical regressions: Xcode JSON package reference is PTools (repository basename); product is ptools. Do not duplicate a normal library in explicit target dependencies. Exact tag 5.69.0 was unavailable; pin a real revision. If missing product recurs, inspect the first resolver error before changing the project.

## Phase 00–01 update

Settings > Hardware diagnostics now hosts the earlier scan/motion probe. The main root is the four-tab UI; the center action is a disconnected feeding entry, not a working feeding session. The four additional products and updated tests need host validation; historical 3/3 codec evidence applies only to the original isolated protocol tests. No new XCTest run in this revision.

## Phase 02 update

The app uses nine direct products. NODeviceSession is the only BLE central owner; hardware diagnostics routes to the same connection manager and independently probes phone motion. Real scan/connection/verification source added. New NODeviceContractTests are authored, not executed in Xcode. Resolve/build/test and Pi/iPhone acceptance remain pending.

## Phase 03 update

Ten direct products, including PToolsModelCore. New codec/model fixture XCTest files are included in the existing test target; Xcode and actual Pi validation remain pending. See PHASE_03.md for gates.

Phase 03 executed isolated Swift 6.2.1 codec XCTest: 6/6 passed, byte-identical source/test blobs verified (see PHASE_03.md). Model tests and full host/real BLE remain pending.

## Binding protocol update

Current Pi baseline is a4448a9db4087bfdc62c51c80739ed1d3dc26676. See [BINDING_SYNC.md](BINDING_SYNC.md) for the superseding consumer Binding Service, role/identity verification, opt-in foreground automatic reconnect and negotiated read-status vs legacy-notify ACK transport. Earlier sections describe historical baselines; manual MAC trust and notify-only assumptions no longer apply to consumer mode. Physical acceptance remains pending.

## Phase 04 update

See [PHASE_04.md](PHASE_04.md): real motion feeding and physical exit ledger, negotiated read-status/legacy-notify ACK, exclusive foreground session and no replay. Source implemented; actual Apple build, SpriteKit and Pi latency validation pending. Earlier statements deferring feeding are historical.

Phase 04 isolated Swift 6.2.1 regression: 7/7 passing, exact blob hashes in PHASE_04.md. No Apple SDK or physical execution.

## Phase 05 update

See [PHASE_05.md](PHASE_05.md) for real Device creatures/individual/lineage, snapshot-safe pagination, simulated life data, navigable lineage and mutual exclusion. Pi Phase 05 reference 9a74756b585e711b37eece34a65edc0a66ed5260. Apple and physical acceptance pending.

Phase 05 isolated Swift 6.2.1 tests: 8/8 passed, exact four blob hashes in PHASE_05.md. PToolsModelCore and full host/physical tests remain pending.

## Phase 06 update

See [PHASE_06.md](PHASE_06.md): read-only ecosystem monitor, latest event history, territory sites and social pairs, bounded snapshot-safe pagination and lineage navigation. Pi reference 9a74756b585e711b37eece34a65edc0a66ed5260. Apple and real BLE acceptance pending.

Phase 06 isolated Swift 6.2.1 XCTest 9/9 passing; exact blobs and scope in PHASE_06.md. Locale key parity and shared query guard static checks pass. PToolsModelCore, Apple SDK and real BLE remain pending.

## Phase 07 update

See [PHASE_07.md](PHASE_07.md): Scene V1 catalog, full-schema draft, visual preview, revisioned mutation, data-only config import/export and daily schedule. Pi reference 768d85a85337678307a06f9c9dc103c12949e446. Apple and physical acceptance pending.

Phase 07: isolated Swift 6.2.1 tests 14/14 passing (8 new Scene + 6 prior transaction). Explicit nonisolated fixes the prior transaction XCTest class default MainActor initializer issue. Exact hashes in PHASE_07.md. Full Apple and physical acceptance pending.

## Phase 08 update

See [PHASE_08.md](PHASE_08.md): separate resource OTA upload and Software OTA V1 Pi-owned HTTPS CHECK/INSTALL, same-device recovery and Build verification. Pi reference 2ebe93e007e571d451c5e294a37a038399047e0f. Apple and physical acceptance pending.

Phase 08 isolated Swift 6.2.1 tests 23/23 passed; see PHASE_08.md exact blob hashes. Full Apple build, actual OTA and recovery pending.

## Phase 09 local-only QA

See [PHASE_09.md](PHASE_09.md). Five new recovery XCTest passed in isolated Linux Swift 6.2.1; exact blob hashes recorded. Full portable suite, Apple-hosted suite, unsigned device build and physical acceptance pending. Actual checked-in PTools lock is stale (d7e6bf1 versus requested feea066); resolve on Mac. No release or distribution.
