import SwiftUI
import AstronomyEngine

struct DeepSkyDetailView: View {
    let object: DeepSkyObject
    let model: SkyMapViewModel
    let onFind: () -> Void
    let onClose: () -> Void
    var body: some View {
        NavigationStack {
            Form {
                Section("Catalog data · J2000") {
                    LabeledContent("Identifier", value: object.id)
                    if object.messier == "102" { Text("Historical Messier 102 identification is disputed.").font(.caption) }
                    LabeledContent("Classification", value: object.typeName)
                    LabeledContent("Constellation", value: object.constellation)
                    LabeledContent("Right ascension", value: (object.ra / 15).formatted() + " h")
                    LabeledContent("Declination", value: object.dec.formatted() + "°")
                    if let magnitude = object.magnitude { LabeledContent("Apparent magnitude", value: magnitude.formatted()) }
                    if let major = object.major { LabeledContent("Major axis", value: major.formatted() + "′") }
                    if let distance = object.distanceLightYears { LabeledContent("Distance (ly)", value: distance.formatted()) }
                    if let minor = object.minor { LabeledContent("Minor axis", value: minor.formatted() + "′") }
                }
                if let position = model.observation(for: object) {
                    Section("Current position") {
                        LabeledContent("Altitude", value: position.altitudeDegrees.formatted(.number.precision(.fractionLength(2))) + "°")
                        if model.display.refraction == true, let apparent = AtmosphericRefraction.apparentAltitude(geometric: position.altitudeDegrees) { LabeledContent("Apparent altitude", value: apparent.formatted(.number.precision(.fractionLength(2))) + "°") }
                        if let azimuth = position.azimuthDegrees { LabeledContent("Azimuth", value: azimuth.formatted(.number.precision(.fractionLength(2))) + "°") }
                    }
                }
                ObservationTargetActions(model: model, target: .init(object: object))
                Button("Find in Sky", action: onFind)
                Text("OpenNGC · CC BY-SA 4.0").font(.caption)
            }
            .navigationTitle(object.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close", action: onClose) } }
        }
    }
}
