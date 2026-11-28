# Navigation connection UI and tab-stack bottom layout

Base iOS commit dd77bfa241f1251fa3cd8e9b3d6dfe377fb35638. PTools inspected at the app's configured revision feea06632856c93cdee8ec589d3ca5d387b70a7a.

- NONavigationController sets both UIKit hidesBottomBarWhenPushed and PTools pt_prefersTabBarHidden before push or stack replacement. The root retains the tab bar. PTools owns custom bar transition and interactive-pop cancellation; no delegate replacement.
- NOBaseViewController preserves safe top/side edges, controls only scroll bottom. On tab root it reserves the larger of UIKit safe bottom and actual overlapping custom tab bar footprint (not their sum). On pushed tab-stack pages it measures the scene window safe bottom converted into local coordinates, excluding the stale tab bar safe-area reservation. Modal pages keep their own normal safe area. Existing 32pt content padding remains intentional. No guessed home indicator, negative additionalSafeAreaInsets, global key-window search, or screen-size heuristics.
- NODeviceAwareViewController registers one compact per-page right action using PTools PTNavigationBarManager's item cache, preserves other right actions, observes the existing shared NODeviceSession while visible, and changes text/icon/color only on phase changes. Existing addDeviceStatus call sites no longer add a content card. Individual/lineage and other pages inherit the action even without that call. About and diagnostics reuse the same session and base.
- Connected/connecting/offline titles in en/zh-Hans/zh-Hant; VoiceOver announces exact connection phase. Tap opens the existing full-screen connection details, preserving pairing, scanning, reconnect, permissions, authorization, graphics/ecology. From a descendant of the device manager, return to its root instead of presenting a duplicate. The manager itself retains its detailed status card and does not show a redundant status action.
- No protocol, connection, OTA, dependency or Pi changes.

## Manual regression gate (not executed here)
1. On each of the four tab roots, scroll to bottom: content remains above custom tab bar, no double reserved space.
2. Push each root's subpages, including graphics, ecology, scene editor, creature/lineage and OTA: no empty tab-bar-height band; retain real home-indicator safe edge and normal content padding. Pop to root, verify bar returns. Test interactive pop cancellation and completion, nested push, switching tabs, landscape/iPad resize.
3. On every business page, verify no connection content card, one right-side status item, unchanged back and title, correct localized text and phase icon/color. Long titles, small phones, large text, VoiceOver.
4. Open connection details from root and pushed/modal pages, scan/connect/disconnect and close. Status must follow the same session on return; no new central. From graphics/ecology opened within connection details, tap status to return to existing manager. Feed lifecycle still stops on departure.
5. Compile/test on actual Xcode and check final layout on iPhone/iPad. Source/contract inspection only in this turn; no Apple SDK or hardware measurements available.
