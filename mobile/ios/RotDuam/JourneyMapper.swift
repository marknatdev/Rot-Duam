import Foundation

enum JourneyMapper {
    static func map(_ response: JourneysResponse) -> RouteResult {
        guard let journey = response.journeys.first, !journey.legs.isEmpty else {
            return .unavailable
        }
        return .ready(journey)
    }
}
