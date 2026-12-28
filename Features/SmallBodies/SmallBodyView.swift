import SwiftUI
import AstronomyEngine

struct SmallBodyView: View {
    let model: SkyMapViewModel
    let onFind: (SmallBodyOrbit) -> Void
    @State private var catalog: [SmallBodyOrbit] = []
    @State private var designation = ""
    @State private var loading = false
    @State private var downloadProgress = CatalogDownloadProgress()
    @State private var failed = false
    @State private var request: Task<Void, Never>?
    private let examples = ["2P", "12P", "67P", "1", "4", "99942", "101955", "134340", "136199", "136108", "136472"]
    var body: some View {
        List {
            Section("JPL Small-Body Database") {
                TextField("Name or designation", text: $designation).autocorrectionDisabled()
                Button("Download orbital elements") { download(designation) }.disabled(loading || designation.trimmingCharacters(in: .whitespaces).isEmpty)
                if loading { if let value = downloadProgress.fraction { ProgressView(value:value) } else { ProgressView() }; Button("Cancel download") { request?.cancel() } }
                if failed { Text("Orbit unavailable or unsupported").foregroundStyle(.orange) }
                Menu("Selected objects") {
                    ForEach(examples, id: \.self) { value in Button(value) { designation = value; download(value) } }
                }.disabled(loading)
                Text("Elliptical and hyperbolic osculating elements. Predictions use two-body motion near the supplied epoch; perturbations and close encounters limit accuracy.").font(.caption)
            }
            Section("Cached objects") {
                if catalog.isEmpty { Text("No downloaded small-body orbits") }
                ForEach(catalog) { orbit in
                    NavigationLink {
                        SmallBodyDetailView(model: model, orbit: orbit, onFind: onFind)
                    } label: { VStack(alignment: .leading) { Text(orbit.name); Text(orbit.classification).font(.caption) } }
                }
            }
        }.navigationTitle("Comets and asteroids")
            .task { catalog = await model.smallBodies.catalog() }
            .onDisappear { request?.cancel() }
    }
    private func download(_ value: String) {
        request?.cancel(); loading = true; failed = false; downloadProgress.reset()
        request = Task {
            do { _ = try await model.smallBodies.download(designation:value,date:model.time.date,progress:{ [downloadProgress] value in downloadProgress.report(value) }); catalog = await model.smallBodies.catalog() }
            catch is CancellationError {} catch { failed = true }
            loading = false
        }
    }
}

struct SmallBodyDetailView: View {
    let model: SkyMapViewModel
    let orbit: SmallBodyOrbit
    let onFind: (SmallBodyOrbit) -> Void
    @State private var refreshed: SmallBodyOrbit?
    @State private var updating = false
    @State private var failed = false
    @State private var request: Task<Void,Never>?
    @State private var progress = CatalogDownloadProgress()
    private var currentOrbit: SmallBodyOrbit { refreshed ?? orbit }
    private var position: SmallBodyPosition? {
        guard let context = model.observationContext else { return nil }
        return try? currentOrbit.position(context: context, heightMeters: model.observer.altitudeMeters ?? 0)
    }
    var body: some View {
        Form {
            LabeledContent("Classification", value: currentOrbit.classification)
            LabeledContent("JPL solution", value: currentOrbit.solution)
            LabeledContent("Epoch (JD TDB)", value: currentOrbit.epochTDB.formatted(.number.grouping(.never)))
            LabeledContent("Eccentricity", value: currentOrbit.eccentricity.formatted())
            LabeledContent("Semi-major axis", value: currentOrbit.semimajorAxis.formatted() + " AU")
            LabeledContent("Inclination", value: currentOrbit.inclination.formatted() + "°")
            if let condition = currentOrbit.conditionCode { LabeledContent("JPL orbit condition code", value: condition) }
            LabeledContent("Downloaded", value: currentOrbit.downloaded.formatted())
            if let position {
                LabeledContent("Altitude", value: position.horizontal.altitudeDegrees.formatted(.number.precision(.fractionLength(2))) + "°")
                if let azimuth = position.horizontal.azimuthDegrees { LabeledContent("Azimuth", value: azimuth.formatted(.number.precision(.fractionLength(2))) + "°") }
                LabeledContent("Distance", value: position.distanceAU.formatted(.number.precision(.fractionLength(4))) + " AU")
                Button("Find in Sky") { onFind(currentOrbit) }
            } else { Text("Position unavailable outside the supported epoch interval") }
            Button("Update orbital elements") {
                request = Task {
                    updating = true; failed = false; progress.reset()
                    do { refreshed = try await model.smallBodies.download(designation:"spk:"+orbit.id,date:model.time.date,progress:{ [progress] value in progress.report(value) }) }
                    catch is CancellationError {} catch { failed = true }
                    updating = false
                }
            }.disabled(updating)
            if updating {
                if let value = progress.fraction { ProgressView(value:value) } else { ProgressView() }
                Button("Cancel download") { request?.cancel() }
            }
            if failed { Text("Orbit unavailable or unsupported").foregroundStyle(.orange) }
            ObservationTargetActions(model: model, target: .init(smallBody: currentOrbit))
            Text("Approximate geometric topocentric position. Brightness is unavailable.").font(.caption)
        }.navigationTitle(currentOrbit.name).onDisappear { request?.cancel() }
    }
}
