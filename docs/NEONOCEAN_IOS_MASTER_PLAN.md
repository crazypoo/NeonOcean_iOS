# NeonOcean iOS — master implementation plan

## Baseline and scope

UIKit programmatic UI; iOS 17+; Swift 6 host mode with MainActor default isolation; Xcode 27.2 JSON project; PTools SwiftPM, no CocoaPods. Pi 4B 8 GB runs Godot/BlueZ independently. Use real BLE only, no mock transport, no simulated device state in the UI. Pure wire-codec tests use literal protocol fixtures, not fake peripherals. The phone is a controller, not a duplicate aquarium engine. No REST/WS assumptions, no arbitrary OS commands or remote reboot/reset. PTools development baseline feea06632856c93cdee8ec589d3ca5d387b70a7a; Pi protocol baseline 13675a78898e75241a2044191a62f1f356bd9320 on feature/pi-foundation (not Pi main).

## PRE-FLIGHT-001–016

| ID | Deliverable | Status |
|---|---|---|
| 001 | Remove CocoaPods configuration | Done |
| 002 | PTools Core SPM integration | Prior host compiled per user |
| 003 | Xcode JSON package references | Prior host opened per user |
| 004 | Original Package.resolved committed | Done; needs re-resolution for new revision |
| 005 | Update PTools to pinned BLE/motion revision | Configured; resolve pending |
| 006 | Direct PToolsBluetooth product and real scan probe | Source done; device pending |
| 007 | Direct PooToolsMotion product and phone gravity probe | Source done; device pending |
| 008 | Swift 6 language mode | Configured; full host build pending |
| 009 | Bluetooth purpose description, user-initiated scan | Source done; authorization/device pending |
| 010 | Motion purpose description, session lifetime and background stop | Source done; device pending |
| 011 | Application/Infrastructure/Features/Tests boundaries | Source done |
| 012 | SceneDelegate creates UIWindow programmatically; remove Main.storyboard; keep LaunchScreen | Source done |
| 013 | Hosted XCTest target and shared scheme; real protocol fixtures | Source done; 3/3 isolated Swift tests passed; Xcode test pending |
| 014 | Pin Raspberry wire contract and parity matrix | Done |
| 015 | Master, SPM and protocol plans | Done |
| 016 | Resolve, Debug/Release build, XCTest, device acceptance | Script authored; Xcode/hardware pending |

## Implementation sequence and acceptance

| Phase | IDs | Work and exit gate |
|---|---|---|
| 00 | IOS-001–012 | Dependency baseline, signing, shared scheme, build gate; compile and run real app |
| 01 | IOS-013–032 | App coordinator, PTools base/nav, four tabs with center feeding action, theme, ConstraintLayout, reusable lists/buttons, error/loading, localizations, accessibility, iPhone/iPad adaptive layout; inspect navigation/rotation |
| 02 | IOS-033–060 | Explicit BLE consent, filtered scan, device selection, OS pairing/trust, remembered UUID, connection generation, discovery, capability read, radio/permission errors, disconnect/reconnect, lifecycle, negotiated write size, confirmed notifications; verify on actual Pi |
| 03 | IOS-061–084 | LE frame codec, request ID allocation, serialized transaction lane, application ACK, page assembly, timeout/error mapping, device status and diagnostics, snapshot age, retry/revision; fixture tests and real read-only query |
| 04 | IOS-085–114 | SpriteKit container and particles; gravity/rotation with phone session, calibration, haptics, deterministic exit counting, feeding session BEGIN/STREAM/END, 10–20Hz heartbeat, cumulative counts, ACK/uncertain outcome, stop on disconnect/background, no replay; physical Pi end-to-end feeding |
| 05 | IOS-115–144 | Marine species/catalog, individual UUID detail, search/filter, pagination consistent snapshotId, lineage traversal and cycle bounds, loading/offline; real creature/lineage queries |
| 06 | IOS-145–168 | Ecosystem metrics, births/deaths/mutations, events, territories, relations, water indicators and snapshot freshness; no unsupported live sensors or write commands |
| 07 | IOS-169–200 | Seven scene presets, clone/edit/import/export, environment/rule controls, visual preview, revision conflicts, activate/delete/schedule, read-only built-in and OTA; compare durable ACK and actual display |
| 08 | IOS-201–228 | Signed data-only resource archives, archive bounds, retained transfer ID/bytes, offset resume, verify/install/select/catalog, progress, rollback, feeding-priority arbitration, ambiguous receipt handling; physical interruption/resume and wrong signature tests |
| 09 | IOS-229–260 | Security, accessibility, localization, performance, long-running BLE and motion, Pi soak, local Debug/Release/device builds and hosted XCTest; distribution and publishing explicitly excluded by owner |

Task ranges reserve numbering for per-phase detailed checklists; do not mark unused numbers complete. PRE-FLIGHT and Phase 00 overlap intentionally; reuse evidence rather than duplicate work.

## Architecture boundaries

Application owns scene and navigation, Foundation owns UI/theme/config, Infrastructure owns generic library integration and wire codecs, Domain owns value/state models, Features owns UIKit screens. Current directories contain actual implemented files only; introduce other folders when features need them. All UI MainActor; transport state actor-isolated; immutable Sendable values cross boundaries. One real BLE connection and one transaction lane per selected Pi, separate feeding/scene/device/OTA protocol owners coordinated by a session arbiter. No raw CBPeripheral or mutable sensor objects escape PTools. Do not use PooToolsAll; explicitly link products consumed by each target.

## Acceptance rules

A source commit is not a hardware sign-off. Use Scripts/validate_preflight.sh on a Mac with the installed Xcode 27.2-compatible SDK. Resolve the new dependency, check generated lock file, build Debug and Release, run hosted XCTest on selected simulator, then install on iPhone and scan actual Pi, start/stop motion and background the app. Record OS, Xcode, device, Pi commit, logs, and resulting Package.resolved. No mock transport, no fabricated lock, no production release claim until real device verification.

## Phase 00–01 implementation evidence

See [PHASE_00_01.md](PHASE_00_01.md) for the numbered source implementation checklist, remaining host/hardware verification and UI acceptance. The root now uses PTools' tab controller, real diagnostics remain available in Settings. No fake aquarium values or mock transport. The dependency revision stays unchanged until a verified reason to update it exists.

## Phase 02 implementation evidence

See [PHASE_02.md](PHASE_02.md) for IOS-033–060, shared real BLE session, encrypted Info verification, device UI, storage, lifecycle, and the physical acceptance gate. Phase 03 owns the application transaction lane and codecs; Phase 02 exposes a validated generation-scoped PTools connection only, and sends no application writes.

## Phase 03 implementation evidence

See [PHASE_03.md](PHASE_03.md) for IOS-061–084. Shared Scene/Device frame primitives and a real Device-only serialized transaction lane are implemented; Device status/info/optional diagnostics populate the dashboard. No mock transport and no feeding/scene/OTA mutation. Physical BLE and Xcode acceptance remain pending.

## Binding protocol update

Current Pi baseline is a4448a9db4087bfdc62c51c80739ed1d3dc26676. See [BINDING_SYNC.md](BINDING_SYNC.md) for the superseding consumer Binding Service, role/identity verification, opt-in foreground automatic reconnect and negotiated read-status vs legacy-notify ACK transport. Earlier sections describe historical baselines; manual MAC trust and notify-only assumptions no longer apply to consumer mode. Physical acceptance remains pending.

## Phase 04 update

See [PHASE_04.md](PHASE_04.md): real motion feeding and physical exit ledger, negotiated read-status/legacy-notify ACK, exclusive foreground session and no replay. Source implemented; actual Apple build, SpriteKit and Pi latency validation pending. Earlier statements deferring feeding are historical.

## Phase 05 update

See [PHASE_05.md](PHASE_05.md) for real Device creatures/individual/lineage, snapshot-safe pagination, simulated life data, navigable lineage and mutual exclusion. Pi Phase 05 reference 9a74756b585e711b37eece34a65edc0a66ed5260. Apple and physical acceptance pending.

## Phase 06 update

See [PHASE_06.md](PHASE_06.md): read-only ecosystem monitor, latest event history, territory sites and social pairs, bounded snapshot-safe pagination and lineage navigation. Pi reference 9a74756b585e711b37eece34a65edc0a66ed5260. Apple and real BLE acceptance pending.

## Phase 07 update

See [PHASE_07.md](PHASE_07.md): Scene V1 catalog, full-schema draft, visual preview, revisioned mutation, data-only config import/export and daily schedule. Pi reference 768d85a85337678307a06f9c9dc103c12949e446. Apple and physical acceptance pending.

## Phase 08 update

See [PHASE_08.md](PHASE_08.md): separate resource OTA upload and Software OTA V1 Pi-owned HTTPS CHECK/INSTALL, same-device recovery and Build verification. Pi reference 2ebe93e007e571d451c5e294a37a038399047e0f. Apple and physical acceptance pending.

## Phase 09 scope

See [PHASE_09.md](PHASE_09.md). No distribution, archive/export, upload, release tag, or App Store Connect actions. Source hardening, local build/test gates and real device acceptance only; source implementation is not hardware sign-off.
