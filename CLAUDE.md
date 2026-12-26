@.apple-ci/claude/j23n.md
@.apple-ci/claude/apps.md

# Health importer

An iPhone app, planned, that reads an Apple Health export and writes it back into Health. README.md says what exists so far.

## Layout

| Path | What it is | Builds on Linux |
| --- | --- | --- |
| `Sources/Coverage/` | `coverage.json`, what the importer handles, and its Swift reader | Yes |
| `Probe/` | A test app that finds out what HealthKit lets an app save | No |
| `tools/export-check/` | The check a person runs on their own export (its README) | Yes |
| `tools/probe_report.py` | Compares the probe's report with `coverage.json` | Yes |

## Rules

- **Never ask for, read or commit a real export,** or anything from one. Work from `share.txt`, which the export check writes for that. Fixtures are made up (`tools/export-check/make_sample.py`).
- **`coverage.json` is the one list of what's handled.** The importer and the export check both read it. A type's `write` comes from Apple's documentation or from the probe, never from a guess.
- **`share.txt` never holds personal data.** A new check adds its text to the test with the marker text in every personal field.
- **HealthKit raises Objective-C exceptions** for types an app can't write and units it can't read. Call it through `HIExceptionReason` wherever the input comes from an export.
- **The probe signs itself to run locally,** without a team, because HealthKit needs the entitlement. It runs in the Simulator only, never on a device with real data.
