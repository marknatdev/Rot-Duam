package com.barkus.rotduam

import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

class JourneyApi(private val baseUrl: String = BuildConfig.API_BASE_URL) {
    fun search(query: String): List<Place> =
        JourneyMapper.places(get("/api/v1/places?q=${encode(query)}"))

    fun plan(originId: String, destinationId: String): RouteResultState =
        JourneyMapper.result(
            get(
                "/api/v1/plan?origin_id=${encode(originId)}" +
                    "&destination_id=${encode(destinationId)}"
            )
        )

    private fun get(path: String): String {
        val connection = URL(baseUrl.trimEnd('/') + path).openConnection() as HttpURLConnection
        connection.connectTimeout = 5_000
        connection.readTimeout = 8_000
        connection.requestMethod = "GET"
        return connection.use { current ->
            if (current.responseCode !in 200..299) {
                throw IllegalStateException("Server returned ${current.responseCode}")
            }
            current.inputStream.bufferedReader().use { it.readText() }
        }
    }

    private fun encode(value: String): String = URLEncoder.encode(value, Charsets.UTF_8.name())

    private inline fun <T> HttpURLConnection.use(block: (HttpURLConnection) -> T): T =
        try {
            block(this)
        } finally {
            disconnect()
        }
}
