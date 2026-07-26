import Foundation

@MainActor
final class RoutePlannerViewModel: ObservableObject {
    @Published var originResults: [Place] = []
    @Published var destinationResults: [Place] = []
    @Published var origin: Place?
    @Published var destination: Place?
    @Published var result: RouteResult = .idle

    private let api: JourneyAPIProtocol

    init(api: JourneyAPIProtocol = JourneyAPI()) {
        self.api = api
    }

    func searchOrigin(_ query: String) async {
        do {
            originResults = try await api.search(query)
            if origin == nil { origin = originResults.first }
        } catch {
            result = .failed("Could not search the Bangkok pilot places.")
        }
    }

    func searchDestination(_ query: String) async {
        do {
            destinationResults = try await api.search(query)
            if destination == nil { destination = destinationResults.first }
        } catch {
            result = .failed("Could not search the Bangkok pilot places.")
        }
    }

    func plan() async {
        guard let origin, let destination else {
            result = .failed("Select both an origin and destination.")
            return
        }
        result = .loading
        do {
            result = JourneyMapper.map(
                try await api.plan(originID: origin.id, destinationID: destination.id)
            )
        } catch {
            result = .failed("Could not reach Rot Duam. Check the backend and try again.")
        }
    }
}
