import Foundation

struct AppConfiguration: Equatable, Sendable {
    enum Environment: Equatable, Sendable {
        case live
        case preview
        case test
    }

    let environment: Environment
    let version: String
    let defaultPreferences: AppPreferences
    let clockRefreshInterval: Duration

    static func live(bundle: Bundle = .main) -> Self {
        Self(
            environment: .live,
            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0",
            defaultPreferences: .initial,
            clockRefreshInterval: .seconds(10)
        )
    }

    static let preview = Self(
        environment: .preview,
        version: "1.0",
        defaultPreferences: .initial,
        clockRefreshInterval: .seconds(60)
    )

    static let test = Self(
        environment: .test,
        version: "1.0",
        defaultPreferences: .initial,
        clockRefreshInterval: .seconds(60)
    )
}
