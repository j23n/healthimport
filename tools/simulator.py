#!/usr/bin/env python3
"""Prints the identifier of a simulator, given its name.

A Mac with several versions of iOS has a simulator of the same name for each. This picks the
newest version's, as xcodebuild does with OS=latest.

    xcrun simctl list devices available --json | python3 tools/simulator.py "iPhone 17"
"""

import json
import re
import sys


def newest(devices, name):
    """The identifier of the simulator with this name on the newest iOS, or None."""
    found = []
    for runtime, simulators in devices.items():
        version = re.search(r"\.iOS-([\d-]+)$", runtime)
        if version:
            number = [int(part) for part in version[1].split("-")]
            found += [(number, simulator["udid"]) for simulator in simulators if simulator["name"] == name]
    return max(found)[1] if found else None


if __name__ == "__main__":
    identifier = newest(json.load(sys.stdin)["devices"], sys.argv[1])
    if identifier is None:
        sys.exit(f"There is no simulator with the name {sys.argv[1]}.")
    print(identifier)
