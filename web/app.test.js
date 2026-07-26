import test from "node:test";
import assert from "node:assert/strict";
import { normalizeFreshness, summarizeJourney } from "./app.js";

test("unknown freshness statuses are safe and never presented as live", () => {
  const result = normalizeFreshness({ status: "mysterious" });
  assert.equal(result.status, "unavailable");
  assert.equal(result.label, "Feed unavailable");
  assert.equal(result.isWarning, true);
});

test("scheduled BAR-7 journey maps to useful route summary", () => {
  const result = summarizeJourney({
    duration_minutes: 28,
    transfers: 1,
    freshness: { status: "scheduled", message_en: "Timetable estimate — live feed is unavailable." },
    legs: [
      {
        mode: "rail", operator: "BTS", service: "Silom Line", duration_minutes: 16,
        from: { name_en: "Siam", name_th: "สยาม" }, to: { name_en: "Saphan Taksin", name_th: "สะพานตากสิน" },
        freshness: { status: "scheduled" }, instruction_en: "Take the BTS Silom Line to Saphan Taksin.",
      },
      {
        mode: "boat", operator: "Chao Phraya public boat", service: "Selected public boat connection", duration_minutes: 12,
        from: { name_en: "Saphan Taksin", name_th: "สะพานตากสิน" }, to: { name_en: "ICONSIAM", name_th: "ไอคอนสยาม" },
        freshness: { status: "scheduled" }, instruction_en: "Transfer to the selected public boat at Sathorn Pier.",
      },
    ],
  });
  assert.equal(result.duration, 28);
  assert.equal(result.transfers, 1);
  assert.deepEqual(result.legs.map((leg) => leg.mode), ["rail", "boat"]);
  assert.equal(result.freshness.status, "scheduled");
  assert.match(result.freshness.message, /live feed is unavailable/);
});

test("empty or malformed journeys map to unavailable", () => {
  assert.equal(summarizeJourney({ legs: [] }), null);
  assert.equal(summarizeJourney(null), null);
});
