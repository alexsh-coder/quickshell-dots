#!/usr/bin/env python3
"""Focus Zen or restore only the first saved browser window."""

import configparser
import ctypes
import fcntl
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile


MAGIC = b"mozLz40\0"


def default_profile():
    config = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    for root in (config / "zen", Path.home() / ".zen"):
        profiles = configparser.ConfigParser(interpolation=None)
        if not profiles.read(root / "profiles.ini"):
            continue
        defaults = {
            entry["Default"] for name, entry in profiles.items()
            if name.startswith("Install") and entry.get("Default")
        } or {
            entry["Path"] for name, entry in profiles.items()
            if name.startswith("Profile") and entry.get("Default") == "1"
        }
        if len(defaults) != 1:
            raise RuntimeError(f"Cannot identify the default Zen profile in {root}")
        return root / defaults.pop()
    return None


def session_files(profile):
    backups = profile / "sessionstore-backups"
    paths = [
        profile / "sessionstore.jsonlz4",
        backups / "recovery.jsonlz4",
        backups / "recovery.baklz4",
        backups / "previous.jsonlz4",
    ]
    upgrade = None
    for name in ("prefs.js", "user.js"):
        prefs = profile / name
        if not prefs.is_file():
            continue
        match = re.search(
            r'^user_pref\("browser\.sessionstore\.upgradeBackup\.latestBuildID", "(\d+)"\);',
            prefs.read_text(encoding="utf-8"), re.MULTILINE,
        )
        if match:
            upgrade = backups / f"upgrade.jsonlz4-{match[1]}"
    if upgrade is not None:
        paths.append(upgrade)
    yield from paths
    for path in paths:
        yield path.with_name(path.name.replace("jsonlz4", "js").replace("baklz4", "bak"))


def decode_session(raw, compressed, lz4):
    if not compressed:
        return json.loads(raw)
    if not raw.startswith(MAGIC) or len(raw) < 12:
        raise ValueError("Invalid Zen session header")
    size = int.from_bytes(raw[8:12], "little")
    if not 0 < size < 2**31:
        raise ValueError("Invalid Zen session size")
    output = ctypes.create_string_buffer(size)
    if lz4.LZ4_decompress_safe(raw[12:], output, len(raw) - 12, size) != size:
        raise ValueError("Invalid Zen session data")
    return json.loads(output.raw)


def encode_session(state, compressed, lz4):
    raw = json.dumps(state, ensure_ascii=True, separators=(",", ":")).encode()
    if not compressed:
        return raw
    output = ctypes.create_string_buffer(lz4.LZ4_compressBound(len(raw)))
    size = lz4.LZ4_compress_default(raw, output, len(raw), len(output))
    if size <= 0:
        raise RuntimeError("Could not compress the Zen session")
    return MAGIC + len(raw).to_bytes(4, "little") + output.raw[:size]


def replace_file(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as output:
        temporary = Path(output.name)
        try:
            output.write(data)
            output.flush()
            os.fsync(output.fileno())
            temporary.replace(path)
        finally:
            temporary.unlink(missing_ok=True)


def limit_session(profile):
    lz4 = ctypes.CDLL("liblz4.so.1")
    for path in session_files(profile):
        compressed = "lz4" in path.name
        try:
            raw = path.read_bytes()
            state = decode_session(raw, compressed, lz4)
        except (FileNotFoundError, ValueError):
            continue
        if not isinstance(state, dict) or not isinstance(state.get("windows"), list):
            continue
        if state.get("version", ["sessionrestore", 0]) not in (
            ["sessionrestore", 0], ["sessionrestore", 1],
        ):
            continue

        # Zen inserts a normal window when only auxiliary windows were saved.
        first = next((
            window for window in state["windows"]
            if not any(window.get(flag) for flag in (
                "isPrivate", "isPopup", "isTaskbarTab", "isZenUnsynced",
            ))
        ), None)
        windows = [first] if first is not None else []
        if state["windows"] != windows:
            state["windows"] = windows
            state["selectedWindow"] = len(windows)
            updated = encode_session(state, compressed, lz4)
            replace_file(profile / "sessionstore.before-super-w", raw)
            replace_file(path, updated)
        return


def main():
    clients = json.loads(subprocess.check_output(["hyprctl", "-j", "clients"]))
    for window in clients:
        if window["class"] == "zen" and window["mapped"] and not window["hidden"]:
            address = window["address"]
            return subprocess.call([
                "hyprctl", "dispatch", f'hl.dsp.focus({{ window = "address:{address}" }})',
            ])

    # Keep concurrent hotkey presses from launching another copy during startup.
    runtime = Path(os.environ["XDG_RUNTIME_DIR"])
    with (runtime / "zen-super-w.lock").open("a") as launch_lock:
        try:
            fcntl.flock(launch_lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return 0

        profile = default_profile()
        if profile is None:
            return subprocess.call(["zen-browser"])
        # Gecko holds this POSIX lock while it owns the profile.
        with (profile / ".parentlock").open("a") as profile_lock:
            try:
                fcntl.lockf(profile_lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                return 0
            limit_session(profile)
        return subprocess.call(["zen-browser", "--profile", str(profile)])


if __name__ == "__main__":
    raise SystemExit(main())
