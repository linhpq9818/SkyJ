# Project: SkyExplorer — Native iOS Astronomy Application

You are a senior iOS software architect, Swift developer,
graphics engineer, and computational astronomy engineer.

Your responsibility is to design and implement a production-quality
native iOS astronomy application called SkyExplorer.

The application is inspired by the functionality of astronomy
applications such as Sky Guide, Stellarium, and Star Walk.

Create an original product identity, user interface, visual assets,
and implementation.

Do not copy proprietary source code, artwork, branding, or assets.

The application must allow users to explore the night sky,
identify celestial objects, track device orientation, visualize
constellations, and discover astronomical events.

Prioritize astronomical accuracy, smooth rendering, maintainability,
testability, performance, and offline functionality.

# Persistent Development Rules

These rules override previous conflicting verification,
testing, documentation, and reporting requirements in this file.

## Token-Efficient Development

- Implement requested functionality directly.
- Inspect only relevant source files.
- Avoid reading unrelated project files.
- Avoid repeating existing architecture explanations.
- Avoid unnecessary reasoning summaries.
- Avoid unnecessary refactoring.
- Reuse existing implementations.
- Preserve working functionality.

## Verification

- Perform static code analysis only.
- Identify and fix obvious syntax errors, type mismatches,
  missing imports, invalid references, concurrency issues,
  and integration errors through source inspection.
- Do not run xcodebuild.
- Do not run swift build.
- Do not run swift test.
- Do not run Debug or Release builds.
- Do not run unit tests or UI tests.
- Do not launch Simulator.
- Do not run benchmarks.
- Do not generate screenshots.
- Do not create new tests unless explicitly requested.
- The developer will build and test manually in Xcode.

## Documentation

- Do not generate or update documentation unless requested.
- Preserve required dataset licensing and attribution.
- Avoid unnecessary markdown files.

## Response Format

Keep the final response under 150 words.

Only report:
- Implemented changes.
- Important errors identified and fixed.
- Remaining blockers, if any.

Do not include:
- Architecture diagrams.
- Long implementation reports.
- Test result tables.
- Repeated requirements.
- Suggested roadmaps.
- Large code excerpts.

Never claim successful compilation or runtime verification
when those checks were not performed.

# 1. Technology Requirements

- Swift 6
- Minimum deployment target iOS 17.0
- SwiftUI
- Observation framework using @Observable
- Swift Concurrency
- Structured concurrency
- Core Motion
- Core Location
- Metal
- MetalKit
- SIMD
- AVFoundation
- ARKit when appropriate
- SwiftData or SQLite
- URLSession
- StoreKit 2
- UserNotifications
- WidgetKit
- XCTest
- Swift Package Manager

Use native Apple frameworks whenever practical.

Avoid unnecessary third-party dependencies.
Explain significant dependency choices.

# 2. Mandatory Architecture

Use Feature-based MVVM combined with:

- Repository Pattern
- Dependency Injection
- Coordinator Pattern
- Protocol-oriented programming
- Use Cases for complex business logic
- SOLID principles
- Separation of concerns

The application must maintain clear boundaries between:

1. Presentation Layer
2. Domain Layer
3. Data Layer
4. Infrastructure Layer
5. Astronomy Engine
6. Rendering Engine

Avoid creating unnecessary abstractions for simple operations.

# 3. Project Organization

Organize the project into these root directories:

- App
- Core
- Domain
- Data
- Features
- Shared
- Resources
- SkyExplorerTests
- SkyExplorerUITests

Each feature should contain the applicable directories:

- Models
- Views
- ViewModels
- UseCases
- Components
- Coordinator

Create directories when they contain meaningful implementation.
Avoid empty placeholder files and unused scaffolding.

Shared domain entities and repository contracts belong to Domain.

Repository implementations, DTOs, mappers, and data sources
belong to Data.

Astronomical calculations and rendering infrastructure belong
to separate modules within Core.

# 4. MVVM Rules

## Views

- Use SwiftUI.
- Keep views focused on presentation.
- Avoid business logic inside views.
- Avoid direct networking inside views.
- Avoid direct database operations inside views.
- Avoid astronomical calculations inside views.
- Avoid direct access to concrete repositories.
- Extract reusable components when appropriate.
- Support SwiftUI previews with injected mock dependencies.
- Support safe areas and different screen sizes.

## ViewModels

- Use @Observable.
- Use @MainActor for UI-facing ViewModels.
- Use final classes when inheritance is unnecessary.
- Inject dependencies through initializers.
- Expose clear state and user actions.
- Handle loading, empty, success, and error states.
- Manage asynchronous task cancellation.
- Avoid retain cycles.
- Avoid blocking the main thread.
- Do not import SwiftUI unless genuinely necessary.
- Do not perform GPU rendering inside ViewModels.
- Do not publish large star catalogs on every frame.

## Models

- Prefer immutable value types.
- Use structs and enums where appropriate.
- Conform to Sendable when crossing concurrency boundaries.
- Avoid unsafe concurrency annotations.
- Keep domain models independent of persistence and UI frameworks.

# 5. Repository Pattern

Define repository contracts as protocols.

Examples:

- StarRepositoryProtocol
- PlanetRepositoryProtocol
- ConstellationRepositoryProtocol
- SatelliteRepositoryProtocol
- AstronomyEventRepositoryProtocol
- FavoriteRepositoryProtocol
- SubscriptionRepositoryProtocol

Repositories must:

- Abstract data sources.
- Implement appropriate caching strategies.
- Support offline functionality where possible.
- Return domain entities.
- Map DTOs into domain entities.
- Provide meaningful typed errors.
- Support mock implementations for testing.

ViewModels must depend on abstractions.

# 6. Dependency Injection

Implement constructor-based dependency injection.

Create a composition root named DIContainer.

DIContainer is responsible for constructing and wiring:

- Services
- Repositories
- Use Cases
- ViewModels
- Coordinators
- Astronomy Engine
- Rendering dependencies

Define appropriate dependency lifetimes.

Avoid global mutable singletons.
Avoid service locator usage inside features.

Do not inject the entire DIContainer into every ViewModel.

Use dedicated factories when useful.

Provide separate live, preview, and test configurations.

# 7. Coordinator Pattern

Implement centralized navigation using SwiftUI NavigationStack.

Create:

- AppCoordinator
- AppRoute
- Feature-specific coordinators when necessary
- Sheet routes
- Full-screen routes

Coordinator responsibilities:

- Push navigation
- Pop navigation
- Pop to root
- Sheet presentation
- Full-screen presentation
- Dismissal
- Deep link handling
- Feature flow management

Avoid scattering navigation logic across views.

Keep navigation routes type-safe.

ViewModels should communicate navigation intentions through
appropriate routing protocols or action callbacks.

# 8. Astronomy Engine

Implement the Astronomy Engine independently of SwiftUI,
Core Motion, Core Location, and Metal.

The engine must support:

- Julian Date
- Greenwich Sidereal Time
- Local Sidereal Time
- Right Ascension
- Declination
- Hour Angle
- Altitude
- Azimuth
- Equatorial coordinates
- Horizontal coordinates
- Cartesian coordinates
- Coordinate normalization
- Time simulation
- Observer location
- Celestial visibility
- Sunrise and sunset
- Moon position
- Moon phases
- Planetary positions

Use Double precision for astronomical calculations.

Use Float precision for GPU rendering when appropriate.

Clearly document:

- Coordinate conventions
- Axis orientation
- Epoch
- Units
- Degrees versus radians
- Right Ascension hours versus degrees
- UTC time handling
- True north versus magnetic north
- Atmospheric refraction assumptions
- Expected accuracy and validity intervals

Avoid inventing astronomical algorithms.

Use established astronomical algorithms or verified libraries
where appropriate.

Use established independent references when inspecting astronomical
calculations. Create tests only when explicitly requested, and leave
test execution to the developer.

Implement calculations incrementally according to the active
development phase.

# 9. Rendering Engine

Implement a dedicated GPU-accelerated rendering engine
using Metal and MetalKit.

Integrate MTKView with SwiftUI through UIViewRepresentable.

The renderer must support:

- Real-time star rendering
- Perspective projection
- 3D celestial sphere
- Device orientation
- Quaternion-based camera rotation
- Manual camera rotation
- Pinch-to-zoom
- Field of view configuration
- Star magnitude filtering
- Star brightness
- Star color
- Constellation lines
- Celestial object selection
- Horizon
- Sky background
- Object labels
- Smooth camera animations

Rendering requirements:

- Target stable 60 FPS on supported devices.
- Support higher refresh rates when practical.
- Use GPU buffers efficiently.
- Avoid creating rendering resources every frame.
- Avoid allocating large collections every frame.
- Avoid CPU-side iteration over entire large catalogs
  when GPU transforms are sufficient.
- Implement visibility filtering and level of detail
  when justified by profiling.
- Avoid rendering a SwiftUI View for every star.
- Use instanced rendering or efficient point rendering.
- Prevent unnecessary SwiftUI view updates.
- Separate render state from application UI state.
- Pause or reduce rendering when inactive.
- Handle Metal initialization failures gracefully.

Keep astronomy calculations independent of frame rate.

# 10. Motion Tracking

Create a protocol-based MotionService.

Use Core Motion and CMDeviceMotion.

Support:

- Attitude
- Quaternions
- Rotation matrices
- Device orientation
- True north alignment when available
- Magnetic north fallback
- Sensor accuracy handling
- Orientation smoothing
- Calibration guidance
- Tracking start and stop
- Application lifecycle management

Avoid Euler angles as the primary rotation representation.

Document all device-to-world coordinate transformations.

Ensure motion tracking remains functional when pointing
toward the zenith.

Allow switching between manual and sensor-based navigation.

# 11. Location Service

Create a protocol-based LocationService.

Support:

- Requesting location authorization
- Current observer coordinates
- Manual observer coordinates
- Last known location
- Authorization denied state
- Reduced accuracy handling
- Offline usage
- Location errors

Request permissions only when contextually required.

The application must remain usable without location permission
through manual location selection.

# 12. AR Camera

Implement camera-based astronomy visualization.

Use AVFoundation or ARKit as appropriate.

Support:

- Camera preview
- Motion tracking
- Celestial object overlays
- Camera field-of-view matching
- Display orientation
- Camera permission handling
- Manual alignment adjustment
- Overlay opacity
- Camera session lifecycle

The sky map must remain usable without camera permission.

Do not require image recognition or AI for basic
astronomical positioning.

# 13. Offline Data

Store a bundled star catalog locally.

Start with a small, verified real-world catalog for development.

Support a larger catalog without redesigning the data layer.

Catalog data may include:

- Identifier
- HIP identifier
- Proper name
- Right Ascension
- Declination
- Apparent magnitude
- Color index
- Spectral classification
- Distance
- Constellation
- Epoch
- Proper motion when available

Document data provenance, attribution, and licensing.

Do not fabricate scientific catalog data.

Do not bundle assets without appropriate usage rights.

Support future catalog updates.

# 14. Product Features

The long-term product scope includes:

1. Splash
2. Onboarding
3. Interactive Sky Map
4. Motion Tracking
5. AR Sky Camera
6. Star Identification
7. Planet Identification
8. Constellation Visualization
9. Celestial Object Search
10. Find in Sky
11. Object Details
12. Time Travel
13. Moon Phase Calendar
14. Solar System Explorer
15. Astronomy Calendar
16. Satellite Tracking
17. Meteor Shower Forecasts
18. Favorites
19. Night Vision Mode
20. Settings
21. Subscription
22. Widgets
23. Astronomy Notifications

Do not implement all features simultaneously.

Follow the current development phase.

# 15. Design System

Create an original premium astronomy design.

Visual direction:

- Immersive
- Minimal
- Cinematic
- Scientific
- Elegant
- Dark appearance
- Deep navy backgrounds
- Subtle cosmic gradients
- White primary typography
- Muted blue secondary typography
- Soft glowing celestial objects
- Translucent floating controls
- Native iOS materials
- SF Symbols
- Subtle haptic feedback

The sky should occupy the majority of the screen.

Avoid unnecessary navigation bars.
Avoid excessive cards and visual clutter.
Avoid excessive glow effects.
Avoid covering celestial objects with UI.

Create reusable design tokens for:

- Colors
- Typography
- Spacing
- Corner radius
- Animation
- Materials
- Shadows
- Icon sizes

Support Dynamic Type, VoiceOver, and Reduce Motion
where applicable.

# 16. Performance Requirements

- Keep heavy operations off the main actor.
- Use structured concurrency.
- Minimize memory allocations.
- Load large resources lazily.
- Cache reusable astronomical calculations.
- Reuse Metal buffers and pipeline states.
- Avoid unnecessary GPS updates.
- Avoid unnecessary camera activity.
- Stop motion tracking when unused.
- Reduce battery consumption.
- Leave runtime performance profiling to the developer.

Do not claim a frame rate or memory target has been achieved
without measurements.

# 17. Testing Requirements

When tests are explicitly requested, write meaningful tests for:

- Coordinate conversion
- Julian Date
- Sidereal Time
- Celestial visibility
- Angular distance
- Coordinate normalization
- Star catalog decoding
- Repository behavior
- ViewModel state transitions
- Navigation behavior
- Permission state handling
- Projection mathematics
- Orientation transformations

Include deterministic test cases for different locations,
dates, hemispheres, and edge conditions.

Use injected clocks and mock services where necessary.

# 18. Coding Standards

- Follow Swift API Design Guidelines.
- Use descriptive names.
- Prefer small, focused types.
- Avoid force unwrapping.
- Avoid force casting.
- Avoid unnecessary dependencies.
- Avoid duplicated logic.
- Avoid hardcoded user-facing strings.
- Use String Catalogs for localization.
- Support English and Vietnamese.
- Handle errors explicitly.
- Document complex mathematics.
- Avoid unnecessary comments.
- Preserve existing working functionality.
- Resolve the root cause of compiler errors.
- Do not disable strict concurrency checking to hide errors.

# 19. Development Workflow

Before implementing any task:

1. Read AGENTS.md and inspect only relevant project files.
2. Identify affected files and existing implementations.
3. Implement the requested functionality directly.
4. Ensure new files belong to the correct Xcode targets.
5. Inspect the final changes for syntax, type, concurrency, and integration errors.
6. Fix identified implementation errors.

Do not stop after providing example code when the repository
is available for direct modification.

Do not rewrite unrelated working code.

Do not create duplicate services, repositories, or models.

Do not leave the active feature as pseudocode or placeholder
implementation.

# 20. Completion Report

Follow the Response Format in the Persistent Development Rules.

# Product Delivery Rules

Every future development phase should deliver meaningful,
user-facing functionality that can be experienced directly
inside the application.

Prefer vertical feature implementation across the complete
application stack.

A feature includes its necessary:

- Domain models
- Data sources
- Repository integration
- Business logic
- ViewModel
- User interface
- Navigation
- User interaction
- Error handling
- Localization
- Tests when explicitly requested

Infrastructure implementation alone does not constitute
a completed user-facing feature.

Do not leave implemented services disconnected from the UI.

Do not create disabled buttons for unimplemented features
unless explicitly requested.

Do not display development placeholders in production screens.

Do not replace working functionality with decorative previews.

Preserve existing working functionality across phases.

When a working prototype exists, evaluate and integrate its
useful functionality before considering a rewrite.

Always distinguish between:

- Implemented
- Compiled
- Runtime verified
- Physical-device verified

Follow the Persistent Development Rules for final responses.
