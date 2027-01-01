"""Checks of the Home Assistant integration that need no Home Assistant:
which addresses it warns about, and that its texts exist in every language.

Run: python3 tool/ha_address_test.py
"""

import importlib.util
import json
from pathlib import Path
import unittest

FAMIO = Path(__file__).parent.parent / "custom_components" / "famio"

_spec = importlib.util.spec_from_file_location("address", FAMIO / "address.py")
address = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(address)


def keys(value, path=""):
    """The paths of all texts in a file of translations."""
    if not isinstance(value, dict):
        return {path}
    return {k for name, v in value.items() for k in keys(v, f"{path}/{name}")}


class AddressTest(unittest.TestCase):
    def test_home_network_or_encrypted(self):
        for url in (
            "https://famio.example.org",
            "http://192.168.1.50:8765",
            "http://10.0.0.5:8765",
            "http://172.30.32.1:8765",
            "http://127.0.0.1:8765",
            "http://100.100.1.5:8765",
            "http://[fd00::5]:8765",
            "http://[fe80::1%25eth0]:8765",
            "http://[::ffff:192.168.1.5]:8765",
            "http://localhost:8765",
            "http://nas:8765",
            "http://famio.local:8765",
            "http://Famio.Fritz.Box:8765",
            "http://local-famio.home.arpa.:8765",
        ):
            self.assertFalse(address.sends_in_clear(url), url)

    def test_outside(self):
        for url in (
            "http://famio.example.org",
            "http://203.0.113.10:8765",
            "http://[2001:db8::5]:8765",
            "http://172.32.0.1:8765",
            "http://192.168.1.5.example.org",
            "http://famio.local.example.org",
            "http://famio.box",
        ):
            self.assertTrue(address.sends_in_clear(url), url)


class TextsTest(unittest.TestCase):
    def test_every_language_has_every_text(self):
        expected = keys(json.loads((FAMIO / "strings.json").read_text("utf-8")))
        self.assertIn("/config/step/unencrypted/description", expected)
        for language in ("de", "en", "es"):
            path = FAMIO / "translations" / f"{language}.json"
            self.assertEqual(
                expected, keys(json.loads(path.read_text("utf-8"))), language
            )


if __name__ == "__main__":
    unittest.main()
