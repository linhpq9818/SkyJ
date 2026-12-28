import Foundation
import SQLite3

actor DeepSkyRepository: DeepSkyRepositoryProtocol {
    private let url: URL?
    init(url: URL?) { self.url = url }

    func search(_ query: String) throws -> [DeepSkyObject] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "")
        return try rows(term: term)
    }

    func markers() throws -> [DeepSkyObject] { try rows(term: nil) }

    func metadata() throws -> [String:String] {
        guard let url else { throw StarCatalogError.missing }
        var connection: OpaquePointer?
        let result = sqlite3_open_v2(url.path,&connection,SQLITE_OPEN_READONLY,nil)
        defer { sqlite3_close(connection) }
        guard result == SQLITE_OK else { throw StarCatalogError.invalid }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection,"SELECT key,value FROM metadata",-1,&statement,nil) == SQLITE_OK, let statement else { throw StarCatalogError.invalid }
        defer { sqlite3_finalize(statement) }
        var values: [String:String] = [:]
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return values
            case SQLITE_ROW:
                guard let key = sqlite3_column_text(statement,0), let value = sqlite3_column_text(statement,1) else { throw StarCatalogError.invalid }
                values[String(cString:key)] = String(cString:value)
            default: throw StarCatalogError.invalid
            }
        }
    }
    private func rows(term: String?) throws -> [DeepSkyObject] {
        guard let url else { throw StarCatalogError.missing }
        var db: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil)
        defer { sqlite3_close(db) }
        guard status == SQLITE_OK else { throw StarCatalogError.invalid }
        let constellation = term?.hasPrefix("const:") == true
        let predicate = constellation ? "constellation = substr(?1,7)" : term == nil ? "1" :
            "(?1 = '' OR id IN (SELECT object_id FROM aliases WHERE alias = lower(?1)) OR instr(lower(replace(id,' ','')),lower(?1)) > 0 OR instr(lower(replace(name,' ','')),lower(?1)) > 0 OR instr(lower(replace(aliases,' ','')),lower(?1)) > 0 OR lower('M'||ltrim(messier,'0')) = lower(?1))"
        let limit = term == nil ? 20000 : 100
        let order = term == nil || constellation ? "magnitude IS NULL, magnitude" : "CASE WHEN id IN (SELECT object_id FROM aliases WHERE alias = lower(?1)) THEN 0 ELSE 1 END, magnitude IS NULL, magnitude"
        let sql = "SELECT id,name,type,ra,dec,constellation,magnitude,major,minor,messier,distance_ly FROM objects WHERE \(predicate) ORDER BY \(order) LIMIT \(limit)"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw StarCatalogError.invalid }
        defer { sqlite3_finalize(stmt) }
        if let term {
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard term.withCString({ sqlite3_bind_text(stmt, 1, $0, -1, transient) }) == SQLITE_OK else { throw StarCatalogError.invalid }
        }
        func text(_ col: Int32) -> String? { sqlite3_column_text(stmt, col).map { String(cString: $0) } }
        func number(_ col: Int32) -> Double? { sqlite3_column_type(stmt, col) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, col) }
        var values: [DeepSkyObject] = []
        while true {
            try Task.checkCancellation()
            switch sqlite3_step(stmt) {
            case SQLITE_DONE: return values
            case SQLITE_ROW:
                guard let id = text(0), let type = text(2), let ra = number(3), let dec = number(4) else { throw StarCatalogError.invalid }
                values.append(DeepSkyObject(id: id, name: text(1), classification: type, ra: ra, dec: dec, constellation: text(5) ?? "", magnitude: number(6), major: number(7), minor: number(8), messier: text(9), distanceLightYears: number(10)))
            default: throw StarCatalogError.invalid
            }
        }
    }
}
