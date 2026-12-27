"""Tests simulator.py: python3 -m unittest discover -s tools -p 'test_*.py'"""

import unittest

import simulator

RUNTIME = "com.apple.CoreSimulator.SimRuntime."


class SimulatorTests(unittest.TestCase):
    devices = {
        RUNTIME + "iOS-26-10": [{"name": "iPhone 17", "udid": "newest"}, {"name": "iPhone 17 Pro", "udid": "pro"}],
        RUNTIME + "iOS-26-5": [{"name": "iPhone 17", "udid": "older"}, {"name": "iPhone 16", "udid": "old phone"}],
        RUNTIME + "iOS-27-0": [],
        RUNTIME + "watchOS-27-0": [{"name": "iPhone 17", "udid": "watch"}],
    }

    def test_picks_the_newest_version(self):
        self.assertEqual(simulator.newest(self.devices, "iPhone 17"), "newest")
        self.assertEqual(simulator.newest(self.devices, "iPhone 16"), "old phone")

    def test_an_unknown_name_finds_nothing(self):
        self.assertIsNone(simulator.newest(self.devices, "iPhone 3G"))


if __name__ == "__main__":
    unittest.main()
