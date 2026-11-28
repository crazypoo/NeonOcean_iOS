# PTools SPM integration plan

Pinned revision [feea06632856c93cdee8ec589d3ca5d387b70a7a](https://github.com/crazypoo/PTools/commit/feea06632856c93cdee8ec589d3ca5d387b70a7a) (5.69.0 development). Xcode package name PTools, product/import case-sensitive. Do not choose nonexistent 5.69.0 exact tag. Current Package.resolved is the prior real Xcode-generated lock; it remains intentionally unchanged until local Xcode resolves this revision, to preserve transitive pin preferences. Do not hand-edit originHash or claim resolved.

| Product | Import | Phase / actual use |
|---|---|---|
| ptools | ptools | Linked; PTBaseViewController, PTBaseButton |
| PToolsBluetooth | PToolsBluetooth | Linked; real scanResults and PTBluetoothCentral |
| PooToolsMotion | PooToolsMotion | Linked; PTDeviceMotionSession |
| PToolsConstraintLayout | PToolsConstraintLayout | Linked; card and scroll layout DSL |
| PToolsTheme | PToolsTheme | Linked; semantic palette |
| PToolsContentState | PToolsContentState | Linked; typed display states and app-themed presentation |
| PooToolsHud | PooToolsHud | Linked; scene-local diagnostic loading HUD |
| PToolsLogging | PToolsLogging | Linked; BLE phase/error-category diagnostics |
| PToolsModelCore | PToolsModelCore | Phase 03; typed JSON |
| PToolsStorage | PToolsStorage | Linked; verified device record via PTUserDefaultsStorage; OTA resume later |
| PToolsFeedback | PToolsFeedback | Phase 04; feeding haptics |
| PToolsForm | PToolsForm | Phase 07; scene parameters |
| PooToolsProgressBar | PooToolsProgressBar | Phase 08; transfer progress |

Remaining entries planned, not linked until actually consumed; recheck manifest and public APIs when adding. Do not use PooToolsAll. App Swift 6 with existing MainActor default; PTools owns its own module compiler configuration. PTDeviceMotionSession does not start pedometer, altimeter or AirPods. BLE and motion permission are user initiated; no background entitlement requested. On scene inactivity stop motion, on background/disconnect cancel scan and loading. Product import/link failures must be fixed upstream if they originate in PTools.

## Validation

Use `bash Scripts/validate_preflight.sh` on a Mac; set NEONOCEAN_TEST_DESTINATION to an available simulator (see xcodebuild -showdestinations). Script checks configuration, resolves packages, verifies PTools pin, runs Debug/Release builds and hosted XCTest if destination supplied. Without destination it exits nonzero after builds to avoid false sign-off. Commit Xcode-generated Package.resolved after resolution. Run hardware probes on an iPhone with Pi advertising feeding UUID, then record results. The previous Core-only build was confirmed by user, not evidence for these new modules. No new tag or PTools repo modification in this task.

Phase 01 adds four direct products (Theme, ConstraintLayout, ContentState, Hud). Re-resolve from the existing real lock; no changes to dependency revision. Validate all seven products in the same host and do not equate static manifest inspection with linking.

Phase 02 directly adds PToolsLogging and PToolsStorage. No revision change; prior genuine lock retained pending Xcode resolution. Device logs contain phase/error categories, not device names, identifiers or payloads. Storage holds one local last-verified CoreBluetooth UUID/name record, not pairing credentials.

Phase 03 adds PToolsModelCore as a directly linked product. The Device decoder uses strict policy, rejects duplicate keys and bounds JSON input to 65535 bytes. Ten products total; PTools revision unchanged. No new generated lock is fabricated.

## Binding protocol update

Current Pi baseline is a4448a9db4087bfdc62c51c80739ed1d3dc26676. See [BINDING_SYNC.md](BINDING_SYNC.md) for the superseding consumer Binding Service, role/identity verification, opt-in foreground automatic reconnect and negotiated read-status vs legacy-notify ACK transport. Earlier sections describe historical baselines; manual MAC trust and notify-only assumptions no longer apply to consumer mode. Physical acceptance remains pending.
