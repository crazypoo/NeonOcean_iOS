# Phase 00–01 — IOS-001–032

Source implementation baseline: PTools feea066, Raspberry 13675a7, iOS 17+, Swift 6, real BLE only. Pinned revisions and genuine prior lock preserved. No mock data, no peripheral command on opening a tab or center action.

| ID | Source deliverable | Verification |
|---|---|---|
| IOS-001 | UIKit app and JSON project retained | Config inspected |
| IOS-002 | CocoaPods absent | Config inspected |
| IOS-003 | Core SPM dependency and case-correct reference | Config inspected |
| IOS-004 | Real prior lock retained, resolve gate | Resolve pending |
| IOS-005 | BLE product and diagnostics scan | Device pending |
| IOS-006 | Motion product and diagnostics | Device pending |
| IOS-007 | Swift 6 and explicit UI actor isolation | Build pending |
| IOS-008 | iOS 17 and signing retained | Build pending |
| IOS-009 | Bluetooth/motion usage descriptions | Authorization pending |
| IOS-010 | Foreground lifecycle stop | Device pending |
| IOS-011 | Shared scheme, XCTest, static gate | Xcode pending |
| IOS-012 | Debug/Release and test gate | Pending execution |
| IOS-013 | Application/Foundation/Navigation/Features/Infrastructure | Source done |
| IOS-014 | No Main.storyboard; LaunchScreen retained | Source done |
| IOS-015 | UIWindow from SceneDelegate | Launch pending |
| IOS-016 | NOAppConfig | Source done |
| IOS-017 | NOAppCoordinator owns root | Source done |
| IOS-018 | NOBaseViewController | Source done |
| IOS-019 | NONavigationController / PTBaseNavControl | Source done |
| IOS-020 | NOTabBarController / PTBaseTabBarViewController | Source done |
| IOS-021 | Four stable tab IDs, independent center feeding modal | Interaction pending |
| IOS-022 | PToolsTheme typed ocean palette | Source done |
| IOS-023 | Preferred fonts, Dynamic Type | Visual pending |
| IOS-024 | Local SF Symbols helper | Source done |
| IOS-025 | PTBaseButton common builder | Source done |
| IOS-026 | Reusable stack cards/rows and scroll layout | Source done; PTCollectionView deferred to data-bearing pages |
| IOS-027 | PToolsContentStateDisplay themed idle/offline/loading/empty/error view | Source done; real data transitions Phase 02+ |
| IOS-028 | Host-scoped PTProgressHUD; diagnostic test | Interaction pending |
| IOS-029 | UIKit host-scoped alert/sheet helper; About sheet | Interaction pending |
| IOS-030 | en, zh-Hans, zh-Hant root and permission strings, OS language settings | Localizations pending on device; internal diagnostic strings English |
| IOS-031 | Safe-area scroll and width cap, classic horizontal tab policy | iPhone/iPad and rotation visual pending |
| IOS-032 | Foundation XCTest tab/config/localization plus prior protocol tests | Xcode pending |

## Implementation choices

Reuse PTBaseTabBarViewController's containment/selection rather than manual view switching. The four tabs are Home, Marine life, Scenes and Settings; center uses PTTabBarView raised independent action. Force a consistent dark ocean theme and classic horizontal adaptive policy, including iPad, for first visual baseline; do not claim sidebar or glass behavior. Modal feeding entry intentionally disables Start while disconnected. No connection/pairing or feeding protocol in this phase. No numeric metrics without a real snapshot. Settings opens real system language settings; About shows local version and pinned commits; Hardware diagnostics uses real BLE and motion. No global-window HUD. PTLayout is used for stable equal-edge constraints; native anchors handle scroll-guide priorities. Use PTCollectionView when real paginated data exists. No new PTools or Pi commits.

## Acceptance

Run Scripts/validate_preflight.sh with NEONOCEAN_TEST_DESTINATION, verify Xcode-generated Package.resolved and commit it. Open on iPhone/iPad, exercise all four tabs repeatedly, preserve selection on close of center modal, check center glyph/title/tap target and no BLE writes, open/close About and diagnostics, verify spinner stops on close, real BLE scan and motion start/stop, rotate, change Dynamic Type, Reduce Motion and system app language. Check small landscape and split view for safe-area overlap; verify navigation text contrast, no duplicate tabs and no fake device state. Test target includes three new Foundation checks; they are authored, not claimed executed in this revision. No Xcode toolchain or physical device in authoring environment. Static tree, JSON and translation key consistency checks are not an Apple SDK build. PRE-FLIGHT-016 and IOS-012/032 remain pending.
