# SkyExplorer

SkyExplorer is an original native iOS astronomy application. This workspace implements the Swift 6 and SwiftUI application foundation for iOS 17 and later (Phase 1) and an independently testable astronomy mathematics engine (Phase 2).

## Interactive sky (Phase 3)

Launch the SkyExplorer app to explore real offline stars. Drag, pinch, double tap, recenter, search and select objects. Search results support Find in Sky, with a reveal option for below-horizon targets. Manual observer location and display settings are persisted. The preferred Metal renderer and the real-star UIKit fallback share the Phase 2 observation matrix and quaternion camera. The bundled archive-derived catalog contains 77 real stellar records. See [Interactive sky](Docs/INTERACTIVE_SKY.md) for documentation, provenance and manual verification.

## Phase 1 foundation (historical)

The app launches into an immersive dark sky with a deterministic decorative SwiftUI Canvas star field. The points are synthetic screen-space illustration coordinates. The UI identifies the background as a decorative preview.

Search and Settings are functional navigation destinations. The celestial search input, compass, time-travel and AR controls are visibly unavailable until their respective features are implemented. Settings supports a real decorative-star visibility preference and a manual observer coordinate editor. Both preferences are saved locally and restored when the app launches again. The app displays the current local date and time, refreshed at minute boundaries while in the foreground.

The observer uses a manual Greenwich starting location. Legacy observer coordinates saved by the earlier prototype are preserved. Manual observer preferences remain compatible with the earlier application foundation.

## Phase 2 astronomy engine

The AstronomyEngine is an independent Swift module using Foundation, SIMD and the shared SkyDomain observer model. It supports validated coordinates, Julian Date, mean sidereal time, hour angle, geometric horizontal/equatorial conversion in both directions, East-North-Up Cartesian vectors, angular separation, IAU 1976 precession and cached bulk transformations. The DIContainer registers the engine for use by later features.

The scientific comparison covers 245 cases using independent ERFA reference calculations, five observer locations, seven representative stars and dates from 1900 to 2100. The maximum measured directional difference is 1.3809668586 × 10⁻⁷ degrees for compatible mean/geometric fixed-catalog inputs. All 52 XCTest cases passed in both debug and optimized release, and the generic iOS Xcode build-for-testing succeeded.

See [Astronomy engine](Docs/ASTRONOMY_ENGINE.md) for the API, mathematical conventions, archived code reuse, data provenance, independent validation, performance measurements and limitations. [Current progress](Docs/CURRENT_PROGRESS.md) and [development roadmap](Docs/DEVELOPMENT_ROADMAP.md) track the incremental phases.

## Run and test

Open `SkyExplorer.xcodeproj` and select the **SkyExplorer** scheme. Choose an iOS 17 or later simulator or development device. Select a signing team for physical-device installation.

The included Xcode project contains the app, unit-test and UI-test targets. `project.yml` is its XcodeGen specification and can be regenerated with `xcodegen generate` after adding source files.

The same app-logic, shared domain and astronomy sources also form a local Swift package, making the foundation and astronomy unit tests executable on macOS without an iOS simulator:

```sh
swift test
```

The native Xcode project uses those same sources with separate SkyDomain and AstronomyEngine framework targets. There are no third-party runtime dependencies. XcodeGen and the optional ERFA-based reference fixture generator are development tools only.

## Architecture

| Area | Responsibility |
|---|---|
| App | SkyExplorerApp, RootView, AppConfiguration, DIContainer, typed routes, AppCoordinator |
| Domain / SkyDomain | Shared geographic observer value, immutable preferences, repository protocol and typed errors |
| Core/Astronomy / AstronomyEngine | Independent Double-precision astronomy, cached observation context and bulk conversions |
| Data | Local star catalog repository, UserDefaults preferences and injectable mocks |
| Core/Rendering | Metal sky renderer, real-data fallback, shared quaternion camera, projection and selection |
| Features/SkyMap | Observable main-actor view model, state, feature coordinator, toolbar and controls |
| Features/Search | Asynchronous offline stellar search and Find in Sky |
| Features/Settings | Preferences screen, manual-location sheet and About full-screen cover |
| Shared/DesignSystem | Exact palette, typography, spacing, radius and animation tokens, reusable icon and glass buttons |
| Resources/App | Original app icon and English/Vietnamese String Catalogs |

The composition root creates one dependency graph per application, preview or test with an injected preferences repository and clock. NavigationStack uses typed push destinations, with sheets and full-screen covers coordinated centrally. Native back and interactive dismissals use coordinator bindings. Deep links `skyexplorer://sky-map`, `skyexplorer://search` and `skyexplorer://settings` reset the navigation stack to the requested destination.

Manual coordinates are validated and saved through the domain repository. Failed writes preserve the last successfully loaded preference. The ViewModel refreshes the clock only while the app is active. The sky background is independent of application navigation and ready to be replaced by a renderer in a later phase.

## Prior implementation

The workspace contained a broader astronomy prototype before this explicit Phase 1 assignment. Its source, catalog, tests, documentation and project configuration were preserved in the local archive `.skyexplorer-prototype-before-phase1.tar.gz` because the workspace has no Git history. Phase 2 selectively reused verified mathematical elements from the archive while preserving the active Phase 1 UI. The archive remains intact.

## Manual testing

On a simulator or device, verify the launch sky, Search and Settings back navigation, manual-coordinate sheet and About cover, persistence after relaunch, disabled controls, safe areas in portrait and landscape, Dynamic Type, VoiceOver, Reduce Motion, and Vietnamese localization.

## Next phase

Validate the interactive sky on physical devices, expand the licensed catalog, and then connect device orientation and location in subsequent phases.
