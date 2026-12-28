import Foundation
import SQLite3
import simd

/// Synchronous read-only queries. The owning repository actor serializes access.
struct SQLiteStarCatalog {
    let url: URL
    private static let columns = "id, name, hip, ra, dec, magnitude, spectral_type, constellation, hd, hyg, hr, absolute_magnitude, color_index, distance_parsecs, bayer, flam, bf, pmra, pmdec, component, component_primary, system_base"

    func stars(query: String? = nil, id: String? = nil) throws -> [Star] {
        var sql = "SELECT \(Self.columns) FROM stars"
        var bindings: [String] = []
        if let id {
            guard id.hasPrefix("HYG "), let hyg = Int(id.dropFirst(4)), id == "HYG \(hyg)" else { return [] }
            sql += " WHERE hyg = ?"; bindings = [String(hyg)]
        }
        else if let query, !query.isEmpty {
            sql += " WHERE instr(search_text, ?) > 0 ORDER BY CASE WHEN instr(search_text, '|' || ? || '|') > 0 THEN 0 ELSE 1 END, magnitude, hyg LIMIT 100"
            bindings = [query, query]
        } else if query != nil { sql += " ORDER BY magnitude, hyg LIMIT 20" }
        else { sql += " ORDER BY magnitude, hyg" }
        return try withRows(sql, bindings: bindings) { row in
            guard let id = Self.text(row, 0) else { throw StarCatalogError.invalid }
            let ra = sqlite3_column_double(row, 3), dec = sqlite3_column_double(row, 4), magnitude = sqlite3_column_double(row, 5)
            guard (0..<360).contains(ra), (-90...90).contains(dec), magnitude.isFinite else { throw StarCatalogError.invalid }
            return Star(id: id, name: Self.text(row, 1), hip: Self.integer(row, 2), raDegrees: ra, decDegrees: dec,
                        magnitude: magnitude, spectralType: Self.text(row, 6), constellation: Self.text(row, 7) ?? "",
                        hd: Self.integer(row, 8), hyg: Self.integer(row, 9), hr: Self.integer(row, 10), absoluteMagnitude: Self.number(row, 11),
                        colorIndex: Self.number(row, 12), distanceParsecs: Self.number(row, 13), bayer: Self.text(row, 14),
                        flamsteed: Self.text(row, 15), bayerFlamsteed: Self.text(row, 16), properMotionRA: Self.number(row, 17),
                        properMotionDec: Self.number(row, 18), component: Self.text(row, 19), primaryComponent: Self.text(row, 20), systemBase: Self.text(row, 21))
        }
    }

    func renderRecords() throws -> [StarRenderRecord] {
        try withRows("SELECT id, name, hip, hr, magnitude, x, y, z, color_index, spectral_type, constellation FROM stars ORDER BY magnitude, hyg") { row in
            guard let id = Self.text(row, 0) else { throw StarCatalogError.invalid }
            let vector = SIMD3(Float(sqlite3_column_double(row, 5)), Float(sqlite3_column_double(row, 6)), Float(sqlite3_column_double(row, 7)))
            let magnitude = sqlite3_column_double(row, 4)
            guard abs(simd_length(vector) - 1) < 0.00001, magnitude.isFinite else { throw StarCatalogError.invalid }
            return StarRenderRecord(id: id, name: Self.text(row, 1), hip: Self.integer(row, 2), hr: Self.integer(row, 3),
                                    magnitude: magnitude, direction: vector, colorIndex: Self.number(row, 8), spectralType: Self.text(row, 9), constellation: Self.text(row, 10))
        }
    }

    private func withRows<T>(_ sql: String, bindings: [String] = [], map: (OpaquePointer) throws -> T) throws -> [T] {
        var connection: OpaquePointer?
        let openResult = sqlite3_open_v2(url.path, &connection, SQLITE_OPEN_READONLY, nil)
        guard openResult == SQLITE_OK, let connection else {
            if let connection { sqlite3_close(connection) }
            throw StarCatalogError.invalid
        }
        defer { sqlite3_close(connection) }
        var metadata: OpaquePointer?
        guard sqlite3_prepare_v2(connection, "SELECT value FROM metadata WHERE key = 'epoch' AND (SELECT value FROM metadata WHERE key = 'version') = 'HYG v4.1'", -1, &metadata, nil) == SQLITE_OK,
              let metadata else { throw StarCatalogError.invalid }
        let correctEpoch = sqlite3_step(metadata) == SQLITE_ROW && Self.text(metadata, 0) == "2000"
        sqlite3_finalize(metadata)
        guard correctEpoch else { throw StarCatalogError.invalid }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw StarCatalogError.invalid }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in bindings.enumerated() {
            guard value.withCString({ sqlite3_bind_text(statement, Int32(index + 1), $0, -1, transient) }) == SQLITE_OK else { throw StarCatalogError.invalid }
        }
        var result: [T] = []
        while true {
            try Task.checkCancellation()
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(try map(statement))
            case SQLITE_DONE: return result
            default: throw StarCatalogError.invalid
            }
        }
    }

    private static func text(_ row: OpaquePointer, _ column: Int32) -> String? {
        guard let value = sqlite3_column_text(row, column) else { return nil }
        return String(cString: value)
    }
    private static func integer(_ row: OpaquePointer, _ column: Int32) -> Int? {
        sqlite3_column_type(row, column) == SQLITE_NULL ? nil : Int(exactly: sqlite3_column_int64(row, column))
    }
    private static func number(_ row: OpaquePointer, _ column: Int32) -> Double? {
        sqlite3_column_type(row, column) == SQLITE_NULL ? nil : sqlite3_column_double(row, column)
    }
}
