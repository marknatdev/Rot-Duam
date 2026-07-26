package com.barkus.rotduam

import android.app.Activity
import android.os.Bundle
import android.view.View
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.Spinner
import android.widget.TextView
import kotlin.concurrent.thread

class MainActivity : Activity() {
    private val api = JourneyApi()
    private lateinit var originSpinner: Spinner
    private lateinit var destinationSpinner: Spinner
    private lateinit var progress: ProgressBar
    private lateinit var result: TextView
    private var originPlaces: List<Place> = emptyList()
    private var destinationPlaces: List<Place> = emptyList()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(36, 40, 36, 40)
        }
        content.addView(title("Rot Duam · รถด่วน", 28f))
        content.addView(body("Bangkok public-transit pilot. Times clearly show their data source."))

        val originQuery = EditText(this).apply {
            hint = "Origin / ต้นทาง (try Siam)"
            setText("Siam")
        }
        content.addView(originQuery)
        content.addView(Button(this).apply {
            text = "Search origin"
            setOnClickListener { search(originQuery.text.toString(), true) }
        })
        originSpinner = Spinner(this)
        content.addView(originSpinner)

        val destinationQuery = EditText(this).apply {
            hint = "Destination / ปลายทาง (try ICONSIAM)"
            setText("ICONSIAM")
        }
        content.addView(destinationQuery)
        content.addView(Button(this).apply {
            text = "Search destination"
            setOnClickListener { search(destinationQuery.text.toString(), false) }
        })
        destinationSpinner = Spinner(this)
        content.addView(destinationSpinner)

        content.addView(Button(this).apply {
            text = "Find a route / ค้นหาเส้นทาง"
            setOnClickListener { plan() }
        })
        progress = ProgressBar(this).apply { visibility = View.GONE }
        content.addView(progress)
        result = body("Search and select an origin and destination.")
        content.addView(result)

        setContentView(ScrollView(this).apply { addView(content) })
        search("Siam", true)
        search("ICONSIAM", false)
    }

    private fun search(query: String, origin: Boolean) = background {
        val places = api.search(query)
        runOnUiThread {
            val adapter = ArrayAdapter(
                this,
                android.R.layout.simple_spinner_dropdown_item,
                places.map(Place::label),
            )
            if (origin) {
                originPlaces = places
                originSpinner.adapter = adapter
            } else {
                destinationPlaces = places
                destinationSpinner.adapter = adapter
            }
            if (places.isEmpty()) result.text = "No Bangkok pilot places matched that search."
        }
    }

    private fun plan() {
        val origin = originPlaces.getOrNull(originSpinner.selectedItemPosition)
        val destination = destinationPlaces.getOrNull(destinationSpinner.selectedItemPosition)
        if (origin == null || destination == null) {
            result.text = "Select both an origin and destination first."
            return
        }
        background {
            val state = api.plan(origin.id, destination.id)
            runOnUiThread { render(state) }
        }
    }

    private fun render(state: RouteResultState) {
        result.text = when (state) {
            RouteResultState.Idle -> "Choose a journey."
            RouteResultState.Loading -> "Finding a route…"
            RouteResultState.Unavailable ->
                "No supported pilot route. Live or scheduled data is unavailable for this pair."
            is RouteResultState.Failed -> "Could not load route: ${state.message}"
            is RouteResultState.Ready -> buildString {
                append("${state.journey.durationMinutes} min · ${state.journey.transfers} transfer\n")
                append("${state.journey.freshness.status.uppercase()}: ")
                append("${state.journey.freshness.messageEnglish}\n\n")
                state.journey.legs.forEach { leg ->
                    append("${leg.mode.uppercase()} · ${leg.operator} ${leg.service}\n")
                    append("${leg.from.label} → ${leg.to.label}\n")
                    append("${leg.durationMinutes} min · ${leg.freshness.status}\n\n")
                }
            }
        }
    }

    private fun background(operation: () -> Unit) {
        progress.visibility = View.VISIBLE
        thread {
            try {
                operation()
            } catch (error: Exception) {
                runOnUiThread {
                    result.text = "Could not reach Rot Duam. Check the backend and try again."
                }
            } finally {
                runOnUiThread { progress.visibility = View.GONE }
            }
        }
    }

    private fun title(value: String, size: Float) = TextView(this).apply {
        text = value
        textSize = size
    }

    private fun body(value: String) = TextView(this).apply {
        text = value
        textSize = 16f
        setPadding(0, 16, 0, 16)
    }
}
