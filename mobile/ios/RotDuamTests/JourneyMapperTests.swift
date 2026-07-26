import XCTest
@testable import RotDuam

final class JourneyMapperTests: XCTestCase {
    func testScheduledJourneyMapsLegsAndHonestFreshness() throws {
        let response = try JSONDecoder().decode(JourneysResponse.self, from: fixture())
        guard case .ready(let journey) = JourneyMapper.map(response) else {
            return XCTFail("Expected a ready journey")
        }

        XCTAssertEqual(journey.durationMinutes, 28)
        XCTAssertEqual(journey.legs.map(\.mode), ["rail", "boat"])
        XCTAssertEqual(journey.freshness.normalizedStatus, "scheduled")
        XCTAssertTrue(journey.freshness.displayMessage.contains("live feed is unavailable"))
    }

    func testUnknownFreshnessDegradesToUnavailable() throws {
        let response = try JSONDecoder().decode(
            JourneysResponse.self,
            from: fixture(status: "future-status")
        )
        guard case .ready(let journey) = JourneyMapper.map(response) else {
            return XCTFail("Expected a ready journey")
        }
        XCTAssertEqual(journey.freshness.normalizedStatus, "unavailable")
    }

    func testEmptyResponseMapsToUnavailable() throws {
        let response = try JSONDecoder().decode(
            JourneysResponse.self,
            from: Data(#"{"journeys":[]}"#.utf8)
        )
        XCTAssertEqual(JourneyMapper.map(response), .unavailable)
    }

    private func fixture(status: String = "scheduled") -> Data {
        Data(
            """
            {
              "journeys": [{
                "id": "pilot-siam-icon-siam",
                "duration_minutes": 28,
                "transfers": 1,
                "freshness": {
                  "status": "\(status)",
                  "message_en": "Timetable estimate — live feed is unavailable."
                },
                "legs": [
                  {
                    "mode": "rail", "operator": "BTS", "service": "Silom Line",
                    "from": {"id": "siam", "name_th": "สยาม", "name_en": "Siam"},
                    "to": {"id": "saphan-taksin", "name_th": "สะพานตากสิน", "name_en": "Saphan Taksin"},
                    "duration_minutes": 16,
                    "freshness": {"status": "scheduled", "message_en": "Timetable estimate"}
                  },
                  {
                    "mode": "boat", "operator": "Chao Phraya public boat", "service": "Public boat",
                    "from": {"id": "saphan-taksin", "name_th": "สะพานตากสิน", "name_en": "Saphan Taksin"},
                    "to": {"id": "icon-siam", "name_th": "ไอคอนสยาม", "name_en": "ICONSIAM"},
                    "duration_minutes": 12,
                    "freshness": {"status": "scheduled", "message_en": "Timetable estimate"}
                  }
                ]
              }]
            }
            """.utf8
        )
    }
}
