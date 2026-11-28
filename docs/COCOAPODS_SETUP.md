# CocoaPods setup

The app target is `NeonOcean_iOS` (iOS 17+). PooTools/Core is pinned to the verified PTools release tag 5.65.7. The upstream development version is not automatically consumed. The pod declares Swift 6; the host currently retains its existing Swift language mode. Core pulls in its own dependencies, including SnapKit, Kingfisher, Lottie, and IQKeyboard components.

## Install on macOS

The initial Xcode 27.2 project uses `project.xcproj` (JSON). CocoaPods' Ruby Xcodeproj compatibility with that format is not established; see https://github.com/CocoaPods/Xcodeproj/issues/1052. If using the standard CocoaPods toolchain, select the project in Xcode, then File inspector > Project Document > Project Format, and choose the legacy property-list format that writes `project.pbxproj`. Do not keep two competing project configuration files. Preserve the target's iOS 17 deployment setting.

From the repository root:

```sh
pod install
open NeonOcean_iOS.xcworkspace
```

Build the app in Xcode. Commit the generated Podfile.lock, workspace configuration and the CocoaPods-integrated project file; Pods/ and xcuserdata/ are already ignored. Do not hand-create a lockfile. This initial commit declares the dependency only; pod installation and Xcode build remain to be verified on macOS.

## Feature mapping

Add optional subspecs as their corresponding features are implemented, using the same PTools source/tag for each. Candidates include Tabbar, Theme, Network, Realtime, Storage, ModelCore, Form, Slider, Stepper, Hud, ContentState, Ping, Feedback and ProgressBar. Use Core's UI foundation and layout helpers where possible. Bonjour discovery and Raspberry Pi-specific protocol/state management belong in the app's own service layer; do not assume that PTools supplies the device protocol.

Avoid InputAll and unnecessary permission-bearing features. See the upstream [module guide](https://github.com/crazypoo/PTools/blob/5.65.7/docs/guides/MODULES.md).
