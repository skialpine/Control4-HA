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


def prop(spec):
    """A property: a name, or (name, type, choices)."""
    name, kind, choices = (spec, "STRING", ()) if isinstance(spec, str) else spec
    items = "".join(f"<item>{c}</item>" for c in choices)
    return (
        f"<property><name>{name}</name><type>{kind}</type>"
        f"<items>{items}</items></property>"
    )


def driver(connections=(), events=(), properties=(), actions=()):
    conns = "".join(
        f"<connection><id>{i}</id><connectionname>{n}</connectionname><classes>"
        + "".join(f"<class><classname>{c}</classname></class>" for c in classes)
        + "</classes></connection>"
        for i, n, classes in connections
    )
    return (
        "<devicedata><config><properties>"
        + "".join(prop(p) for p in properties)
        + "</properties><actions>"
        + "".join(f"<action><name>{a}</name></action>" for a in actions)
        + f"</actions></config><connections>{conns}</connections><events>"
        + "".join(f"<event><id>1</id><name>{e}</name></event>" for e in events)
        + "</events></devicedata>"
    )


class InventoryTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.dir = Path(temporary.name)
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
                "property:Cloud Status": {
                    "not carried": "Vendor licence.",
                    "accepted": "2026-12-02",
                },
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
        # Not carried without the maintainer's acceptance is still a gap.
        code, text, _ = self.run_inventory("Thing")
        self.assertEqual(code, 1)
        self.assertIn(
            "| Open gap | Not carried until accepted: Unused. |",
            self.row(text, "Mystery"),
        )
        mystery = self.map["families"][0]["equivalents"]["property:Mystery"]
        # Acceptance is a date, not any text.
        for value in (
            "yes",
            "2026-13-40",
            "2026-02-30",
            "20261202",
            "2026-W48-3",
            "9999-12-31",
        ):
            mystery["accepted"] = value
            self.assertEqual(self.run_inventory("Thing")[0], 1, value)
        mystery["accepted"] = "2026-12-02"
        self.assertEqual(self.run_inventory("Thing")[0], 0)

    def test_acceptance_needs_a_not_carried_item(self):
        self.map["families"][0]["equivalents"]["property:Mystery"] = {
            "open": "Later.",
            "accepted": "2026-12-02",
        }
        with self.assertRaisesRegex(SystemExit, "does not mark not carried"):
            self.run_inventory()

    def test_the_map_cannot_name_what_the_suite_or_predecessor_lacks(self):
        self.map["families"][0]["equivalents"]["property:Mystery"] = "property:Nothing"
        with self.assertRaisesRegex(SystemExit, "does not declare"):
            self.run_inventory()
        del self.map["families"][0]["equivalents"]["property:Mystery"]
        self.map["families"][0]["equivalents"]["property:Gone"] = "Something"
        with self.assertRaisesRegex(SystemExit, "undeclared items"):
            self.run_inventory()

    def test_the_map_rejects_unused_common_entries_and_unknown_kinds(self):
        self.map["common"]["property:Gone"] = "Something"
        with self.assertRaisesRegex(
            SystemExit, "common section names items no family looks up"
        ):
            self.run_inventory()
        del self.map["common"]["property:Gone"]
        self.map["families"][0]["equivalents"]["property:Mystery"] = "evnt:Nothing"
        with self.assertRaisesRegex(SystemExit, "evnt is not one of"):
            self.run_inventory()

    def test_a_common_entry_for_an_item_the_family_resolves_is_unused(self):
        # The suite declares Entity ID itself, so common is never consulted.
        self.map["common"]["property:Entity ID"] = "Something"
        with self.assertRaisesRegex(
            SystemExit, "common section names items no family looks up"
        ):
            self.run_inventory()

    def test_a_note_or_url_after_a_colon_is_free_text(self):
        equivalents = self.map["families"][0]["equivalents"]
        equivalents["property:Mystery"] = "https://example.com/setup"
        _, text, _ = self.run_inventory()
        self.assertIn(
            "| Equivalent | https://example.com/setup |", self.row(text, "Mystery")
        )
        equivalents["property:Mystery"] = "note: set on the Coordinator"
        _, text, _ = self.run_inventory()
        self.assertIn(
            "| Equivalent | note: set on the Coordinator |", self.row(text, "Mystery")
        )

    def test_every_package_a_family_lists_must_exist(self):
        self.map["families"][0]["suite"].append("Absent.c4z")
        with self.assertRaisesRegex(SystemExit, "Missing package .*Absent.c4z"):
            self.run_inventory()

    def add(self, section, name, xml):
        with zipfile.ZipFile(self.dir / section / name, "w") as package:
            package.writestr("driver.xml", xml)
        self.map["families"][0][section].append(name)

    def test_a_list_property_needs_every_choice_any_predecessor_offers(self):
        self.add("legacy", "older.c4z", driver(properties=[("Mode", "LIST", "AB")]))
        self.add("legacy", "oldest.c4z", driver(properties=[("Mode", "LIST", "C")]))
        self.add("suite", "Modes.c4z", driver(properties=[("Mode", "LIST", "AB")]))
        _, text, _ = self.run_inventory()
        self.assertIn("| Open gap | Mode lacks C |", self.row(text, "Mode"))

        # Choices split across suite packages leave every device short of one.
        self.add("suite", "More.c4z", driver(properties=[("Mode", "LIST", "C")]))
        _, text, _ = self.run_inventory()
        self.assertIn("| Open gap | Mode lacks C |", self.row(text, "Mode"))

        self.add("suite", "All.c4z", driver(properties=[("Mode", "LIST", "ABC")]))
        _, text, _ = self.run_inventory()
        self.assertIn("| Same | Mode |", self.row(text, "Mode"))

    def test_a_runtime_list_or_a_new_type_alone_is_the_same(self):
        self.add(
            "legacy",
            "older.c4z",
            driver(properties=[("Mode", "LIST", "AB"), ("Driver Status", "LABEL", "")]),
        )
        self.add(
            "suite",
            "Modes.c4z",
            driver(
                properties=[
                    ("Mode", "DYNAMIC_LIST", ""),
                    ("Driver Status", "STRING", ""),
                ]
            ),
        )
        _, text, _ = self.run_inventory()
        self.assertIn("| Same | Mode |", self.row(text, "Mode"))
        self.assertIn("| Same | Driver Status |", self.row(text, "Driver Status"))

    def test_a_connection_needs_every_class_the_predecessor_gives_it(self):
        self.add("legacy", "older.c4z", driver(connections=[("7", "Out", "AB")]))
        self.add("suite", "Outs.c4z", driver(connections=[("7", "Out", "A")]))
        _, text, _ = self.run_inventory()
        self.assertIn(
            "| Open gap | 7 Out (A) lacks B |", self.row(text, "7 Out (A, B)")
        )

        # Another suite package's connection 7 has every class.
        self.add("suite", "Wide.c4z", driver(connections=[("7", "Out", "ABC")]))
        _, text, _ = self.run_inventory()
        self.assertIn("| Same | 7 Out (A, B, C) |", self.row(text, "7 Out (A, B)"))


if __name__ == "__main__":
    unittest.main()
