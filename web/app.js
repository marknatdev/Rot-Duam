const DEFAULT_API_BASE = "http://localhost:8080";
const params = typeof window !== "undefined" ? new URLSearchParams(window.location.search) : new URLSearchParams();
const API_BASE = (params.get("apiBase") || (typeof window !== "undefined" && window.ROTDUAM_API_BASE_URL) || DEFAULT_API_BASE).replace(/\/$/, "");

const state = {
  origin: null,
  destination: null,
  originResults: [],
  destinationResults: [],
  result: "idle",
  journey: null,
  error: "",
};

const KNOWN_STATUS = new Set(["live", "estimated", "scheduled", "stale", "unavailable"]);
const STATUS_COPY = {
  live: "Live source",
  estimated: "Estimated from recent observations",
  scheduled: "Scheduled estimate",
  stale: "Stale update",
  unavailable: "Feed unavailable",
};
const STATUS_FALLBACK = {
  live: "Live source.",
  estimated: "Estimated from recent observations.",
  scheduled: "Timetable estimate — live feed is unavailable.",
  stale: "The last update is stale; times may have changed.",
  unavailable: "Transit feed is unavailable.",
};

export function normalizeFreshness(freshness = {}) {
  const status = KNOWN_STATUS.has(freshness.status) ? freshness.status : "unavailable";
  return {
    status,
    label: STATUS_COPY[status],
    message: freshness.message_en || STATUS_FALLBACK[status],
    isWarning: status === "stale" || status === "unavailable",
  };
}

export function summarizeJourney(journey) {
  if (!journey || !Array.isArray(journey.legs) || journey.legs.length === 0) return null;
  return {
    duration: Number.isFinite(journey.duration_minutes) ? journey.duration_minutes : null,
    transfers: Number.isFinite(journey.transfers) ? journey.transfers : Math.max(0, journey.legs.length - 1),
    freshness: normalizeFreshness(journey.freshness),
    legs: journey.legs.map((leg) => ({
      mode: leg.mode || "unknown",
      operator: leg.operator || "Transit",
      service: leg.service || "Transit service",
      from: leg.from?.name_en || leg.from?.name_th || "Unknown stop",
      to: leg.to?.name_en || leg.to?.name_th || "Unknown stop",
      duration: Number.isFinite(leg.duration_minutes) ? leg.duration_minutes : null,
      instruction: leg.instruction_en || "Continue to the next stop.",
      freshness: normalizeFreshness(leg.freshness),
    })),
  };
}

async function getJson(path, query = {}) {
  const url = new URL(`${API_BASE}${path}`);
  Object.entries(query).forEach(([key, value]) => url.searchParams.set(key, value));
  const response = await fetch(url);
  if (!response.ok) throw new Error(`API request failed (${response.status})`);
  return response.json();
}

async function findPlaces(query) {
  if (query.trim().length < 2) return [];
  const data = await getJson("/api/v1/places", { q: query.trim() });
  return Array.isArray(data.places) ? data.places : [];
}

function placeLabel(place) {
  return place ? `${place.name_en} · ${place.name_th}` : "";
}

function escapeHTML(value) {
  return String(value ?? "").replace(/[&<>'"]/g, (character) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", "'": "&#39;", '"': "&quot;",
  }[character]));
}

function modeIcon(mode) {
  return { rail: "▰", boat: "≈", bus: "▤" }[mode] || "•";
}

function renderSuggestions(kind, results, visible = true) {
  const target = document.querySelector(`#${kind}-suggestions`);
  if (!target) return;
  target.innerHTML = results.length
    ? results.map((place) => `<button class="suggestion" type="button" data-place-kind="${kind}" data-place-id="${escapeHTML(place.id)}" role="option"><span class="suggestion-icon">⌖</span><span><span class="suggestion-name">${escapeHTML(place.name_en)}</span><span class="suggestion-thai">${escapeHTML(place.name_th)}</span></span></button>`).join("")
    : `<div class="suggestions-empty">No Bangkok core place found.</div>`;
  target.classList.toggle("is-visible", visible);
}

function freshnessHTML(value) {
  const freshness = normalizeFreshness(value);
  return `<div class="freshness${freshness.isWarning ? " is-warning" : ""}"><span class="freshness-icon" aria-hidden="true">${freshness.isWarning ? "!" : "◌"}</span><span><strong>${freshness.label}</strong><p>${escapeHTML(freshness.message)}</p></span></div>`;
}

function renderJourney(journey) {
  const summary = summarizeJourney(journey);
  if (!summary) return renderUnavailable("No supported pilot route was returned for these places.");
  const origin = journey.origin?.name_en || state.origin?.name_en || "Origin";
  const destination = journey.destination?.name_en || state.destination?.name_en || "Destination";
  const duration = summary.duration === null ? "—" : `${summary.duration} min`;
  const transferLabel = summary.transfers === 1 ? "1 transfer" : `${summary.transfers} transfers`;
  return `<div class="route-card card"><div class="route-topline"><div><p class="section-kicker">02 / Suggested journey</p><h2>${escapeHTML(origin)} <span aria-hidden="true">→</span> ${escapeHTML(destination)}</h2><p>One simple plan across the city.</p></div><span class="route-chip">Pilot route</span></div><div class="journey-metrics"><div class="metric"><strong>${duration}</strong><small>Total time</small></div><div class="metric"><strong>${summary.transfers}</strong><small>${transferLabel}</small></div><div class="metric"><strong>${summary.legs.length}</strong><small>Legs</small></div></div>${freshnessHTML(journey.freshness)}<div class="legs">${summary.legs.map((leg) => `<article class="leg"><span class="leg-icon ${escapeHTML(leg.mode)}" aria-hidden="true">${modeIcon(leg.mode)}</span><div class="leg-main"><p class="leg-mode">${escapeHTML(leg.mode)} · ${escapeHTML(leg.operator)}</p><p class="leg-service">${escapeHTML(leg.service)}</p><p class="leg-path">${escapeHTML(leg.from)} <span aria-hidden="true">→</span> ${escapeHTML(leg.to)}</p><p class="leg-instruction">${escapeHTML(leg.instruction)}</p></div><span class="leg-duration">${leg.duration === null ? "—" : `${leg.duration} min`}</span></article>`).join("")}</div></div>`;
}

function renderUnavailable(message = "No supported pilot route or transit feed is available for this pair.") {
  return `<div class="unavailable-card card"><p class="section-kicker">02 / Route unavailable</p><span class="unavailable-icon" aria-hidden="true">!</span><h2>Nothing reliable<br />for this trip yet.</h2><p>${escapeHTML(message)} We’ll keep this state explicit instead of inventing a live status.</p></div>`;
}

function renderError(message) {
  return `<div class="unavailable-card card"><p class="section-kicker">02 / Could not connect</p><span class="unavailable-icon" aria-hidden="true">↯</span><h2>The route service<br />is taking a break.</h2><p>${escapeHTML(message)} Check that the pilot API is running, then try again.</p></div>`;
}

function renderLoading() {
  return `<div class="route-card route-loading card"><div><div class="loading-ring" aria-hidden="true"></div><p class="loading-copy">Finding a clear way across Bangkok…</p></div></div>`;
}

function renderResult() {
  const target = document.querySelector("#result-column");
  if (!target) return;
  if (state.result === "loading") target.innerHTML = renderLoading();
  else if (state.result === "ready") target.innerHTML = renderJourney(state.journey);
  else if (state.result === "unavailable") target.innerHTML = renderUnavailable();
  else if (state.result === "error") target.innerHTML = renderError(state.error);
}

function setFormError(message = "") {
  const target = document.querySelector("#form-error");
  if (!target) return;
  target.textContent = message;
  target.hidden = !message;
}

function setInput(kind, place) {
  const input = document.querySelector(`#${kind}-input`);
  state[kind] = place;
  if (input) input.value = placeLabel(place);
  renderSuggestions(kind, [], false);
}

async function searchFor(kind) {
  const input = document.querySelector(`#${kind}-input`);
  if (!input) return;
  const query = input.value;
  if (state[kind] && placeLabel(state[kind]) !== query) state[kind] = null;
  try {
    const results = await findPlaces(query);
    state[`${kind}Results`] = results;
    renderSuggestions(kind, results, document.activeElement === input);
  } catch {
    state[`${kind}Results`] = [];
    renderSuggestions(kind, [], document.activeElement === input);
  }
}

async function chooseDefaults() {
  const [originResults, destinationResults] = await Promise.all([findPlaces("Siam"), findPlaces("ICONSIAM")]);
  state.originResults = originResults;
  state.destinationResults = destinationResults;
  state.origin = originResults[0] || null;
  state.destination = destinationResults[0] || null;
  document.querySelector("#origin-input").value = placeLabel(state.origin) || "Siam";
  document.querySelector("#destination-input").value = placeLabel(state.destination) || "ICONSIAM";
}

async function plan() {
  setFormError();
  if (!state.origin || !state.destination) {
    setFormError("Choose a starting point and destination from the Bangkok core suggestions.");
    return;
  }
  if (state.origin.id === state.destination.id) {
    setFormError("Starting point and destination need to be different.");
    return;
  }
  state.result = "loading";
  renderResult();
  document.querySelector("#plan-button").disabled = true;
  try {
    const data = await getJson("/api/v1/plan", { origin_id: state.origin.id, destination_id: state.destination.id });
    state.journey = data.journeys?.[0] || null;
    state.result = state.journey ? "ready" : "unavailable";
  } catch (error) {
    state.error = error.message || "The route API is unavailable.";
    state.result = "error";
  } finally {
    document.querySelector("#plan-button").disabled = false;
    renderResult();
  }
}

function swapPlaces() {
  const oldOrigin = state.origin;
  state.origin = state.destination;
  state.destination = oldOrigin;
  const originInput = document.querySelector("#origin-input");
  const destinationInput = document.querySelector("#destination-input");
  originInput.value = placeLabel(state.origin);
  destinationInput.value = placeLabel(state.destination);
  state.result = "idle";
  document.querySelector("#result-column").innerHTML = `<div class="result-placeholder card"><div class="placeholder-orbit" aria-hidden="true"><span></span><i></i></div><p class="section-kicker">02 / Your route</p><h2>Ready for a<br />new direction.</h2><p>Tap “Find my route” to check the supported Bangkok pilot corridor.</p></div>`;
}

function bindField(kind) {
  const input = document.querySelector(`#${kind}-input`);
  input.addEventListener("focus", () => renderSuggestions(kind, state[`${kind}Results`], true));
  input.addEventListener("input", () => { searchFor(kind); });
  input.addEventListener("blur", () => setTimeout(() => renderSuggestions(kind, [], false), 150));
}

export function initApp() {
  if (typeof document === "undefined") return;
  bindField("origin");
  bindField("destination");
  document.querySelector("#planner-form").addEventListener("submit", (event) => { event.preventDefault(); plan(); });
  document.querySelector("#swap-button").addEventListener("click", swapPlaces);
  document.querySelector("#quick-route").addEventListener("click", async () => { await chooseDefaults(); await plan(); });
  document.addEventListener("click", (event) => {
    const choice = event.target.closest("[data-place-kind]");
    if (!choice) return;
    const kind = choice.dataset.placeKind;
    const place = state[`${kind}Results`].find((item) => item.id === choice.dataset.placeId);
    if (place) setInput(kind, place);
  });
  chooseDefaults().then(plan).catch((error) => {
    state.result = "error";
    state.error = error.message || "The route API is unavailable.";
    renderResult();
  });
}

if (typeof document !== "undefined") initApp();
