import Foundation

protocol DeepSkyRepositoryProtocol: Sendable {
    func search(_ query: String) async throws -> [DeepSkyObject]
    func markers() async throws -> [DeepSkyObject]
    func metadata() async throws -> [String:String]
}


extension DeepSkyRepositoryProtocol {
    func metadata() async throws -> [String:String] { [:] }
}
