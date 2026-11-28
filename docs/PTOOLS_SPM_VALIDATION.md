# PTools SwiftPM consumer validation

NeonOcean is an independent UIKit application consumer of PTools, not its Example app. CocoaPods is no longer configured. The app retains its original Xcode 27.2 JSON project format, iOS 17 app target, signing, and Swift 5 host language mode. PTools builds with its own Swift 6 manifest.

## Baseline

- Package: https://github.com/crazypoo/PTools.git
- Exact released version: 5.65.7 (verified tag and manifest).
- Product and Swift import: `ptools` (Core).
- Direct use: `PTBaseViewController` and `PTBaseButton.performAsync` in the existing root scene.
- Do not add `PooToolsAll` or duplicate direct dependencies on Core's implementation dependencies.
- The 5.69.0 development baseline can be tested separately using an immutable revision when needed.

## Local verification

Pull main, open `NeonOcean_iOS.xcodeproj` (not a CocoaPods workspace), let Xcode resolve dependencies. Verify the app target links the `ptools` product.

```sh
xcodebuild -project NeonOcean_iOS.xcodeproj -scheme NeonOcean_iOS -resolvePackageDependencies
xcodebuild -project NeonOcean_iOS.xcodeproj -scheme NeonOcean_iOS -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project NeonOcean_iOS.xcodeproj -scheme NeonOcean_iOS -configuration Release -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

Run on simulator and device: launch the app, tap Test PTools loading, verify the indicator appears, input is restored and the label reports completion. Repeat the action, background/foreground the app, and check logs for failures. This is a smoke test, not proof of all PTools features. Commit Xcode-generated Package.resolved after successful resolution.

## Evidence and next steps

- Project configuration and referenced public APIs checked against upstream sources; Xcode resolution, compilation, linking and device behavior are not yet run.
- Xcode JSON schema: https://github.com/apple/xcode-project-format
- Product/import guide: https://github.com/crazypoo/PTools/blob/5.65.7/docs/guides/SPM_PRODUCT_MODULE_IMPORT_MATRIX.md
- Next add direct products when consumed by actual features: model, network, realtime, storage, theme, form, and others. Compile Debug and Release per feature and fix any package-boundary, resource or dependency issues in PTools itself rather than working around them in the host.
