import Foundation
import Observation

/// Bounded downloads shared by dynamic scientific catalogs. Content validation
/// and atomic replacement remain the responsibility of the individual repository.
enum ScientificDownload {
    static func data(from url: URL, limit: Int, progress: (@Sendable (Double?) -> Void)? = nil) async throws -> Data {
        progress?(nil)
        let (bytes,response) = try await URLSession.shared.bytes(from:url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw URLError(.badServerResponse) }
        let expected = response.expectedContentLength
        guard expected <= Int64(limit) else { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        if expected > 0 { data.reserveCapacity(Int(expected)); progress?(0) }
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
            if data.count.isMultiple(of:4096) {
                try Task.checkCancellation()
                if expected > 0 { progress?(min(1,Double(data.count)/Double(expected))) }
            }
        }
        try Task.checkCancellation()
        progress?(1)
        return data
    }
}

@MainActor @Observable
final class CatalogDownloadProgress {
    private(set) var fraction: Double?
    func reset() { fraction = nil }
    nonisolated func report(_ value: Double?) {
        Task { @MainActor [weak self] in self?.fraction = value }
    }
}
