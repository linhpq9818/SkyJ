import SwiftUI

enum AppColors {
    static let background = Color(red: 1.0 / 255, green: 3.0 / 255, blue: 10.0 / 255)
    static let secondaryBackground = Color(red: 6.0 / 255, green: 13.0 / 255, blue: 29.0 / 255)
    static let primaryText = Color(red: 241.0/255, green: 245.0/255, blue: 1)
    static let secondaryText = Color(red: 155.0 / 255, green: 170.0 / 255, blue: 196.0 / 255)
    static let accentBlue = Color(red: 131.0 / 255, green: 197.0 / 255, blue: 255.0 / 255)
    static let accentPurple = Color(red: 167.0 / 255, green: 139.0 / 255, blue: 250.0 / 255)

    static let glassBorder = primaryText.opacity(0.16)
    static let glassShadow = Color.black.opacity(0.24)
}
