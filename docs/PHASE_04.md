# Phase 04 — motion feeding (IOS-085–114)

Pi feature/pi-foundation a4448a9db4087bfdc62c51c80739ed1d3dc26676; PTools feea06632856c93cdee8ec589d3ca5d387b70a7a. References services/feeding.py, docs/BLE_PROTOCOL_V1.md and BINDING_PROTOCOL_V1.md. Real BLE only; no fake transport or aquarium count.

| ID | Source delivery |
|---|---|
| IOS-085 | Full-screen center feeding modal |
| IOS-086 | Verified capability and foreground eligibility |
| IOS-087 | Five exact food IDs |
| IOS-088 | PTDeviceMotionSession 60Hz requested |
| IOS-089 | First valid sample before BEGIN; first-sample reference |
| IOS-090 | Map device gravity into interface orientation |
| IOS-091 | Bounded shake acceleration and telemetry |
| IOS-092 | SpriteKit 320x340 logical aspect-fit scene |
| IOS-093 | Physical box walls and top aperture |
| IOS-094 | Collision/restitution/friction/damping bodies |
| IOS-095 | Explicit 80-particle charge and five visual colors |
| IOS-096 | Physical gravity and inertial shake |
| IOS-097 | Swept trajectory intersection with the aperture plane |
| IOS-098 | Remove credited grain once; no side/bottom credit |
| IOS-099 | Exit position normalization and batch average |
| IOS-100 | Compact BEGIN encoding, random nonzero session |
| IOS-101 | STREAM/END encoding, LE sequence/count |
| IOS-102 | 13-byte ACK decoding and status validation |
| IOS-103 | Legacy subscribe vs binding read-status receipts |
| IOS-104 | BEGIN confirmation before dynamic physics |
| IOS-105 | Target 10Hz fresh heartbeat with unchanged total |
| IOS-106 | One in-flight stream; max delta 32, no wrap |
| IOS-107 | Observed vs accepted ledger and limited-capacity handling |
| IOS-108 | Exact ENGINE retry at most once within deadline |
| IOS-109 | END confirmation after draining pending exits |
| IOS-110 | Session ownership blocks Device/authorization operations |
| IOS-111 | Stop on view exit, motion interruption, rotation, background |
| IOS-112 | Timeout/watchdog margin, disconnect on uncertainty, no replay |
| IOS-113 | Visible counts, state, feedback, three-language UI |
| IOS-114 | Golden frame/ledger XCTest and hardware gates |

Design decisions: fixed finite charge 80, automatic END at empty or 120 seconds; no auto refill. User starts another session explicitly. Shape uses colored circles, not actual fish-food textures. Sensor target 60Hz; UI telemetry ~10Hz; physics gravity uses absolute screen axes, not attitude subtraction; first sample is calibrated by PTools. Orientation change terminates rather than reinterprets existing grains. Screen opening X maps 0...1000 over aperture; a batch uses average exit X, not physical phone position. No food credit from tilt/shake alone. Visual physics starts only on validated BEGIN ACK and stops on END request. Local exit count can exceed ACK observed while pending; accepted is only engine receipt. Capacity-limited grains are not re-added. Heartbeat at nominal 100ms, one outstanding sequence; read-status polls for matching receipt, legacy notifications match session/sequence. This is deliberately conservative: no skipped/lost-frame catch-up; ambiguous timeout stops instead of guessing. Each exchange uses deadline <=350ms, with additional margin from prior start (450ms). GATT timeout/OS scheduling can exceed desired budget; Pi 500ms watchdog is authoritative. ENGINE retries identical bytes at most once, only when previous counters agree. END is with-response but completion requires exact app ACK. Ambiguity disconnects and preserves last confirmed counts; auto reconnect may restore link but never restart feeding. Other business work is blocked while reserved; dashboard currently may finish an existing refresh before feeding is enabled. No new PTools products.

Acceptance pending: full Apple SDK build and XCTest; real iPhone + Pi binding mode and legacy mode; verify motion axes on portrait and landscape, actual SpriteKit collision/exit behavior at multiple frame rates, sensor permission and no-sample stop, exact wire bytes, all five foods, no grain creation before BEGIN, neutral heartbeat, loss/late ACK/ENGINE/LIMITED handling, END and abrupt disconnect, rotation/background/lock, concurrent device queries, no automatic replay. Measure actual ACK p50/p95/p99 and inter-frame gap against 500ms watchdog; conservative 10Hz target not guaranteed. Do not mark physical tests passed without evidence. No full app build or physical hardware in authoring environment. Seven fixture tests authored, no mock transport.

## Executed isolated Swift regression

Swift 6.2.1 Linux, source and test target default MainActor isolation. The first test build exposed XCTest initializer isolation mismatch; the new fixture class is explicitly nonisolated. Final run: 7/7 tests passed, zero failures. Byte-identical tested blobs: NOFeedingV1.swift `fc07a5a7939fb8d4b95d633da12d88ea20ed4ca6`, NOTransactionV1.swift `415d30bdefd8f04460f6aac57736e0617a2d6d85`, NOFeedingV1Tests.swift `0169b22e8cc55489021075079157dad577c5e906`. Includes swept aperture crossing and finite physical-exit ledger. This is pure Foundation testing, not SpriteKit physics, UIKit, CoreMotion or actual BLE testing.
