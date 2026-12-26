#!/usr/bin/env python3
"""Checks whether the Apple Health importer handles everything in an export.

    python3 check_export.py export.zip

Runs on your computer only: Python's standard library, no network access, and
the export is only read. It writes two files into ./export-check-results:

  share.txt    Safe to send. Lists only what the importer does NOT handle, as
               Apple's own format names and rough counts. Never a value, date,
               place, source, device, file name or text of yours.
  private.txt  For you. Names every data type you have, with exact counts.

What counts as handled is in coverage.json, which the importer reads too.
"""
import argparse
import json
import os
import re
import sys
import zipfile
from collections import Counter, defaultdict
from datetime import datetime
from xml.parsers import expat

HERE = os.path.dirname(os.path.abspath(__file__))
CHUNK = 1 << 20
HEADER_LIMIT = 1 << 22

DATE = re.compile(r"\d{4}-\d\d-\d\d \d\d:\d\d:\d\d [+-]\d{4}\Z")
NUMBER = re.compile(r"[+-]?(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?\Z")
APPLE_NAME = re.compile(r"_?HK[A-Za-z]+[A-Za-z0-9]*\Z")
FORMAT_NAME = re.compile(r"[A-Za-z]{1,60}\Z")
CONTROL = bytes(b for b in range(32) if b not in (9, 10, 13))
CONTROL_REF = re.compile(rb"&#(?:0*(?:[0-8]|1[124-9]|2[0-9]|3[01])|[xX]0*(?:[0-8bBcCeEfF]|1[0-9a-fA-F]));")


# Units: each one becomes a map of base dimensions, so "km/hr" and "m/s" match.

SIMPLE = {}
for _names, _dimension in [
    ("count % ", ""), ("s ms min hr h d", "time"), ("m ft in mi yd", "length"), ("g lb oz st", "mass"),
    ("J cal kcal Cal", "energy"), ("degC degF K", "temperature"), ("Pa mmHg cmAq atm inHg", "pressure"),
    ("L l fl_oz_us fl_oz_imp cup_us cup_imp pt_us pt_imp", "volume"), ("S", "conductance"),
    ("dBASPL dBHL", "sound"), ("IU", "iu"), ("W", "power"), ("V", "voltage"), ("lx", "light"),
    ("appleEffortScore", "effort"), ("D", "diopter"), ("deg rad", "angle"),
]:
    for _name in _names.split():
        SIMPLE[_name] = {_dimension: 1} if _dimension else {}
SIMPLE["Hz"] = {"time": -1}
PREFIXES = ("p", "n", "mc", "μ", "µ", "m", "c", "d", "da", "h", "k", "M", "G")
PREFIXED = {"m", "g", "J", "cal", "Pa", "L", "l", "S", "W", "V", "Hz", "lx", "s", "mol"}
MOL = re.compile(r"(.*mol)<[\d.]+>\Z")


def one_unit(token):
    if token in SIMPLE:
        return SIMPLE[token]
    match = MOL.match(token)
    if match:  # a molar mass turns moles into a mass
        return {"mass": 1} if match[1] == "mol" or match[1][:-3] in PREFIXES else None
    for prefix in PREFIXES:
        base = token[len(prefix):]
        if token.startswith(prefix) and base in PREFIXED and base != "mol":
            return SIMPLE[base]
    return None


def dimensions(unit):
    """The unit's dimensions as a frozenset, or None when it isn't understood.
    Everything after the first slash divides: "mL/min·kg" is mL/(min·kg)."""
    result = Counter()
    top, _, bottom = re.sub(r"\s", "", unit).partition("/")
    for part, sign in ((top, 1), (bottom, -1)):
        part = part.strip("()")
        if not part:
            if sign == 1:
                return None
            continue
        for token in re.split(r"[·*/]", part.replace("(", "").replace(")", "")):
            power = 1
            match = re.match(r"(.+?)\^(-?\d)\Z", token)
            if match:
                token, power = match[1], int(match[2])
            found = one_unit(token)
            if found is None:
                return None
            for name, count in found.items():
                result[name] += count * power * sign
    return frozenset((k, v) for k, v in result.items() if v)


# What may leave the computer.

def rough(count):
    """1,234 becomes "1,000+": exact counts can say something about a person."""
    if count < 10:
        return "fewer than 10"
    size = 10
    while size * 10 <= count:
        size *= 10
    return f"{size:,}+"


def apple_name(text):
    """Whether text has the form of one of Apple's identifiers."""
    return len(text) <= 90 and sum(c.isdigit() for c in text) <= 3 and bool(APPLE_NAME.match(text))


def shape(text):
    """Describes a value without showing any part of it."""
    if text is None:
        return "missing"
    if text == "":
        return "empty"
    if NUMBER.match(text):
        return "a number"
    if DATE.match(text):
        return "a date and time"
    if re.match(r"\S+ \S+\Z", text) and NUMBER.match(text.split()[0]):
        return "a number with a unit"
    return "text"


class Gap:
    def __init__(self, kind, public):
        self.kind, self.public, self.count = kind, public, 0
        self.examples = []  # for private.txt only

    @property
    def private(self):
        return "; ".join(self.examples)


KINDS = {
    "stopped": "The file could not be read to the end",
    "structure": "Parts of the format the importer does not know",
    "type": "Data types the importer does not know",
    "value": "Values the importer does not understand",
    "unit": "Units the importer does not understand",
    "metadata": "Extra details (metadata) the importer does not understand",
    "date": "Dates the importer does not understand",
    "workout": "Workout details the importer does not know",
    "file": "Files the importer does not know or cannot find",
}


class Checker:
    def __init__(self, coverage):
        self.types = coverage["types"]
        self.metadata = coverage["metadata"]
        self.versions = coverage["exportVersions"]
        self.workout_types = set(coverage["workoutTypes"])
        self.workout_events = set(coverage["workoutEvents"])
        self.attributes = {k: set(v["attributes"]) for k, v in coverage["structure"].items()}
        self.children = {k: set(v["children"]) for k, v in coverage["structure"].items()}
        self.gaps = {}
        self.seen = Counter()          # type or element -> how many
        self.status = Counter()        # yes / no / test / gap -> records
        self.type_status = {}
        self.stack = []
        self.version = None
        self.cleaned = 0
        self.custom_keys = Counter()
        self.private_keys = Counter()
        self.routes = []
        self.top_level = Counter()
        self.grouped = Counter()
        self.files = Counter()
        self.unit_cache = {}
        self.date_cache = {}

    # Gaps

    def gap(self, kind, public, private=None, count=1):
        entry = self.gaps.get((kind, public))
        if entry is None:
            entry = self.gaps[(kind, public)] = Gap(kind, public)
        entry.count += count
        private = private or public
        if len(entry.examples) < 5 and private not in entry.examples:
            entry.examples.append(private)

    def public_type(self, name):
        known = self.types.get(name)
        if known:
            return "a sensitive data type (name hidden)" if known.get("sensitive") else name
        if name in self.children:
            return name
        return name if apple_name(name) else "a data type with an unexpected name (hidden)"

    # Checks

    def date(self, text, where):
        if text is None:
            return
        if not DATE.match(text):
            self.gap("date", f"{where}: {shape(text)} in place of a date and time",
                     f"{where}: {text!r}")

    def unit(self, unit, where_public, where_private, expected=None):
        if unit in self.unit_cache:
            found = self.unit_cache[unit]
        else:
            found = self.unit_cache[unit] = dimensions(unit)
        if found is None:
            # A unit has no digits or free text, so one that does is not shown.
            safe = unit if re.match(r"[A-Za-z%·*/()_]{1,24}\Z", unit) else "a unit with an unexpected form (hidden)"
            self.gap("unit", f"{where_public}: {safe}", f"{where_private}: {unit!r}")
        elif expected is not None and found != expected:
            self.gap("unit", f"{where_public}: {unit} measures something else than expected",
                     f"{where_private}: {unit!r} measures something else than expected")

    def expected_dimensions(self, name):
        canonical = self.types[name].get("unit")
        key = ("canonical", name)
        if key not in self.unit_cache:
            self.unit_cache[key] = dimensions(canonical) if canonical else None
        return self.unit_cache[key]

    def number(self, text, where_public, where_private):
        if text is None or not NUMBER.match(text):
            self.gap("value", f"{where_public}: {shape(text)} in place of a number",
                     f"{where_private}: {text!r} in place of a number")

    def typed_value(self, name, a):
        known = self.types.get(name)
        public = self.public_type(name)
        if known is None:
            self.gap("type", public, repr(name))
            return
        kind = known["kind"]
        value = a.get("value")
        if kind == "quantity":
            self.number(value, public, name)
            if "unit" not in a:
                self.gap("unit", f"{public}: no unit", f"{name}: no unit")
            else:
                self.unit(a["unit"], public, name, self.expected_dimensions(name))
        elif kind == "category" and value is not None and value not in known["values"]:
            if known.get("sensitive"):
                shown = "a value it does not know (hidden)"
            else:
                shown = value if apple_name(value) else f"{shape(value)} it does not know"
            self.gap("value", f"{public}: {shown}", f"{name}: {value!r}")

    def metadata_entry(self, a):
        key, value = a.get("key", ""), a.get("value", "")
        if key.startswith("_HK"):
            self.private_keys[key] += 1
            return
        if not key.startswith("HK"):
            self.custom_keys[key] += 1
            return
        known = self.metadata.get(key) or self.metadata.get(key.replace("HKMetadataKey", "HK", 1))
        if known is None:
            self.gap("metadata", key if apple_name(key) else "a detail with an unexpected name (hidden)", repr(key))
            return
        kind = known["kind"]
        number, _, unit = value.partition(" ")
        if kind == "quantity":
            fine = bool(NUMBER.match(number)) and bool(unit)
            if fine:
                self.unit(unit, key, key)
        elif kind == "number":
            fine = bool(NUMBER.match(value))
        elif kind == "boolean":
            fine = value in ("0", "1")
        elif kind == "enum":
            fine = value.lstrip("-").isdigit() and int(value) in known["values"]
        elif kind == "date":
            fine = bool(DATE.match(value))
        else:
            fine = True
        if not fine:
            self.gap("metadata", f"{key}: {shape(value)}, but not one it knows", f"{key}: {value!r}")

    # Reading

    def start(self, name, attributes):
        parent = self.stack[-1] if self.stack else None
        self.stack.append(name)
        known = self.attributes.get(name)
        if known is None:
            shown = name if FORMAT_NAME.match(name) else "an element with an unexpected name (hidden)"
            names = [k if FORMAT_NAME.match(k) else "(hidden)" for k in sorted(attributes)]
            shown += f" (attributes: {', '.join(names)})" if names else ""
            self.gap("structure", f"element {shown}", f"element {name!r} with {sorted(attributes)}")
            if parent == "HealthData":
                self.seen[name] += 1
                self.status["gap"] += 1
            return
        if parent is not None and parent in self.children and name not in self.children[parent]:
            self.gap("structure", f"element {name} inside {parent}")
        for attribute in attributes:
            if attribute not in known:
                shown = attribute if FORMAT_NAME.match(attribute) else "an attribute with an unexpected name (hidden)"
                self.gap("structure", f"attribute {shown} on {name}",
                         f"attribute {attribute!r} on {name}")

        if name == "MetadataEntry":
            self.metadata_entry(attributes)
            return

        if name == "Record":
            self.record(parent, attributes)
        elif name in ("Correlation", "Audiogram", "VisionPrescription", "ClinicalRecord"):
            self.group(name, attributes)
        elif name == "Workout":
            self.count("Workout", "yes")
            self.workout(attributes)
        elif name == "WorkoutActivity":
            self.workout(attributes)
        elif name == "WorkoutEvent":
            kind = attributes.get("type")
            if kind not in self.workout_events:
                shown = kind if kind and apple_name(kind) else "hidden"
                self.gap("workout", f"workout event {shown}", f"workout event {kind!r}")
            self.date(attributes.get("date"), "WorkoutEvent date")
            if attributes.get("durationUnit"):
                self.unit(attributes["durationUnit"], "WorkoutEvent duration", "WorkoutEvent duration", frozenset({("time", 1)}))
        elif name == "WorkoutStatistics":
            self.statistics(attributes)
        elif name == "FileReference":
            self.routes.append(attributes.get("path", ""))
        elif name in ("ActivitySummary", "Me"):
            self.count(name, "no")
        elif name == "SensitivityPoint":
            for side in ("frequency", "leftEar", "rightEar"):
                if side + "Value" in attributes:
                    self.number(attributes[side + "Value"], f"SensitivityPoint {side}", f"SensitivityPoint {side}")
                    self.unit(attributes.get(side + "Unit", ""), f"SensitivityPoint {side}", f"SensitivityPoint {side}")

    def end(self, name):
        self.stack.pop()

    def count(self, name, status):
        self.seen[name] += 1
        self.type_status[name] = status
        self.status[status] += 1

    def span(self, name, a):
        start, end = a.get("startDate"), a.get("endDate")
        for text, which in ((start, "startDate"), (end, "endDate"), (a.get("creationDate"), "creationDate")):
            self.date(text, f"{name} {which}")
        if start is None or end is None:
            return
        if start[-5:] == end[-5:]:
            backwards = end < start
        else:
            try:
                form = "%Y-%m-%d %H:%M:%S %z"
                backwards = datetime.strptime(end, form) < datetime.strptime(start, form)
            except ValueError:
                return
        if backwards:
            self.gap("date", f"{name}: ends before it starts")

    def record(self, parent, a):
        kind = a.get("type", "")
        if parent == "Correlation":  # Apple repeats these as records of their own
            self.grouped[self.identity(a)] += 1
            return
        if kind.startswith(("HKQuantityTypeIdentifierDietary", "HKQuantityTypeIdentifierBloodPressure")):
            self.top_level[self.identity(a)] += 1
        known = self.types.get(kind)
        self.count(kind, known["write"] if known else "gap")
        self.typed_value(kind, a)
        self.span("Record", a)

    @staticmethod
    def identity(a):
        return hash((a.get("type"), a.get("sourceName"), a.get("startDate"), a.get("endDate"), a.get("value")))

    def group(self, name, a):
        if name == "Correlation":
            kind = a.get("type", "")
            known = self.types.get(kind)
            self.count(kind, known["write"] if known else "gap")
            if known is None:
                self.gap("type", self.public_type(kind), repr(kind))
        else:
            self.count(name, "no" if name == "ClinicalRecord" else "yes")
        self.span(name, a)

    def workout(self, a):
        kind = a.get("workoutActivityType")
        if kind is not None and kind not in self.workout_types:
            shown = kind if apple_name(kind) else "with an unexpected name (hidden)"
            self.gap("workout", f"workout type {shown}", f"workout type {kind!r}")
        for field, dimension in (("duration", "time"), ("totalDistance", "length"), ("totalEnergyBurned", "energy")):
            if field in a:
                self.number(a[field], f"Workout {field}", f"Workout {field}")
                self.unit(a.get(field + "Unit", ""), f"Workout {field}", f"Workout {field}", frozenset({(dimension, 1)}))
        self.span("Workout", a)

    def statistics(self, a):
        kind = a.get("type", "")
        if kind not in self.types:
            self.gap("workout", f"workout statistic {self.public_type(kind)}",
                     f"workout statistic {kind!r}")
            return
        public = f"workout statistic {self.public_type(kind)}"
        if "unit" in a:
            self.unit(a["unit"], public, f"workout statistic {kind}", self.expected_dimensions(kind))
        for field in ("average", "minimum", "maximum", "sum"):
            if field in a:
                self.number(a[field], public, f"workout statistic {kind}")

    # The format description at the top of the file holds no data of the
    # person's, and shows new parts of the format even when nothing uses them.

    def header(self, text):
        match = re.search(r"HealthKit Export Version:\s*(\d{1,3})", text)
        if match:
            self.version = int(match[1])
            if self.version not in self.versions:
                self.gap("structure", f"export version {self.version}")
        for name in re.findall(r"<!ELEMENT\s+(\w+)", text):
            if name not in self.attributes and FORMAT_NAME.match(name):
                self.gap("structure", f"element {name}, declared in the format", count=0)
        for name, body in re.findall(r"<!ATTLIST\s+(\w+)(.*?)>", text, re.S):
            for attribute in re.findall(r"^\s*(\w+)\s+CDATA", body, re.M):
                if name in self.attributes and attribute not in self.attributes[name] and FORMAT_NAME.match(attribute):
                    self.gap("structure", f"attribute {attribute} on {name}, declared in the format", count=0)

    def read(self, stream, size):
        parser = expat.ParserCreate("UTF-8")
        parser.buffer_text = True
        parser.StartElementHandler = self.start
        parser.EndElementHandler = self.end

        # Apple's DTD is malformed in some iOS versions, so it isn't parsed as XML.
        head = b""
        while b"<HealthData" not in head:
            chunk = stream.read(CHUNK)
            if not chunk or len(head) > HEADER_LIMIT:
                raise NotAnExport
            head += chunk
        at = head.index(b"<HealthData")
        self.header(head[:at].decode("utf-8", "replace"))
        chunk, done, shown = head[at:], at, -1
        try:
            while chunk:
                following = stream.read(CHUNK)
                done += len(chunk)
                if following:  # keep a character reference in one piece
                    cut = chunk.rfind(b"&", max(0, len(chunk) - 12))
                    if cut > 0:
                        done -= len(chunk) - cut
                        chunk, following = chunk[:cut], chunk[cut:] + following
                clean = chunk.translate(None, CONTROL)
                clean, references = CONTROL_REF.subn(b"", clean)
                self.cleaned += len(chunk) - len(clean) if clean != chunk else 0
                parser.Parse(clean, not following)
                percent = min(100, 100 * done // max(size, 1))
                if percent != shown and sys.stderr.isatty():
                    print(f"\rReading: {percent}%", end="", file=sys.stderr)
                    shown = percent
                chunk = following
        except expat.ExpatError as error:
            # expat's messages name the rule that was broken, never the text.
            percent = min(100, 100 * done // max(size, 1))
            self.gap("stopped", f"{expat.errors.messages[error.code]}, at about {percent}% of the file",
                     f"{expat.errors.messages[error.code]}, line {error.lineno}, column {error.offset}")
        finally:
            if sys.stderr.isatty():
                print("\r" + " " * 20 + "\r", end="", file=sys.stderr)


class NotAnExport(Exception):
    pass


# The files next to export.xml

GPX_TAGS = {"gpx", "metadata", "time", "trk", "name", "trkseg", "trkpt", "ele", "extensions", "speed", "course", "hAcc", "vAcc"}


def check_route(checker, stream):
    parser = expat.ParserCreate()
    points, times, unknown = 0, 0, set()
    inside = False

    def start(name, a):
        nonlocal points, times, inside
        if name not in GPX_TAGS:
            unknown.add(name)
        if name == "trkpt":
            points += 1
            inside = True
            if not all(NUMBER.match(a.get(k, "")) for k in ("lat", "lon")):
                checker.gap("file", "workout route: a point without a position")
        elif name == "time" and inside:
            times += 1

    def end(name):
        nonlocal inside
        if name == "trkpt":
            inside = False

    parser.StartElementHandler, parser.EndElementHandler = start, end
    try:
        parser.ParseFile(stream)
    except expat.ExpatError as error:
        checker.gap("file", f"workout route: {expat.errors.messages[error.code]}")
        return
    for name in unknown:
        shown = name if FORMAT_NAME.match(name) else "hidden"
        checker.gap("file", f"workout route: element {shown}", f"workout route: element {name!r}")
    if times < points:
        checker.gap("file", "workout route: points without a time")


def check_files(checker, names, main, open_file):
    base = main.rsplit("/", 1)[0] + "/" if "/" in main else ""
    routes = set()
    for name in names:
        if name.endswith("/") or name == main or "__MACOSX" in name or name.endswith(".DS_Store"):
            continue
        inside = name[len(base):] if name.startswith(base) else name
        folder = inside.split("/")[0] if "/" in inside else ""
        extension = os.path.splitext(name)[1].lower()
        if extension == ".gpx":
            checker.files["workout routes (restored)"] += 1
            routes.add(inside)
            with open_file(name) as stream:
                check_route(checker, stream)
        elif folder == "electrocardiograms" and extension == ".csv":
            checker.files["ECGs (HealthKit does not let apps save them)"] += 1
        elif folder == "clinical-records" and extension == ".json":
            checker.files["clinical records (HealthKit does not let apps save them)"] += 1
        elif extension == ".xml" and is_cda(open_file, name):
            checker.files["CDA copy of the data (not needed)"] += 1
        else:
            known = extension if extension in (".gpx", ".csv", ".json", ".xml", ".pdf", ".jpg", ".png", ".heic", ".txt") else "another"
            where = "a folder it does not know" if folder else "the main folder"
            checker.gap("file", f"file of type {known} in {where}", f"file {name!r}")
    wanted = {path.lstrip("/") for path in checker.routes}
    missing, unused = len(wanted - routes), len(routes - wanted)
    if missing:
        checker.gap("file", "workout route named in the export, but its file is not there", count=missing)
    if unused:
        checker.gap("file", "workout route file that no workout names", count=unused)


def is_cda(open_file, name):
    with open_file(name) as stream:
        return b"<ClinicalDocument" in stream.read(CHUNK)


def is_main(open_file, name):
    with open_file(name) as stream:
        return b"<HealthData" in stream.read(CHUNK)


def check(path, coverage):
    checker = Checker(coverage)
    if os.path.isdir(path):
        names = [os.path.relpath(os.path.join(root, f), path).replace(os.sep, "/")
                 for root, _, files in os.walk(path) for f in files]
        def open_file(name): return open(os.path.join(path, name), "rb")
        def size(name): return os.path.getsize(os.path.join(path, name))
        archive = None
    elif zipfile.is_zipfile(path):
        archive = zipfile.ZipFile(path)
        names = archive.namelist()
        def open_file(name): return archive.open(name)
        def size(name): return archive.getinfo(name).file_size
    else:
        with open(path, "rb") as stream:
            checker.read(stream, os.path.getsize(path))
        return checker, False
    # The main file's name depends on the phone's language, so look inside.
    candidates = sorted((n for n in names if n.lower().endswith(".xml") and "__MACOSX" not in n), key=lambda n: (n.count("/"), n))
    main = next((n for n in candidates if is_main(open_file, n)), None)
    if main is None:
        raise NotAnExport
    with open_file(main) as stream:
        checker.read(stream, size(main))
    check_files(checker, names, main, open_file)
    if archive:
        archive.close()
    return checker, True


# Reports

def sorted_gaps(checker):
    order = list(KINDS)
    return sorted(checker.gaps.values(), key=lambda g: (order.index(g.kind), -g.count, g.public))


def grouped_note(checker):
    if not checker.grouped:
        return "none in this export"
    missing = sum((checker.grouped - checker.top_level).values())
    if missing == 0:
        return "yes, all of them"
    return "no" if missing == sum(checker.grouped.values()) else "only some of them"


def summary(checker, whole):
    n = checker.status
    return [
        f"Export version: {checker.version if checker.version is not None else 'not stated'}",
        f"Checked: {'the whole export' if whole else 'export.xml only, without its route files'}",
        f"Records the importer restores: {rough(n['yes']) if n['yes'] else 'none'}",
        f"Records to try on an iPhone first: {rough(n['test']) if n['test'] else 'none'}",
        f"Records HealthKit does not let apps save: {rough(n['no']) if n['no'] else 'none'}",
        f"Records of a type the importer does not know: {rough(n['gap']) if n['gap'] else 'none'}",
        f"Grouped records repeated on their own: {grouped_note(checker)}",
        f"Characters that XML does not allow: {'yes, skipped' if checker.cleaned else 'none'}",
    ]


def share_report(checker, whole, hidden):
    gaps = sorted_gaps(checker)
    lines = ["Apple Health export check: shareable report", ""]
    lines += summary(checker, whole) + [""]
    if not gaps:
        lines.append("Result: the importer knows everything in this export.")
        return "\n".join(lines) + "\n"
    lines.append(f"Result: {len(gaps)} thing{'s' if len(gaps) != 1 else ''} the importer does not handle yet.")
    kind = None
    for index, gap in enumerate(gaps, 1):
        if gap.kind != kind:
            kind = gap.kind
            lines += ["", KINDS[kind]]
        text = "hidden by you" if f"G{index}" in hidden else gap.public
        lines.append(f"  G{index}  {text}" + (f"  ({rough(gap.count)})" if gap.count else ""))
    return "\n".join(lines) + "\n"


STATUS = {"yes": "Restored", "test": "To try on an iPhone first", "no": "HealthKit does not let apps save these", "gap": "Not known to the importer"}


def private_report(checker, whole):
    lines = ["Apple Health export check: PRIVATE, do not share", "", "This names the kinds of health data you have. Send share.txt instead.", ""]
    lines += summary(checker, whole)
    for status, title in STATUS.items():
        rows = sorted((n for n in checker.seen if checker.type_status.get(n, "gap") == status), key=lambda n: -checker.seen[n])
        if rows:
            lines += ["", title] + [f"  {checker.seen[n]:>12,}  {n}" for n in rows]
    if checker.files:
        lines += ["", "Files"] + [f"  {c:>12,}  {n}" for n, c in checker.files.most_common()]
    if checker.custom_keys:
        lines += ["", "Details that other apps added (restored as text)"] + [f"  {c:>12,}  {k!r}" for k, c in checker.custom_keys.most_common()]
    if checker.private_keys:
        lines += ["", "Apple's internal details (not restored)"] + [f"  {c:>12,}  {k!r}" for k, c in checker.private_keys.most_common()]
    gaps = sorted_gaps(checker)
    lines += ["", "What the importer does not handle, with the text from your export" if gaps else "The importer knows everything in this export."]
    lines += [f"  G{i}  {g.private}  ({g.count:,})" for i, g in enumerate(gaps, 1)]
    return "\n".join(lines) + "\n"


def write_private(path, text):
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, "w", encoding="utf-8") as file:
        file.write(text)


def main(arguments=None):
    parser = argparse.ArgumentParser(description="Checks whether the importer handles everything in an Apple Health export. Nothing leaves this computer.")
    parser.add_argument("export", help="export.zip, the unpacked folder, or export.xml")
    parser.add_argument("--out", default="export-check-results", help="folder for the two reports")
    parser.add_argument("--hide", default="", metavar="G1,G2", help="leave the names of these lines out of share.txt")
    options = parser.parse_args(arguments)
    with open(os.path.join(HERE, "coverage.json"), encoding="utf-8") as file:
        coverage = json.load(file)
    try:
        checker, whole = check(options.export, coverage)
    except NotAnExport:
        print("This is not an Apple Health export: no HealthData was found in it.", file=sys.stderr)
        return 2
    except (OSError, zipfile.BadZipFile) as error:
        print(f"The export could not be opened ({type(error).__name__}).", file=sys.stderr)
        return 2
    share = share_report(checker, whole, {h.strip().upper() for h in options.hide.split(",")})
    os.makedirs(options.out, exist_ok=True)
    write_private(os.path.join(options.out, "private.txt"), private_report(checker, whole))
    write_private(os.path.join(options.out, "share.txt"), share)
    print(share)
    print("The text above is share.txt. Read it, then send it. Keep private.txt to yourself.")
    return 1 if checker.gaps else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:  # an error's message can quote the export, so show only where it happened
        trace, places = error.__traceback__, []
        while trace:
            places.append(f"{os.path.basename(trace.tb_frame.f_code.co_filename)}:{trace.tb_lineno}")
            trace = trace.tb_next
        print(f"The checker failed with {type(error).__name__} at {' > '.join(places)}. This line is safe to send.", file=sys.stderr)
        sys.exit(3)
