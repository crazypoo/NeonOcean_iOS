# Phase 03 — Device V1 protocol and dashboard (IOS-061–084)

Pinned PTools feea06632856c93cdee8ec589d3ca5d387b70a7a and Raspberry 13675a78898e75241a2044191a62f1f356bd9320. Reference services/scenes.py, services/device.py, services/bluez_server.py, deployment/diagnostics.py and godot/render/ocean_view.gd. No mock transport. Only the three read-only Device JSON commands status, info, diagnostics are exposed. The GATT protocol requires writes to control/data characteristics to issue these queries; no application mutation.

| ID | Source deliverable | Physical / host gate |
|---|---|---|
| IOS-061 | Shared Scene/Device V1 header, LE fields | Golden frames |
| IOS-062 | Nonzero random request ID; avoid previous ID | Real notification correlation |
| IOS-063 | BEGIN/DATA/EXECUTE/CANCEL/READ_REPLY encoders | Frame contract |
| IOS-064 | ACK/reply opcode and fixed/variable length decoder | Pi notifications |
| IOS-065 | Status mapping, ACK request/offset/revision validation | Busy, invalid, IO |
| IOS-066 | MTU-based fragmentation, max 172 payload | Negotiated lengths |
| IOS-067 | Reply assembly with exact offset/total/ID and 10-byte page | Multi-page Pi reply |
| IOS-068 | Bounded FIFO waiters and single in-flight transaction | Concurrent consumers |
| IOS-069 | Confirmed notification subscribe, release after transaction | Actual subscribe |
| IOS-070 | Arm reply before GATT write; await application ACK | Early notifications |
| IOS-071 | Ignore stale IDs; reject malformed/same-ID unexpected frames | Delayed receipts |
| IOS-072 | 5s GATT and ACK timeouts, 90s transaction budget | Measure large replies |
| IOS-073 | Cancellation-aware queue/mailbox and invalidation | Cancellation races |
| IOS-074 | Fail closed on uncertain ACK; no replay; server expiry guidance | Disconnect/expiry |
| IOS-075 | Generation-owned lane in NODeviceSession | Disconnect/reconnect |
| IOS-076 | Closed read-only Device command set | No mutation |
| IOS-077 | Typed Info, protocol and declared command capability | Actual info |
| IOS-078 | Typed status, available false and semantic validation | Actual status |
| IOS-079 | Optional diagnostics, memory/CPU/disk/engine heartbeat | Actual Pi |
| IOS-080 | Strict bounded PToolsModelCore JSON decoder | Host build and models |
| IOS-081 | Auto once on verified connect, explicit refresh, sequential queries | UI refresh |
| IOS-082 | Dashboard device/ecology/diagnostics real values | Real snapshot |
| IOS-083 | Snapshot saved/received time, age, recovered, stale/error/unavailable state | Clock and offline |
| IOS-084 | Codec/model fixtures, localized errors and acceptance documentation | XCTest/Xcode/Pi |

Transaction wire: confirmed Device status subscription; BEGIN then sequential DATA with accepted byte count, EXECUTE success offset = reply length, READ_REPLY at exact byte offset until complete. Device ACK revision always zero. No same-ID automatic retransmission. No status read while subscribed. An explicit rejection before BEGIN has not reserved this request; EXECUTE invalid/conflict/IO clears the transfer in the pinned Pi implementation. Other ambiguity closes the connection. Pi does not clear partial Device transfers on disconnect, and expires them after 60s; do not claim immediate recovery. CANCEL encoder is implemented, not automatically sent after an ambiguous receipt. Query payload 1...16384, response 1...65535, page max 10, no unbounded buffering. 90s transaction budget is checked around exchanges; cleanup and one in-flight GATT timeout can extend wall-clock duration. Queue max eight pending; current dashboard issues only sequential queries. Future phases must coordinate feeding/scene/OTA through the same session, not bypass the lane.

Status query first, then info and diagnostics only when declared. No automatic periodic BLE traffic; visible dashboard freshness updates from phone clock every 5s. Status failure retains previous snapshot only within same generation and marks it; disconnect clears all data. Missing values are em dash, not zeros. CPU temperature is Pi CPU, ecology 0–100 values are simulated scores, engine FPS estimate is timestamped optional heartbeat, not live data. Device info architecture, resource engine and database schema are actually returned by device. Optional diagnostics failure does not erase valid status unless link is invalidated.

Acceptance: run Scripts/validate_preflight.sh with real Xcode destination, regenerate Package.resolved, run all XCTest. Connect iPhone to Pi, inspect actual GATT and app logs for status/info/diagnostics including multi-page reply, busy during active feeding, no committed snapshot, stale/recovered snapshot, denied pairing, unsupported diagnostics, disconnect mid-page, retry after partial expiry, background, rapid refresh, and memory/CPU unavailable. No real hardware or Apple build available in authoring environment. Fixture tests are not BLE simulation or proof of physical acceptance.

## Executed isolated codec regression

Swift 6.2.1 Linux, default MainActor isolation, byte-identical NOTransactionV1.swift blob `415d30bdefd8f04460f6aac57736e0617a2d6d85` and NOTransactionV1Tests.swift blob `1172afaa57c0492b6261a35f33774c4f544d83ab`: six XCTest tests executed, zero failures. This proves pure frame/ACK/page tests only; no CoreBluetooth, UIKit, transaction runtime or PToolsModelCore tests were executed. Six additional model tests are authored and await host verification.

## Binding protocol update

Current Pi baseline is a4448a9db4087bfdc62c51c80739ed1d3dc26676. See [BINDING_SYNC.md](BINDING_SYNC.md) for the superseding consumer Binding Service, role/identity verification, opt-in foreground automatic reconnect and negotiated read-status vs legacy-notify ACK transport. Earlier sections describe historical baselines; manual MAC trust and notify-only assumptions no longer apply to consumer mode. Physical acceptance remains pending.
