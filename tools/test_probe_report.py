import unittest

from probe_report import compare


class ProbeReport(unittest.TestCase):
    def test_each_kind_of_difference(self):
        def known(write): return {"kind": "quantity", "write": write}
        types = {"Right": known("yes"), "Wrong": known("yes"), "Open": known("test"), "Refused": known("yes"), "Gone": known("no")}
        outcomes = {"Right": "saved", "Wrong": "disallowed", "Open": "saved", "Refused": "refused", "Gone": "missing"}
        report = {"system": "iOS 26", "checks": [{"name": "Steps", "result": "fine"}],
                  "types": [{"name": n, "outcome": o} for n, o in outcomes.items()]}
        text = "\n".join(compare(report, types))
        self.assertIn("`Wrong`: coverage.json says yes, HealthKit says no", text)
        self.assertIn("## Now settled\n\n- `Open`: yes", text)
        self.assertIn("## No answer\n\n- `Refused`: refused\n\n## Checks", text)
        self.assertIn("- Steps: fine", text)
        self.assertNotIn("`Right`", text)


if __name__ == "__main__":
    unittest.main()
