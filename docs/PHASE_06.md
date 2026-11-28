# Phase 06 — artificial life and ecology (IOS-145–168)

Pi feature/pi-foundation reference 9a74756b585e711b37eece34a65edc0a66ed5260. Reviewed services/device.py, services/world_store.py, godot/core/life_engine.gd, territory_engine.gd, social_engine.gd and ecosystem_engine.gd. Existing Device V1 read-only transaction lane, binding read ACK/legacy notify and role permissions remain. No mock or device mutations.

| ID | Source implementation |
|---|---|
| IOS-145 | Ecology monitor entry from Dashboard and Marine Life |
| IOS-146 | Independent status-only read using shared verified session |
| IOS-147 | Life mode view/pet/natural descriptions |
| IOS-148 | Time scale and active scene readout |
| IOS-149 | Population/birth/death/mutation/brood counts |
| IOS-150 | Oxygen/water-quality/nutrient simulated scores |
| IOS-151 | Snapshot saved time, freshness, recovered state and error retention |
| IOS-152 | Closed events/territories/relations command encoding |
| IOS-153 | Typed event wire schema and validation |
| IOS-154 | Latest-event tail probe and backward pagination |
| IOS-155 | Birth/death/brood/mutation/sex-change/courtship events |
| IOS-156 | Territory/capture/injury/symbiosis events and category search |
| IOS-157 | Event subject/target/relative lineage navigation |
| IOS-158 | Territory site model, coordinate/radius validation |
| IOS-159 | Occupied/vacant, owner/source and away-since |
| IOS-160 | Typed social UUID pair and relation kind |
| IOS-161 | Signed affinity and familiarity/rivalry scores |
| IOS-162 | Interactions, dominance, last-seen and endpoint lineage links |
| IOS-163 | Snapshot-bound pagination, total/offset/size validation |
| IOS-164 | Site/pair identity dedupe; legitimate event duplicates retained |
| IOS-165 | Bounded 20-card local display, search loaded records, explicit load |
| IOS-166 | One bounded restart on snapshot drift; generation fences |
| IOS-167 | Shared feeding/dashboard/authorization exclusion and three-language UI |
| IOS-168 | Fixture regression and physical acceptance gate |

Event order: server retains at most 512 events in append order; probe offset 0 limit 1 for metadata, fetch last up to 10, then walk backwards without mixing stamps. Equal timestamps/identical events are not unique. Territory cap 64 and relations cap 768; forward pages 10. Search only loaded rows and local display groups max 20. No background BLE polling; visible snapshot label ages using local clock every five seconds. Existing life reservation prevents competing business traffic per query; the event probe/tail are separate transactions, so a busy lane can interrupt the second query and require retry. Stale snapshots discarded on change, at most one automatic restart, no infinite loop. Page assembly compares id/savedAt/recovered and validates total. Disconnect clears data; lineage navigation queries the actual UUID with an independently labeled snapshot. Event/territory/ecology clocks differ and are simulation clocks, not Unix timestamps. Site coordinates/radius are logical Godot units. Social relation kind is last recorded interaction, not proof of full ancestry or complete food web. Unknown event or kind IDs display raw. No live sensors, controls, temperature, salinity, hunting counters, contests or detritus data exposed by current Device Service; those are internal engine state. No invented trend/history. No new dependencies.

Acceptance pending: Xcode full host compile and PToolsModelCore strict decode; actual Pi/iPhone on Binding and legacy; mode/status, empty/unavailable/stale/recovered, negative affinity, 512/64/768 limits, snapshot change during tail probe and paging, event order, owner/member read access, feeding and authorization exclusion, disconnect/reconnect and lineage navigation. Measure BLE page latency; no server-pinned snapshots; frequent saves can prevent reaching all historical pages. No physical device or Apple SDK available here.

## Executed isolated regression

Swift 6.2.1 Linux; source and test targets both default MainActor isolation. Initial 8 tests passed; cross-check of the actual brood event revealed its carrier may appear in the parents array, so birth-only self-parent rejection and a dedicated fixture were added. Final run: 9 XCTest tests, 0 failures. Byte-identical tested blobs: NODeviceCommand.swift `edf54b3b3f34ec4ae35e36b5c836ec9bbf268acf`, NOEcologyModels.swift `1416f43d564867bf8e0467f479e8f427b61a9266`, NOLifeModels.swift `cfe98d63a10f5cd09f27adc3fa091b887076e071`, NOEcologyTests.swift `5c3884fc63f764d6217079ae44ed307f2ddf06bb`. Tests use Foundation JSONDecoder and the real read-only command and page assembly code; they are literal schema fixtures, not mock BLE. They do not test PToolsModelCore host decoding, UIKit, CoreBluetooth, or the physical Pi. Three-language key sets match (373 per language); no Package.resolved change. Full Apple build and hardware acceptance pending.
