import SwiftUI
import StoreKit

struct SubscriptionView: View {
    let model: SubscriptionModel
    @State private var manage = false
    var body: some View {
        List {
            if !model.configured { Text("Store products are not configured. All features are available.") }
            if model.loading { ProgressView() }
            ForEach(model.products, id: \.id) { product in
                VStack(alignment: .leading) {
                    Text(product.displayName).font(.headline)
                    Text(product.description).font(.caption)
                    if let period = product.subscription?.subscriptionPeriod {
                        Text(periodDescription(period)).font(.caption).foregroundStyle(.secondary)
                    } else if product.type == .nonConsumable { Text("One-time purchase").font(.caption) }
                    if model.entitlements.contains(product.id) { Text("Active entitlement").foregroundStyle(.green) }
                    else { Button(product.displayPrice) { Task { await model.purchase(product) } }.disabled(model.loading) }
                }
            }
            if model.configured && model.products.isEmpty && !model.loading { Text("Store products unavailable") }
            Button("Restore purchases") { Task { await model.restore() } }.disabled(!model.configured || model.loading)
            Button("Manage subscriptions") { manage = true }
            if let message = model.message { Text(message) }
        }.navigationTitle("Subscription")
            .manageSubscriptionsSheet(isPresented: $manage)
            .task { await model.load() }
    }
    private func periodDescription(_ period: Product.SubscriptionPeriod) -> String {
        switch period.unit {
        case .day: String(localized: "Every \(period.value) day(s)")
        case .week: String(localized: "Every \(period.value) week(s)")
        case .month: String(localized: "Every \(period.value) month(s)")
        case .year: String(localized: "Every \(period.value) year(s)")
        @unknown default: String(localized: "Recurring subscription")
        }
    }
}
