import SwiftUI
import AstronomyEngine

struct ConstellationDetailView: View {
    let item: ResolvedConstellation
    let model: SkyMapViewModel
    let onFind: () -> Void
    let onClose: () -> Void
    @State private var related: [DeepSkyObject] = []

    var body: some View {
        NavigationStack {
            Form {
                Section("Constellation") {
                    LabeledContent("Latin name", value: item.definition.latinName)
                    LabeledContent("English name", value: item.definition.englishName)
                    LabeledContent("Vietnamese name", value: item.definition.vietnameseName)
                    LabeledContent("IAU abbreviation", value: item.definition.id)
                }
                Section("History and mythology") {
                    Text(item.definition.historicalOrigin)
                    if let story = item.definition.mythology { Text(story) }
                    if item.definition.id == "Pup" || item.definition.id == "Vel" { Text("Artwork is shared with the historical Argo Navis figure.").font(.caption) }
                    if item.definition.id == "Ser" { Text("Artwork is shared with the serpent bearer Ophiuchus.").font(.caption) }
                }
                if let position = model.constellationPosition(item) {
                    Section("Current position") {
                        LabeledContent("Altitude", value: position.altitudeDegrees.formatted(.number.precision(.fractionLength(2))) + "°")
                        LabeledContent("Azimuth", value: position.azimuthDegrees.map { $0.formatted(.number.precision(.fractionLength(2))) + "°" } ?? String(localized: "Unavailable"))
                        Text(position.altitudeDegrees >= 0 ? LocalizedStringKey("Above horizon") : LocalizedStringKey("Below horizon"))
                        Text("Position of the resolved stellar anchor.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Main stars") {
                    ForEach(model.mainStars(in: item), id: \.id) { star in
                        LabeledContent(star.displayName, value: star.magnitude.formatted(.number.precision(.fractionLength(2))))
                    }
                    if item.missingEndpoints > 0 { Text("Missing catalog endpoints: \(item.missingEndpoints)").foregroundStyle(.secondary) }
                    if item.usesFallback { Text("Showing the archived line pattern.").font(.caption).foregroundStyle(.secondary) }
                    if item.anchor == nil { Text("No stellar anchor available in this catalog.") }
                }
                if !related.isEmpty {
                    Section("Deep sky objects") {
                        ForEach(related) { object in
                            NavigationLink(object.title) {
                                Form {
                                    LabeledContent("Classification", value: object.typeName)
                                    ObservationTargetActions(model: model, target: .init(object: object))
                                    Button("Find in Sky") { onClose(); model.findDeepSky(object) }
                                }.navigationTitle(object.title)
                            }
                        }
                    }
                }
                if let anchor = item.anchor, let coordinate = try? CoordinateConverter.equatorialCoordinate(from: SIMD3<Double>(anchor), frame: .fk5J2000) {
                    ObservationTargetActions(model: model, target: .init(id: "constellation:" + item.definition.id, name: item.definition.localizedName, kind: .constellation, coordinate: coordinate))
                }
                if item.anchor != nil { Button(action: onFind) { Label("Find in Sky", systemImage: "location.viewfinder") } }
            }
            .task { related = (try? await model.deepSkySearch("const:" + item.definition.id)) ?? [] }
            .navigationTitle(item.definition.localizedName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close", action: onClose) } }
        }
    }
}
