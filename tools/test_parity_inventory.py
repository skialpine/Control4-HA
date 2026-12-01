#!/usr/bin/env python3
"""Tests for tools/parity_inventory.py: matching, the map's entries and the
open-gap check a family's qualification runs."""

import json
import sys
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import parity_inventory  # noqa: E402


def driver(connections=(), events=(), properties=(), actions=()):
    conns = "".join(
        f"<connection><id>{i}</id><connectionname>{n}</connectionname><classes>"
        + "".join(f"<class><classname>{c}</classname></class>" for c in classes)
        + "</classes></connection>"
        for i, n, classes in connections
    )
    return (
        "<devicedata><config><properties>"
        + "".join(f"<property><name>{p}</name></property>" for p in properties)
        + "</properties><actions>"
        + "".join(f"<action><name>{a}</name></action>" for a in actions)
        + f"</actions></config><connections>{conns}</connections><events>"
        + "".join(f"<event><id>1</id><name>{e}</name></event>" for e in events)
        + "</events></devicedata>"
    )


class InventoryTest(unittest.TestCase):
    def setUp(self):
        self.dir = Path(tempfile.mkdtemp())
        for sub in ("legacy", "bp", "suite"):
            (self.dir / sub).mkdir()
        with zipfile.ZipFile(self.dir / "legacy/old.c4z", "w") as package:
            package.writestr(
                "driver.xml",
                driver(
                    connections=[
                        ("5", "Links", ["HOMEASSISTANT_DEVICES"]),
                        ("10", "Relay", ["RELAY"]),
                    ],
                    events=["State Unavailable"],
                    properties=[
                        "Cloud Status",
                        "Speed 1 Threshold",
                        "Speed 2 Threshold",
                        "Mystery",
                    ],
                ),
            )
        (self.dir / "bp/Old.xml").write_text(
            driver(connections=[("10", "Relay", ["RELAY"])], properties=["Entity ID"])
        )
        with zipfile.ZipFile(self.dir / "suite/New.c4z", "w") as package:
            package.writestr(
                "driver.xml",
                driver(
                    connections=[
                        ("10", "Contact", ["CONTACT_SENSOR"]),
                        ("2", "Relay", ["RELAY"]),
                    ],
                    events=["Device became unavailable"],
                    properties=["Entity ID", "Speed thresholds"],
                ),
            )
        self.map = {
            "common": {
                "connection:5 HOMEASSISTANT_DEVICES": "The Coordinator link",
                "property:Cloud Status": {"not carried": "Vendor licence."},
                "event:State Unavailable": "event:Device became unavailable",
            },
            "families": [
                {
                    "name": "Thing",
                    "suite": ["New.c4z"],
                    "legacy": ["old.c4z"],
                    "bp": ["Old.xml"],
                    "equivalents": {
                        "connection:10 RELAY": "connection:2 RELAY",
                        "property:Speed * Threshold": "property:Speed thresholds",
                    },
                }
            ],
        }

    def run_inventory(self, family=None):
        (self.dir / "map.json").write_text(json.dumps(self.map))
        args = [
            str(self.dir / p) for p in ("map.json", "legacy", "bp", "suite", "out.md")
        ]
        out = StringIO()
        with redirect_stdout(out):
            code = parity_inventory.main(
                args + (["--family", family] if family else [])
            )
        return code, (self.dir / "out.md").read_text(), out.getvalue()

    def row(self, text, item):
        return next(line for line in text.splitlines() if f"| {item} |" in line)

    def test_each_item_is_same_mapped_not_carried_or_open(self):
        _, text, _ = self.run_inventory()
        self.assertIn("| Same | Entity ID |", self.row(text, "Entity ID"))
        self.assertIn(
            "| Equivalent | 2 Relay (RELAY) |", self.row(text, "10 Relay (RELAY)")
        )
        self.assertIn(
            "| Equivalent | Device became unavailable |",
            self.row(text, "State Unavailable"),
        )
        self.assertIn(
            "| Not carried | Vendor licence. |", self.row(text, "Cloud Status")
        )
        self.assertIn(
            "| Equivalent | Speed thresholds |", self.row(text, "Speed 2 Threshold")
        )
        self.assertIn("| Open gap |", self.row(text, "Mystery"))

    def test_a_connection_with_the_same_id_but_another_class_is_not_the_same(self):
        del self.map["families"][0]["equivalents"]["connection:10 RELAY"]
        _, text, _ = self.run_inventory()
        self.assertIn("| Open gap |", self.row(text, "10 Relay (RELAY)"))
        self.assertIn("| Both |", self.row(text, "10 Relay (RELAY)"))

    def test_a_family_with_open_gaps_fails_its_check(self):
        code, _, printed = self.run_inventory("Thing")
        self.assertEqual((code, printed), (1, "property: Mystery\n"))
        self.map["families"][0]["equivalents"]["property:Mystery"] = {
            "not carried": "Unused."
        }
        self.assertEqual(self.run_inventory("Thing")[0], 0)

    def test_the_map_cannot_name_what_the_suite_or_predecessor_lacks(self):
        self.map["families"][0]["equivalents"]["property:Mystery"] = "property:Nothing"
        with self.assertRaisesRegex(SystemExit, "does not declare"):
            self.run_inventory()
        del self.map["families"][0]["equivalents"]["property:Mystery"]
        self.map["families"][0]["equivalents"]["property:Gone"] = "Something"
        with self.assertRaisesRegex(SystemExit, "undeclared items"):
            self.run_inventory()


if __name__ == "__main__":
    unittest.main()
