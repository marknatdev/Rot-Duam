import SwiftUI

struct ContentView: View {
    @StateObject private var model = RoutePlannerViewModel()
    @State private var originQuery = "Siam"
    @State private var destinationQuery = "ICONSIAM"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Origin / ต้นทาง", text: $originQuery)
                    Button("Search origin") {
                        Task { await model.searchOrigin(originQuery) }
                    }
                    placePicker("Choose origin", selection: $model.origin, places: model.originResults)
                } header: {
                    Text("Origin")
                }

                Section {
                    TextField("Destination / ปลายทาง", text: $destinationQuery)
                    Button("Search destination") {
                        Task { await model.searchDestination(destinationQuery) }
                    }
                    placePicker(
                        "Choose destination",
                        selection: $model.destination,
                        places: model.destinationResults
                    )
                } header: {
                    Text("Destination")
                }

                Button("Find a route / ค้นหาเส้นทาง") {
                    Task { await model.plan() }
                }
                .disabled(model.origin == nil || model.destination == nil)

                resultView
            }
            .navigationTitle("Rot Duam · รถด่วน")
            .task {
                await model.searchOrigin(originQuery)
                await model.searchDestination(destinationQuery)
            }
        }
    }

    @ViewBuilder
    private func placePicker(
        _ title: String,
        selection: Binding<Place?>,
        places: [Place]
    ) -> some View {
        Picker(title, selection: selection) {
            Text("Select").tag(Place?.none)
            ForEach(places) { place in
                Text(place.label).tag(Optional(place))
            }
        }
    }

    @ViewBuilder
    private var resultView: some View {
        switch model.result {
        case .idle:
            Text("Choose two places to see the Bangkok pilot route.")
        case .loading:
            ProgressView("Finding a route…")
        case .unavailable:
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                Text("Route unavailable").font(.headline)
                Text("No supported pilot route or transit feed is available for this pair.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            Text(message).foregroundStyle(.red)
        case .ready(let journey):
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(journey.durationMinutes) min · \(journey.transfers) transfer")
                        .font(.headline)
                    freshness(journey.freshness)
                }
                ForEach(journey.legs) { leg in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(leg.mode.uppercased()) · \(leg.operatorName) \(leg.service)")
                            .font(.headline)
                        Text("\(leg.from.label) → \(leg.to.label)")
                        Text("\(leg.durationMinutes) min")
                        freshness(leg.freshness)
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Suggested journey")
            }
        }
    }

    private func freshness(_ value: Freshness) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value.normalizedStatus.uppercased())
                .font(.caption.bold())
            Text(value.displayMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
