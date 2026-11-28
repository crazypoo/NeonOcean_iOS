# Raspberry binding and ACK synchronization

Pi baseline [a4448a9](https://github.com/crazypoo/NeonOcean_Raspberry/tree/a4448a9db4087bfdc62c51c80739ed1d3dc26676) on feature/pi-foundation. Authoritative [Binding V1](https://github.com/crazypoo/NeonOcean_Raspberry/blob/a4448a9db4087bfdc62c51c80739ed1d3dc26676/docs/BINDING_PROTOCOL_V1.md), services/binding.py, services/bluez_server.py. PTools pinned feea066 unchanged. No mock, no phone MAC or app PIN.

| Area | Source implementation |
|---|---|
| Search | Existing advertised Feeding UUID filter; display name/RSSI only; selected peripheral is a hint |
| Binding info 0041 | 20 bytes, RFC4122 network-order UUID, window, capacity |
| CLAIM 0042 | Explicit selected device with open window/capacity, authenticated GATT write [1,1]; iOS system passkey UI only; at most one retry for specific ATT security errors on still-ready connection |
| Status 0043 | Strict six-byte read verifies actual slot/role; no ready without authorization |
| Owner 0044 | Read actual role per slot; owner OPEN [1,2], REMOVE [1,3,slot] for current member only |
| Member | Read own status, feeding + read-only Device; self-remove after confirmation; no Scene/OTA |
| Identity | Persist stable device UUID plus CoreBluetooth identifier as hint and display name; legacy record optional stableID |
| Reconnect | Explicitly enabled setting, foreground only, known bound UUID revalidated, no CLAIM; maximum 3 attempts per foreground/manual reset, delays 2/5/10s; timeout/not found retried, auth/identity/protocol errors stop; manual disconnect disables setting |
| ACK | Binding bit 0x10 + discovered Binding Service must agree. Read-only Status after every write; no notification subscription in consumer mode. Legacy explicit MAC mode uses original notifications |
| Device V1 | Existing request ID/ACK offset/revision/page validation stays; no replay of ambiguous writes |
| Lifecycle | Single central; dashboard and binding actions mutually exclusive; disconnect/background cancel and invalidate; no background entitlement |

The phone cannot invoke an arbitrary pairing API, obtain a phone MAC, create a trusted bond by itself or delete an iOS system bond. The Pi displays its BlueZ passkey; the user enters it in the OS UI. New claim window is 120s, max 4 phones; server enforces attempts, roles and control lease. Local F1 twice or Unbind all + Confirm removes the owner/all authorizations; no remote owner removal. The app has no names for remote phones; slots can be reused and user must check current slot before revocation. Owner-only list/OPEN and member self-revoke are guarded by live status reads. GATT removal may disconnect before its receipt; do not claim removal confirmed without successful write, and auto reconnect is disabled for self-removal. Refresh or verify locally after uncertainty. Forget local record does not revoke Pi authorization or delete system bond.

The single business lease can reject a second phone even if bound; the current app reports the GATT error, does not bypass the lease. Legacy records lacking stable identity require manual reconnection; auto reconnect does not scan arbitrary candidates or bind new devices when a peripheral identifier changes. Scan and select explicitly if hint is stale. New devices must be scanned and selected even when a remembered authorization was removed. No automatic retry of unauthorized operations. Foreground reconnection can query read-only dashboard again, not replay mutations. Existing Feeding/Scene/OTA business execution is not implemented in the app yet; future services must use negotiated transport and role gating.

## Acceptance
Use latest Pi consumer mode (unset NEONOCEAN_PHONE_ADDRESS), verify real iPhone prompt and six-digit passkey, owner first binding, close/expire/full window, member binding, wrong/stale bond, read-only status ACK for BEGIN/DATA/EXECUTE/READ_REPLY, legacy notifications, dual phone lease conflict, owner list/open/remove, member self-removal with possible lost receipt, owner local reset, reconnect after foreground/radio cycle/out-of-range, wrong UUID refusal, no auto CLAIM, no duplicate central. Six new binding fixture tests authored; full Xcode build/tests and real Pi/iPhone pairing/latency pending. PTools driver aborts a link on read errors; failed authentication requires explicit correction and scan. No Apple SDK or physical hardware in current authoring environment. Preserve genuine Package.resolved until Xcode resolves.

## Phase 04 update

See [PHASE_04.md](PHASE_04.md): real motion feeding and physical exit ledger, negotiated read-status/legacy-notify ACK, exclusive foreground session and no replay. Source implemented; actual Apple build, SpriteKit and Pi latency validation pending. Earlier statements deferring feeding are historical.
