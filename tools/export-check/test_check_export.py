"""python3 -m unittest test_check_export"""
import contextlib
import io
import os
import tempfile
import unittest
import zipfile
from unittest import mock

import check_export
import make_sample


class CheckExport(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = folder.name
        self.export = os.path.join(folder.name, "CANARY.zip")

    def run_check(self, *more, path=None):
        out = os.path.join(self.folder, "out")
        screen = io.StringIO()
        with contextlib.redirect_stdout(screen), contextlib.redirect_stderr(screen):
            code = check_export.main([path or self.export, "--out", out, *more])
        reports = {}
        for name in ("share", "private"):
            if os.path.exists(os.path.join(out, name + ".txt")):
                with open(os.path.join(out, name + ".txt"), encoding="utf-8") as file:
                    reports[name] = file.read()
        return code, screen.getvalue(), reports

    def test_a_complete_export_has_no_gaps(self):
        make_sample.write(self.export)
        code, _, reports = self.run_check()
        self.assertEqual(code, 0, reports["private"])
        self.assertIn("knows everything", reports["share"])
        self.assertIn("repeated on their own: yes, all of them", reports["share"])

    def test_the_shareable_report_and_the_screen_never_repeat_personal_text(self):
        make_sample.write(self.export, with_gaps=True)
        _, screen, reports = self.run_check()
        for text in (screen, reports["share"]):
            self.assertNotIn("CANARY", text.upper())
            self.assertNotIn("80", text)
            self.assertNotIn("2026", text)
            self.assertNotIn("1980", text)
        self.assertIn("CANARY", reports["private"])

    def test_the_shareable_report_never_names_a_sensitive_type(self):
        make_sample.write(self.export, with_gaps=True)
        _, screen, reports = self.run_check()
        for word in ("Pregnan", "Glucose", "BloodPressure"):
            self.assertNotIn(word, screen + reports["share"])
        self.assertIn("a sensitive data type (name hidden)", reports["share"])
        self.assertIn("HKCategoryTypeIdentifierPregnancy", reports["private"])

    def test_every_planted_gap_is_found(self):
        make_sample.write(self.export, with_gaps=True)
        code, _, reports = self.run_check()
        self.assertEqual(code, 1)
        for expected in (
            "export version 99", "element MadeUpDeclared, declared", "attribute madeUpAttribute on Record, declared",
            "element StateOfMindMadeUp (attributes: device, label,", "attribute madeUp on Workout",
            "HKQuantityTypeIdentifierMadeUpFutureMeasure", "a data type with an unexpected name (hidden)",
            "HKCategoryValueSleepAnalysisMadeUpStage", "HKCategoryTypeIdentifierSleepAnalysis: text it does not know",
            "HKQuantityTypeIdentifierBodyMass: text in place of a number", "BodyMass: furlongs",
            "a unit with an unexpected form", "HKMadeUpDetail", "a detail with an unexpected name (hidden)",
            "HKWasUserEntered: text", "Record startDate: text", "Record: ends before it starts",
            "workout type HKWorkoutActivityTypeMadeUpSport", "workout event hidden",
            "file of type another in a folder", "workout route: element madeUp", "no workout names",
            "XML does not allow: yes",
        ):
            self.assertIn(expected, reports["share"])

    def test_a_line_can_be_hidden(self):
        make_sample.write(self.export, with_gaps=True)
        _, _, before = self.run_check()
        _, screen, after = self.run_check("--hide", "g1")
        line = next(l for l in before["share"].splitlines() if l.startswith("  G1 "))
        self.assertNotIn(line, after["share"] + screen)
        self.assertIn("G1  hidden by you", after["share"])

    def test_a_damaged_export_reports_where_it_stopped(self):
        path = os.path.join(self.folder, "export.xml")
        make_sample.write(self.export, days=2)
        with zipfile.ZipFile(self.export) as archive:
            text = archive.read("apple_health_export/export.xml")
        with open(path, "wb") as file:
            file.write(text[: len(text) // 2] + b"<CANARY <")
        code, screen, reports = self.run_check(path=path)
        self.assertEqual(code, 1)
        self.assertIn("could not be read to the end", reports["share"])
        self.assertNotIn("CANARY", screen)

    def test_small_chunks_give_the_same_report(self):
        make_sample.write(self.export, days=2, with_gaps=True)
        _, _, whole = self.run_check()
        with mock.patch.object(check_export, "CHUNK", 2048):
            _, _, pieces = self.run_check()
        self.assertEqual(whole["share"], pieces["share"])

    def test_the_export_is_found_whatever_its_name(self):
        make_sample.write(self.export, days=1)
        german = os.path.join(self.folder, "other.zip")
        with zipfile.ZipFile(self.export) as source, zipfile.ZipFile(german, "w") as target:
            for name in source.namelist():
                target.writestr(name.replace("/export.xml", "/Exportieren.xml"), source.read(name))
        self.assertEqual(self.run_check(path=german)[0], 0)

    def test_something_else_is_refused(self):
        with zipfile.ZipFile(self.export, "w") as archive:
            archive.writestr("CANARY.txt", "CANARY")
        code, screen, reports = self.run_check()
        self.assertEqual((code, reports), (2, {}))
        self.assertNotIn("CANARY", screen)

    def test_units(self):
        same = check_export.dimensions
        self.assertEqual(same("km/hr"), same("m/s"))
        self.assertEqual(same("mL/min·kg"), same("ml/(kg*min)"))
        self.assertEqual(same("kcal/hr·kg"), same("kcal/(kg*hr)"))
        self.assertEqual(same("mg/dL"), same("mmol<180.1558800000541>/L"))
        self.assertNotEqual(same("kg"), same("km"))
        self.assertIsNone(same("furlongs"))


if __name__ == "__main__":
    unittest.main()
