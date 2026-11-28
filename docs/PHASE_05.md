# Phase 05 — marine life, individual details and lineage (IOS-115–144)

Pi latest reviewed feature/pi-foundation 9a74756b585e711b37eece34a65edc0a66ed5260. Device V1 schema reviewed in services/device.py, services/world_store.py, godot/core/life_engine.gd, godot/core/ocean_simulation.gd and godot/data/species.json. Existing negotiated Binding read-status/legacy notify transport reused; no new BLE central or mock. App-wide baseline remains previous verified binding baseline until full service revalidation; this revision is Phase 05 reference.

| ID | Source deliverable |
|---|---|
| IOS-115 | Closed creatures/individual/lineage queries |
| IOS-116 | Validated offset and limit |
| IOS-117 | Exact UUID casing and validation |
| IOS-118 | Snapshot metadata validation |
| IOS-119 | Bounded creature summaries |
| IOS-120 | 10-item pages, server max 100 |
| IOS-121 | Exact offset/total/size checks |
| IOS-122 | Duplicate UUID rejection |
| IOS-123 | Clear and bounded restart on snapshot change |
| IOS-124 | Distinguish unavailable and empty |
| IOS-125 | Marine life root and refresh |
| IOS-126 | Species grouping |
| IOS-127 | Search loaded UUID/species |
| IOS-128 | 23 bundled species names + raw unknown ID |
| IOS-129 | Summary health, stage and generation |
| IOS-130 | Individual read on navigation |
| IOS-131 | Individual independent snapshot metadata |
| IOS-132 | Age, sex and life stage |
| IOS-133 | Health, energy, stress, satiety |
| IOS-134 | Protection, brooding, resting and diet |
| IOS-135 | Simulated genetic traits |
| IOS-136 | Personality traits |
| IOS-137 | Missing individual distinct from death |
| IOS-138 | Typed lineage record |
| IOS-139 | Parent/root/offspring navigable tree |
| IOS-140 | Direct UUID edges; lazy relative query |
| IOS-141 | Missing relative record, recorded death and founder null |
| IOS-142 | Cycle/path depth and child display bounds |
| IOS-143 | Shared lane reservation, generation fence, localized state |
| IOS-144 | Fixture tests and acceptance gate |

List reads its first page once when visible and eligible per connection generation; subsequent refresh and load more are explicit, search/group over loaded rows only. Page 10 chosen to limit 10-byte wire page costs. If a new snapshot appears, discard old pages and restart once from offset zero; no claim of a pinned server-side read snapshot. Individual and lineage load independently and may show a newer snapshot. Family tree is navigable direct edges per root; tapping a relative opens its own snapshot, not a merged cross-snapshot graph. Path depth limited to 12 and children displayed in bounded previous/next groups of 20. No fabricated names, ancestors or death inference. A null birth is not real-world time; age and birth/death are simulation seconds. Genome and vitals are game values. UI uses existing NOComponents/UIKit stacks, not a new dependency. Local state is cleared/fenced on disconnect or device change; active query drains unless link invalidation requires disconnect, no auto replay. User may navigate while query finishes; no next operation until reserved lane releases. Query only on verified Device-capable session, mutual exclusion with feeding, authorization and dashboard. Owner/member have Device access. No scene changes, mutations or Phase 06 events yet.

Acceptance: Xcode complete app build/test; real iPhone + Pi, 0/1/100 creatures, snapshot change between pages, unavailable snapshot, invalid/missing individual, founder and dead ancestors, large lineage, path loops, orientation/Dynamic Type, disconnect mid-query, feeding/authorization/dashboard contention. Measure latency (10-byte reply pages); no claim of real-time or complete family graph. Eight fixture tests authored; actual Apple SDK/physical BLE not yet validated.

## Executed isolated regression

Swift 6.2.1 Linux, default MainActor isolation in source and test targets. 8 XCTest tests executed, 0 failures; byte-identical tested blobs: NODeviceCommand.swift `c06826495525541566837f17136035b86783052b`, NOLifeModels.swift `cfe98d63a10f5cd09f27adc3fa091b887076e071`, NOLifeCommandTests.swift `8acc53e48bca5961d46e9d91fbe2684f12f15b5b`, NOLifeModelTests.swift `a3dd39ab2c1cc37dda743a2d0c10d79ef80ebb21`. These tests use Foundation JSONDecoder for literal schema fixtures and validate command encoding, page assembly, individual/lineage field semantics. They do not exercise PToolsModelCore strict decode in the actual app, UIKit, CoreBluetooth or physical Pi. Three language key sets match (284 each). The Device V1 reply maximum is 65,535 bytes; a very large lineage record may exceed it and fail the server transaction. The server currently has no lineage-child pagination command, so the local previous/next display is not network pagination. No full Apple SDK build or physical acceptance performed.
