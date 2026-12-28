# Current progress

## Phase 1 — application foundation

Completed and preserved. Phase 1 introduced the original SwiftUI Canvas sky preview, coordinated Search and Settings destinations, manual observer preferences, design tokens, and English/Vietnamese localization.

## Phase 2 — astronomy mathematics engine

Completed. The app composition root registers a standalone Swift 6 AstronomyEngine. The existing geographic observer value is shared through SkyDomain. The engine supplies validated angle and coordinate types, Julian dates, mean sidereal time, signed hour angle, forward and inverse coordinate transforms, ENU vectors, angular separation, IAU 1976 precession and cached bulk observation.

The Xcode project embeds the two native framework modules and the local Swift package exposes the same module sources for independent testing. At the end of Phase 2, the user interface remained the Phase 1 decorative preview. The archive of the earlier prototype remains available for future phases.

| Verification | Result |
|---|---|
| SwiftPM debug XCTest suite | 52 passed |
| SwiftPM optimized release XCTest suite | 52 passed |
| ERFA independent reference comparison | 245 cases passed |
| Maximum measured direction error | 1.3809668586 × 10⁻⁷ degrees |
| Generic iOS app and both Xcode test targets | Build-for-testing succeeded |
| UI launch/runtime tests | Pending due to inaccessible CoreSimulator service |

Optimized macOS host measurements for full bulk observation averaged 0.219 ms for 1,000 entries, 2.182 ms for 10,000 entries and 10.755 ms for 100,000 entries. See [Astronomy engine](ASTRONOMY_ENGINE.md) for the reference methodology, limits and detailed measurements.

The independent test fixtures are compatible mean/geometric fixed-star comparisons. Proper motion, apparent-coordinate correction, production catalogs, Metal rendering, motion tracking, camera integration, ephemerides and astronomy events are subsequent phases.

## Phase 3 — interactive star map

The real sky now connects the validated astronomy engine, an offline 77-star catalog, a shared quaternion camera, the Metal renderer and a functional real-catalog fallback. Search, selected object details, Find in Sky, observer editing, display options, labels, cardinal directions and geometric horizon are wired into the existing coordinated SwiftUI interface. Runtime verification is pending because the CoreSimulator connection is unavailable. See [Interactive sky](INTERACTIVE_SKY.md) for architecture, limitations and exact manual verification.

| Phase 3 verification | Result |
|---|---|
| SwiftPM Debug XCTest | 58 passed |
| SwiftPM Release XCTest | 58 passed |
| Generic iOS and simulator Debug build-for-testing | Succeeded |
| 1,000 CPU hit tests on macOS | 27.107 ms Debug, 1.350 ms Release |
| Simulator launch, screenshots, Metal runtime and device performance | Pending |
