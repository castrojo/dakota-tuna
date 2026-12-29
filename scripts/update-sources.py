#!/usr/bin/env python3
"""Automate upstream source tracking, version bumping, and pin validation."""

from __future__ import annotations

import argparse
import fnmatch
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_BST2_IMAGE = (
    "registry.gitlab.com/freedesktop-sdk/infrastructure/"
    "freedesktop-sdk-docker-images/bst2"
    "@sha256:ca6001c4fb10ddab1a6d48d50f781e09bcf9525321338ab2935962dd4f5196cc"
)

DAKOTA_REPO = "projectbluefin/dakota"
DAKOTA_JUNCTIONS = (
    "elements/freedesktop-sdk.bst",
    "elements/gnome-build-meta.bst",
)
DAKOTA_PLUGIN_FILES = (
    "elements/plugins/buildstream-plugins.bst",
    "elements/plugins/buildstream-plugins-community.bst",
)
DAKOTA_PATCH_QUEUES = (
    "patches/freedesktop-sdk-dakota",
    "patches/gnome-build-meta",
)
KEEP_PATCH_GLOBS = ("01[0-9][0-9]-*",)

TUNA_DESKTOP_EL = "tuna/tuna-desktop.bst"
RUNA_EL = "tuna/runa.bst"
SYSEXT_EL = "sysext/tuna-desktop.bst"
RUNA_DEPENDENCIES = {
    "anomalyco/rune": "rune",
    "hanthor/rune-adwaita": "adw",
}

_GIT_SOURCE = re.compile(
    r"^(?P<indent>[ \t]*)- kind: (?:git_repo|git)[ \t]*\n"
    r"(?P<body>(?:(?P=indent)[ \t]+.*\n|[ \t]*\n)*)",
    re.MULTILINE,
)


def _github_headers() -> dict[str, str]:
    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": "dakota-tuna-updater",
    }
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if token:
        headers["Authorization"] = f"Bearer {token}"
    return headers


def _http_get_text(url: str, headers: dict[str, str] | None = None) -> str:
    req = urllib.request.Request(url, headers=headers or {})
    with urllib.request.urlopen(req, timeout=60) as resp:
        return resp.read().decode("utf-8")


def _reject_symlinks(base: Path, rel: str) -> Path:
    path = base
    for part in Path(rel).parts:
        path = path / part
        if path.is_symlink():
            raise RuntimeError(
                f"{rel}: upstream has a symbolic link at {path.relative_to(base)}"
            )
    return path


def _source_fields(text: str, label: str) -> tuple[re.Match[str], dict[str, str]]:
    match = _GIT_SOURCE.search(text)
    if not match:
        raise RuntimeError(f"{label}: no git source found")
    fields: dict[str, str] = {}
    for line in match.group("body").splitlines():
        key, sep, value = line.strip().partition(":")
        if sep and key in ("ref", "track", "url"):
            fields[key] = value.strip()
    if "ref" not in fields:
        raise RuntimeError(f"{label}: git source has no ref")
    return match, fields


def _update_junction_refs(upstream_root: Path, rel: str) -> None:
    up_path = _reject_symlinks(upstream_root, rel)
    our_path = ROOT / rel
    if not up_path.is_file():
        raise RuntimeError(f"{rel}: missing in upstream checkout")
    if not our_path.is_file():
        raise RuntimeError(f"{rel}: missing locally")

    up_text = up_path.read_text(encoding="utf-8")
    our_text = our_path.read_text(encoding="utf-8")
    _, up_fields = _source_fields(up_text, f"upstream {rel}")
    match, our_fields = _source_fields(our_text, rel)

    body = match.group("body")
    new_body = body
    for key in ("ref", "track"):
        new_val = up_fields.get(key)
        old_val = our_fields.get(key)
        if new_val is None or new_val == old_val:
            continue
        if old_val is None:
            print(f"WARN: {rel}: no local '{key}:' field to update", file=sys.stderr)
            continue
        new_body, count = re.subn(
            rf"^([ \t]*{key}:[ \t]*).*$",
            lambda m, v=new_val: f"{m.group(1)}{v}",
            new_body,
            count=1,
            flags=re.MULTILINE,
        )
        if count != 1:
            raise RuntimeError(f"{rel}: failed to update '{key}:'")
        print(f"{rel}: {key} {old_val} -> {new_val}")

    if new_body != body:
        updated = our_text[: match.start("body")] + new_body + our_text[match.end("body") :]
        our_path.write_text(updated, encoding="utf-8")


def _mirror_patch_queue(upstream_root: Path, rel: str) -> None:
    up_dir = _reject_symlinks(upstream_root, rel)
    if not up_dir.is_dir():
        raise RuntimeError(f"{rel}: patch queue directory missing upstream")
    our_dir = ROOT / rel
    our_dir.mkdir(parents=True, exist_ok=True)

    upstream_files: dict[str, bytes] = {}
    for entry in sorted(up_dir.iterdir()):
        if entry.is_symlink():
            raise RuntimeError(f"{rel}/{entry.name}: upstream symlink rejected")
        if entry.is_file():
            upstream_files[entry.name] = entry.read_bytes()

    for name, data in upstream_files.items():
        dst = our_dir / name
        if not dst.exists() or dst.read_bytes() != data:
            action = "update" if dst.exists() else "add"
            dst.write_bytes(data)
            print(f"{rel}/{name}: {action}")

    for existing in sorted(our_dir.iterdir()):
        if not existing.is_file() or existing.name in upstream_files:
            continue
        if any(fnmatch.fnmatch(existing.name, pat) for pat in KEEP_PATCH_GLOBS):
            print(f"{rel}/{existing.name}: keep (local patch)")
            continue
        existing.unlink()
        print(f"{rel}/{existing.name}: remove")


def follow_dakota() -> None:
    url = (
        f"https://api.github.com/repos/{DAKOTA_REPO}/actions/workflows/build.yml/runs"
        "?branch=testing&event=push&status=success&per_page=1"
    )
    data = json.loads(_http_get_text(url, _github_headers()))
    runs = data.get("workflow_runs") or []
    if not runs:
        raise RuntimeError(f"No successful push build.yml run found for {DAKOTA_REPO}")
    head_sha = runs[0]["head_sha"]
    print(f"Following {DAKOTA_REPO} testing @ {head_sha}")

    with tempfile.TemporaryDirectory(prefix="dakota-upstream-") as tmp:
        tmp_path = Path(tmp)
        subprocess.run(["git", "init", "-q"], cwd=tmp_path, check=True)
        subprocess.run(
            ["git", "remote", "add", "origin", f"https://github.com/{DAKOTA_REPO}.git"],
            cwd=tmp_path,
            check=True,
        )
        subprocess.run(
            ["git", "fetch", "--depth=1", "origin", head_sha],
            cwd=tmp_path,
            check=True,
        )
        subprocess.run(["git", "checkout", "-q", "FETCH_HEAD"], cwd=tmp_path, check=True)

        for rel in DAKOTA_JUNCTIONS:
            _update_junction_refs(tmp_path, rel)

        for rel in DAKOTA_PLUGIN_FILES:
            up_file = _reject_symlinks(tmp_path, rel)
            if not up_file.is_file():
                raise RuntimeError(f"{rel}: missing in upstream checkout")
            our_file = ROOT / rel
            our_file.parent.mkdir(parents=True, exist_ok=True)
            content = up_file.read_bytes()
            if not our_file.exists() or our_file.read_bytes() != content:
                our_file.write_bytes(content)
                print(f"{rel}: updated verbatim")

        for rel in DAKOTA_PATCH_QUEUES:
            _mirror_patch_queue(tmp_path, rel)


def _bst_cmd(bst_args: list[str], use_podman: bool) -> list[str]:
    if not use_podman:
        return [
            "bst",
            "--config",
            str(ROOT / "buildstream-ci.conf"),
            "--no-interactive",
            *bst_args,
        ]
    image = os.environ.get("BST2_IMAGE") or DEFAULT_BST2_IMAGE
    cache_dir = Path(os.environ.get("BST_CACHE_DIR") or (Path.home() / ".cache/buildstream"))
    cache_dir.mkdir(parents=True, exist_ok=True)
    return [
        "podman",
        "run",
        "--rm",
        "--privileged",
        "--pids-limit=-1",
        "--device",
        "/dev/fuse",
        "--network=host",
        "-v",
        f"{ROOT}:/src",
        "-v",
        f"{cache_dir}:/root/.cache/buildstream",
        "-w",
        "/src",
        image,
        "bst",
        "--config",
        "/src/buildstream-ci.conf",
        "--no-interactive",
        *bst_args,
    ]


def tuna_desktop_commit(text: str) -> str:
    match = re.search(r"^\s*ref: (?:\S*-g)?([0-9a-f]{40})$", text, re.MULTILINE)
    if not match:
        raise ValueError("No 40-char tuna-desktop commit SHA found in element")
    return match.group(1)


def runa_dependency_revisions(cargo_toml: str) -> dict[str, str]:
    revisions: dict[str, str] = {}
    for repo, name in RUNA_DEPENDENCIES.items():
        match = re.search(
            rf'^{name} = \{{[^}}\n]*github\.com/{re.escape(repo)}"[^}}\n]*rev = "([0-9a-f]{{40}})"',
            cargo_toml,
            re.MULTILINE,
        )
        if not match:
            raise ValueError(f"runa/Cargo.toml names no {repo} revision")
        revisions[repo] = match.group(1)
    return revisions


def sync_runa_text(runa_text: str, commit: str, revisions: dict[str, str]) -> str:
    pins = {"tuna-os/tuna-desktop": commit, **revisions}
    for repo, rev in pins.items():
        runa_text, count = re.subn(
            rf"(url: github:{re.escape(repo)}\.git\n(?:  directory: .*\n)?  ref: )[0-9a-f]{{40}}",
            rf"\g<1>{rev}",
            runa_text,
        )
        if count != 1:
            raise ValueError(f"{RUNA_EL} does not have a unique {repo} git_repo source")
    return runa_text


def track_tuna(use_podman: bool) -> None:
    print(f"Tracking {TUNA_DESKTOP_EL}...", flush=True)
    subprocess.run(
        _bst_cmd(["source", "track", TUNA_DESKTOP_EL], use_podman),
        cwd=ROOT,
        check=True,
    )

    desktop_path = ROOT / "elements" / TUNA_DESKTOP_EL
    runa_path = ROOT / "elements" / RUNA_EL
    commit = tuna_desktop_commit(desktop_path.read_text(encoding="utf-8"))
    print(f"tuna-desktop commit: {commit}", flush=True)

    cargo_url = (
        f"https://raw.githubusercontent.com/tuna-os/tuna-desktop/{commit}/runa/Cargo.toml"
    )
    cargo_toml = _http_get_text(cargo_url)
    revisions = runa_dependency_revisions(cargo_toml)
    runa_path.write_text(
        sync_runa_text(runa_path.read_text(encoding="utf-8"), commit, revisions),
        encoding="utf-8",
    )

    print(f"Tracking {RUNA_EL}...", flush=True)
    subprocess.run(
        _bst_cmd(["source", "track", RUNA_EL], use_podman),
        cwd=ROOT,
        check=True,
    )

    # Verify local patches still apply cleanly against tracked tuna-desktop source.
    check_root = ROOT / ".source-check"
    checkout_target = (
        "/src/.source-check/tuna-desktop"
        if use_podman
        else str(check_root / "tuna-desktop")
    )
    print(f"Verifying local patches apply to {TUNA_DESKTOP_EL}...", flush=True)
    try:
        subprocess.run(
            _bst_cmd(
                [
                    "source",
                    "checkout",
                    "--deps",
                    "none",
                    "--directory",
                    checkout_target,
                    TUNA_DESKTOP_EL,
                ],
                use_podman,
            ),
            cwd=ROOT,
            check=True,
        )
    finally:
        if check_root.exists():
            shutil.rmtree(check_root, ignore_errors=True)


def _read_extension_version(sysext_text: str) -> str:
    match = re.search(r"^\s*extension-version:\s*'([^']+)'\s*$", sysext_text, re.MULTILINE)
    if not match:
        raise ValueError(f"Could not find extension-version in {SYSEXT_EL}")
    return match.group(1)


def bump_version() -> str:
    today = datetime.now(timezone.utc).strftime("%Y.%m.%d")
    base_tag = f"v{today}"
    res = subprocess.run(
        ["git", "tag", "-l", f"{base_tag}*"],
        cwd=ROOT,
        check=True,
        text=True,
        capture_output=True,
    )
    existing_tags = {line.strip() for line in res.stdout.splitlines() if line.strip()}
    version_file = ROOT / "VERSION"
    current_version = version_file.read_text(encoding="utf-8").strip() if version_file.exists() else ""

    if base_tag not in existing_tags and (existing_tags or current_version != base_tag):
        new_tag = base_tag
    else:
        n = 1
        while f"{base_tag}.{n}" in existing_tags or (not existing_tags and current_version == f"{base_tag}.{n}"):
            n += 1
        new_tag = f"{base_tag}.{n}"

    ver_no_v = new_tag.removeprefix("v")
    version_file.write_text(f"{new_tag}\n", encoding="utf-8")

    sysext_path = ROOT / "elements" / SYSEXT_EL
    sysext_text = sysext_path.read_text(encoding="utf-8")
    updated, count = re.subn(
        r"^(\s*extension-version:\s*)'[^']+'(\s*)$",
        rf"\g<1>'{ver_no_v}'\g<2>",
        sysext_text,
        count=1,
        flags=re.MULTILINE,
    )
    if count != 1:
        raise ValueError(f"Expected single extension-version field in {SYSEXT_EL}")
    sysext_path.write_text(updated, encoding="utf-8")
    print(new_tag)
    return new_tag


def check_pins() -> None:
    desktop_text = (ROOT / "elements" / TUNA_DESKTOP_EL).read_text(encoding="utf-8")
    runa_text = (ROOT / "elements" / RUNA_EL).read_text(encoding="utf-8")
    desktop_sha = tuna_desktop_commit(desktop_text)
    runa_sha = tuna_desktop_commit(runa_text)
    if desktop_sha != runa_sha:
        raise SystemExit(
            f"PIN MISMATCH: {TUNA_DESKTOP_EL} is at {desktop_sha}, "
            f"but {RUNA_EL} is at {runa_sha}"
        )

    version_str = (ROOT / "VERSION").read_text(encoding="utf-8").strip().removeprefix("v")
    sysext_text = (ROOT / "elements" / SYSEXT_EL).read_text(encoding="utf-8")
    ext_ver = _read_extension_version(sysext_text)
    if version_str != ext_ver:
        raise SystemExit(
            f"VERSION MISMATCH: VERSION is '{version_str}', "
            f"but {SYSEXT_EL} extension-version is '{ext_ver}'"
        )
    print(f"Pins OK: tuna-desktop/runa={desktop_sha[:12]}, version={version_str}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--follow-dakota",
        action="store_true",
        help="Sync Dakota junctions, plugin refs, and patch queues from latest green testing build",
    )
    parser.add_argument(
        "--track-tuna",
        action="store_true",
        help="Track tuna-desktop main, sync runa pins/crates, and verify local patches apply",
    )
    parser.add_argument(
        "--podman",
        action="store_true",
        help="Run BuildStream commands inside BST2_IMAGE via podman",
    )
    parser.add_argument(
        "--bump-version",
        action="store_true",
        help="Bump VERSION and extension-version to next UTC CalVer tag",
    )
    parser.add_argument(
        "--check-pins",
        action="store_true",
        help="Offline check that tuna-desktop/runa SHAs and VERSION/extension-version match",
    )
    args = parser.parse_args(argv)

    if not any((args.follow_dakota, args.track_tuna, args.bump_version, args.check_pins)):
        parser.error("Specify at least one action flag")

    if args.follow_dakota:
        follow_dakota()
    if args.track_tuna:
        track_tuna(args.podman)
    if args.bump_version:
        bump_version()
    if args.check_pins:
        check_pins()
    return 0


if __name__ == "__main__":
    sys.exit(main())
