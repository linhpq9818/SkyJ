import SwiftUI

struct AppGlassButton: View {
    enum Layout {
        case horizontal
        case vertical
    }

    let title: LocalizedStringKey
    let symbol: String
    var layout: Layout = .horizontal
    let action: () -> Void

    var body: some View {
        Button {
            action()
        } label: {
            Group {
                switch layout {
                case .horizontal:
                    HStack(spacing: AppSpacing.small) {
                        Image(systemName: symbol).font(AppTypography.icon)
                        Text(title).font(AppTypography.control)
                    }
                    .padding(.horizontal, AppSpacing.regular)
                    .frame(minHeight: AppSpacing.minimumTouchTarget)
                case .vertical:
                    VStack(spacing: AppSpacing.small) {
                        Image(systemName: symbol).font(AppTypography.icon)
                        Text(title)
                            .font(AppTypography.caption)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, AppSpacing.tiny)
                    .frame(maxWidth: .infinity, minHeight: 68)
                }
            }
            .foregroundStyle(AppColors.primaryText)
            .contentShape(Rectangle())
            .appGlassSurface()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
    }
}
