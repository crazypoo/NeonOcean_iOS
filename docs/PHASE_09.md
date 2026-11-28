# Phase 09 — local quality and acceptance (IOS-229–260)

User scope: performance, security and full engineering acceptance; **no publishing or distribution**. No archive/export, App Store Connect, signing/distribution changes, release tags, software releases, or uploads. Existing iPhone development signing configuration remains unchanged.

Baseline: iOS parent 5c0f0d2dc58a3843a6ddec3c7fb695e50f22493e; Raspberry feature/pi-foundation 2ebe93e007e571d451c5e294a37a038399047e0f; PTools requested feea06632856c93cdee8ec589d3ca5d387b70a7a. Actual checked-in lock still references d7e6bf1cd6b2c92cbfb409cd993266a5347c0f36; do not edit or invent lock. Resolve using actual Xcode and verify revision. PTools Bluetooth public API was inspected at requested pin. No dependency upgrade and no mock.

## Numbered work and gate status

| ID | Work | State |
|---|---|---|
| IOS-229 | Pin Phase 09 protocol reference and About revision | Source |
| IOS-230 | Review Swift 6 isolation, correct 5 legacy XCTest classes | Source |
| IOS-231 | Centralize bounded reconnect delay/identity/expiry policy | Source + isolated tests |
| IOS-232 | Pending software recovery cannot CLAIM or switch aquarium | Source |
| IOS-233 | Legacy transaction subscribe error invalidates/disconnects lane | Source |
| IOS-234 | Validate final mailbox health and reject malformed resource notifications | Source |
| IOS-235 | Feeding/resource subscription failure disconnect cleanup | Source |
| IOS-236 | Software refresh failure clears stale status and disconnects quarantined transport | Source |
| IOS-237 | CHECK deadline reports timeout; no stale candidate from previous check | Source |
| IOS-238 | Authorization security error stops auto reconnect and disconnects | Source |
| IOS-239 | Pending/fault OTA authorization and forget UI gates | Source + hosted tests authored |
| IOS-240 | Resource ACK progress sampling, terminal/phase updates retained | Source + isolated tests |
| IOS-241 | Resource catalog render key and bounded card refresh | Source |
| IOS-242 | Dashboard data equality and deduplicated rebuild | Source |
| IOS-243 | Clear prior diagnostics on refresh; retained status explicitly stale/error-labeled | Source |
| IOS-244 | Device manager skips unrelated snapshot rebuilds | Source |
| IOS-245 | Idle SpriteKit canvas pause | Source |
| IOS-246 | Stop sensor/physics on resign active and background | Source |
| IOS-247 | Weak references for presented diagnostics/feeding controllers | Source |
| IOS-248 | Accessible button labels, row hints, heading traits, interactive keyboard dismissal | Source; VoiceOver/large text device gate pending |
| IOS-249 | Three-language diagnostics text and sanitized motion errors | Source; locale key parity checked |
| IOS-250 | Portable Foundation-only regression runner | Script authored; five new tests executed separately |
| IOS-251 | Software GATT/Owner/pending-intent gate regression | Hosted tests authored, not executed |
| IOS-252 | Static Xcode/permission/localization and resolved revision gates | Script updated; partial remote static inspection only |
| IOS-253 | Debug/Release simulator builds and xcresult | Pending Mac |
| IOS-254 | Hosted XCTest suite and PToolsModelCore parsing | Pending Mac |
| IOS-255 | Unsigned device SDK build | Pending Mac |
| IOS-256 | Binding, reconnect and foreground BLE fault-injection acceptance | Pending iPhone + Pi |
| IOS-257 | Motion/feeding/scene/ecology/resource/software end-to-end acceptance | Pending iPhone + Pi |
| IOS-258 | Performance, VoiceOver, Dynamic Type, iPad rotation and soak evidence | Pending iPhone + Pi |
| IOS-259 | Local QA evidence and manual acceptance checklist | Script and documentation authored |
| IOS-260 | Archive/distribution/upload/release | Excluded at user request |

The source review is not a certification of every PTools/UIKit API call or a complete security audit. The 79 XCTest methods in 13 source test files include two new hosted contract tests and five new Foundation-only recovery tests. The portable runner selects 55 methods across nine test files; full suite requires Apple SDK/PTools. Only the five recovery tests were actually rerun in this turn, on Linux Swift 6.2.1 with both targets default MainActor isolation, 5/5, zero failures. The exact Git blobs match the tested files:
- NORecoveryPolicy.swift: 3efaa8d5ef0c598e97fa0f4a992145cc8c300a56
- NORecoveryPolicyTests.swift: 0faeb5af4a4d65ac368ec265704963a1c2495a50

Earlier phase test reports are historical, not a substitute for rerunning the combined suite. Locale sets match (561 keys in en/zh-Hans/zh-Hant), direct keys in changed diagnostics/device/feeding/resource pages checked. No xcodebuild available in authoring environment and container GitHub DNS unavailable; no actual repository checkout/host build, full portable suite or BLE execution in this turn. GitHub connector used for source review/commit.

## Run local gates (Mac)

From repository root:
```sh
git pull --ff-only
xcrun simctl list devices available
NEONOCEAN_TEST_DESTINATION='platform=iOS Simulator,id=<actual-simulator-UUID>' bash Scripts/validate_phase09.sh
```

Replace the UUID with a real available simulator. This runs the Foundation-only runner, resolves PTools, checks actual lock, builds Debug/Release simulator, runs hosted XCTest, then performs an unsigned Release device SDK build. It saves revision, Xcode info, simulator list, logs, resolved lock and xcresult in a unique local evidence directory; optionally set NEONOCEAN_EVIDENCE_DIR. It does not archive, sign for distribution, install, publish or upload. A successful host gate does not imply physical acceptance. Review and commit any legitimate regenerated lock separately. Run just `bash Scripts/validate_protocols.sh` for Foundation-only tests without Xcode/PTools; requires Swift 6.2+. Do not manually substitute the pin.

## Physical acceptance matrix — not executed

Record actual iPhone model/iOS, Xcode, iOS commit, resolved lock, Pi commit, Bluetooth transport, signed release build if applicable, start/end times and observed result. Do not copy keys, device UUIDs or payloads into shared logs.

| Area | Procedure | Pass criterion |
|---|---|---|
| BLE permissions | Fresh installation, deny Bluetooth, enable via Settings, toggle radio | No crash; readable state; no writes without verified connection |
| Binding | Owner claim, Member claim, closed window, revoke Member, reconnect | Same stable UUID and authorized slot; Member cannot access Scene or either OTA |
| Recovery | Disconnect during scan/connect, toggle radio, background/foreground, cancel recovery | No stale callback changes active generation; regular retries bounded; update-specific retries never CLAIM or replay |
| Device/Scene | Real status/info/diagnostics and creatures, revision conflict, malformed/partial transaction, missing capability | Fresh/stale/unavailable distinguished; invalid response rejected; no automatic mutation replay |
| Motion/feeding | Tilt/shake 60 Hz, rotation, Control Center, lock screen, exit and reconnection | Only actual escaped particles credited, no continued sensor/physics or post-disconnect replay; counters match Pi |
| Resource | Signed creature/scene, invalid signature, link loss/resume, verify/install/cancel, dependency rejection | Same archive/ID/offset, real ACK progress; server rejects invalid data; catalog confirms version |
| Software | Owner CHECK, failed HTTPS/signature, available build, explicit INSTALL, restart and rollback | Pi fetches locally; no phone ZIP/URL; reconnect same ID; verify exact Build and phase; no replay |
| UI | Small iPhone, large iPhone, iPad rotation, large accessibility text, VoiceOver, three locales | No clipping, reachable controls, accessible labels, no invalid state actions |
| Soak | 30 min connected read-only/manual refresh; 20 connect/disconnect cycles; repeated 120s bounded feeding; repeat modal open/close | No crash, monotonic retained-memory trend investigated, no orphaned tasks or unexpected writes |
| Performance | Instruments Allocations/Leaks, Time Profiler, Core Animation, Energy Log on device; capture before/after | Measure real memory, CPU, energy, dropped frames and BLE response times; no claimed numeric improvement until measured |

Use actual signed test resources and an authorized test Pi with backup before software fault injection. Never interrupt power during normal update; controlled failure-injection requires recoverable test device and backup. Software Service needs stable launcher, provisioned pinned public key and actual signed GitHub release; no publication in this task. Full software update acceptance is blocked until such a release is available. Rendering/engine health are independent of GATT receipt. Phase 09 closes only after remaining local and physical gates have evidence, except explicitly excluded publication.
