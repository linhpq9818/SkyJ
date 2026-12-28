import Foundation

public struct ObserverLocation: Equatable, Sendable, Codable {
    public enum ValidationError: Error, Equatable, Sendable {
        case nonFiniteCoordinate
        case latitudeOutOfRange
    }

    public let latitude: Double
    public let longitude: Double

    /// Existing manual-location entry accepts coordinates within geographic input ranges.
    public init?(latitude: Double, longitude: Double) {
        guard (-180...180).contains(longitude),
              let location = try? Self(latitudeDegrees: latitude, longitudeDegrees: longitude) else {
            return nil
        }
        self = location
    }

    /// East-positive longitude is wrapped into [-180, 180). Latitude is validated.
    public init(latitudeDegrees: Double, longitudeDegrees: Double) throws(ValidationError) {
        guard latitudeDegrees.isFinite, longitudeDegrees.isFinite else {
            throw .nonFiniteCoordinate
        }
        guard (-90...90).contains(latitudeDegrees) else { throw .latitudeOutOfRange }

        latitude = latitudeDegrees
        let remainder = longitudeDegrees.truncatingRemainder(dividingBy: 360)
        if remainder >= 180 {
            longitude = remainder - 360
        } else if remainder < -180 {
            longitude = remainder + 360
        } else {
            longitude = remainder == 0 ? 0 : remainder
        }
    }

    public var latitudeDegrees: Double { latitude }
    public var longitudeDegrees: Double { longitude }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let latitude = try container.decode(Double.self, forKey: .latitude)
        let longitude = try container.decode(Double.self, forKey: .longitude)
        guard let location = Self(latitude: latitude, longitude: longitude) else {
            throw DecodingError.dataCorruptedError(
                forKey: .latitude, in: container, debugDescription: "Invalid observer coordinates"
            )
        }
        self = location
    }

    public static let greenwich = Self(validLatitude: 51.4779, longitude: 0)

    private init(validLatitude: Double, longitude: Double) {
        latitude = validLatitude
        self.longitude = longitude
    }
}
