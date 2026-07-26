package com.barkus.rotduam

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class JourneyMapperTest {
    @Test
    fun scheduledJourneyMapsLegsAndHonestFreshness() {
        val state = JourneyMapper.result(fixture(status = "scheduled"))

        assertTrue(state is RouteResultState.Ready)
        val journey = (state as RouteResultState.Ready).journey
        assertEquals(28, journey.durationMinutes)
        assertEquals(1, journey.transfers)
        assertEquals(listOf("rail", "boat"), journey.legs.map(Leg::mode))
        assertEquals(listOf(16, 12), journey.legs.map(Leg::durationMinutes))
        assertEquals("scheduled", journey.freshness.status)
        assertTrue(journey.freshness.messageEnglish.contains("live feed is unavailable"))
    }

    @Test
    fun unknownFreshnessDegradesToUnavailable() {
        val state = JourneyMapper.result(fixture(status = "future-status"))
        val journey = (state as RouteResultState.Ready).journey

        assertEquals("unavailable", journey.freshness.status)
    }

    @Test
    fun emptyJourneyBecomesUnavailableState() {
        assertEquals(RouteResultState.Unavailable, JourneyMapper.result("""{"journeys":[]}"""))
    }

    @Test
    fun malformedResponseBecomesUnavailableInsteadOfCrashing() {
        assertEquals(RouteResultState.Unavailable, JourneyMapper.result("""{"journeys":["""))
    }

    @Test
    fun incompleteJourneyDoesNotFabricateZeroMinuteData() {
        val incomplete = fixture(status = "scheduled")
            .replace("\"duration_minutes\": 28,", "")

        assertEquals(RouteResultState.Unavailable, JourneyMapper.result(incomplete))
    }

    private fun fixture(status: String) = """
        {
          "journeys": [{
            "id": "pilot-siam-icon-siam",
            "duration_minutes": 28,
            "transfers": 1,
            "freshness": {"status": "$status", "message_en": "Timetable estimate — live feed is unavailable."},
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
    """.trimIndent()
}
