# Health importer

Reads an Apple Health export and writes it back into Health on an iPhone.

**Status: before the first version.** The importer itself isn't built. What exists:

- **The export check** ([tools/export-check](tools/export-check)) tells you whether the importer will handle everything in your export, without showing anyone your data.
- **The probe** ([Probe](Probe)) is a test app that saves one made-up record of each type in the iOS Simulator, to find out what HealthKit accepts. It also tries repeated records, overlapping steps, groups, a workout with a route, and removing everything again.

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
