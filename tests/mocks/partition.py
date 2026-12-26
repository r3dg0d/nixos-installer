"""Add the partitions of an sfdisk script (stdin) to the fake disks."""
import json, os, sys

path = os.environ["MOCK_DISKS"]
name = sys.argv[1].removeprefix("/dev/")
devices = [d for d in json.load(open(path)) if name not in d.get("on", [])]
sep = "p" if name[-1].isdigit() else ""
lines = [l for l in sys.stdin.read().split("\n") if l and not l.startswith("label")]
for n in range(1, len(lines) + 1):
    devices.append({"NAME": f"{name}{sep}{n}", "TYPE": "part", "SIZE": "1", "on": [name]})
json.dump(devices, open(path, "w"))
