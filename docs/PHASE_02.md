# Phase 02 — real BLE connection (IOS-033–060)

Source implementation only until Apple build and real iPhone/Pi verification. Baselines: PTools feea06632856c93cdee8ec589d3ca5d387b70a7a, Raspberry 13675a78898e75241a2044191a62f1f356bd9320. No mock transport. No application command writes, no automatic reconnect, no background entitlement. Prior real Package.resolved retained, re-resolve with Xcode.

| ID | Implementation | Remaining acceptance |
|---|---|---|
| IOS-033 | One scene-owned NODeviceSession / PTBluetoothCentral | Single central on device |
| IOS-034 | Value snapshots, bounded AsyncStream observers | All pages update after disconnect |
| IOS-035 | Explicit scan/reconnect consent; no cold-launch radio access | First-launch permission prompt |
| IOS-036 | System state stream and Bluetooth readiness wait | Off/on/reset |
| IOS-037 | Unauthorized UI and app settings link | Deny/allow |
| IOS-038 | Feeding-service UUID filter | Actual Pi advertising |
| IOS-039 | 8-second scan timeout | Empty results/timeout |
| IOS-040 | Deduplicate UUID, sort RSSI, 64-candidate UI bound | Multiple devices |
| IOS-041 | Cancel scan and select discovered result | Cancel/select/restart |
| IOS-042 | Device manager on shared session | All entry points |
| IOS-043 | Connect to explicitly selected CoreBluetooth UUID | Physical connection |
| IOS-044 | Single active operation and cancellation fence | Rapid taps/races |
| IOS-045 | Pair/trust/allowlist instructions; encrypted read | OS prompt/Pi provisioning |
| IOS-046 | Discover characteristic snapshots | Pi service discovery |
| IOS-047 | Exact two-byte Info, version check | Actual Info read |
| IOS-048 | Mandatory feeding capability and properties | Invalid peripheral rejection |
| IOS-049 | Optional advertised OTA/scene/device GATT checks | Capability combinations |
| IOS-050 | Negotiated with/without response limits | Actual measured lengths |
| IOS-051 | Confirm mandatory status subscribe then cancel; no app writes | Notification barrier |
| IOS-052 | Link-generation owner and final readiness check | Late callbacks/disconnect |
| IOS-053 | PToolsStorage local verified UUID/name | Relaunch/record decode |
| IOS-054 | Manual remembered-device reconnect and scan fallback | Known/missing device |
| IOS-055 | Disconnect and local forget record | Disconnect/forget; OS bond unchanged |
| IOS-056 | Disconnect monitor and no automatic command replay | Power off/out-of-range |
| IOS-057 | Background cancellation/disconnect; foreground explicit reconnect | App lifecycle |
| IOS-058 | Shared real status on home/life/scenes/settings/feeding | Visual and selection |
| IOS-059 | PToolsLogging sanitized phase/error and localized diagnostics | Actual logs; no credentials |
| IOS-060 | Literal GATT contract tests, documentation and build gate | XCTest/Xcode/Pi pending |

## Connection state

idle/failed → scanning → idle (results) → connecting → verifying → ready → stopping/failed/idle. Scanning can be cancelled, then partial results selected. Connect and scan are mutually exclusive; one ready link. Cancellation drains the operation before a new operation can begin. PTools generation checks protect old connection handles; its disconnect call invalidates the handle immediately but actual disconnect callback is asynchronous. If a reconnect is attempted before the peripheral finishes disconnecting, retry manually after it settles. No auto retry or hidden replay. Background clears active results, cancels radio observation and disconnects; foreground restores eligibility but does not access the radio until explicit action. Opening or closing hardware diagnostics never creates another BLE central.

Ready means mandatory encrypted Info read succeeded, protocol version 1 and feeding bit present, every declared known feature's expected characteristic exists exactly once with required properties, write lengths support required frames (14 bytes feeding; with-response 20 when OTA supported), mandatory status notification subscription confirmed and released, and PTools still reports ready. Unknown bits preserved, not treated as features. Successful read is not proof of future writes or trusted Pi provisioning persistence. OS pairing is not an app-controlled API; local UUID is not a MAC or bonding credential. Forget removes only the app record. No device payloads, names or UUIDs in logs.

The future Phase 03 transaction owner must acquire verifiedConnection(), check lifetime and use negotiated limits, serialize application requests, match ACKs, handle uncertain outcomes and manage subscriptions. No commands now; feeding Start remains disabled even if connected. No fabricated ecology, scene or device metrics. Real diagnostics only.

## Validation

Run Scripts/validate_preflight.sh with a simulator destination, commit the regenerated lock and record Xcode build/test results. Seven new pure contract/record/gate tests plus prior tests are authored. Test on actual Pi with BlueZ service and operator paired/trusted allowlist; compare Pi logs and app state. Verify BLE permission rejection, radio off/on, no device, multiple devices, wrong Info, missing characteristic, pairing rejection/timeout, negotiated lengths, subscribe/cancel, interruption during connection and verification, disconnect on background, manual reconnect after relaunch, forget without unpairing, no duplicate central from diagnostics. Record OS, Pi revision, write limits and logs. This environment cannot run Xcode or physical BLE tests. Do not mark those rows passed until actual evidence exists.

## Binding protocol update

Current Pi baseline is a4448a9db4087bfdc62c51c80739ed1d3dc26676. See [BINDING_SYNC.md](BINDING_SYNC.md) for the superseding consumer Binding Service, role/identity verification, opt-in foreground automatic reconnect and negotiated read-status vs legacy-notify ACK transport. Earlier sections describe historical baselines; manual MAC trust and notify-only assumptions no longer apply to consumer mode. Physical acceptance remains pending.
