import SwiftUI

struct TelescopeProfilesView: View {
    let model: SkyMapViewModel
    @State private var editing: TelescopeProfile?
    var body: some View {
        List {
            if let profile = model.renderInput.opticalProfile {
                Section("Active optical profile") {
                    Text(profile.name)
                    Button("Remove field-of-view overlay") { model.setOpticalProfile(nil) }
                }
            }
            ForEach(model.library.profiles) { profile in
                VStack(alignment: .leading) {
                    Text(profile.name).font(.headline)
                    Text("\(profile.magnification.formatted(.number.precision(.fractionLength(1))))× · \(profile.trueFOV.formatted(.number.precision(.fractionLength(2))))°")
                    HStack {
                        Button("Use in SkyMap") { model.setOpticalProfile(profile) }.buttonStyle(.bordered)
                        Button("Edit") { editing = profile }.buttonStyle(.bordered)
                    }
                }
            }.onDelete { offsets in
                let values = offsets.map { model.library.profiles[$0] }
                for profile in values {
                    if model.renderInput.opticalProfile?.id == profile.id { model.setOpticalProfile(nil) }
                    model.library.deleteProfile(profile.id)
                }
            }
            Button("Add optical profile") {
                editing = TelescopeProfile(name: "", aperture: 0, focalLength: 0, eyepiece: 0, apparentFOV: 0)
            }
        }.navigationTitle("Telescope and binoculars")
            .sheet(item: $editing) { profile in
                NavigationStack {
                    OpticalProfileEditor(profile: profile) { value in
                        model.library.saveProfile(value)
                        if model.renderInput.opticalProfile?.id == value.id { model.setOpticalProfile(value) }
                        editing = nil
                    }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = nil } } }
                }
            }
    }
}
private struct OpticalProfileEditor: View {
    @State var profile: TelescopeProfile
    let onSave: (TelescopeProfile) -> Void
    var body: some View {
        Form {
            TextField("Profile name", text: $profile.name)
            Toggle("Binoculars", isOn: $profile.binocular)
            LabeledContent("Aperture (mm)") { TextField("Aperture", value: $profile.aperture, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
            if profile.binocular {
                LabeledContent("Magnification") { TextField("Magnification", value: Binding(get: { profile.binocularMagnification ?? 0 }, set: { profile.binocularMagnification = $0 }), format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                LabeledContent("True field (°)") { TextField("True field", value: Binding(get: { profile.binocularTrueFOV ?? 0 }, set: { profile.binocularTrueFOV = $0 }), format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
            } else {
            LabeledContent("Focal length (mm)") { TextField("Focal length", value: $profile.focalLength, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
            LabeledContent("Eyepiece (mm)") { TextField("Eyepiece", value: $profile.eyepiece, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
            LabeledContent("Apparent field (°)") { TextField("Apparent field", value: $profile.apparentFOV, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
            }
            Toggle("Horizontal flip", isOn: $profile.flipHorizontal)
            Toggle("Vertical flip", isOn: $profile.flipVertical)
            if profile.valid {
                LabeledContent("Magnification", value: profile.magnification.formatted(.number.precision(.fractionLength(1))) + "×")
                LabeledContent("Estimated true field", value: profile.trueFOV.formatted(.number.precision(.fractionLength(2))) + "°")
                LabeledContent("Exit pupil", value: profile.exitPupil.formatted(.number.precision(.fractionLength(2))) + " mm")
            }
            Button("Save profile") { onSave(profile) }.disabled(!profile.valid)
        }.navigationTitle("Optical profile")
    }
}
