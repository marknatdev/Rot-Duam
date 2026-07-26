package com.barkus.rotduam

import org.json.JSONObject

object JourneyMapper {
    private val knownStatuses = setOf("live", "estimated", "scheduled", "stale", "unavailable")

    fun places(json: String): List<Place> {
        val rows = JSONObject(json).optJSONArray("places") ?: return emptyList()
        return (0 until rows.length()).map { place(rows.getJSONObject(it)) }
    }

    fun result(json: String): RouteResultState {
        val journeys = JSONObject(json).optJSONArray("journeys")
            ?: return RouteResultState.Unavailable
        if (journeys.length() == 0) return RouteResultState.Unavailable
        val row = journeys.getJSONObject(0)
        val legsJson = row.optJSONArray("legs")
            ?: return RouteResultState.Unavailable
        val legs = (0 until legsJson.length()).map { index ->
            val leg = legsJson.getJSONObject(index)
            Leg(
                mode = leg.optString("mode", "unknown"),
                operator = leg.optString("operator", ""),
                service = leg.optString("service", ""),
                from = place(leg.getJSONObject("from")),
                to = place(leg.getJSONObject("to")),
                durationMinutes = leg.optInt("duration_minutes"),
                freshness = freshness(leg.optJSONObject("freshness")),
            )
        }
        if (legs.isEmpty()) return RouteResultState.Unavailable
        return RouteResultState.Ready(
            Journey(
                id = row.optString("id"),
                durationMinutes = row.optInt("duration_minutes"),
                transfers = row.optInt("transfers"),
                freshness = freshness(row.optJSONObject("freshness")),
                legs = legs,
            )
        )
    }

    private fun place(row: JSONObject) = Place(
        id = row.optString("id"),
        nameThai = row.optString("name_th"),
        nameEnglish = row.optString("name_en"),
    )

    private fun freshness(row: JSONObject?): Freshness {
        val rawStatus = row?.optString("status") ?: "unavailable"
        val status = if (rawStatus in knownStatuses) rawStatus else "unavailable"
        val defaultMessage = when (status) {
            "live" -> "Live source"
            "estimated" -> "Estimated from recent observations"
            "scheduled" -> "Timetable estimate — live feed is unavailable."
            "stale" -> "Last update is stale; times may have changed."
            else -> "Transit feed is unavailable."
        }
        return Freshness(
            status = status,
            messageEnglish = row?.optString("message_en")?.takeIf { it.isNotBlank() }
                ?: defaultMessage,
        )
    }
}
