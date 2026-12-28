import SwiftUI
import AstronomyEngine
import UIKit

struct StarDetailView: View {
    let star: Star
    let model: SkyMapViewModel
    let onCenter: () -> Void
    let onClose: () -> Void
    var body: some View {
        NavigationStack {
            Form {
                if let result = model.observation(for: star) {
                    Section("Current position") {
                        LabeledContent("Altitude", value: result.altitudeDegrees.formatted(.number.precision(.fractionLength(2))) + "°")
                        if model.display.refraction == true, let apparent = AtmosphericRefraction.apparentAltitude(geometric: result.altitudeDegrees) { LabeledContent("Apparent altitude", value: apparent.formatted(.number.precision(.fractionLength(2))) + "°") }
                        LabeledContent("Azimuth", value: result.azimuthDegrees.map { $0.formatted(.number.precision(.fractionLength(2))) + "°" } ?? String(localized: "Unavailable"))
                        Text(result.isAboveHorizon ? LocalizedStringKey("Above horizon") : LocalizedStringKey("Below horizon"))
                        Text("Geometric position; visibility also depends on daylight and weather.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Catalog data · J2000") {
                    LabeledContent("Identifier", value: star.id)
                    LabeledContent("Constellation", value: star.constellation.isEmpty ? String(localized: "Unavailable") : star.constellation)
                    LabeledContent("Apparent magnitude", value: star.magnitude.formatted(.number.precision(.fractionLength(2))))
                    LabeledContent("Spectral type", value: star.spectralType ?? String(localized: "Unavailable"))
                    LabeledContent("Right ascension", value: (star.raDegrees / 15).formatted(.number.precision(.fractionLength(4))) + " h")
                    LabeledContent("Declination", value: star.decDegrees.formatted(.number.precision(.fractionLength(3))) + "°")
                    LabeledContent("Distance (pc)", value: star.distanceParsecs?.formatted(.number.precision(.fractionLength(2))) ?? String(localized: "Unavailable"))
                    LabeledContent("Distance (ly)", value: star.distanceParsecs.map { ($0 * 3.26156).formatted(.number.precision(.fractionLength(2))) } ?? String(localized: "Unavailable"))
                    if let hip = star.hip { LabeledContent("HIP", value: String(hip)) }
                    if let hr = star.hr { LabeledContent("HR", value: String(hr)) }
                    if let hd = star.hd { LabeledContent("HD", value: String(hd)) }
                    if let bayer = star.bayer { LabeledContent("Bayer", value: bayer) }
                    if let flamsteed = star.flamsteed { LabeledContent("Flamsteed", value: flamsteed) }
                    if let magnitude = star.absoluteMagnitude, star.hyg == nil || star.distanceParsecs != nil { LabeledContent("Absolute magnitude", value: magnitude.formatted()) }
                }
                ObservationTargetActions(model: model, target: .init(star: star))
                Button("Copy coordinates") { UIPasteboard.general.string = "J2000 RA \(star.raDegrees / 15)h, Dec \(star.decDegrees)°" }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: onCenter) {
                    Label("Center in Sky", systemImage: "location.viewfinder")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
            }
            .navigationTitle(star.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close", action: onClose) } }
        }
    }
}
