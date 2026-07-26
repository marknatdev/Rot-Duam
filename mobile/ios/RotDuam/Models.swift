import Foundation

struct Place: Codable, Equatable, Identifiable {
    let id: String
    let nameThai: String
    let nameEnglish: String

    var label: String { "\(nameThai) · \(nameEnglish)" }

    enum CodingKeys: String, CodingKey {
        case id
        case nameThai = "name_th"
        case nameEnglish = "name_en"
    }
}

struct Freshness: Codable, Equatable {
    let status: String
    let messageEnglish: String?

    var normalizedStatus: String {
        let known = ["live", "estimated", "scheduled", "stale", "unavailable"]
        return known.contains(status) ? status : "unavailable"
    }

    var displayMessage: String {
        if let messageEnglish, !messageEnglish.isEmpty { return messageEnglish }
        switch normalizedStatus {
        case "live": return "Live source"
        case "estimated": return "Estimated from recent observations"
        case "scheduled": return "Timetable estimate — live feed is unavailable."
        case "stale": return "Last update is stale; times may have changed."
        default: return "Transit feed is unavailable."
        }
    }

    enum CodingKeys: String, CodingKey {
        case status
        case messageEnglish = "message_en"
    }
}

struct Leg: Codable, Equatable, Identifiable {
    var id: String { "\(mode)-\(from.id)-\(to.id)" }
    let mode: String
    let operatorName: String
    let service: String
    let from: Place
    let to: Place
    let durationMinutes: Int
    let freshness: Freshness

    enum CodingKeys: String, CodingKey {
        case mode, service, from, to, freshness
        case operatorName = "operator"
        case durationMinutes = "duration_minutes"
    }
}

struct Journey: Codable, Equatable, Identifiable {
    let id: String
    let durationMinutes: Int
    let transfers: Int
    let freshness: Freshness
    let legs: [Leg]

    enum CodingKeys: String, CodingKey {
        case id, transfers, freshness, legs
        case durationMinutes = "duration_minutes"
    }
}

struct PlacesResponse: Codable {
    let places: [Place]
}

struct JourneysResponse: Codable {
    let journeys: [Journey]
}

enum RouteResult: Equatable {
    case idle
    case loading
    case ready(Journey)
    case unavailable
    case failed(String)
}
