#!/usr/bin/env python3
"""Regenerate the test-only geometric fixture using ERFA, derived from IAU SOFA.

Provide a compiled ERFA shared library exporting eraGmst82, eraPmat76 and
eraHd2ae, or install pyerfa in a development Python environment.
No Python or ERFA dependency is needed by the iOS application or XCTest.
"""
import argparse
import ctypes
import datetime as dt
import json
import math
from pathlib import Path

# Individual J2000 stellar coordinate measurements from the archived prototype,
# checked against its attributed Cosmobrain / ESA Hipparcos reference table.
STARS = [
    ("Sirius", 32349, (6, 45, 8.9), (-16, 42, 58)),
    ("Polaris", 11767, (2, 31, 48.7), (89, 15, 51)),
    ("Vega", 91262, (18, 36, 56.3), (38, 47, 1)),
    ("Betelgeuse", 27989, (5, 55, 10.3), (7, 24, 25)),
    ("Rigel", 24436, (5, 14, 32.3), (-8, 12, 6)),
    ("Antares", 80763, (16, 29, 24.4), (-26, 25, 55)),
    ("Canopus", 30438, (6, 23, 57.1), (-52, 41, 45)),
]

OBSERVERS = [
    ("Hanoi", 21.0285, 105.8542),
    ("Ho Chi Minh City", 10.8231, 106.6297),
    ("Greenwich", 51.4779, 0.0),
    ("Sydney", -33.8688, 151.2093),
    ("Equator", 0.0, -78.0),
]

DATES = [
    "1900-01-01T00:00:00Z",
    "1950-06-21T18:30:00Z",
    "1987-04-10T19:21:00Z",
    "2000-01-01T12:00:00Z",
    "2026-12-22T15:15:00Z",
    "2050-02-28T00:00:00Z",
    "2100-12-31T23:30:00Z",
]

def sexagesimal(parts):
    unit, minute, second = parts
    return math.copysign(abs(unit) + minute / 60 + second / 3600, unit)

class Reference:
    def __init__(self, library):
        if library is None:
            import erfa
            self.gmst = erfa.gmst82
            self.precession = erfa.pmat76
            self.horizontal = erfa.hd2ae
            self.implementation = f"PyERFA {erfa.__version__}"
        else:
            lib = ctypes.CDLL(str(library))
            double = ctypes.c_double
            matrix_type = (double * 3) * 3
            lib.eraGmst82.argtypes = [double, double]
            lib.eraGmst82.restype = double
            lib.eraPmat76.argtypes = [double, double, ctypes.POINTER(double * 3)]
            lib.eraPmat76.restype = None
            lib.eraHd2ae.argtypes = [
                double, double, double, ctypes.POINTER(double), ctypes.POINTER(double)
            ]
            lib.eraHd2ae.restype = None

            def precession(jd1, jd2):
                matrix = matrix_type()
                lib.eraPmat76(jd1, jd2, matrix)
                return [[matrix[i][j] for j in range(3)] for i in range(3)]

            def horizontal(hour_angle, dec, latitude):
                az, alt = double(), double()
                lib.eraHd2ae(hour_angle, dec, latitude, ctypes.byref(az), ctypes.byref(alt))
                return az.value, alt.value

            self.gmst = lib.eraGmst82
            self.precession = precession
            self.horizontal = horizontal
            self.implementation = "ERFA C library"

    def verify_published_examples(self):
        # ERFA regression values from t_erfa_c.c, independently published upstream.
        assert abs(self.gmst(2400000.5, 53736.0) - 1.754174981860675096) < 1e-12
        matrix = self.precession(2400000.5, 50123.9999)
        expected = [
            [0.9999995504328350733, 0.0008696632209480961, 0.0003779153474959888],
            [-0.0008696632209485112, 0.9999996218428560614, -0.00000016432847761118864],
            [-0.0003779153474950335, -0.00000016433067461473669, 0.9999999285899790119],
        ]
        assert all(abs(matrix[i][j] - expected[i][j]) < 1e-12 for i in range(3) for j in range(3))
        az, alt = self.horizontal(1.1, 1.2, 0.3)
        assert abs(az - 5.916889243730066194) < 1e-12
        assert abs(alt - 0.4472186304990486228) < 1e-12

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--erfa-library", type=Path)
    parser.add_argument("--provenance", help="Describe the reference library build used.")
    parser.add_argument("--output", type=Path, default=Path(__file__).resolve().parents[1]
                        / "Packages/AstronomyEngine/Tests/AstronomyEngineTests/Fixtures/stellar-reference.json")
    args = parser.parse_args()
    reference = Reference(args.erfa_library)
    reference.verify_published_examples()

    stars = [
        {"name": name, "hip": hip, "rightAscensionHours": sexagesimal(ra),
         "declinationDegrees": sexagesimal(dec)}
        for name, hip, ra, dec in STARS
    ]
    observers = [
        {"name": name, "latitudeDegrees": lat, "longitudeDegrees": lon}
        for name, lat, lon in OBSERVERS
    ]
    dates = []
    cases = []
    for date_index, utc in enumerate(DATES):
        instant = dt.datetime.fromisoformat(utc.replace("Z", "+00:00"))
        seconds = instant.timestamp()
        jd = seconds / 86400 + 2440587.5
        # For a compatible mean-FK5 geometric comparison, both implementations use
        # the same UTC-based JD approximation for UT1 and TT.
        gmst = reference.gmst(2451545.0, jd - 2451545.0)
        matrix = reference.precession(2451545.0, jd - 2451545.0)
        dates.append({
            "utc": utc,
            "unixSeconds": seconds,
            "julianDate": jd,
            "gmstDegrees": math.degrees(gmst),
            "precessionRows": [[float(matrix[i][j]) for j in range(3)] for i in range(3)],
        })
        for observer_index, observer in enumerate(observers):
            lst = (gmst + math.radians(observer["longitudeDegrees"])) % math.tau
            for star_index, star in enumerate(stars):
                ra = math.radians(star["rightAscensionHours"] * 15)
                dec = math.radians(star["declinationDegrees"])
                position = [math.cos(dec) * math.cos(ra), math.cos(dec) * math.sin(ra), math.sin(dec)]
                of_date = [sum(matrix[i][j] * position[j] for j in range(3)) for i in range(3)]
                mean_ra = math.atan2(of_date[1], of_date[0]) % math.tau
                mean_dec = math.atan2(of_date[2], math.hypot(of_date[0], of_date[1]))
                ha = (lst - mean_ra + math.pi) % math.tau - math.pi
                az, alt = reference.horizontal(ha, mean_dec, math.radians(observer["latitudeDegrees"]))
                cases.append({
                    "dateIndex": date_index,
                    "observerIndex": observer_index,
                    "starIndex": star_index,
                    "altitudeDegrees": math.degrees(alt),
                    "azimuthDegrees": math.degrees(az),
                    "hourAngleDegrees": math.degrees(ha),
                    "direction": [math.cos(alt) * math.sin(az), math.cos(alt) * math.cos(az), math.sin(alt)],
                })
    fixture = {
        "referenceImplementation": args.provenance or reference.implementation,
        "referenceFunctions": ["eraGmst82", "eraPmat76", "eraHd2ae"],
        "inputFrame": "Mean FK5 J2000.0, fixed catalog directions",
        "timeScales": "UTC-based JD used as UT1 and TT approximation in both implementations",
        "catalogSource": "https://rwoconne.github.io/rwoclass/astr1230/table-of-brightest-stars-Cosmobrain.html",
        "stars": stars,
        "observers": observers,
        "dates": dates,
        "cases": cases,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(fixture, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    print(f"Published ERFA regression examples passed; wrote {len(cases)} reference cases to {args.output}")

if __name__ == "__main__":
    main()
