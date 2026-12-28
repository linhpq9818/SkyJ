#include "CSGP4.h"
#include "SGP4.h"
#include <cmath>
#include <cstring>

int sky_sgp4(const char *catalog, double epochJD, double bstar, double ndot,
             double nddot, double eccentricity, double argPerigee, double inclination,
             double meanAnomaly, double meanMotion, double raan, double minutes,
             double *x, double *y, double *z) {
    const double radians = 3.14159265358979323846 / 180.0;
    const double xpdotp = 1440.0 / (2.0 * 3.14159265358979323846);
    elsetrec record{};
    // The reference record has a six-byte legacy catalog field. It is not used in propagation.
    char satnum[6]{};
    std::strncpy(satnum, catalog, sizeof(satnum)-1);
    if (!SGP4Funcs::sgp4init(wgs72, 'i', satnum, epochJD - 2433281.5,
        bstar, ndot/(xpdotp*1440.0), nddot/(xpdotp*1440.0*1440.0),
        eccentricity, argPerigee*radians, inclination*radians,
        meanAnomaly*radians, meanMotion/xpdotp, raan*radians, record)) return 1;
    double r[3]{}, v[3]{};
    if (!SGP4Funcs::sgp4(record, minutes, r, v) || record.error) return record.error ? record.error : 1;
    *x = r[0]; *y = r[1]; *z = r[2];
    return 0;
}
