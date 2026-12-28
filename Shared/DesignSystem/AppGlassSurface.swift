import SwiftUI

private struct AppGlassSurface: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                shape
                    .fill(.ultraThinMaterial)
                    .overlay { shape.fill(AppColors.secondaryBackground.opacity(0.50)) }
            }
            .overlay { shape.strokeBorder(AppColors.glassBorder, lineWidth: 1) }
            .shadow(color: AppColors.glassShadow, radius: 12, y: 5)
    }
}

extension View {
    func appGlassSurface(cornerRadius: CGFloat = AppCornerRadius.control) -> some View {
        modifier(AppGlassSurface(cornerRadius: cornerRadius))
    }
}
