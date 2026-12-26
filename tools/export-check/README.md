# Apple Health export check

Tells you whether the planned Apple Health importer handles everything in your export, without showing anyone your data.

```sh
python3 check_export.py ~/Downloads/export.zip
```

It needs Python 3.9 or later and nothing else. It has no network code and only reads the export. It takes the zip, the unpacked folder or `export.xml`, and writes two files into `export-check-results/`:

- **`share.txt`** is safe to send, and is also what appears on the screen. It lists only what the importer doesn't handle.
- **`private.txt`** is for you. It names every kind of data you have, with exact counts and the text behind each gap. Don't send it.

## What `share.txt` can contain

- Names from Apple's format that the importer doesn't know or can't handle, such as a new `HKQuantityTypeIdentifier…`.
- Rough counts: "1,000+", never the exact number.
- Fixed sentences from the checker.

It never contains values, dates, places, sources, devices, file names or free text. Types about reproductive health, symptoms, heart events, glucose and similar are never named, even when they have a gap. The names of types that are handled don't appear either.

One thing to look at before you send it: a type or detail that the importer has never seen is named, because that name is what's needed to support it. Leave a line out with `--hide G3,G5`.

## Files

| File | What it is |
| --- | --- |
| `check_export.py` | The checker |
| `coverage.json` | What the importer handles. The importer is planned to read the same file, so the two can't disagree. |
| `make_sample.py` | Writes a made-up export, with or without gaps |
| `test_check_export.py` | Tests, run with `python3 -m unittest`. One plants marker text in every personal field and proves that none of it reaches `share.txt` or the screen. |

"Handled" means the plan covers it. Whether HealthKit accepts each type still has to be confirmed on an iPhone.

The identifier, unit and value lists in `coverage.json` are derived from [@kingstinct/react-native-healthkit](https://github.com/kingstinct/react-native-healthkit) (MIT, © 2020 Robert Herber) and Apple's documentation.
