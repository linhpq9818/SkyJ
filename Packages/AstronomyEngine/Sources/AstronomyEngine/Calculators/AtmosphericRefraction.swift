import Foundation

public enum AtmosphericRefraction {
    /// Sæmundsson's standard-atmosphere approximation (Meeus, Astronomical Algorithms).
    /// Geometric altitude in degrees. Valid near/above the horizon down to -1°.
    /// Pressure and temperature are assumed, so weather-dependent accuracy is unavailable.
    public static func apparentAltitude(geometric degrees: Double, pressureHPa: Double = 1010, temperatureC: Double = 10) -> Double? {
        guard degrees.isFinite, (-1...90).contains(degrees), pressureHPa.isFinite, pressureHPa > 0,
              temperatureC.isFinite, temperatureC > -273 else { return nil }
        if degrees >= 89.9 { return degrees }
        let angle = (degrees + 10.3/(degrees+5.11))*Double.pi/180
        let correction = max(0,1.02/tan(angle))/60 * pressureHPa/1010 * 283/(273+temperatureC)
        return min(90,degrees+correction)
    }
}
