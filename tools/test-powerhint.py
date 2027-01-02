#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Host checks for the veux Lineage Power HAL configuration."""

import json
import unittest
from pathlib import Path

DEVICE = Path(__file__).resolve().parents[1]


class PowerHintTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.data = json.loads((DEVICE / "configs/power/powerhint.json").read_text())
        cls.nodes = {n["Name"]: n for n in cls.data["Nodes"]}
        cls.hints = {a["PowerHint"] for a in cls.data["Actions"]}

    def actions(self, hint):
        return [a for a in self.data["Actions"] if a["PowerHint"] == hint]

    def test_node_paths(self):
        seen = set()
        for name, node in self.nodes.items():
            self.assertNotIn("Path", node, name)
            self.assertIsInstance(node["Paths"], list, name)
            self.assertTrue(node["Paths"], name)
            for path in node["Paths"]:
                self.assertTrue(path, name)
                self.assertNotIn(path, seen)
                seen.add(path)

    def test_references(self):
        self.assertEqual(len(self.nodes), len(self.data["Nodes"]))
        for hint in self.hints:
            seen = set()
            for action in self.actions(hint):
                with self.subTest(hint=hint, action=action):
                    if "Node" in action:
                        node = action["Node"]
                        self.assertNotIn(node, seen)
                        seen.add(node)
                        self.assertIn(action["Value"], self.nodes[node]["Values"])
                        self.assertGreaterEqual(action["Duration"], 0)
                    else:
                        self.assertIn(action["Type"], {"EndHint", "MaskHint", "DoHint"})
                        self.assertIn(action["Value"], self.hints)
                        self.assertNotEqual(action["Value"], hint)

    def test_priority_and_idle(self):
        # FileNode selects the first active request, then the default when idle.
        for name, node in self.nodes.items():
            with self.subTest(node=name):
                values = node["Values"]
                self.assertEqual(len(set(values)), len(values))
                default = node.get("DefaultIndex", len(values) - 1)
                self.assertTrue(0 <= default < len(values))
                if name.endswith("MinFreq") or name.startswith("Uclamp"):
                    steps = list(map(int, values))
                    self.assertEqual(steps, sorted(steps, reverse=True))
                    self.assertEqual(steps[default], min(steps))

    def test_bounded_bursts(self):
        for hint in ("LAUNCH", "INTERACTIVE", "DISPLAY_UPDATE_IMMINENT", "GAME_LOADING"):
            votes = [a for a in self.actions(hint) if "Node" in a]
            self.assertTrue(votes, hint)
            for a in votes:
                self.assertGreater(a["Duration"], 0, a)
                if hint == "LAUNCH":
                    self.assertLessEqual(a["Duration"], 1800, a)
        # INTERACTION gets its timeout from InteractionHandler.
        props = dict(line.split("=", 1) for line in (DEVICE / "vendor.prop").read_text().splitlines()
                     if line.startswith("vendor.powerhal."))
        lo, hi = (int(props["vendor.powerhal.interaction." + k]) for k in ("min", "max"))
        self.assertEqual((lo, hi), (700, 3000))

    def test_screen_off(self):
        actions = self.actions("DISPLAY_INACTIVE")
        ended = {a["Value"] for a in actions if a.get("Type") == "EndHint"}
        masked = {a["Value"] for a in actions if a.get("Type") == "MaskHint"}
        self.assertLessEqual(masked, ended)
        self.assertLessEqual({"INTERACTION", "DISPLAY_UPDATE_IMMINENT",
                              "EXPENSIVE_RENDERING"}, masked)
        self.assertIn("LAUNCH", ended)
        self.assertNotIn("INTERACTIVE", masked)
        self.assertTrue(any(a.get("Node") == "TouchDisplayInactive"
                            and a["Value"] == "1" for a in actions))

    def test_game_peak_floors(self):
        game = {a["Node"]: a["Value"] for a in self.actions("GAME") if "Node" in a}
        for name in ("CPUBWMinFreq", "L3LittleClusterMinFreq", "L3BigClusterMinFreq"):
            self.assertEqual(int(game[name]), max(map(int, self.nodes[name]["Values"])))


if __name__ == "__main__":
    unittest.main()
