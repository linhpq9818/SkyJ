#ifndef SKY_CSGP4_H
#define SKY_CSGP4_H
#ifdef __cplusplus
extern "C" {
#endif
// OMM input: epoch JD UTC, angles degrees, mean motion rev/day and derivatives
// as represented in GP data. Output is TEME position in kilometers.
int sky_sgp4(const char *catalog, double epochJD, double bstar, double ndot,
             double nddot, double eccentricity, double argPerigee, double inclination,
             double meanAnomaly, double meanMotion, double raan, double minutes,
             double *x, double *y, double *z);
#ifdef __cplusplus
}
#endif
#endif
