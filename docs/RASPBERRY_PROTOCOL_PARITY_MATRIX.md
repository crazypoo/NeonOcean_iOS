# Raspberry BLE V1 parity matrix

Pinned source: [NeonOcean_Raspberry 13675a78898e75241a2044191a62f1f356bd9320](https://github.com/crazypoo/NeonOcean_Raspberry/tree/13675a78898e75241a2044191a62f1f356bd9320), branch feature/pi-foundation. Main is not the implementation baseline. Do not silently change protocol revisions. The Pi must actually run a compatible build and the operator must provision/trust the phone; discovery alone is not pairing.

| Service | UUID prefix (suffix -6b5a-4c99-a110-4e454f4e0001) | Contract |
|---|---|---|
| Feeding | 8d7e0001; control 0002, stream 0003, status 0004, info 0005 | [BLE_PROTOCOL_V1](https://github.com/crazypoo/NeonOcean_Raspberry/blob/13675a78898e75241a2044191a62f1f356bd9320/docs/BLE_PROTOCOL_V1.md) |
| OTA | 8d7e0010; control 0011, data 0012, status 0013 | [OTA_PROTOCOL_V1](https://github.com/crazypoo/NeonOcean_Raspberry/blob/13675a78898e75241a2044191a62f1f356bd9320/docs/OTA_PROTOCOL_V1.md) |
| Scene | 8d7e0020; control 0021, data 0022, status 0023 | [SCENE_PROTOCOL_V1](https://github.com/crazypoo/NeonOcean_Raspberry/blob/13675a78898e75241a2044191a62f1f356bd9320/docs/SCENE_PROTOCOL_V1.md) |
| Device | 8d7e0030; control 0031, data 0032, status 0033 | [DEVICE_PROTOCOL_V1](https://github.com/crazypoo/NeonOcean_Raspberry/blob/13675a78898e75241a2044191a62f1f356bd9320/docs/DEVICE_PROTOCOL_V1.md) |

## Wire/behavior gates

| Requirement | iOS owner | Status |
|---|---|---|
| Scan advertised feeding UUID only, discover other services after connection | Hardware / BLE | Real scan probe added, connection pending |
| Info exactly 2 bytes version=1 + feature bits feeding=1 OTA=2 scene=4 device=8 | NOProtocolV1 | Decoder, unknown bits preserved, 3 fixture tests pass |
| Encrypted paired/trusted allowlisted phone | BLE onboarding | Pending Pi and phone pairing validation |
| All multibyte numbers LE, nonzero IDs, ATT size checks | Protocol | Pending |
| Feeding BEGIN 7 bytes, STREAM/END 14, ACK 13; max cumulative 4096, delta 32, sequence strictly increases, no wrap | Feeding | Pending |
| Streaming 10–20Hz heartbeat, 500ms watchdog, reliable BEGIN/END, cumulative count from actual particle exits | Feeding | Pending |
| GATT write receipt != application ACK; duplicate same frame on uncertain engine receipt only as specified, no new-session replay | Feeding | Pending |
| Scene BEGIN/DATA/EXECUTE/CANCEL/READ_REPLY 32–36, ACK/reply 160/161; max command 16384, DATA max 172 and negotiated minus 8; reply page <=10 | Scene | Pending |
| Device read-only same transaction format; limit 1–20, snapshotId consistency, latest committed snapshot usually up to 30s old; diagnostics may be absent | Device | Pending |
| Scene edits current revision, stale conflict, visual preview 30s; ACK durable config not rendered confirmation | Scene | Pending |
| OTA opcodes 16–24, ACK 144/catalog 145; max archive 262144, data <=170 and negotiated minus 10; durable offsets and signed archive | OTA | Pending |
| OTA resume same ID and exact bytes; poll async verify/install; no automatic resend on ambiguous install; retained version selection | OTA | Pending |
| Feeding priority, pause conflicting mutations, never automatic destructive commands | Arbiter | Pending |
| Permission, disconnect, lifecycle, timeout, subscribe barrier and maximum write length | PTools adapter | Source probe only, actual Pi pending |

No mock transport. Byte fixtures validate codec contracts independently; they do not simulate a connected peripheral. Read-only queries and wire transactions will be implemented in Phase 02/03. The Pi owns authoritative simulation and durable state. Resource OTA is signed data-only, no OS updates or executable scripts.

## Phase 02 update

Actual BLE scan, explicit selection, connect, encrypted Info read, V1/mandatory feeding bit, advertised GATT property checks, both negotiated write limits, mandatory status notification subscribe/cancel barrier, generation-scoped disconnect and remembered UUID are implemented in the app. Device verification is not a guarantee of Pi operator provisioning or rendering; actual iPhone/Pi acceptance remains pending. No application write, no OTA, scene or device query, no feeding operation yet. The earlier status rows are historical preflight evidence; this section supersedes source status for connection-related rows only.

## Phase 03 update

Device V1 uses shared 32–36/160–161 framing, little endian, fresh nonzero request IDs, strict ACK offset/revision validation and 10-byte reply pages. The real Device lane exposes only status/info/diagnostics, serializes transactions and never replays ambiguous writes. On uncertain failure disconnect; Pi partial transfer expiry is 60 seconds and is not cleared by disconnect. Scene/Feeding/OTA execution remains deferred. Snapshot age and recovered metadata are displayed; diagnostics engine heartbeat is not live telemetry. Physical acceptance pending.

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

## Phase 09 hardening

Reference remains Raspberry 2ebe93e007e571d451c5e294a37a038399047e0f. No wire changes; hardened same-device recovery and subscribe/receipt handling, no replay. See PHASE_09.md for remaining real acceptance. No Raspberry updates or releases.

## Graphics Service V1

Reference Raspberry 25438de59981d50da9514cfd95e1aa3b2ccc392b. Owner-only capability 64; read requested/effective graphics and revisioned SET, no legacy, no replay. See [GRAPHICS_V1_IOS.md](GRAPHICS_V1_IOS.md). Six protocol tests passed; Apple/physical acceptance pending.
