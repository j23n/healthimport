@.apple-ci/claude/j23n.md
@.apple-ci/claude/apps.md

# Health importer

An iPhone app that reads an Apple Health export and writes it back into Health. README.md says what exists so far.

## Layout

| Path | What it is | Builds on Linux |
| --- | --- | --- |
| `Sources/Coverage/` | `coverage.json`, what the importer handles, and its Swift reader | Yes |
| `Sources/HealthExport/` | Reads the zip, the XML and the routes, as streams. Uses the system's zlib | Yes |
| `Sources/ImportPlan/` | Decides what happens to each record. Builds on `Coverage` and `HealthExport` | Yes |
| `Sources/ImportRun/` | Writes a plan into a `RecordStore`, in batches that can be continued. Builds on `ImportPlan` | Yes |
| `Sources/HealthWriter/` | Health as a `RecordStore`. The only module of the importer that uses HealthKit | No |
| `Sources/ObjCExceptions/` | Turns Objective-C exceptions into text | No |
| `Sources/import-plan/` | The command that shows a plan | Yes |
| `App/` | The app: its model, its screens and a UI test that goes the whole way | No |
| `Probe/` | A test app that finds out what HealthKit lets an app save | No |
| `tools/export-check/` | The check a person runs on their own export (its README) | Yes |
| `tools/test_agreement.py` | Holds the plan to the export check's counts | Yes |
| `tools/probe_report.py` | Compares the probe's report with `coverage.json` | Yes |

## Rules

- **Never ask for, read or commit a real export,** or anything from one. Work from `share.txt`, which the export check writes for that. Fixtures are made up (`tools/export-check/make_sample.py`).
- **`coverage.json` is the one list of what's handled.** The importer and the export check both read it. A type's `write` comes from Apple's documentation or from the probe, never from a guess.
- **`share.txt` never holds personal data.** A new check adds its text to the test with the marker text in every personal field.
- **HealthKit raises Objective-C exceptions** for types an app can't write and units it can't read. Call it through `catching` (`HealthWriter`) or `HIExceptionReason` wherever the input comes from an export.
- **The probe signs itself to run locally,** without a team, because HealthKit needs the entitlement. It runs in the Simulator only, never on a device with real data.
- **A record's identifier is a contract.** Changing `Fingerprint` makes every earlier import count as new. The `OriginKey` names are in people's Health data, so they stay too.
- **A made-up export goes through Health on every Mac run.** `make probe` imports it twice, compares the steps with the plan and undoes it, and fails when any of that is wrong.
- **An export never fits in memory.** Read it with `items()`, and keep only what a decision needs.
- **The person sees the plan before anything is written,** and everything written can be removed again.
- **`-demo` imports a made-up export** into the Simulator's Health, in Debug builds only. `make screens` goes the whole way with it and keeps a picture of each screen in `.build/probe/screens`. Look at them after changing a view.
- **Workouts are written last,** because they take records that are already in Health.
