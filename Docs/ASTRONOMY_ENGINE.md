# Astronomy mathematics engine

## Architecture

Phase 2 adds the independent Swift 6 `AstronomyEngine` module in `Core/Astronomy`. It depends on Foundation, SIMD and the local `SkyDomain` module, whose shared observer value remains in `Domain/Entities/ObserverLocation.swift`. The engine uses immutable Sendable values and stateless mathematical functions with Double precision. The Xcode framework targets and the local Swift package compile the same source files.

The application composition root registers an `AstronomyEngineProtocol` dependency. Live, preview and test configurations share the pure implementation and the test configuration accepts a substitute for dependency-injection tests. Phase 1 views continue to use their existing sky map state and decorative Canvas background.

### Public API

| API | Responsibility |
|---|---|
| `ObserverLocation` | Validated geographic latitude and normalized longitude |
| `Angle`, `AngleNormalization` | Explicit degree/radian/hour conversions, wrapping, signed differences and safe inverse trigonometry |
| `JulianDateCalculator` | Absolute Date conversion, modified Julian date, time from J2000 |
| `SiderealTimeCalculator`, `HourAngleCalculator` | GMST, LMST and signed local hour angle |
| `EquatorialCoordinate`, `EquatorialFrame` | Validated mean FK5 coordinates with explicit reference epoch |
| `HorizontalCoordinate` | Geometric altitude and optional true-north azimuth |
| `CelestialVector`, `CoordinateConverter` | Validated direction normalization, equatorial and ENU Cartesian representations |
| `AngularDistanceCalculator` | Angular separation in degrees and radians |
| `PrecessionCalculator` | IAU 1976 rotations between supported reference equinoxes |
| `ObservationContext` | Cached observer-time values and rotation matrices |
| `AstronomyEngine`, `ObservationResult` | Scalar and bulk observation, inverse coordinate transformation |

## Coordinate and time conventions

- Geographic latitude is north-positive in decimal degrees, in [-90, +90]. Longitude is east-positive and canonical in [-180, 180). The throwing observer initializer accepts multiple longitude rotations. The existing Phase 1 failable initializer retains its manual-entry range of [-180, +180], with +180 represented by the equivalent -180 meridian. Existing Codable field names are retained for saved locations.
- Equatorial right ascension is in hours in [0, 24), with a degree accessor. Declination is in [-90, +90] degrees. Equatorial axes point toward RA 0h, RA 6h and the north celestial pole, respectively. The reference frame is explicit, either mean FK5 J2000.0 or mean FK5 equator and equinox at a supplied reference Julian date. At the exact celestial poles right ascension is conventionally zero, `isRightAscensionDefined` is false, and the observation's hour angle is nil whenever the mean direction of date is at a pole.
- Horizontal altitude is in [-90, +90] degrees. Azimuth is clockwise from **true north**, in [0, 360), with E = 90, S = 180 and W = 270. At the zenith and nadir azimuth is undefined, represented by nil. A planar unit-vector component length at or below 1e-14 is treated as a numerical pole. At the geometric horizon the visibility result is true, and vector-derived vertical roundoff at or below 1e-14 is treated as zero altitude.
- The local basis is right-handed East-North-Up (ENU). X is east, Y is north and Z is up. Geographic pole orientations use the supplied longitude to define the local east and north axes.
- Foundation Date expresses an absolute instant. Julian Date is computed from its Unix UTC-like time, with JD(2000-01-01 12:00:00 UTC) = 2451545.0 and JD(1970-01-01 00:00:00 UTC) = 2440587.5. MJD = JD − 2400000.5. Timezone and the device's calendar are independent of these computations.
- Formal J2000.0 occurs at JD 2451545.0 **TT**, while the code uses a UTC-based JD as its approximation for UT1 in sidereal time and TT in precession. The proleptic civil time convention applies to historical dates. Modern UTC is maintained within approximately 0.9 seconds of UT1, equivalent to about 0.0038 degrees of sidereal rotation. This bound cannot be assumed for arbitrary historical or future dates. TT−UTC and international Earth-orientation data are omitted. [USNO sidereal time](https://aa.usno.navy.mil/faq/GAST), [ESA time references](https://gssc.esa.int/navipedia/index.php?title=Time_References).
- The observation and precession APIs support the interval from 1900-01-01 inclusive through 2100-12-31 inclusive, ending at 2101-01-01 exclusive (JD range [2415020.5, 2488434.5)). The Julian Date utility also supports finite dates outside this observation interval.

Non-finite inputs, invalid astronomical coordinate ranges, incompatible reference frames for angular separation, zero-length vectors and unsupported observation dates produce explicit errors. Inverse trigonometric utilities allow only floating-point-scale overshoot beyond [-1, 1]. Input altitude and declination are validated.

### Local vector convention

| Direction | ENU vector |
|---|---|
| North | (0, 1, 0) |
| East | (1, 0, 0) |
| South | (0, -1, 0) |
| West | (-1, 0, 0) |
| Zenith | (0, 0, 1) |
| Nadir | (0, 0, -1) |

For horizontal angles \(h\) (altitude) and \(A\) (azimuth) in radians, the direction is

```text
x = cos(h) sin(A)
y = cos(h) cos(A)
z = sin(h)
```

For a future right-handed Metal world with axes east, up, south, use `SIMD3(enu.x, enu.z, -enu.y)`. This is a proper rotation with determinant +1. The rendering layer can own that conversion and any camera/view projection.

## Transformation flow and algorithms

1. Convert the Date to UTC-based JD and compute days and Julian centuries since J2000.
2. Compute Greenwich mean sidereal time using the IAU 1982 expression as given in Meeus, *Astronomical Algorithms*, chapter 12. The archived implementation's polynomial is retained, with the integer and fractional daily rotation separated for numerical precision. Add east-positive longitude and normalize to obtain local mean sidereal time.
3. Convert the input RA and declination to a unit vector in its equatorial frame. Apply the IAU 1976 precession transformation to the mean equator and equinox of observation date. For coordinate values already in the mean frame of observation, the transformation is identity. For a different supported reference epoch, compose rotations through J2000.
4. Multiply by the mean-equatorial-to-ENU rotation cached in the observation context. Convert the direction using altitude atan2(z, hypot(x, y)) and azimuth atan2(x, y), with explicit singularity handling.
5. Compute signed hour angle from the mean local sidereal time and the precessed RA. Its interval is [-12, 12) hours, positive westward.

Let \(s=\sin(\theta)\), \(c=\cos(\theta)\), where \(\theta\) is LMST, and \(\phi\) is observer latitude. For column vectors the mean-equatorial-to-ENU matrix is

```text
[ -sin(theta)              cos(theta)              0        ]
[ -sin(phi) cos(theta)    -sin(phi) sin(theta)     cos(phi)  ]
[  cos(phi) cos(theta)     cos(phi) sin(theta)     sin(phi)  ]
```

The inverse uses the transpose of this rotation and the transpose of the precession rotation into the requested output reference frame. Tests compare unit directions at singular coordinates.

Angular separation uses atan2(|a × b|, a · b), with robust vector normalization, which preserves precision for tiny separations and nearly antipodal directions. Equatorial separation requires a shared reference equinox. The engine allows an explicit precession conversion before comparing different epochs.

### Precession model

The archived IAU 1976 Lieske precession coefficients and active column-vector rotation were scientifically compatible and reused. The transformation from J2000 to mean equatorial date is Rz(z) Ry(-theta) Rz(zeta), with the standard J2000-based precession angles. For rotations between two reference equinoxes, the destination J2000 rotation is multiplied by the inverse (transpose) of the source J2000 rotation.

The IAU 1976 and IAU 1982 mean-sidereal-time models use compatible FK5 mean equinoxes. The ERFA/SOFA precession routine documentation estimates precession-model accuracy better than 0.1 arcsecond in 1960–2040 and better than 1 arcsecond in 1640–2360. The supported interval here is narrower. [ERFA pmat76 and validity discussion](https://raw.githubusercontent.com/liberfa/erfa/v2.0.1/src/pmat76.c), [ERFA IAU 1982 GMST](https://raw.githubusercontent.com/liberfa/erfa/v2.0.1/src/gmst82.c), [JPL Horizons manual](https://ssd.jpl.nasa.gov/horizons/manual.html).

### Precision limitations

The calculation transforms fixed, mean catalog directions. Proper motion can significantly change the physical position of a star over the supported century-scale interval. Nutation, stellar aberration, parallax, polar motion, frame bias between ICRS and FK5, atmospheric refraction, local terrain and observer-height corrections require future modeling. Visibility expresses the geometric astronomical horizon. The reference test agreement below quantifies numerical consistency under matching geometric assumptions. Apparent sky-position accuracy depends on the omitted corrections and source data.

## Cached context and bulk computation

`ObservationContext` stores the observer, absolute Date, JD, Julian centuries, GMST, LMST, latitude trigonometry, J2000 precession, mean-frame local rotation and the combined J2000-to-ENU matrix. The context is computed once per observing instant and location. Bulk observation allocates the output array once, reuses the context and caches one precession matrix per reference equinox for the entire batch. There is no mutable global state or actor hop.

A future renderer can retain catalog-direction buffers in equatorial coordinates, update only `equatorialToLocalTransform` at the astronomy update cadence and convert to Float at the rendering boundary. The rendering system can apply a subsequent camera basis conversion independently.

## Example usage

```swift
import Foundation
import SkyDomain
import AstronomyEngine

let engine = AstronomyEngine()
let observer = try ObserverLocation(
    latitudeDegrees: 21.0285,
    longitudeDegrees: 105.8542
)
let sirius = try EquatorialCoordinate(
    rightAscensionHours: 6.752472222222222,
    declinationDegrees: -16.71611111111111,
    frame: .fk5J2000
)

let context = try engine.makeObservationContext(
    observer: observer,
    date: Date(timeIntervalSince1970: 946_728_000)
)
let result = try engine.observe(coordinate: sirius, context: context)
print(result.altitudeDegrees, result.azimuthDegrees as Any)
print(result.isAboveHorizon, result.direction)
print(result.hourAngleHours as Any)

let recovered = try engine.equatorialCoordinate(
    from: result.horizontal,
    context: context,
    frame: .fk5J2000
)

let equatorialDirection = CoordinateConverter.equatorialVector(sirius)
let localDirection = context.equatorialToLocalTransform * equatorialDirection
let observations = try engine.observe(coordinates: [sirius], context: context)
```

## Archive audit and reuse

The earlier prototype remains intact in `.skyexplorer-prototype-before-phase1.tar.gz`. The archive was inspected without restoring it.

| Archived implementation | Phase 2 decision |
|---|---|
| `Core/Astronomy/Astronomy.swift` | Reused the Julian Date epoch conversion, documented Meeus GMST polynomial, IAU 1976 precession constants and rotation, and stable atan2 angular separation. Organized these into validated focused calculators. |
| `Domain/Entities/ObserverLocation.swift` | Reused the existing shared observer model, retained the Codable keys and manual validation, and added a normalized throwing initializer. |
| `Domain/Entities/CelestialCoordinates.swift` | Replaced with validated RA-hour and declination models, explicit FK5 reference frames and optional singular azimuth. The prototype represented RA in degrees and left coordinates unvalidated. |
| Prototype local Cartesian rotation | Re-derived for ENU. The prototype used an east/up/south rendering basis and returned zero azimuth at singularities. |
| `SkyExplorerTests/Core/AstronomyTests.swift` | Reused the independent Meeus GMST and SOFA precession reference values, cardinal-direction and hemisphere scenarios. Expanded coverage with inverse, invalid input, singularities, bulk and independent stellar fixtures. The prototype's Washington apparent-position example is superseded by compatible mean/geometric ERFA cases. |
| `SkyCamera.swift`, `ProjectionTests.swift`, `MetalSkyRenderer.swift` | Deferred to rendering phases. These use camera-specific axes, Float precision and GPU resources outside the astronomy module. |
| `Star.swift`, archived catalog and repository | Deferred to the catalog phase. Seven independently attributed stellar coordinate inputs are used solely in scientific test fixtures. |

## Scientific validation

The development environment could not install PyERFA or Astropy through the package network. An independent ERFA C reference subset was therefore compiled in a temporary directory using the upstream permissively licensed sources delivered by web research. The actual `gmst82.c` and `pmat76.c` routines were obtained from ERFA v2.0.1 and `prec76.c`, `hd2ae.c`, `ry.c`, `rz.c` from the repository's master branch, with local elementary support routines for angle normalization, matrix identity and matrix copying. ERFA's published GMST, precession and horizon-coordinate regression examples passed before generating the fixture. ERFA is derived from the IAU SOFA library. [ERFA source and license](https://github.com/liberfa/erfa), [published regression cases](https://github.com/liberfa/erfa/blob/master/src/t_erfa_c.c), [ERFA horizontal converter](https://raw.githubusercontent.com/liberfa/erfa/master/src/hd2ae.c).

The reproducible development-only generator is `Tools/generate_astronomy_reference.py`. It can use a complete shared ERFA library or PyERFA. The reference calculates GMST with `eraGmst82`, precession with `eraPmat76`, and geometric altitude/azimuth with `eraHd2ae`. Independent Python scalar operations apply the reference matrix and express the reference direction in ENU coordinates. Both implementations use the same UTC-based approximation for UT1 and TT and the same fixed mean J2000 input directions.

Seven individual catalog measurements for Sirius, Polaris, Vega, Betelgeuse, Rigel, Antares and Canopus were checked against the archived source attribution and re-expressed in RA hours. They are based on the original Bright Star Catalogue and ESA Hipparcos/Tycho reference measurements. [Cosmobrain bright-star reference table](https://rwoconne.github.io/rwoclass/astr1230/table-of-brightest-stars-Cosmobrain.html), attributed to Eduardo Soares, lists these factual measurements. This seven-record input set and all computed results are test-only resources.

The 245 cases cover five observers (Hanoi, Ho Chi Minh City, Greenwich, Sydney and an equatorial observer at longitude -78 degrees), seven stars and seven dates from 1900-01-01 to 2100-12-31. They are stored in `SkyExplorerTests/Astronomy/Fixtures/stellar-reference.json`. The Xcode test target and SwiftPM test target bundle the fixture; the app target has no production catalog resource.

The observed results from the executed debug and optimized XCTest suites were identical:

| Metric | Maximum measured difference |
|---|---:|
| Direction angular separation | 1.3809668586 × 10⁻⁷ degrees |
| Altitude | 1.3785477293 × 10⁻⁷ degrees |
| Azimuth (wrapped difference) | 7.0902225247 × 10⁻⁷ degrees |
| Hour angle (wrapped difference) | 1.3925298958 × 10⁻⁷ degrees |
| GMST (wrapped difference) | 1.3925294695 × 10⁻⁷ degrees |
| Precession matrix component | 1.1102230246 × 10⁻¹⁶ |

The greatest directional difference occurred for Betelgeuse at the equatorial observer on 1900-01-01 00:00 UTC. All cases passed the 0.00001-degree test tolerance, which is stricter than the requested 0.05-degree target for matching geometric calculations. This validates the numerical transform with matching reference corrections.

To regenerate:

```sh
# Use a development Python environment with PyERFA installed.
python3 Tools/generate_astronomy_reference.py

# Or use a compiled shared ERFA library.
python3 Tools/generate_astronomy_reference.py --erfa-library /path/to/liberfa.dylib
swift test --filter IndependentReferenceTests
```

## Test and performance methodology

The standalone Swift package runs the same app-logic tests as the Xcode project, along with the astronomy tests. The 52 XCTest cases comprise 38 astronomy tests and 14 app foundation tests (13 pre-existing plus one astronomy dependency-injection test). Debug and optimized release suites each passed with zero failures. The generic iOS Xcode app, frameworks and both test targets built successfully with Swift 6 strict concurrency. The simulator service was unavailable, so the UI tests were compiled but runtime execution awaits a simulator or device.

The three performance tests use deterministic synthetic RA/declination coordinates. Input generation and observation context construction occur before measurement. Each test performs the full bulk observation of all items, including mean coordinates, altitude, azimuth, hour angle and ENU direction. Values below are the means and ranges of ten optimized SwiftPM release XCTest wall-clock samples on the macOS 26.6.2 arm64 host with Apple Swift 6.4.2. Debug-symbol generation was disabled for the optimized run because the environment blocked dSYM generation.

| Coordinates | Mean time | Sample range |
|---:|---:|---:|
| 1,000 | 0.219 ms | 0.206–0.261 ms |
| 10,000 | 2.182 ms | 1.909–2.652 ms |
| 100,000 | 10.755 ms | 6.862–23.696 ms |

Input count, output count and finite output are checked during measurement. Host timing includes output allocation and varies with scheduling and the first allocations. These are measured CPU calculations on macOS. Device rendering, memory impact and energy metrics remain future measurements.

## Future expansion

Introduce a verified and licensed offline catalog that maps its epoch, proper motion and classification data into the astronomy model. Then introduce a dedicated Metal renderer, reusable equatorial buffers, and ENU-to-camera rotation. Use tested sidereal and time-dependent transformations when adding device motion, AR and apparent coordinates. More precise stellar and planetary calculations can introduce TT/UT1 separation, Earth-orientation data, frame transformation, nutation, proper motion, aberration, parallax and optional refraction as individually tested corrections.
