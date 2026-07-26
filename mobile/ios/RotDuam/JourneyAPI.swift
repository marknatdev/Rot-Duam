import Foundation

protocol JourneyAPIProtocol {
    func search(_ query: String) async throws -> [Place]
    func plan(originID: String, destinationID: String) async throws -> JourneysResponse
}

struct JourneyAPI: JourneyAPIProtocol {
    private let baseURL: URL
    private let session: URLSession

    init(
        baseURL: URL = URL(
            string: ProcessInfo.processInfo.environment["ROTDUAM_API_BASE_URL"]
                ?? "http://localhost:8080"
        )!,
        session: URLSession = .shared
    ) {
        self.baseURL = baseURL
        self.session = session
    }

    func search(_ query: String) async throws -> [Place] {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("api/v1/places"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        let response: PlacesResponse = try await get(components.url!)
        return response.places
    }

    func plan(originID: String, destinationID: String) async throws -> JourneysResponse {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("api/v1/plan"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "origin_id", value: originID),
            URLQueryItem(name: "destination_id", value: destinationID),
        ]
        return try await get(components.url!)
    }

    private func get<Response: Decodable>(_ url: URL) async throws -> Response {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(Response.self, from: data)
    }
}
