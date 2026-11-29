# Hybrid transport acceptance checklist

Automated gates: Pi Python/TLS/WSS, Godot, Native Motion; PTools isolated Bluetooth compile/tests; iOS Foundation feeding policy. Full Xcode app build and physical end-to-end tests are separate.

## Provisioning
- Pi: install avahi-daemon and avahi-utils for Bonjour, restart neonocean-ble.service; inspect avahi-browse -rt _neonocean._tcp.
- iOS: resolve pinned PTools package, permit local-network access, connect to a previously bound Pi.
- Device details: observe Bonjour resolved, WSS active, Wi-Fi + BLE, connected RSSI.

## Physical checks (not yet executed)
| Case | Expected |
| --- | --- |
| Same LAN and BLE | Valid TLS pin, LAN reads/writes, connected RSSI |
| Near / far / near | 3 strong samples / 2 weak median samples / re-enter, no new food while far |
| RSSI missing for 5 seconds | Hybrid feeding denied |
| Wi-Fi disabled, BLE remains | Read-only retry/fallback, original BLE feeding |
| BLE disabled with valid 0085 ticket | LAN-only dashboard, scenes, settings; feeding denied |
| BLE and Wi-Fi both unavailable | Offline, no writes |
| Ticket expiry, Pi restart, binding removal | Detached authorization rejected; require BLE |
| Reconnect BLE from LAN-only | End old generation, reverify same UUID |
| WSS close and reconnect | Latest validated dashboard snapshot only |
| Local network permission denied | Legacy BLE continues |
| Old Pi / old app | No new characteristic required |
| NeonPack interruption at 64 KiB chunk | Reconcile durable offset, no repeated install |
| Lost scene SET response | No automatic replay; refresh revision |
| Member / owner / unbound | Owner-only writes, member read, unbound denied |
| Different Pi on same LAN | No pin or identity cross-over |
| Same SSID with client isolation | BLE fallback |
| Pi IP changes | Resolve matching Bonjour, retry read with original pin |
| Performance | Record 100 reads p50/p95, upload 1 MiB BLE/LAN time, renderer FPS/CPU before/after; report observed results, no fixed speed claim |

Calibrate RSSI at representative distances and phone orientations; -65/-75 dBm are initial values, not physical-distance measurements. Independent LAN tickets are memory-only and limited to ten minutes after BLE issue/renewal. BLE-only resource control and software install require BLE.
