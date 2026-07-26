import importlib.util
import json
import tempfile
import unittest
from pathlib import Path


MODULE_PATH = Path(__file__).with_name("validate_evidence.py")
SPEC = importlib.util.spec_from_file_location("validate_evidence", MODULE_PATH)
assert SPEC and SPEC.loader
VALIDATOR = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(VALIDATOR)


class EvidenceValidatorTest(unittest.TestCase):
    def test_example_is_intentionally_incomplete(self) -> None:
        path = Path(__file__).with_name("evidence-manifest.example.json")
        errors = VALIDATOR.validate(json.loads(path.read_text()), path)
        self.assertTrue(errors)
        self.assertTrue(any("scenarios" in error for error in errors))

    def test_complete_manifest_passes(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            devices = []
            for index, lane in enumerate(sorted(VALIDATOR.LANES), start=1):
                scenarios = []
                for scenario_id in sorted(VALIDATOR.SCENARIOS):
                    evidence = Path("raw") / f"{lane}_{scenario_id}.json"
                    (root / evidence).parent.mkdir(exist_ok=True)
                    (root / evidence).write_text("{}")
                    metrics = {}
                    if scenario_id == "cold-start":
                        metrics = {"samples": 5, "p75_seconds": 2.0}
                    elif scenario_id == "map-usability":
                        metrics = {
                            "samples": 5,
                            "p75_seconds": 2.0,
                            "max_sustained_frozen_frame_ms": 500,
                        }
                    elif scenario_id == "thai-search":
                        metrics = {
                            "samples": 20,
                            "p95_seconds": 1.0,
                            "failed_expected_results": 0,
                        }
                    elif scenario_id == "text-200":
                        metrics = {"lost_actions": 0, "critical_clipped_strings": 0}
                    elif scenario_id == "screen-reader":
                        metrics = {"critical_issues": 0, "high_issues": 0}
                    elif scenario_id == "battery":
                        metrics = {
                            "duration_minutes": 60,
                            "percentage_points_per_hour_above_idle": 4,
                        }
                    elif scenario_id == "network":
                        metrics = {"duration_minutes": 60, "mb_per_hour": 4}
                    scenarios.append(
                        {
                            "id": scenario_id,
                            "passed": True,
                            "metrics": metrics,
                            "evidence": [str(evidence)],
                        }
                    )
                device = {
                    "lane": lane,
                    "model": f"model-{index}",
                    "physical": True,
                    "os_version": "Android API 29" if lane == "android-low-api29" else (
                        "iOS 16" if lane == "ios-oldest-16" else "supported"
                    ),
                    "ram_gb": 4,
                    "app_version": "1.0.0",
                    "build_id": (
                        "android-build-1" if lane.startswith("android-") else "ios-build-1"
                    ),
                    "artifact_sha256": (
                        f"{1:064x}" if lane.startswith("android-") else f"{2:064x}"
                    ),
                    "signing_fingerprint": f"SHA256:fingerprint-{index}",
                    "scenarios": scenarios,
                }
                devices.append(device)

            data = {
                "schema_version": 1,
                "run_id": "lab-run-1",
                "source_commit": "1" * 40,
                "started_at": "2026-07-26T10:00:00+07:00",
                "completed_at": "2026-07-26T18:00:00+07:00",
                "credentials": {
                    name: {
                        "secret_ref": f"secret-store/{name}",
                        "api_restricted": True,
                        "application_restricted": True,
                        "negative_test_passed": True,
                    }
                    for name in VALIDATOR.CREDENTIALS
                },
                "devices": devices,
            }
            path = root / "evidence-manifest.json"
            path.write_text(json.dumps(data))
            self.assertEqual([], VALIDATOR.validate(data, path))

            data["devices"][0]["build_id"] = "different-build"
            errors = VALIDATOR.validate(data, path)
            self.assertTrue(any("same build_id and artifact_sha256" in error for error in errors))


if __name__ == "__main__":
    unittest.main()
