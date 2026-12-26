import unittest

from probe_report import compare, import_failed


class ProbeReport(unittest.TestCase):
    def test_each_kind_of_difference(self):
        def known(write): return {"kind": "quantity", "write": write}
        types = {"Right": known("yes"), "Wrong": known("yes"), "Open": known("test"), "Refused": known("yes"), "Gone": known("no")}
        outcomes = {"Right": "saved", "Wrong": "disallowed", "Open": "saved", "Refused": "refused", "Gone": "missing"}
        report = {"system": "iOS 26", "checks": [{"name": "Steps", "result": "fine"}],
                  "types": [{"name": n, "outcome": o} for n, o in outcomes.items()]}
        report["types"] += [{"name": "Flow", "outcome": "saved", "detail": "HKCategoryValueNotApplicable: no; Light: no", "longestSeconds": 7200},
                            {"name": "Sleep", "outcome": "saved", "detail": "HKCategoryValueNotApplicable: no", "longestSeconds": 7200}]
        text = "\n".join(compare(report, types))
        self.assertIn("`Wrong`: coverage.json says yes, HealthKit says no", text)
        self.assertIn("## Now settled\n\n- `Open`: yes", text)
        self.assertIn("## No answer\n\n- `Refused`: refused\n\n## Saved", text)
        self.assertIn("every value\n\n- `Flow`: HKCategoryValueNotApplicable: no; Light: no\n\n## Checks", text)
        self.assertIn("- 2 hours: Flow, Sleep", text)
        self.assertIn("- Steps: fine", text)
        self.assertNotIn("`Right`", text)

    def test_a_failed_import_fails(self):
        def report(*results): return {"checks": [{"name": "Import, import again and undo", "result": r} for r in results] + [{"name": "Food", "result": "FAILED: x"}]}
        self.assertFalse(import_failed(report("saved 9")))
        self.assertTrue(import_failed(report("FAILED: saved 8")))
        self.assertTrue(import_failed(report()))


if __name__ == "__main__":
    unittest.main()
