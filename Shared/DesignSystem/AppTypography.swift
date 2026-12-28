import SwiftUI

enum AppTypography {
    static let brand = Font.system(.title2, design: .rounded, weight: .semibold)
    static let title = Font.system(.title, design: .rounded, weight: .semibold)
    static let heading = Font.system(.headline, weight: .semibold)
    static let body = Font.body
    static let caption = Font.system(.caption, weight: .medium)
    static let control = Font.system(.subheadline, weight: .medium)
    static let icon = Font.system(size: 21, weight: .regular)
    static let largeIcon = Font.system(size: 48, weight: .ultraLight)
}
