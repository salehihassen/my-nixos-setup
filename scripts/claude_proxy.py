"""Resolve Claude family aliases against a credential's live CPA inventory.

No provider credentials are persisted here. Explicit versions remain explicit.
"""
import copy
import json
import os
from pathlib import Path
import re
import ssl
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

FAMILIES = ("opus", "sonnet", "haiku")
VERSION = re.compile(r"^claude-(opus|sonnet|haiku)-(\d+)(?:[-.](\d{1,3}))?(?:-(\d{8}))?$")


def atomic_json(path, value, previous=None):
    path.parent.mkdir(parents=True, exist_ok=True)
    encoded = (json.dumps(value, indent=2) + "\n").encode()
    if path.exists() and path.read_bytes() == encoded:
        return
    fd, tmp = tempfile.mkstemp(prefix=path.name + ".", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as file:
            file.write(encoded)
            file.flush()
            os.fsync(file.fileno())
        if previous is not None and path.read_bytes() != previous:
            raise ValueError("T3 settings changed concurrently; retry model sync")
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def load_environment():
    # T3 injects its protected credential. Shell launches use the existing loader.
    if os.environ.get("ANTHROPIC_BASE_URL") and (
        os.environ.get("ANTHROPIC_AUTH_TOKEN") or os.environ.get("ANTHROPIC_API_KEY")
    ):
        return
    result = subprocess.run(
        ["bash", "--noprofile", "--norc", "-c",
         'set -e; . "$HOME/.bash_secrets" >/dev/null; env -0'],
        capture_output=True, check=False,
    )
    if result.returncode:
        raise ValueError("Could not load existing Claude proxy credentials")
    for row in result.stdout.split(b"\0"):
        key, sep, value = row.partition(b"=")
        name = key.decode()
        if sep and (name.startswith("ANTHROPIC_") or name == "CLAUDE_CODE_SUBAGENT_MODEL"):
            os.environ.setdefault(name, value.decode())


def namespace(env):
    configured = env.get("CLAUDE_PROXY_NAMESPACE")
    if configured:
        return configured.rstrip("/") + "/"
    default = env.get("ANTHROPIC_DEFAULT_OPUS_MODEL", "")
    if "/" not in default:
        raise ValueError("Configure CLAUDE_PROXY_NAMESPACE or a namespaced Opus default")
    return default.rsplit("/", 1)[0] + "/"


def inventory(env, prefix):
    base = env.get("ANTHROPIC_BASE_URL", "").rstrip("/")
    key = env.get("ANTHROPIC_AUTH_TOKEN") or env.get("ANTHROPIC_API_KEY")
    parsed = urllib.parse.urlsplit(base)
    if parsed.scheme not in ("https", "http") or not parsed.hostname or not key:
        raise ValueError("Claude proxy endpoint or credential is missing")
    url = base + ("/models" if parsed.path.rstrip("/").endswith("/v1") else "/v1/models")
    cache_path = Path(env.get("XDG_CACHE_HOME", str(Path.home() / ".cache"))) / "claude-proxy/inventory.json"
    cached = None
    try:
        saved = json.loads(cache_path.read_text())
        if saved["url"] == url and saved["prefix"] == prefix and saved["models"]:
            cached = saved
    except (OSError, ValueError, KeyError, TypeError):
        pass
    if cached and time.time() - cached["fetched_at"] < 300:
        return cached
    request = urllib.request.Request(url, headers={"Authorization": "Bearer " + key})
    try:
        # Managed Python distributions may lack the OS trust store (notably Nix).
        cafile = env.get("SSL_CERT_FILE") or next((p for p in (
            "/etc/ssl/certs/ca-certificates.crt", "/etc/ssl/certs/ca-bundle.crt",
        ) if Path(p).is_file()), None)
        context = ssl.create_default_context(cafile=cafile)
        with urllib.request.urlopen(request, timeout=5, context=context) as response:
            data = json.load(response)
        models = sorted({m["id"] for m in data["data"]
                         if isinstance(m.get("id"), str) and m["id"].startswith(prefix + "claude-")})
        if not models:
            raise ValueError("CPA returned no Claude models in the configured namespace")
    except urllib.error.HTTPError as error:
        # An invalid/revoked credential must not reuse cached discovery.
        if error.code in (401, 403):
            raise ValueError("Claude proxy rejected its credential") from None
        if not cached:
            raise ValueError("Claude model discovery failed; no cached inventory") from None
        print("claude-proxy: discovery unavailable; using last known inventory", file=sys.stderr)
        return cached
    except (OSError, ValueError, KeyError, TypeError):
        if not cached:
            raise ValueError("Claude model discovery failed; no cached inventory") from None
        print("claude-proxy: discovery unavailable; using last known inventory", file=sys.stderr)
        return cached
    result = {"url": url, "prefix": prefix, "fetched_at": time.time(), "models": models}
    try:
        atomic_json(cache_path, result)
    except OSError:
        pass  # A read-only cache must not prevent inference.
    return result


def latest_models(models):
    found = {}
    for model in models:
        match = VERSION.fullmatch(model.rsplit("/", 1)[-1])
        if not match:
            continue
        family, major, minor, date = match.groups()
        version = (int(major), int(minor or 0), int(date or 0))
        if family not in found or version > found[family][0]:
            found[family] = (version, model)
    missing = set(FAMILIES) - found.keys()
    if missing:
        raise ValueError("CPA inventory lacks model families: " + ", ".join(sorted(missing)))
    return {family: value[1] for family, value in found.items()}


def routed(model, prefix, models, latest):
    # Preserve Claude's context suffix when adding the CPA namespace.
    base, suffix = model, ""
    if "[" in base:
        base, suffix = base.split("[", 1)
        suffix = "[" + suffix
    tail = base.removeprefix(prefix)
    for family in FAMILIES:
        if tail in (family, family + "-latest", "claude-" + family + "-latest"):
            return latest[family] + suffix
    if base.startswith("claude-") and "/" not in base:
        full = prefix + base
        if full in models:
            return full + suffix
        dated = sorted(m for m in models if re.sub(r"-\d{8}$", "", m) == full)
        return (dated[-1] if dated else full) + suffix
    return model


def route_args(args, prefix, models, latest):
    args = list(args)
    i = 0
    while i < len(args):
        arg = args[i]
        if arg == "--":
            break
        if arg in ("--model", "--fallback-model") and i + 1 < len(args):
            args[i + 1] = routed(args[i + 1], prefix, models, latest)
            i += 2
            continue
        for flag in ("--model=", "--fallback-model="):
            if arg.startswith(flag):
                args[i] = flag + routed(arg[len(flag):], prefix, models, latest)
        i += 1
    return args


def sync_t3(models, latest, prefix):
    root = Path(os.environ.get("T3CODE_HOME", str(Path.home() / ".t3"))) / "userdata"
    path = root / "settings.json"
    if not path.exists():
        return
    raw = path.read_bytes()
    settings = json.loads(raw)
    instance = settings.get("providerInstances", {}).get("claudeAgent")
    if not instance:
        return
    config = instance.setdefault("config", {})
    existing = config.get("customModels", [])
    known = {m["slug"]: m for m in existing}
    try:
        manifest = json.loads((root / "model-manifest.json").read_text())["manifest"]["providers"]["claudeAgent"]
    except (OSError, ValueError, KeyError):
        manifest = {}
    specs = {m["slug"]: m for m in manifest.get("models", [])}

    def entry(model, slug=None, name=None):
        bare = model.removeprefix(prefix)
        spec = specs.get(bare) or specs.get(re.sub(r"-\d{8}$", "", bare), {})
        result = copy.deepcopy(known.get(model, {"slug": model, "name": bare}))
        result["slug"] = slug or model
        result["name"] = name or (spec.get("name", bare) + " · CLIProxy")
        capabilities = spec.get("capabilities") or manifest.get("profiles", {}).get(spec.get("profile"), {}).get("capabilities")
        if capabilities:
            result["capabilities"] = copy.deepcopy(capabilities)
        elif slug:
            result["capabilities"] = {"optionDescriptors": [{
                "id": "effort", "label": "Reasoning", "type": "select",
                "options": [{"id": x, "label": x.title(), **({"isDefault": True} if x == "medium" else {})}
                            for x in ("low", "medium", "high")]}]}
        return result

    # Native aliases also work with the SDK's live set_model control messages;
    # argv-only aliases would fail when switching models in an existing thread.
    aliases = list(FAMILIES)
    old_aliases = {prefix + "claude-" + f + "-latest": f for f in FAMILIES}
    updated = [entry(latest[f], alias, "Claude " + f.title() + " (latest · CLIProxy)")
               for f, alias in zip(FAMILIES, aliases)]
    updated += [entry(m) for m in models]
    managed = set(models) | set(aliases) | set(old_aliases)
    updated += [m for m in existing if m["slug"] not in managed]
    config["customModels"] = updated
    preferences = settings.setdefault("providerModelPreferences", {}).setdefault("claudeAgent", {})
    preferences["modelOrder"] = aliases + [m for m in preferences.get("modelOrder", [])
                                          if m not in aliases and m not in old_aliases]
    hidden = preferences.setdefault("hiddenModels", [])
    for bare in specs:
        if any(re.sub(r"-\d{8}$", "", m.removeprefix(prefix)) == bare for m in models) and bare not in hidden:
            hidden.append(bare)
    # Latest choices are the defaults; concrete old versions stay selectable.
    favorites = settings.setdefault("favorites", [])
    for favorite in favorites:
        if favorite.get("provider") == "claudeAgent" and favorite.get("model") in old_aliases:
            favorite["model"] = old_aliases[favorite["model"]]
    for alias in reversed(aliases):
        favorite = {"provider": "claudeAgent", "model": alias}
        if favorite not in favorites:
            favorites.insert(0, favorite)
    selection = settings.get("defaultModelSelection", {})
    if selection.get("instanceId") == "claudeAgent":
        match = VERSION.fullmatch(selection.get("model", "").rsplit("/", 1)[-1])
        if match:
            selection["model"] = match[1]
        elif selection.get("model") in old_aliases:
            selection["model"] = old_aliases[selection["model"]]
    # No write/watch notification when discovery and metadata are unchanged.
    if settings != json.loads(raw):
        atomic_json(path, settings, previous=raw)


def main(launcher):
    args = sys.argv[1:]
    if args not in (["--version"], ["-v"], ["--help"], ["-h"]):
        load_environment()
        prefix = namespace(os.environ)
        catalog = inventory(os.environ, prefix)
        models = catalog["models"]
        latest = latest_models(models)
        for family, model in latest.items():
            os.environ["ANTHROPIC_DEFAULT_" + family.upper() + "_MODEL"] = model
        # Children inherit the selected primary model, including a pinned version.
        os.environ.pop("CLAUDE_CODE_SUBAGENT_MODEL", None)
        if os.environ.get("ANTHROPIC_MODEL"):
            os.environ["ANTHROPIC_MODEL"] = routed(os.environ["ANTHROPIC_MODEL"], prefix, models, latest)
        try:
            sync_t3(models, latest, prefix)
        except (OSError, ValueError, KeyError, TypeError) as error:
            print("claude-proxy: could not refresh T3 model choices: " + str(error), file=sys.stderr)
        if args in (["--proxy-info"], ["--proxy-sync"]):
            print(json.dumps({"latest": latest, "model_count": len(models), "fetched_at": catalog["fetched_at"]}, indent=2))
            return
        args = route_args(args, prefix, models, latest)
    telemetry = Path(launcher).resolve().with_name("agent-otel-run")
    if telemetry.exists():
        os.execv(str(telemetry), [str(telemetry), "claude", *args])
    os.execvp("claude", ["claude", *args])


if __name__ == "__main__":
    try:
        main(__file__)
    except (OSError, ValueError) as error:
        print("claude-proxy: " + str(error), file=sys.stderr)
        sys.exit(1)
