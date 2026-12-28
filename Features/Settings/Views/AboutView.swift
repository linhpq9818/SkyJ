import SwiftUI

struct AboutView: View {
    let version: String
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: AppSpacing.large) {
                    Image(systemName: "sparkle")
                        .font(AppTypography.largeIcon)
                        .foregroundStyle(AppColors.accentBlue)
                        .accessibilityHidden(true)
                    Text("SkyExplorer")
                        .font(AppTypography.title)
                        .foregroundStyle(AppColors.primaryText)
                    Text("Version \(version)")
                        .font(AppTypography.caption)
                        .foregroundStyle(AppColors.secondaryText)
                    Text("Explore the night sky with an offline catalog of real stars.")
                        .font(AppTypography.body)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(AppColors.secondaryText)
                }
                .padding(AppSpacing.extraLarge)
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity)
            }
            .background(AppColors.background.ignoresSafeArea())
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onClose)
                        .accessibilityIdentifier("aboutDoneButton")
                }
            }
        }
        .tint(AppColors.accentBlue)
    }
}
