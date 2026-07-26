package com.barkus.rotduam

import org.json.JSONObject

object JourneyMapper {
    private val knownStatuses = setOf("live", "estimated", "scheduled", "stale", "unavailable")

    fun places(json: String): List<Place> {
        val rows = JSONObject(json).optJSONArray("places") ?: return emptyList()
        return (0 until rows.length()).map { place(rows.getJSONObject(it)) }
    }

    fun result(json: String): RouteResultState = runCatching {
        result(JSONObject(json))
    }.getOrDefault(RouteResultState.Unavailable)

    private fun result(root: JSONObject): RouteResultState {
        val journeys = root.optJSONArray("journeys")
            ?: return RouteResultState.Unavailable
        if (journeys.length() == 0) return RouteResultState.Unavailable
        val row = journeys.getJSONObject(0)
        val legsJson = row.optJSONArray("legs")
            ?: return RouteResultState.Unavailable
        val legs = (0 until legsJson.length()).mapNotNull { index ->
            val leg = legsJson.getJSONObject(index)
            val from = leg.optJSONObject("from")?.let(::place) ?: return@mapNotNull null
            val to = leg.optJSONObject("to")?.let(::place) ?: return@mapNotNull null
            val durationMinutes = leg.positiveInt("duration_minutes")
                ?: return@mapNotNull null
            Leg(
                mode = leg.optString("mode", "unknown"),
                operator = leg.optString("operator", ""),
                service = leg.optString("service", ""),
                from = from,
                to = to,
                durationMinutes = durationMinutes,
                freshness = freshness(leg.optJSONObject("freshness")),
            )
        }
        if (legs.isEmpty() || legs.size != legsJson.length()) return RouteResultState.Unavailable
        val durationMinutes = row.positiveInt("duration_minutes")
            ?: return RouteResultState.Unavailable
        val transfers = row.nonNegativeInt("transfers")
            ?: return RouteResultState.Unavailable
        return RouteResultState.Ready(
            Journey(
                id = row.optString("id"),
                durationMinutes = durationMinutes,
                transfers = transfers,
                freshness = freshness(row.optJSONObject("freshness")),
                legs = legs,
            )
        )
    }

    private fun JSONObject.positiveInt(key: String): Int? =
        takeIf { has(key) && !isNull(key) }?.optInt(key, -1)?.takeIf { it > 0 }

    private fun JSONObject.nonNegativeInt(key: String): Int? =
        takeIf { has(key) && !isNull(key) }?.optInt(key, -1)?.takeIf { it >= 0 }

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
