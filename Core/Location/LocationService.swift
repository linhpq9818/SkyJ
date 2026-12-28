import Foundation
import CoreLocation
import AstronomyEngine

struct DeviceLocationFix: Equatable, Sendable {
    let coordinate: ObserverLocation
    let altitudeMeters: Double?
    let horizontalAccuracy: Double
    let timestamp: Date
    let reducedAccuracy: Bool
}

enum LocationStatus: Equatable, Sendable {
    case manual, requesting, current, reduced, denied, restricted, unavailable, failed
}

enum LocationEvent: Sendable {
    case status(LocationStatus)
    case fix(DeviceLocationFix)
    case name(String, Date)
    case timeZone(String, Date)
}

@MainActor
protocol LocationServiceProtocol: AnyObject {
    var onEvent: ((LocationEvent) -> Void)? { get set }
    var canUseTrueNorth: Bool { get }
    var magneticDeclination: Double? { get }
    func requestLocation()
    func stopLocation()
    func startHeading()
    func stopHeading()
}

@MainActor
final class LocationService: NSObject, LocationServiceProtocol, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var requestTask: Task<Void, Never>?
    private var geocodeID: UUID?
    private var pending = false
    private var requestingFix = false
    private var requestedHeading = false
    private var heading: CLHeading?
    var onEvent: ((LocationEvent) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.headingFilter = 1
    }

    private var authorized: Bool {
        manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways
    }

    var canUseTrueNorth: Bool {
        authorized && manager.location.map { Self.valid($0, maximumAge: 600) } == true
    }

    var magneticDeclination: Double? {
        guard let heading, heading.headingAccuracy >= 0, heading.headingAccuracy <= 20,
              (0..<360).contains(heading.trueHeading), (0..<360).contains(heading.magneticHeading),
              abs(heading.timestamp.timeIntervalSinceNow) <= 5 else { return nil }
        let raw = heading.trueHeading - heading.magneticHeading
        return raw > 180 ? raw - 360 : (raw < -180 ? raw + 360 : raw)
    }

    func requestLocation() {
        guard !pending else { return }
        pending = true
        onEvent?(.status(.requesting))
        requestTask = Task { [weak self] in
            let enabled = await Task.detached { CLLocationManager.locationServicesEnabled() }.value
            guard !Task.isCancelled, let self, self.pending else { return }
            guard enabled else { self.finish(.unavailable); return }
            self.continueRequest()
        }
    }

    private func continueRequest() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            guard !requestingFix else { return }
            requestingFix = true
            manager.desiredAccuracy = manager.accuracyAuthorization == .reducedAccuracy ? kCLLocationAccuracyKilometer : kCLLocationAccuracyHundredMeters
            manager.requestLocation()
            requestTask?.cancel()
            requestTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(25)) } catch { return }
                guard let self, self.pending else { return }
                self.finish(.failed)
            }
        case .denied: finish(.denied)
        case .restricted: finish(.restricted)
        @unknown default: finish(.unavailable)
        }
    }

    func stopLocation() {
        pending = false
        requestingFix = false
        requestTask?.cancel()
        requestTask = nil
        manager.stopUpdatingLocation()
        geocodeID = nil
        geocoder.cancelGeocode()
    }

    func startHeading() {
        requestedHeading = true
        if authorized, CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
    }

    func stopHeading() {
        requestedHeading = false
        manager.stopUpdatingHeading()
        heading = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if pending { continueRequest() }
        if requestedHeading && authorized && CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
        if !authorized { manager.stopUpdatingHeading(); heading = nil }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard pending else { return }
        guard let location = locations.reversed().first(where: { Self.valid($0, maximumAge: 120) }),
              let coordinate = ObserverLocation(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude) else {
            finish(.failed); return
        }
        let reduced = manager.accuracyAuthorization == .reducedAccuracy
        let altitude = location.verticalAccuracy.isFinite && location.verticalAccuracy >= 0 && location.altitude.isFinite ? location.altitude : nil
        let fix = DeviceLocationFix(coordinate: coordinate, altitudeMeters: altitude, horizontalAccuracy: location.horizontalAccuracy,
                                    timestamp: location.timestamp, reducedAccuracy: reduced)
        pending = false
        requestingFix = false
        requestTask?.cancel()
        requestTask = nil
        manager.stopUpdatingLocation()
        onEvent?(.fix(fix))
        geocoder.cancelGeocode()
        let id = UUID()
        geocodeID = id
        geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            let placemark = placemarks?.first
            let name = placemark?.locality ?? placemark?.administrativeArea ?? placemark?.country
            let zone = placemark?.timeZone?.identifier
            Task { @MainActor [weak self] in
                guard let self, self.geocodeID == id else { return }
                if let name { self.onEvent?(.name(name, fix.timestamp)) }
                if let zone { self.onEvent?(.timeZone(zone, fix.timestamp)) }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        guard pending else { return }
        if (error as? CLError)?.code == .denied { finish(.denied) }
        else { finish(.failed) }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) { heading = newHeading }
    func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool { false }

    private func finish(_ status: LocationStatus) {
        stopLocation()
        onEvent?(.status(status))
    }

    private static func valid(_ location: CLLocation, maximumAge: TimeInterval) -> Bool {
        location.sourceInformation?.isSimulatedBySoftware != true &&
        CLLocationCoordinate2DIsValid(location.coordinate) && location.horizontalAccuracy.isFinite && location.horizontalAccuracy >= 0 &&
        abs(location.timestamp.timeIntervalSinceNow) <= maximumAge
    }
}
