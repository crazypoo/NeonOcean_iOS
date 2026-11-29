# Hybrid transport — read-only milestone

Optional encrypted BLE 0080/0081 ticket (71 bytes) pins an ephemeral TLS certificate and bearer. Device and scene reads prefer the LAN endpoint while BLE is connected; on failure retry safe reads over original BLE lane. No mutation, feeding or OTA uses LAN yet. UI shows last successful read route, not independent Wi-Fi connectivity. Local network permission denial falls back to BLE. Bonjour, RSSI/proximity, Wi-Fi-only, write transactions, live push and OTA uploads remain pending.

## Follow-up
PTools connected readRSSI is pinned in the Xcode project and lockfile. Hybrid mode uses five-sample median, three strong confirmations (>= -65 dBm), two weak confirmations (<= -75 dBm), and 5 s freshness. Feeding remains BLE-only; app-side proximity is a UX policy, not physical proof. Optional 0082 negotiates owner scene writes on an already verified LAN route; mutations never automatically replay on BLE after an attempted network write. Remaining: active network health polling, independent Wi-Fi sessions, Bonjour, live push, graphics/ecology settings and bulk OTA migration, device validation.

0083 supports bulk resource data (64 KiB) with original BLE BEGIN and durable ID/offset, and query-before-BLE-fallback after lost LAN ACK. Signature verification and install commands remain unchanged BLE. This is not a software package upload.

The active session probes the authenticated LAN info endpoint every 12 seconds while idle, with 30-second retry cooldown after failure. Probe holds the common reservation and does not send BLE business queries on failure. RSSI is shown in connection details. A Pi with no private IPv4 route returns an unavailable ticket instead of an ATT error. Wi-Fi loss is not instantaneous; in-flight operations retain their route until they finish or time out.

0084 uses existing graphics, ecology and combat revisioned SET frames, with the original read-back and conflict checks; only status reads may fallback. Software status reads use LAN if available, while CHECK/INSTALL remain BLE. No second SET is sent after an ambiguous write response.

0085 enables a BLE-authenticated, memory-only independent LAN session for up to ten minutes after last ticket read; 0086 enables authenticated WSS changed status snapshots. iOS retains the verified generation while LAN-only, disables feeding and BLE OTA/authorization operations, and provides explicit BLE reconnect. Bonjour discovery matches the known device UUID, not a new trust source; direct BLE ticket address is used for data. No cold-start LAN login or persistence of bearer. WSS reconnects on stream closure; latest valid status updates the dashboard. Device-specific and radio tests still required.

Bonjour resolves the known UUID service to a .local endpoint. On failed reads only, iOS may retarget the existing certificate-pinned token to that endpoint; mutations never automatically retry. A separate URLSession keeps WSS timeout aligned to the 60-second stream. Explicit BLE reconnect ends the old detached session before binding again.

## Validation and deployment
The proximity policy is included in an isolated Foundation Swift 6.2 CI test. See HYBRID_TRANSPORT_QA.md for real-device acceptance checks. PTools pin includes the isolated Apple-hosted Bluetooth compile/test gate. No claims of measured radio range, frame rate or Pi throughput without actual hardware results.
