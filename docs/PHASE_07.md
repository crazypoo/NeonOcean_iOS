# Phase 07 — scenes, editing and environmental controls (IOS-169–200)

Raspberry reference: feature/pi-foundation 768d85a85337678307a06f9c9dc103c12949e446. Reviewed services/scenes.py, services/scene_schema.py, godot/core/scene_engine.gd, godot/data/scenes.json and tests/test_scenes.py. The app's global Binding baseline is unchanged; this is the Phase 07 scene reference. No mock.

| ID | Source implementation |
|---|---|
| IOS-169 | Scene Service endpoint and capability/Owner gate |
| IOS-170 | Reuse single scene-owned BLE session and shared transaction reservation |
| IOS-171 | Scene vs Device UUID-specific Read Status / legacy Notify |
| IOS-172 | Fragmented commands and ACK offset validation |
| IOS-173 | Nonzero Scene revision vs Device fixed zero |
| IOS-174 | EXECUTE receipt and JSON revision check |
| IOS-175 | Revision conflict and uncertainty; no mutation replay |
| IOS-176 | Real catalog listing and bounded UI groups |
| IOS-177 | Configured active vs last saved world scene distinction |
| IOS-178 | Seven built-in IDs and unknown custom/OTA source distinction |
| IOS-179 | Full scene detail read and missing target species |
| IOS-180 | Validated schemaVersion, ID and name |
| IOS-181 | Background, glow and brightness |
| IOS-182 | Bubble, seaweed and scale levels |
| IOS-183 | Day/night and expression toggles |
| IOS-184 | Horizontal/vertical current |
| IOS-185 | Simulated temperature and salinity |
| IOS-186 | Aeration and light |
| IOS-187 | View/pet/natural mode |
| IOS-188 | Breeding/genetics/predation/lethal rules |
| IOS-189 | Territory/symbiosis/environment rules |
| IOS-190 | Bounded population target JSON editing |
| IOS-191 | Bounded decoration JSON editing and shelter constraints |
| IOS-192 | Local draft validation and explicit field/JSON sync |
| IOS-193 | Clone saved scene to new unique ID |
| IOS-194 | Revisioned PATCH custom scene; server authority |
| IOS-195 | 30-second visual/decorations-only preview and cancel |
| IOS-196 | Activate/delete with confirmation and schedule protection |
| IOS-197 | Export saved config JSON to clipboard; import new config |
| IOS-198 | Daily schedule list/add/remove/clear, local clock and unique minutes |
| IOS-199 | Connection generation/foreground fencing, localization |
| IOS-200 | Schema/framing fixtures and acceptance gates |

Implementation choices: structured text fields and switches for visual/environment/rules; the full JSON draft is editable for population and decorations, not a graphical drag-and-drop editor. Apply form to JSON explicitly before save/preview; apply JSON to form after edits. JSON is validated with PToolsModelCore strict duplicate-key policy plus exact object shape and schema bounds; server validates authoritative data. Import/export is clipboard JSON, not signed OTA or file sharing. Import only new IDs from current catalog; clone saved source, not current draft. Built-in IDs are known; catalog has no source flag so custom vs OTA is unknown and server rejects read-only writes/deletes. Legacy explicitly operator-trusted notification mode has no Binding role; Binding requires Owner, Member cannot access Scene. Configured active ID and last saved world scene are independently labeled; scheduled/local selection is not confirmed rendering. Preview writes a revision even if no saved scene changes; visual/decorations only and 30-second Pi-side expiry. Mutation receipts confirm durable configuration, not engine application. Save may affect currently active scene. Scene population targets top up existing individuals, never delete them; max 100 targets, 64 species, 32 decorations; server max 16 custom scenes. Schedules use Pi local clock and wrap midnight, max 24 entries; activate clears schedule and preview. UI only submits explicit mutations after confirmation; successful mutations invalidate catalog/editor as appropriate. Conflict and uncertain receipt require refresh, no automatic retry or replay. 90-second transaction deadline retained; large JSON with default ATT size may exceed throughput budget. No extra dependency, no fabricated lockfile. No device/OTA mutation outside scene protocol.

Acceptance: full Xcode host build, actual PTools strict decode, all seven built-ins, clone/edit/save/preview/activate/export/import/delete/schedule on Owner and legacy, Member denied, binding read vs notify, revision conflict, missing OTA species/scene, active/scheduled deletion rejection, preview expiration and visual-only simulation, no replay after link loss, cross-service exclusion, locale and iPad/Dynamic Type. Validate real Pi rendering separately from ACK and measure BLE latency. No Apple SDK/physical tests performed in authoring environment.

## Executed isolated regression

Swift 6.2.1 Linux, source and test targets default MainActor isolation. Eight new Scene tests passed. Adding the six prior transaction tests exposed the pre-existing XCTest initializer actor-isolation mismatch; NOTransactionV1Tests now explicitly declares nonisolated. Final combined run: 14/14 XCTest, 0 failures. Byte-identical tested blobs: NOSceneV1.swift `21292c13021159745742cdd910959dbc87c729ea`, NOTransactionV1.swift `2c7bbb7cfefb1694bba5cf6f4d7ce7fde0a35a3c`, NOSceneV1Tests.swift `b61601918bd562b4fde5b74b640220304d0262d0`, NOTransactionV1Tests.swift `2485c934c547a037b16688fe32f3fdc1397e216e`. Foundation encoding/decoding, schema and framing only; no full app, PToolsModelCore or actual BLE execution. Three-language keysets match (457 each); shared owner/endpoint/ACK guard static checks passed. Original Package.resolved unchanged.
