# Phase 08 — resource OTA and dynamic content, plus Software OTA V1

Raspberry reference: feature/pi-foundation 2ebe93e007e571d451c5e294a37a038399047e0f. Reviewed docs/OTA_PROTOCOL_V1.md, docs/SOFTWARE_OTA_V1.md, services/ota.py, services/neonpack.py, services/software_ota.py, services/bluez_server.py and deployment/software_release.py.

| ID | Source implementation |
|---|---|
| IOS-201 | Resource capability/authorization gate |
| IOS-202 | Separate resource and software GATT contracts |
| IOS-203 | Import bounded .neonpack with document picker |
| IOS-204 | Exact archive SHA256 and atomic local staging |
| IOS-205 | Transfer ID, device UUID and slot fence |
| IOS-206 | BEGIN, DATA, QUERY, VERIFY, INSTALL, CANCEL codecs |
| IOS-207 | Negotiated MTU fragmentation and durable ACK |
| IOS-208 | Resume from device offset, same archive and ID |
| IOS-209 | Read Status and legacy Notify transport |
| IOS-210 | Progress and explicit pause/cancel |
| IOS-211 | Separate remote signature/schema/dependency verification |
| IOS-212 | Explicit install and persisted attempt fence |
| IOS-213 | Worker QUERY polling and terminal status |
| IOS-214 | Catalog snapshot paging and size bounds |
| IOS-215 | Creature/scene namespaces and SHA256 key checks |
| IOS-216 | Retained version validation and selection |
| IOS-217 | Explicit resource rollback/deactivation |
| IOS-218 | Registry receipt vs actual rendering |
| IOS-219 | Shared BLE reservation and generation isolation |
| IOS-220 | Software bit 5, Binding Owner only, no legacy |
| IOS-221 | Software CHECK and 16-byte status codec |
| IOS-222 | Build/current/candidate/highest and check poll |
| IOS-223 | Explicit INSTALL after fresh exact candidate read |
| IOS-224 | Atomic software intent before INSTALL |
| IOS-225 | Same stable Binding UUID reconnect, extended backoff |
| IOS-226 | Verify installed target/rollback/failure; no replay |
| IOS-227 | Independent settings pages and three-language states |
| IOS-228 | Protocol tests, deployment and physical acceptance |

The original resource OTA task range includes the newly published software contract in this stage; no mock transport or new third-party dependency. Resource OTA is data-only; phone does not extract ZIP, acquire signing key or claim local signature verification. Pi validates signature (pinned public key), schema, SHA256 payload, dependencies, engine compatibility and registry limits. Local SHA256 protects exact staged bytes, not authenticity. Resource stages 1–256 KiB, negotiated max 170 payload, 500ms worker poll for 90s, overall operation 600s. Resource upload pause may disconnect; same record remains. Cancel first on the original device; explicitly discarding unconfirmed local state can orphan remote staging. Terminal receipt means registry, not rendering. Catalog version selection and deactivation are explicit; server enforces dependencies and retained versions. No automatic new ID after ambiguous install. No local manifest browser or signed-package creation; import uses Files picker.

Software OTA is completely separate: 0050 service, 0051 control write, 0052 read, capability bit 5, Binding Owner only. Pi downloads a locally configured HTTPS release (default https://github.com/crazypoo/NeonOcean_Raspberry/releases/latest/download/neonocean-release.zip). iOS sends [1,1] CHECK and [1,2] INSTALL, no ZIP/URL/secret. CHECK polls every 2s up to 180s; 16-byte phase/error/current/candidate/highest status, no byte progress or semantic version. Explicit install reads same candidate again, atomically records stable device UUID and old/target build before write. Same-device reconnect only, 2/5/10/15/20/30s backoff with five-minute foreground recovery window, manual resume extends it. No auto INSTALL or downgrade. Software monitoring intent survives app restart; pending blocks competing business traffic. A stopped monitor is not a cancellation. Pi owns activation, backup, preflight, trial health, automatic rollback; iOS only reports actual status after reconnect. No remote software rollback command. Old checkout build 0 is valid. Owner must provision release signing key on trusted Mac and configure Actions secret; commit public key only; publish reviewed software-v...-b... tag and run deployment/install_user_service.sh on Pi. Manual preview or missing pinned key means no software service. Do not expose private key. No Raspberry code changes or release published by this iOS task. Full Apple SDK and actual Pi acceptance pending.

Acceptance: real .neonpack signed creature/scene, invalid signature, resumed exact offset after link loss, cancel and install ambiguity, member denial, legacy resource notify, catalog 64+64 resources/4 versions, dependency rejection, resource/scene/feeding/authorization contention; actual signed software release, HTTPS download failure, Owner vs Member, old build rejection, GATT rejection/expected disconnect, same UUID, success/rollback/preflight failure, power interruption, background and reconnect, no auto replay. Measure MTU latency and five-minute reconnect window. Verify rendering separately. No Apple SDK or physical devices in authoring environment.

## Executed isolated regression

Swift 6.2.1 Linux, source and test targets default MainActor isolation. 23/23 XCTest passed (9 OTA + 8 Scene + 6 transaction), zero failures. Byte-identical tested blobs: NOOTAV1.swift `c7e4305a5073dbfc293becbf88d9e146c9ede515`, NOProtocolV1.swift `8bdc7e0bceceaa1d76048180505f8ebc2db815eb`, NOSceneV1.swift `21292c13021159745742cdd910959dbc87c729ea`, NOTransactionV1.swift `2c7bbb7cfefb1694bba5cf6f4d7ce7fde0a35a3c`, NOOTAV1Tests.swift `98e98bd3e5d09bd3dbf89538a51a9d51c68d1d39`, NOSceneV1Tests.swift `b61601918bd562b4fde5b74b640220304d0262d0`, NOTransactionV1Tests.swift `2485c934c547a037b16688fe32f3fdc1397e216e`. Foundation protocol, version, framing and software outcome fixtures only; not actual Bluetooth or Apple host compilation. Locale keysets identical (549 each); Package.resolved unchanged. Corrupt software intent fails closed for writes and other business traffic until a non-restarting status is read on an authorized device and the user explicitly acknowledges clearing the local intent. Real BLE, file protection, recovery and rendering remain acceptance gates.
