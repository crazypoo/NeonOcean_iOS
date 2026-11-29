# NeonOcean hybrid transport V1 — current implementation

## Negotiated services
Optional encrypted/authenticated BLE service 0080. 0081 is the legacy 71-byte LAN ticket, 0082 signals scene writes, 0083 bulk resource data, 0084 revisioned settings, 0085 memory-only detached LAN session, 0086 WSS snapshots. Existing BLE capability byte and legacy clients remain compatible. The BLE ticket contains IPv4, port, ephemeral TLS certificate SHA-256 pin and random short-lived bearer. Bonjour resolves the matching stable device UUID to a .local endpoint; it is a routing hint, never a trust source. Failed reads can retry a Bonjour endpoint with the original pin, then fallback to BLE while BLE remains connected. No mutation is automatically replayed.

## Routing and sessions
The active session probes the authenticated LAN info endpoint every 12 seconds while idle, with 30-second retry cooldown. Same business reservation as BLE. 0085 permits Wi-Fi-only dashboard, scene and settings operations for up to ten minutes from the last BLE ticket issue/renewal; each server request verifies the bound identity and role. No feeding or BLE-only controls in LAN-only mode. Explicit BLE reconnect ends the old generation and re-verifies the device. App suspension, Pi restart, expiry or revoked bond require fresh BLE authorization. There is no persistent/cold-start Wi-Fi credential in V1. A separate pinned WSS connection receives changed saved status snapshots and reconnects after bounded stream closure; it is not a full-resolution render feed.

## Feeding
PTools connected readRSSI is pinned in project and lockfile. Hybrid mode uses five-sample median, three strong confirmations (>= -65 dBm), two weak confirmations (<= -75 dBm), minimum 500 ms sample interval and five-second freshness. Pure BLE retains existing feeding; LAN-only never allows feeding. App-side proximity is a UX policy, not physical proof. The Pi accepts feeding through existing authenticated BLE only.

## Resource and software OTA
0083 uses 64 KiB chunks and existing BLE BEGIN, QUERY, VERIFY, INSTALL, durable ID/offset and signature checks. On lost LAN ACK, query durable offset before BLE fallback. 0084 uses existing graphics, ecology and combat revisioned SET frames with original read-back and conflict handling. Software status may use LAN; software CHECK/INSTALL remain BLE and Pi downloads/verifies its configured release. No implicit duplicate install or SET.

## Tests
See [HYBRID_TRANSPORT_QA.md](HYBRID_TRANSPORT_QA.md). Foundation policy CI and PTools isolated Bluetooth gate are separate from full Xcode and physical acceptance. Do not label measured range, throughput or renderer performance as verified until actual hardware runs.
