import SwiftUI
import AstronomyEngine

struct SolarSystemDetailView: View {
    let celestialBody: SolarSystemBody
    let model: SkyMapViewModel
    let details: SolarSystemDetailViewModel
    let onFind: () -> Void
    let onClose: () -> Void

    // A new observer or UTC day invalidates the rise/set calculation, not every clock tick.
    private struct RiseSetKey: Equatable {
        let observer: ObserverLocation
        let height: Double
        let day: Double
        let body: SolarSystemBody
    }
    private var riseSetKey: RiseSetKey {
        RiseSetKey(observer:model.observationContext?.observer ?? model.observer.location,height:model.observer.altitudeMeters ?? 0,
                   day:floor(model.time.date.timeIntervalSince1970/86400),body:celestialBody)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Solar system") {
                    LabeledContent("Object category", value: category)
                    if let position = model.selectedSolarPosition {
                        if let constellation = model.constellation(for: position.equatorial) { LabeledContent("Constellation", value: constellation) }
                        LabeledContent("Right ascension",value:position.equatorial.rightAscensionHours.formatted(.number.precision(.fractionLength(4)))+" h")
                        LabeledContent("Declination",value:degrees(position.equatorial.declinationDegrees))
                        LabeledContent("Altitude",value:degrees(position.horizontal.altitudeDegrees))
                        if model.display.refraction == true, let apparent = AtmosphericRefraction.apparentAltitude(geometric: position.horizontal.altitudeDegrees) { LabeledContent("Apparent altitude", value: apparent.formatted(.number.precision(.fractionLength(2))) + "°") }
                        LabeledContent("Azimuth",value:position.horizontal.azimuthDegrees.map(degrees) ?? String(localized:"Unavailable"))
                        Text(position.horizontal.isAboveHorizon ? LocalizedStringKey("Above horizon") : LocalizedStringKey("Below horizon"))
                        LabeledContent("Distance from Earth",value:position.earthDistanceKilometers.formatted(.number.precision(.fractionLength(0)))+" km")
                        LabeledContent("Apparent magnitude",value:position.apparentMagnitude?.formatted(.number.precision(.fractionLength(2))) ?? String(localized:"Unavailable"))
                        LabeledContent("Angular diameter",value:(position.angularDiameterDegrees*3600).formatted(.number.precision(.fractionLength(1)))+"″")
                        LabeledContent("Illuminated fraction",value:position.illuminatedFraction.formatted(.percent.precision(.fractionLength(1))))
                        if let phase = position.lunarPhase { LabeledContent("Moon phase",value:phaseName(phase)) }
                        Text("Approximate geometric ephemeris. Markers may be enlarged at wide fields of view.").font(.caption).foregroundStyle(.secondary)
                    } else { Text("Current position unavailable") }
                }
                Section("Rise and set · UTC day") {
                    if details.loading { ProgressView() }
                    else if let result = details.riseSet {
                        LabeledContent("Rise",value:eventTime(result.rise))
                        LabeledContent("Set",value:eventTime(result.set))
                        if result.aboveHorizonAllDay { Text("Above the horizon all day") }
                        if result.belowHorizonAllDay { Text("Below the horizon all day") }
                        Text("Standard horizon refraction assumed.").font(.caption).foregroundStyle(.secondary)
                    } else { Text("Unavailable") }
                }
                ObservationTargetActions(model: model, target: .init(body: celestialBody))
                if model.selectedSolarPosition != nil { Button(action:onFind) { Label("Find in Sky",systemImage:"location.viewfinder") } }
            }
            .navigationTitle(celestialBody.localizedName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Close",action:onClose) } }
            .task(id:riseSetKey) { await details.load(body:celestialBody,observer:riseSetKey.observer,date:model.time.date,heightMeters:riseSetKey.height) }
        }
    }

    private var category: String {
        switch celestialBody {
        case .sun: String(localized:"Star")
        case .moon: String(localized:"Natural satellite")
        default: String(localized:"Planet")
        }
    }
    private func degrees(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(2)))+"°" }
    private func eventTime(_ event: Date?) -> String {
        guard let event else { return String(localized:"No event") }
        let formatter = DateFormatter()
        formatter.timeZone = model.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMM d jmm")
        return formatter.string(from:event) + " " + (model.timeZone.abbreviation(for: event) ?? model.timeZone.identifier)
    }
    private func phaseName(_ phase:LunarPhase) -> String {
        switch phase {
        case .newMoon: String(localized:"New Moon")
        case .waxingCrescent: String(localized:"Waxing Crescent")
        case .firstQuarter: String(localized:"First Quarter")
        case .waxingGibbous: String(localized:"Waxing Gibbous")
        case .fullMoon: String(localized:"Full Moon")
        case .waningGibbous: String(localized:"Waning Gibbous")
        case .lastQuarter: String(localized:"Last Quarter")
        case .waningCrescent: String(localized:"Waning Crescent")
        }
    }
}
