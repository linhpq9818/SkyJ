import SwiftUI

struct ManualLocationView: View {
    let model: SkyMapViewModel
    let onClose: () -> Void

    @State private var name = ""
    @State private var latitude: String
    @State private var longitude: String
    @State private var selectedPreset: (latitude: String, longitude: String, zone: String)?
    @State private var validationError: ManualLocationError?

    init(model: SkyMapViewModel, onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
        let observer = model.automaticLocation ? (model.state.preferences.lastManualObserver ?? model.state.observer) : model.state.observer
        _name = State(initialValue: observer.name ?? "")
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...6)).grouping(.never)
        _latitude = State(initialValue: observer.location.latitude.formatted(format))
        _longitude = State(initialValue: observer.location.longitude.formatted(format))
        if let zone = observer.timeZoneIdentifier {
            _selectedPreset = State(initialValue: (observer.location.latitude.formatted(format), observer.location.longitude.formatted(format), zone))
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { model.useAutomaticLocation(); onClose() } label: {
                        Label("Use device location", systemImage: "location.fill")
                    }
                }
                Section {
                    TextField("Location name", text: $name)
                    ForEach([("Hanoi",21.025,105.841,"Asia/Ho_Chi_Minh"),("Ho Chi Minh City",10.823,106.630,"Asia/Ho_Chi_Minh"),("Da Nang",16.068,108.221,"Asia/Ho_Chi_Minh"),("London",51.5074,-0.1278,"Europe/London"),("New York",40.7128,-74.006,"America/New_York"),("Tokyo",35.6895,139.6917,"Asia/Tokyo"),("Sydney",-33.8688,151.2093,"Australia/Sydney")], id: \.0) { city in
                        Button(LocalizedStringKey(city.0)) { name = String(localized: String.LocalizationValue(city.0)); latitude = city.1.formatted(.number.grouping(.never)); longitude = city.2.formatted(.number.grouping(.never)); selectedPreset = (latitude, longitude, city.3) }
                    }
                    TextField("Latitude", text: $latitude)
                        .keyboardType(.numbersAndPunctuation)
                        .accessibilityIdentifier("latitudeField")
                    TextField("Longitude", text: $longitude)
                        .keyboardType(.numbersAndPunctuation)
                        .accessibilityIdentifier("longitudeField")
                } header: {
                    Text("Coordinates")
                } footer: {
                    Text("Latitude: −90 to 90. Longitude: −180 to 180.")
                }

                if let validationError {
                    Section {
                        switch validationError {
                        case .invalidCoordinates:
                            Text("Enter valid latitude and longitude values.")
                                .foregroundStyle(.orange)
                        case .persistence:
                            Text("Your location could not be saved.")
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppColors.background.ignoresSafeArea())
            .navigationTitle("Manual location")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onClose)
                        .accessibilityIdentifier("cancelLocationButton")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .accessibilityIdentifier("saveLocationButton")
                }
            }
        }
        .tint(AppColors.accentBlue)
    }

    private func save() {
        do {
            let zone = selectedPreset.flatMap { $0.latitude == latitude && $0.longitude == longitude ? $0.zone : nil }
            try model.setManualLocation(latitudeText: latitude, longitudeText: longitude, name: name.isEmpty ? nil : name, timeZoneIdentifier: zone)
            onClose()
        } catch {
            validationError = error
        }
    }
}
