# Phase 3 interactive sky

## Catalog and architecture

The active app ships a 17,380-byte JSON catalog with 77 verified individual J2000 stellar records recovered from the earlier prototype. The data is sorted by apparent magnitude and read once on a repository actor. JSON is appropriate for this small offline dataset. The development importer supports HYG v4.1 CSV and gzip, including optional HIP/HD, Bayer, distance, B-V and absolute magnitude fields. Full HYG download was blocked by DNS/network access. Its actual large-catalog ingestion and scale require further verification; the shipped data and attribution are in Resources/App/Catalog.

The composition root constructs the star repository, search view model, existing sky map view model and Phase 2 engine. The SkyMapViewModel owns observation time, observer preference, selection ID and display preferences. The immutable render catalog holds lightweight star names, magnitudes and IDs, equatorial vectors and colors. Detailed star records are accessed outside rendering. The renderer owns transient frame updates through a retained quaternion camera session. Search uses cancellable actor-backed queries; native coordinator sheet presentation exposes the selected actual object's information and Center in Sky action. UserDefaults preserves observer and display settings, including legacy preference compatibility.

## Coordinate and rendering pipeline

The validated Phase 2 ObservationContext supplies its combined J2000-to-ENU matrix. The renderer converts ENU (east, north, up) to an east/up/south right-handed world using (x,z,-y). The rotation is applied once to original fixed-catalog vectors. A camera-to-world quaternion and inverse quaternion rotate the resulting direction to camera coordinates, whose forward direction is -Z. Perspective normalized device coordinates use x/(depth*tanHalfFOV*aspect) and y/(depth*tanHalfFOV), with depth=-z. The GPU uses the corresponding homogeneous clip vector and depth; UIKit conversion uses ((ndc.x+1)/2*width,(1-ndc.y)/2*height). The Metal projection scale accounts for physical drawable pixels. Hit tests use logical screen points and a 24-point tolerance.

The Metal pipeline uses shared 32-byte star vertices and 128-byte aligned uniforms, with both layouts asserted by tests and checked when initializing Metal. It reuses buffers and magnitude-sorted prefixes; shaders evaluate soft radial star sprites, flux-based brightness, geometric horizon gradient and constellation lines. B-V when present maps to an approximate blue/warm display gradient; the archived data uses spectral-class colors with a neutral white-blue fallback. The renderer defaults to 65 degrees vertical FOV and bounds zoom to 5–110 degrees. Single-finger quaternion rotation, simultaneous pinch with focal-direction preservation, double tap zoom toward a ray, timestamp-based inertia and 0.8-second quaternion recentering share one retained camera session. Reduce Motion disables inertia and animated centering. Date and location changes regenerate a single observation matrix, without modifying camera orientation or catalog buffers. On-demand drawing pauses static Metal rendering.

The normal app bundles the actual MSL shader source as SkyShaders.metal.txt and compiles it using Metal's runtime library API. This is the production Metal path and avoids requiring an offline Metal compiler on the build host. The UIKit renderer uses the same projection, session, catalog and hit-testing engine if Metal setup or resource allocation fails. Its ground polygon is clipped against the camera-projected geometric horizon. A single drawing overlay places names and cardinal labels with collision checks and a selected-object ring. The fallback supports real stars, constellation lines, selection and controls. Shader compilation and visual output require a runtime capable of Metal.

Catalog payload is 17,380 bytes. The star vertex buffer contains 77 × 32 = 2,464 bytes of vertex payload; 42 constellation endpoints × 16 = 672 bytes. These are payload calculations, while actual GPU allocations, drawable memory, CPU memory, FPS, thermal and battery behavior require runtime measurement.

## Observer and source conventions

City presets are approximate representative center coordinates, appropriate for this geometric map. Vietnam city presets follow [GeoNames city coordinates](https://www.geonames.org/VN/largest-cities-in-vietnam.html); London, New York, Tokyo and Sydney use commonly published approximate city-center values. [International city coordinate reference](https://awesomeproject.net/latlng-to-city.html). The default Greenwich manual fallback is explicitly labeled. All observer coordinates remain editable. Based on the Phase 2 model, geometric positions omit proper motion, refraction, nutation, aberration, parallax and daylight/weather modeling.

## Executed verification

The final SwiftPM Debug and Release runs each passed 58 XCTest cases (20 foundation/interactive tests and 38 astronomy tests). A deterministic CPU benchmark of 1,000 selection operations against the bundled catalog took 27.107 ms in Debug and 1.350 ms in Release on the macOS development host. Both generic iOS device and generic iOS Simulator Debug build-for-testing commands succeeded, including the app and Xcode test targets. The built app contains the catalog, shader source, and Vietnamese localization resources. The original archive checksum is unchanged.

CoreSimulator could not establish its service connection or discover installed runtimes, and the Metal command-line toolchain is missing. Simulator launch, UI test execution, runtime MSL compilation, actual rendering, screenshots, and device performance measurements remain pending.

## Manual verification

1. Open SkyExplorer.xcodeproj in Xcode. Choose an iOS simulator or physical iPhone; configure signing if required.
2. Launch and wait for real stars. Confirm the labeled manual observer/time, horizon and no decorative preview. Capture the initial screenshot.
3. Drag through the entire sky, including zenith, and pinch from 110 to 5 degrees. Double-tap off center, then use Reset zoom and Recenter. Enable Reduce Motion and repeat.
4. Search for Sirius, including a lower-case prefix and HIP 32349. Tap the result. For below-horizon targets accept Reveal sky. Verify centering and highlighting, then open the details card.
5. Compare RA, declination, current altitude and azimuth with a geometric reference at the same UTC instant and observer. Copy coordinates, close the sheet and tap an empty region.
6. Tap the observer location, select Hanoi or Sydney, save and check the updated positions. Confirm camera orientation stays stable. Relaunch and check the saved observer.
7. Toggle labels, horizon, cardinals, constellations and below-horizon sky. Change brightness and limiting magnitude, zoom and check label overlap. Repeat in landscape, Vietnamese and VoiceOver.
8. Disable networking and repeat search and details. Use a Metal-capable device and confirm shader pipeline creation, then exercise the real-data fallback on an unsupported runtime.
9. Use Instruments for FPS, GPU/CPU memory, frame pacing, energy use and thermal behavior. Capture actual screenshots and verify that labels and the selection ring remain clear of controls.

## Acceptance status

All requested primary interactions are wired through the app: real catalog and sky, drag and pinch, brightness and color, labels, horizon and cardinals, tap selection and ring, details and Find in Sky, animated recenter, live time, manual observer, display settings, offline use and both localizations. Application, repository, projection, selection and astronomical integration tests are included. Runtime verification remains pending until CoreSimulator or a physical device is accessible.

| Acceptance item | Implementation status |
|---|---|
| Real astronomical star catalog | Implemented, 77 records loaded in host test |
| Real sky rendering | Integrated Metal and real-data fallback, display unverified at runtime |
| No decorative star preview on main screen | Implemented |
| Fullscreen interactive sky | Implemented |
| Drag rotation | Implemented |
| Pinch zoom | Implemented, projection/zoom tests passed |
| Magnitude-based star brightness | Implemented |
| Star color variation | Implemented |
| Prominent star labels | Implemented |
| Accurate horizon | Implemented, geometric basis tested |
| Cardinal directions | Implemented |
| Tap-to-select | Implemented, positive and behind-camera tests passed |
| Selected star highlighting | Implemented |
| Working star details | Integrated, dynamic observation tests passed |
| Working star search | Integrated, repository and search tests passed |
| Working Find in Sky | Integrated, target-direction and below-horizon tests passed |
| Animated camera recentering | Implemented |
| Current observation time integration | Implemented, time update tests passed |
| Manual observer location integration | Implemented, observer update tests passed |
| Functional display settings | Integrated with preference storage |
| Offline usage | Bundled catalog and shader resources |
| English/Vietnamese | String catalogs configured |
| Existing architecture preserved | Swift 6, DI, repository, coordinator and astronomy modules retained |
| Existing tests preserved | All earlier foundation and scientific tests passed |
| New meaningful tests | Catalog, search, projection, buffer layout, zoom, selection, observer/time and hit-test throughput |

Visual and gesture behavior for these integrated features still requires a simulator or device run.
