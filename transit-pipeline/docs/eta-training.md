# ETA candidate training

Slice 3 is implemented in `pipeline.eta.training`. It consumes prediction-time
records joined to BAR-25 independent arrival labels and writes versioned,
checksum-protected candidate artifacts.

## Safety and reproducibility

- `feature_available_at` must be at or before `prediction_at`; `prediction_at`
  and `label_available_at` must be at or before the snapshot cutoff.
- Splits are chronological by whole `trip_group`. A trip/service instance can
  appear in exactly one of train, calibration, or test.
- Features are fitted on the training window only. Vehicle identity, rider
  data, raw coordinates, and operator ETA labels are not accepted fields.
- Training uses deterministic sorting and tie-breaking. For identical canonical
  input records, config, Python runtime, trainer version, and seed, model and
  evaluation JSON must be byte-identical (zero numeric tolerance).
- The snapshot records its query, source, and feature-schema versions. The
  manifest records dataset, model, evaluation, and file checksums.

The registry directory is content-addressed and creation fails if its candidate
version already exists. `verify_registry_artifact` detects later modification.
Back up the registry on write-once/object-lock storage in production for
filesystem-level immutability.

## Models and report

Training fits schedule, route/direction/stop/time-bucket median, robust
distance/speed baselines, plus dependency-free boosted decision-stump point,
10th-percentile, and 90th-percentile candidates. The interval is widened using
the held-out calibration window.

`evaluation.json` reports sample count, MAE, median absolute error, RMSE, bias,
p90 error, interval coverage, and lift for aggregate, horizon, mode, operator,
and route cohorts. Promotion gates are evaluated and recorded, but the artifact
is always written with `status: candidate` and `promotion_performed: false`.
Promotion is a separate audited Slice 5 operation.
