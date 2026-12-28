import SwiftUI

struct ObservationTargetPickerView: View {
    let model: SkyMapViewModel
    @State private var targets: [ObservationTarget] = []
    @State private var query = ""
    var body: some View {
        List {
            ForEach(targets.filter { query.isEmpty || $0.name.localizedStandardContains(query) || $0.id.localizedStandardContains(query) }) { target in
                NavigationLink(target.name) { ObservationPlannerView(model: model, target: target) }
            }
            if targets.isEmpty { Text("No observation targets available") }
        }
        .navigationTitle("Observation planner")
        .searchable(text: $query, prompt: "Name or catalog identifier")
        .task {
            var result = model.library.favorites + model.library.recent + model.observationCandidates()
            result += (await model.satellites.catalog()?.orbits ?? []).map(ObservationTarget.init(satellite:))
            let smallBodies = await model.smallBodies.catalog()
            result += smallBodies.map(ObservationTarget.init(smallBody:))
            result += MeteorShower.all.compactMap(\.target)
            var seen = Set<String>()
            targets = result.filter { seen.insert($0.id).inserted }
        }
    }
}
