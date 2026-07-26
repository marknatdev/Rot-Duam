package com.barkus.rotduam

data class Place(
    val id: String,
    val nameThai: String,
    val nameEnglish: String,
) {
    val label: String get() = "$nameThai · $nameEnglish"
}

data class Freshness(
    val status: String,
    val messageEnglish: String,
)

data class Leg(
    val mode: String,
    val operator: String,
    val service: String,
    val from: Place,
    val to: Place,
    val durationMinutes: Int,
    val freshness: Freshness,
)

data class Journey(
    val id: String,
    val durationMinutes: Int,
    val transfers: Int,
    val freshness: Freshness,
    val legs: List<Leg>,
)

sealed interface RouteResultState {
    data object Idle : RouteResultState
    data object Loading : RouteResultState
    data object Unavailable : RouteResultState
    data class Ready(val journey: Journey) : RouteResultState
    data class Failed(val message: String) : RouteResultState
}
