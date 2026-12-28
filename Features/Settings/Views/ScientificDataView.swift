import SwiftUI

struct ScientificDataView: View {
    let model: SkyMapViewModel
    @State private var satelliteCatalog: SatelliteCatalog?
    @State private var smallBodyCount = 0
    @State private var smallBodyLastUpdate: Date?
    @State private var smallBodyStale = 0
    @State private var deepSkyMetadata: [String:String] = [:]
    @State private var updating = false
    @State private var downloadProgress = CatalogDownloadProgress()
    @State private var status: String?
    @State private var updateTask: Task<Void, Never>?
    var body: some View {
        List {
            Section("Bundled datasets") {
                dataset("HYG v4.1", source: "119,625 stars · CC BY-SA 4.0", resource: "stars", ext: "sqlite")
                dataset("OpenNGC", source: "NGC / IC / Messier · CC BY-SA 4.0", resource: "deepsky", ext: "sqlite")
                ForEach(deepSkyMetadata.keys.sorted(),id:\.self) { key in
                    if let value = deepSkyMetadata[key] { LabeledContent(key,value:value).font(.caption).textSelection(.enabled) }
                }
                dataset("IAU constellation figures", source: "88 constellations · bundled attribution", resource: "constellations", ext: "json")
                dataset("IAU boundaries", source: "Roman 1987 (CDS VI/42) · Astropy BSD 3-Clause", resource: "boundaries", ext: "json")
                dataset("Constellation artwork", source: "Johan Meuris · Free Art License 1.3", resource: "artwork", ext: "json")
                dataset("Milky Way", source: "NASA SVS Deep Star Maps 2020 / ESA Gaia", resource: "milkyway", ext: "ktx")
                dataset("Eclipse catalog", source: "NASA/GSFC · 1900–2100", resource: "eclipses", ext: "json")
                dataset("JPL small-body seeds", source: "NASA/JPL SBDB and Horizons", resource: "smallbodies", ext: "json")
                Text("Meteor radiants · IMO 2026 Calendar")
            }
            Section("Dynamic datasets") {
                Text("CelesTrak GP/OMM · Vallado SGP4 (MIT distribution)")
                if let satelliteCatalog {
                    LabeledContent("Last successful update", value: satelliteCatalog.downloaded.formatted())
                    LabeledContent("Cached objects", value: String(satelliteCatalog.orbits.count))
                    if Date().timeIntervalSince(satelliteCatalog.downloaded) > 86400*2 { Text("Orbital catalog may be stale").foregroundStyle(.orange) }
                } else { Text("No satellite catalog cached") }
                Button("Refresh satellite catalog") {
                    updating = true; status = nil; downloadProgress.reset()
                    updateTask = Task {
                        do { satelliteCatalog = try await model.satellites.refresh(group:"stations",progress:{ [downloadProgress] value in downloadProgress.report(value) }); status = String(localized: "Catalog updated") }
                        catch is CancellationError { status = String(localized: "Download cancelled") }
                        catch { status = error.localizedDescription }
                        updating = false
                    }
                }.disabled(updating)
                if updating { if let value = downloadProgress.fraction { ProgressView(value:value) } else { ProgressView() }; Button("Cancel download") { updateTask?.cancel() } }
                if let status { Text(status).font(.caption) }
                LabeledContent("Cached JPL small-body orbits", value: String(smallBodyCount))
                if let smallBodyLastUpdate { LabeledContent("Last successful update", value: smallBodyLastUpdate.formatted()) }
                if smallBodyStale > 0 { LabeledContent("Orbits outside supported epoch", value: String(smallBodyStale)) }
                Text("Download individual JPL orbits from Comets and asteroids.").font(.caption)
            }
            Section("Source attribution") {
                ForEach(["PROVENANCE.md", "OPENNGC-ATTRIBUTION.txt", "CONSTELLATION-ATTRIBUTION.txt", "ROMAN87-LICENSE.txt", "ARTWORK-ATTRIBUTION.txt", "MILKYWAY-ATTRIBUTION.txt", "ECLIPSE-ATTRIBUTION.txt", "SMALLBODY-ATTRIBUTION.txt", "LICENSE.txt"], id: \.self) { name in
                    if let url = Bundle.main.url(forResource: name, withExtension: nil) {
                        NavigationLink(name) {
                            ScrollView { Text((try? String(contentsOf: url, encoding: .utf8)) ?? String(localized: "Unavailable")).padding().textSelection(.enabled) }
                                .navigationTitle(name)
                        }
                    }
                }
            }
        }.navigationTitle("Scientific data")
            .task {
                satelliteCatalog = await model.satellites.catalog()
                let smallBodies = await model.smallBodies.catalog()
                smallBodyCount = smallBodies.count
                smallBodyLastUpdate = smallBodies.map(\.downloaded).max()
                let jd = model.time.date.timeIntervalSince1970/86400+2440587.5
                smallBodyStale = smallBodies.filter { abs($0.epochTDB-jd) > $0.validityDays }.count
                deepSkyMetadata = (try? await model.deepSkyMetadata()) ?? [:]
            }
            .onDisappear { updateTask?.cancel() }
    }
    private func dataset(_ name: String, source: String, resource: String, ext: String) -> some View {
        VStack(alignment: .leading) {
            Text(name).font(.headline)
            Text(source).font(.caption)
            Text(Bundle.main.url(forResource: resource, withExtension: ext) != nil ? "Bundled offline" : "Dataset unavailable").font(.caption).foregroundStyle(.secondary)
        }
    }
}
