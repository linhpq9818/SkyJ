import SwiftUI

struct AppIconButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(AppTypography.icon)
                .foregroundStyle(AppColors.primaryText)
                .frame(width: AppSpacing.minimumTouchTarget, height: AppSpacing.minimumTouchTarget)
                .contentShape(Rectangle())
                .appGlassSurface(cornerRadius: AppCornerRadius.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }
}
