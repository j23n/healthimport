# Health importer

Reads an Apple Health export and writes it back into Health on an iPhone.

**Status: before the first version.** There is no importer app yet. What exists:

- **The export check** ([tools/export-check](tools/export-check)) tells you whether the importer will handle everything in your export, without showing anyone your data.
- **The probe** ([Probe](Probe)) is a test app that saves one made-up record of each type in the iOS Simulator, to find out what HealthKit accepts. It also tries repeated records, overlapping steps, groups, a workout with a route, and removing everything again.
- **The plan** ([Sources/ImportPlan](Sources/ImportPlan)) reads an export and decides what happens to each record. `swift run -c release import-plan export.zip` shows the result, without Health and without writing anything. It names the kinds of data you have, so keep its output to yourself.

## What the plan decides

- **What HealthKit doesn't let apps save is left out,** with the reason.
- **One device counts for each moment.** Health adds up everything one app saved, so steps from an iPhone and a Watch would count twice. This holds for steps, distances, energy, flights, pushes and swimming strokes. The Watch wins, then the iPhone, then the app with the most records. Where the Watch covers only part of an iPhone's record, the rest of it stays, with its share of the value by time. What was typed in by hand always stays.
- **Blood pressure and food are restored as groups.** The export repeats their parts as single records, and those are left out.
- **Every record gets an identifier made from its contents,** so importing twice changes nothing. A new unit for a type, chosen in Health between two exports, changes its records' identifiers.
- **The original source, its version and the date of creation** become details of the record.

Nothing here connects to a network.

## Getting started

You need a Mac with Xcode 26 and XcodeGen (`brew install xcodegen`).

```sh
git pull
xcodegen
open HealthImport.xcodeproj
```

Then build in Xcode and run it in the Simulator. `make probe` does the same without Xcode's window, and prints where HealthKit and [coverage.json](Sources/Coverage/coverage.json) disagree. `make help` lists the other commands.

## Sources

The identifier, unit and value lists in `coverage.json` are derived from [@kingstinct/react-native-healthkit](https://github.com/kingstinct/react-native-healthkit) (MIT, © 2020 Robert Herber) and Apple's documentation. The probe's way through the permission sheet follows [XCTHealthKit](https://github.com/StanfordBDHG/XCTHealthKit) (MIT, © 2022 Stanford University).

## License

[MPL 2.0](LICENSE)
