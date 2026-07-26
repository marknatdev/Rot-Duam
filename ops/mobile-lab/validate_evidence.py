#!/usr/bin/env python3
"""Validate a BAR-23 signed-device evidence manifest without reading secrets."""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path
from typing import Any


LANES = {
    "android-low-api29",
    "android-mid",
    "android-high",
    "ios-oldest-16",
    "ios-mid",
    "ios-current",
}
SCENARIOS = {
    "cold-start",
    "map-usability",
    "thai-search",
    "text-200",
    "screen-reader",
    "notification-cold-link",
    "reconnect-fallback",
    "battery",
    "network",
    "credential-negative",
    "secret-scan",
    "install-signature",
}
CREDENTIALS = {"android", "ios", "bar7_server"}
HEX_40 = re.compile(r"^[0-9a-f]{40}$")
HEX_64 = re.compile(r"^[0-9a-f]{64}$")
PLACEHOLDER = re.compile(r"replace|placeholder|example|^0+$", re.IGNORECASE)


def _non_placeholder(value: Any) -> bool:
    return isinstance(value, str) and bool(value.strip()) and not PLACEHOLDER.search(value)


def _safe_evidence_path(root: Path, value: Any) -> Path | None:
    if not isinstance(value, str) or not value:
        return None
    candidate = Path(value)
    if candidate.is_absolute() or ".." in candidate.parts:
        return None
    resolved = (root / candidate).resolve()
    try:
        resolved.relative_to(root.resolve())
    except ValueError:
        return None
    return resolved


def _number_at_least(
    metrics: Any, field: str, minimum: float, prefix: str, errors: list[str]
) -> None:
    value = metrics.get(field) if isinstance(metrics, dict) else None
    if not isinstance(value, (int, float)) or isinstance(value, bool) or value < minimum:
        errors.append(f"{prefix}.metrics.{field} must be >= {minimum}")


def _number_at_most(
    metrics: Any, field: str, maximum: float, prefix: str, errors: list[str]
) -> None:
    value = metrics.get(field) if isinstance(metrics, dict) else None
    if not isinstance(value, (int, float)) or isinstance(value, bool) or value > maximum:
        errors.append(f"{prefix}.metrics.{field} must be <= {maximum}")


def _validate_metrics(
    lane: str, scenario_id: str, scenario: dict[str, Any], prefix: str, errors: list[str]
) -> None:
    metrics = scenario.get("metrics")
    if not isinstance(metrics, dict):
        errors.append(f"{prefix}.metrics must be an object")
        return
    if scenario_id == "cold-start":
        _number_at_least(metrics, "samples", 5, prefix, errors)
        maximum = 2.5 if lane.startswith("ios-") else 3.0
        _number_at_most(metrics, "p75_seconds", maximum, prefix, errors)
    elif scenario_id == "map-usability":
        _number_at_least(metrics, "samples", 5, prefix, errors)
        _number_at_most(metrics, "p75_seconds", 2.5, prefix, errors)
        _number_at_most(metrics, "max_sustained_frozen_frame_ms", 700, prefix, errors)
    elif scenario_id == "thai-search":
        _number_at_least(metrics, "samples", 1, prefix, errors)
        _number_at_most(metrics, "p95_seconds", 1.5, prefix, errors)
        _number_at_most(metrics, "failed_expected_results", 0, prefix, errors)
    elif scenario_id == "text-200":
        _number_at_most(metrics, "lost_actions", 0, prefix, errors)
        _number_at_most(metrics, "critical_clipped_strings", 0, prefix, errors)
    elif scenario_id == "screen-reader":
        _number_at_most(metrics, "critical_issues", 0, prefix, errors)
        _number_at_most(metrics, "high_issues", 0, prefix, errors)
    elif scenario_id == "battery":
        _number_at_least(metrics, "duration_minutes", 60, prefix, errors)
        _number_at_most(metrics, "percentage_points_per_hour_above_idle", 5, prefix, errors)
    elif scenario_id == "network":
        _number_at_least(metrics, "duration_minutes", 60, prefix, errors)
        _number_at_most(metrics, "mb_per_hour", 5, prefix, errors)


def validate(data: Any, manifest_path: Path) -> list[str]:
    errors: list[str] = []
    if not isinstance(data, dict):
        return ["manifest root must be an object"]

    if data.get("schema_version") != 1:
        errors.append("schema_version must equal 1")
    if not _non_placeholder(data.get("run_id")):
        errors.append("run_id must be a non-placeholder string")
    if not isinstance(data.get("source_commit"), str) or not HEX_40.fullmatch(
        data["source_commit"]
    ):
        errors.append("source_commit must be a lowercase 40-character Git SHA")
    elif PLACEHOLDER.search(data["source_commit"]):
        errors.append("source_commit must not be a placeholder")
    for timestamp in ("started_at", "completed_at"):
        if not _non_placeholder(data.get(timestamp)):
            errors.append(f"{timestamp} must be a non-placeholder ISO-8601 value")

    credentials = data.get("credentials")
    if not isinstance(credentials, dict):
        errors.append("credentials must be an object")
    else:
        if set(credentials) != CREDENTIALS:
            errors.append(f"credentials must contain exactly {sorted(CREDENTIALS)}")
        for name in CREDENTIALS:
            item = credentials.get(name)
            if not isinstance(item, dict):
                errors.append(f"credentials.{name} must be an object")
                continue
            if not _non_placeholder(item.get("secret_ref")):
                errors.append(
                    f"credentials.{name}.secret_ref must be a non-placeholder reference"
                )
            for flag in (
                "api_restricted",
                "application_restricted",
                "negative_test_passed",
            ):
                if item.get(flag) is not True:
                    errors.append(f"credentials.{name}.{flag} must be true")

    devices = data.get("devices")
    if not isinstance(devices, list):
        return errors + ["devices must be an array"]
    by_lane = {
        device.get("lane"): device
        for device in devices
        if isinstance(device, dict) and isinstance(device.get("lane"), str)
    }
    if len(devices) != len(LANES) or set(by_lane) != LANES:
        errors.append(f"devices must contain each required lane exactly once: {sorted(LANES)}")

    platform_artifacts: dict[str, tuple[str, str]] = {}
    root = manifest_path.parent
    for lane in sorted(LANES):
        device = by_lane.get(lane)
        if not isinstance(device, dict):
            continue
        prefix = f"devices[{lane}]"
        for field in ("model", "os_version", "app_version", "build_id"):
            if not _non_placeholder(device.get(field)):
                errors.append(f"{prefix}.{field} must be a non-placeholder string")
        build_id = device.get("build_id")
        digest = device.get("artifact_sha256")
        if not isinstance(digest, str) or not HEX_64.fullmatch(digest):
            errors.append(f"{prefix}.artifact_sha256 must be a lowercase SHA-256")
        elif PLACEHOLDER.search(digest):
            errors.append(f"{prefix}.artifact_sha256 must not be a placeholder")
        if _non_placeholder(build_id) and isinstance(digest, str) and HEX_64.fullmatch(digest):
            platform = "android" if lane.startswith("android-") else "ios"
            artifact = (build_id, digest)
            expected = platform_artifacts.setdefault(platform, artifact)
            if artifact != expected:
                errors.append(
                    f"{prefix} must use the same build_id and artifact_sha256 as "
                    f"the other {platform} lanes"
                )
        if not _non_placeholder(device.get("signing_fingerprint")):
            errors.append(f"{prefix}.signing_fingerprint is required")
        if lane in {"android-low-api29", "android-mid"} and device.get("physical") is not True:
            errors.append(f"{prefix}.physical must be true for battery acceptance")
        if lane == "android-low-api29":
            if device.get("ram_gb") != 4:
                errors.append(f"{prefix}.ram_gb must equal the BAR-16 low-tier 4 GB")
            if "29" not in str(device.get("os_version", "")):
                errors.append(f"{prefix}.os_version must identify API 29")
        if lane == "ios-oldest-16" and "16" not in str(device.get("os_version", "")):
            errors.append(f"{prefix}.os_version must identify iOS 16")

        scenarios = device.get("scenarios")
        if not isinstance(scenarios, list):
            errors.append(f"{prefix}.scenarios must be an array")
            continue
        by_scenario = {
            scenario.get("id"): scenario
            for scenario in scenarios
            if isinstance(scenario, dict) and isinstance(scenario.get("id"), str)
        }
        if len(scenarios) != len(SCENARIOS) or set(by_scenario) != SCENARIOS:
            errors.append(
                f"{prefix}.scenarios must contain each scenario exactly once: "
                f"{sorted(SCENARIOS)}"
            )
        for scenario_id, scenario in by_scenario.items():
            scenario_prefix = f"{prefix}.scenarios[{scenario_id}]"
            if scenario.get("passed") is not True:
                errors.append(f"{scenario_prefix}.passed must be true")
            _validate_metrics(lane, scenario_id, scenario, scenario_prefix, errors)
            paths = scenario.get("evidence")
            if not isinstance(paths, list) or not paths:
                errors.append(f"{scenario_prefix}.evidence must be a non-empty array")
                continue
            for value in paths:
                evidence_path = _safe_evidence_path(root, value)
                if evidence_path is None:
                    errors.append(f"{scenario_prefix}.evidence contains an unsafe path")
                elif not evidence_path.is_file():
                    errors.append(f"{scenario_prefix}.evidence file is missing: {value}")

    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    args = parser.parse_args()
    try:
        data = json.loads(args.manifest.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        print(f"FAIL: cannot read manifest: {exc}", file=sys.stderr)
        return 2

    errors = validate(data, args.manifest)
    if errors:
        print(f"FAIL: {len(errors)} validation error(s)", file=sys.stderr)
        for error in errors:
            print(f"- {error}", file=sys.stderr)
        return 1
    print(
        f"PASS: BAR-23 manifest is complete "
        f"({len(LANES)} lanes, {len(LANES) * len(SCENARIOS)} scenario rows)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
