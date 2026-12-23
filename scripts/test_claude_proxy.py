import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import urllib.error

import claude_proxy as proxy


PREFIX = "claude-pro/"
MODELS = [PREFIX + m for m in (
    "claude-opus-5-5", "claude-opus-5-6", "claude-opus-5-10",
    "claude-sonnet-5-5", "claude-sonnet-5-6",
    "claude-haiku-4-5-20251001", "claude-haiku-5-5",
)]


class RoutingTest(unittest.TestCase):
    def test_latest_uses_numeric_versions_and_keeps_families_separate(self):
        self.assertEqual(proxy.latest_models(MODELS), {
            "opus": PREFIX + "claude-opus-5-10",
            "sonnet": PREFIX + "claude-sonnet-5-6",
            "haiku": PREFIX + "claude-haiku-5-5",
        })

    def test_pins_fallback_dates_suffixes_and_prompt_boundary(self):
        latest = proxy.latest_models(MODELS)
        cases = [
            (["--model", "opus"], ["--model", latest["opus"]]),
            (["--model=claude-pro/claude-sonnet-latest"], ["--model=" + latest["sonnet"]]),
            (["--model", "claude-opus-5-5"], ["--model", PREFIX + "claude-opus-5-5"]),
            (["--model", PREFIX + "claude-opus-5-5"], ["--model", PREFIX + "claude-opus-5-5"]),
            (["--fallback-model", "claude-haiku-4-5"], ["--fallback-model", PREFIX + "claude-haiku-4-5-20251001"]),
            (["--model=opus[1m]"], ["--model=" + latest["opus"] + "[1m]"]),
            (["--", "--model", "opus"], ["--", "--model", "opus"]),
        ]
        for supplied, expected in cases:
            with self.subTest(supplied=supplied):
                self.assertEqual(proxy.route_args(supplied, PREFIX, MODELS, latest), expected)

    def test_new_upstream_release_requires_no_t3_manifest_release(self):
        newer = MODELS + [PREFIX + "claude-opus-6-1"]
        self.assertEqual(proxy.routed(PREFIX + "claude-opus-latest", PREFIX, newer,
                                    proxy.latest_models(newer)), PREFIX + "claude-opus-6-1")


class SettingsTest(unittest.TestCase):
    def test_preserves_secrets_other_providers_and_old_choices_is_idempotent(self):
        with tempfile.TemporaryDirectory() as tmp, patch.dict(os.environ, {"T3CODE_HOME": tmp}):
            path = Path(tmp) / "userdata/settings.json"
            path.parent.mkdir()
            initial = {
                "providerInstances": {
                    "claudeAgent": {"environment": [{"name": "ANTHROPIC_AUTH_TOKEN", "sensitive": True,
                                                     "value": "", "valueRedacted": True}],
                                    "config": {"binaryPath": "wrapper", "customModels": [
                                        {"slug": PREFIX + "claude-opus-4-8", "name": "Retained pin"}]}},
                    "codex": {"config": {"binaryPath": "unchanged"}},
                },
                "defaultModelSelection": {"instanceId": "codex", "model": "unchanged"},
                "favorites": [{"provider": "claudeAgent", "model": PREFIX + "claude-opus-5-5"}],
            }
            path.write_text(json.dumps(initial))
            proxy.sync_t3(MODELS, proxy.latest_models(MODELS), PREFIX)
            result = json.loads(path.read_text())
            self.assertEqual(result["providerInstances"]["codex"], initial["providerInstances"]["codex"])
            self.assertEqual(result["providerInstances"]["claudeAgent"]["environment"],
                             initial["providerInstances"]["claudeAgent"]["environment"])
            self.assertEqual(result["defaultModelSelection"], initial["defaultModelSelection"])
            choices = result["providerInstances"]["claudeAgent"]["config"]["customModels"]
            self.assertIn(PREFIX + "claude-opus-4-8", [m["slug"] for m in choices])
            self.assertIn(PREFIX + "claude-opus-5-5", [m["slug"] for m in choices])
            self.assertEqual(choices[0]["slug"], "opus")
            before = path.stat().st_mtime_ns
            proxy.sync_t3(MODELS, proxy.latest_models(MODELS), PREFIX)
            self.assertEqual(path.stat().st_mtime_ns, before)


class InventoryTest(unittest.TestCase):
    def test_source_outage_retains_inventory_but_revoked_auth_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = {"ANTHROPIC_BASE_URL": "https://proxy.invalid", "ANTHROPIC_AUTH_TOKEN": "fixture",
                   "XDG_CACHE_HOME": tmp}
            cache = Path(tmp) / "claude-proxy/inventory.json"
            proxy.atomic_json(cache, {"url": "https://proxy.invalid/v1/models", "prefix": PREFIX,
                                      "models": MODELS, "fetched_at": 0})
            with patch.object(proxy.urllib.request, "urlopen", side_effect=OSError("offline")):
                self.assertEqual(proxy.inventory(env, PREFIX)["models"], MODELS)
            error = urllib.error.HTTPError("https://proxy.invalid", 401, "Unauthorized", {}, None)
            with patch.object(proxy.urllib.request, "urlopen", side_effect=error):
                with self.assertRaisesRegex(ValueError, "rejected"):
                    proxy.inventory(env, PREFIX)


if __name__ == "__main__":
    unittest.main()
