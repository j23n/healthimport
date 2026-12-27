"""The importer's plan and the export check have to count the same. Needs `swift build` or `swift test` first."""
import json
import os
import subprocess
import sys
import tempfile
import unittest
import zipfile

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
sys.path.insert(0, os.path.join(ROOT, "tools", "export-check"))

import check_export  # noqa: E402
import make_sample  # noqa: E402

COMMAND = os.path.join(ROOT, ".build", "debug", "import-plan")
ANSWERS = {"no": "closedToApps", "test": "untried", "gap": "unknownType"}


class Agreement(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = os.path.join(folder.name, "export.zip")

    def compare(self, path):
        with open(os.path.join(ROOT, "Sources", "Coverage", "coverage.json"), encoding="utf-8") as file:
            checker, _ = check_export.check(path, json.load(file))
        plan = json.loads(subprocess.run([COMMAND, "--json", path], check=True, capture_output=True).stdout)["types"]
        self.assertEqual({name: count["found"] for name, count in plan.items()}, dict(checker.seen))
        for name, count in plan.items():
            self.assertEqual(count["restored"] + sum(count["leftOut"].values()), count["found"], name)
            answer = ANSWERS.get(checker.type_status.get(name, "gap"))
            if answer:
                self.assertEqual(count["leftOut"], {answer: count["found"]}, name)
            else:
                self.assertLessEqual(set(count["leftOut"]), {"overlapped", "unreadable", "unknownType"}, name)
        return plan

    def test_a_complete_export(self):
        make_sample.write(self.path)
        plan = self.compare(self.path)
        self.assertFalse([name for name, count in plan.items() if "unreadable" in count["leftOut"]])
        steps = plan["HKQuantityTypeIdentifierStepCount"]
        self.assertEqual(steps["trimmed"], 30 * 24)
        # Each hour, 10 of the iPhone's 30 minutes with 300 steps are its own.
        self.assertAlmostEqual(steps["total"]["count"] - steps["restoredTotal"]["count"], 30 * 24 * 200)
        pressure = plan["HKQuantityTypeIdentifierBloodPressureSystolic"]
        self.assertEqual((pressure["restored"], pressure["inGroups"], pressure["leftOut"]), (30, 30, {}))
        self.assertEqual(plan["HKCorrelationTypeIdentifierBloodPressure"]["restored"], 30)
        self.assertEqual((plan["Audiogram"]["restored"], plan["VisionPrescription"]["restored"]), (1, 2))

    def test_an_export_with_gaps(self):
        make_sample.write(self.path, with_gaps=True)
        plan = self.compare(self.path)
        self.assertEqual(plan["HKQuantityTypeIdentifierBodyMass"]["leftOut"], {"unreadable": 1})
        self.assertEqual(plan["HKQuantityTypeIdentifierHeartRate"]["leftOut"], {"unreadable": 2})
        self.assertEqual(plan["HKCategoryTypeIdentifierSleepAnalysis"]["leftOut"], {"unreadable": 2})
        self.assertEqual(plan["Workout"]["leftOut"], {"unknownType": 1})


if __name__ == "__main__":
    unittest.main()
