import SwiftUI
import AstronomyEngine

struct MeteorShowerView: View {
    let model: SkyMapViewModel
    let onFind: (ObservationTarget?, Date) -> Void
    var body: some View {
        List(MeteorShower.all) { shower in
            NavigationLink {
                MeteorShowerDetailView(model: model, shower: shower, onFind: onFind)
            } label: {
                VStack(alignment: .leading) {
                    Text(shower.name)
                    if shower.active(at: model.time.date) { Text("Active period").font(.caption).foregroundStyle(.green) }
                }
            }
        }.navigationTitle("Meteor showers")
    }
}

struct MeteorShowerDetailView: View {
    let model: SkyMapViewModel
    let shower: MeteorShower
    let onFind: (ObservationTarget?, Date) -> Void
    @State private var peak: AstronomyEvent?
    var body: some View {
        Form {
            LabeledContent("IAU designation", value: shower.id)
            LabeledContent("Activity period (month/day)", value: "\(shower.start.0)/\(shower.start.1) – \(shower.end.0)/\(shower.end.1)")
            LabeledContent("Peak solar longitude (J2000)", value: shower.solarLongitude.formatted() + "°")
            LabeledContent("Peak radiant RA", value: (shower.ra/15).formatted() + " h")
            LabeledContent("Peak radiant declination", value: shower.dec.formatted() + "°")
            if let zhr = shower.zhr { LabeledContent("Ideal ZHR", value: String(zhr)); Text("Ideal rate at zenith under dark, clear skies. Local rates vary.").font(.caption) }
            if let parent = shower.parent { LabeledContent("Parent body", value: parent) }
            if let target = shower.target {
                if let current = shower.target(at: model.time.date), let coordinate = current.coordinate {
                    if let estimate = model.meteorVisibility(coordinate: coordinate) {
                        LabeledContent("Radiant altitude", value: estimate.altitude.formatted(.number.precision(.fractionLength(1))) + "°")
                        Text(estimate.dark ? "Radiant visibility depends on sky conditions" : "Sky is too bright or radiant is below the horizon").font(.caption)
                        if estimate.dark, let zhr = shower.zhr, shower.active(at: model.time.date) {
                            LabeledContent("Altitude-adjusted ideal peak rate", value: (Double(zhr)*sin(max(0,estimate.altitude)*Double.pi/180)).formatted(.number.precision(.fractionLength(0))))
                        }
                    }
                    LabeledContent("Estimated radiant RA", value: coordinate.rightAscensionHours.formatted() + " h")
                    LabeledContent("Estimated radiant declination", value: coordinate.declinationDegrees.formatted() + "°")
                }
                Button("Find radiant") { onFind(target, model.time.date) }
                ObservationTargetActions(model: model, target: target)
            }
            if let peak { NavigationLink("Upcoming peak") { AstronomyEventDetailView(model: model, event: peak, onFind: onFind) } }
            Text(MeteorShower.source).font(.caption)
        }.navigationTitle(shower.name)
            .task {
                let start = model.time.date
                let events = try? await model.planner.meteorEvents(observer: model.observer, interval: DateInterval(start: start, duration: 370*86400))
                peak = events?.first(where: { $0.key == "meteor." + shower.id })
            }
    }
}
