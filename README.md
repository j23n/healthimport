# Health importer

Reads an Apple Health export and writes it back into Health on an iPhone.

**Status: before the first version.** The app hasn't been tried on a real iPhone with a real export. What exists:

- **The app** ([App](App)) reads an export, shows what it will restore, all of it or one month, writes it into Health and can remove all of it again.
- **The export check** ([tools/export-check](tools/export-check)) tells you whether the importer will handle everything in your export, without showing anyone your data.
- **The probe** ([Probe](Probe)) is a test app that saves one made-up record of each type in the iOS Simulator, to find out what HealthKit accepts. It also tries repeated records, overlapping steps, groups, a workout with a route, and removing everything again. At the end it imports a made-up export twice and undoes it.
- **The plan** ([Sources/ImportPlan](Sources/ImportPlan)) reads an export and decides what happens to each record. `swift run -c release import-plan export.zip` shows the result, without Health and without writing anything. It names the kinds of data you have, so keep its output to yourself. `--day 2026-05-03` shows one day's totals instead, to compare with what Health shows for that day. `--check-overlaps` compares each day's active energy with the Move ring in the export, which Apple has settled across devices. It prints percentages only, so its output is safe to share.
- **The writer** ([Sources/ImportRun](Sources/ImportRun), [Sources/HealthWriter](Sources/HealthWriter)) saves measurements, blood pressure, food, hearing tests, prescriptions for glasses and contact lenses, and workouts with their routes into Health. The probe tries it with a made-up export.

## What the plan decides

- **What HealthKit doesn't let apps save is left out,** with the reason.
- **One device counts for each moment.** Health adds up everything one app saved, so steps from an iPhone and a Watch would count twice. This holds for steps, distances, energy, flights, pushes and swimming strokes. The Watch wins, then the iPhone, then the app with the most records. Where the Watch covers only part of an iPhone's record, the rest of it stays, with its share of the value by time. What was typed in by hand always stays.
- **Blood pressure and food are restored as groups.** The export repeats their parts as single records, and those copies aren't written again. When a group can't be restored, its parts are restored on their own.
- **Workouts get their measurements back.** An export doesn't say which records belong to a workout. The importer writes workouts last and gives each one the records of its time that it has saved: for distance and energy those of the device that counts, for the rest those of the workout's own source. HealthKit adds up the totals from them. What was recorded during a pause stays in Health, but HealthKit doesn't count it for the workout. A total without any record behind it stays as a note.
- **The single heartbeats behind a heart rate variability aren't written.** The value itself is. The export gives these beats only a time of day, written the way the phone's region does. A prescription's photo isn't in an export at all.
- **Every record gets an identifier made from its contents,** so importing twice changes nothing. A new unit for a type, chosen in Health between two exports, changes its records' identifiers.
- **One month can come first.** It holds what starts in that month, in the time zone of the export, and what the devices share is decided from the whole export. Importing everything later writes the same records again, which changes nothing. A workout that runs past the end of a month only comes with everything, because some of its measurements would be missing before.
- **The original source, its version and the date of creation** become details of the record.

## How the writer works

- **In batches, with its place noted after each one,** so an import can continue after the app was stopped or the iPhone was locked.
- **A record that HealthKit refuses is set aside** with the reason. HealthKit saves all of a batch or none, so the writer halves a batch until it finds the record.
- **What another app or device already has in Health is skipped,** when type, time and value are the same.
- **Undo removes everything the importer wrote,** and nothing else. It goes year by year, so it can be started again when the iPhone locks itself in between.

Nothing here connects to a network.

## Getting started

You need a Mac with Xcode 26 and XcodeGen (`brew install xcodegen`).

```sh
git pull
xcodegen
open HealthImport.xcodeproj
```

Then build in Xcode. The scheme HealthImport is the app, and HealthProbe the probe. With the launch argument `-demo`, a Debug build in the Simulator imports a made-up export. `make screens` does that by itself and takes a picture of each screen. `make probe` runs the probe and prints where HealthKit and [coverage.json](Sources/Coverage/coverage.json) disagree. `make help` lists the other commands.

## Sources

The identifier, unit and value lists in `coverage.json` are derived from [@kingstinct/react-native-healthkit](https://github.com/kingstinct/react-native-healthkit) (MIT, © 2020 Robert Herber) and Apple's documentation. The probe's way through the permission sheet follows [XCTHealthKit](https://github.com/StanfordBDHG/XCTHealthKit) (MIT, © 2022 Stanford University).

## License

[MPL 2.0](LICENSE)
