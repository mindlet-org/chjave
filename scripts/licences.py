#!/usr/bin/env python3
"""Writes the licences of the libraries inside Chjave: the file both apps show.

    scripts/licences.py <out.txt>

Run by scripts/build-core.sh, so the list is always the one of this build. What
is linked in the bridge (Mac and iPhone) and in the command is listed; what only
helps to build (macros, generators, tests) is not in the apps, and not here.

The texts come from the sources cargo downloaded. A library published without
its text has it in scripts/licences/, under the name of its repository or of its
licence. One with neither stops the build: no app goes out without a licence it
owes.
"""

import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FALLBACKS = ROOT / "scripts" / "licences"
# What goes out, and for which systems.
SHIPPED = [
    ("chjave-ffi", "aarch64-apple-darwin"),
    ("chjave-ffi", "aarch64-apple-ios"),
    ("chjave-cli", "aarch64-apple-darwin"),
]
# The C libraries some crates compile: crate → name, licence, address, text.
IN_C = {
    "libgit2-sys": ("libgit2", "GPL-2.0-only WITH GCC-exception-2.0", "https://libgit2.org", "libgit2/COPYING"),
    "libssh2-sys": ("libssh2", "BSD-3-Clause", "https://libssh2.org", "libssh2/COPYING"),
    "openssl-src": ("OpenSSL", "Apache-2.0", "https://openssl-library.org", "openssl/LICENSE.txt"),
}
# Programs that build a crate, whose own sources end up in the apps.
CARRIED_BY_BUILD = {"openssl-src"}
NAMES = ("licen", "copying", "notice", "unlicense", "copyright")
RULE = "=" * 78


def metadata(target):
    out = subprocess.run(
        ["cargo", "metadata", "--format-version", "1", "--locked", "--filter-platform", target],
        cwd=ROOT, check=True, capture_output=True, text=True,
    ).stdout
    return json.loads(out)


def linked(crate, target):
    """The packages of crates.io linked in `crate` for `target`."""
    data = metadata(target)
    packages = {package["id"]: package for package in data["packages"]}
    nodes = {node["id"]: node for node in data["resolve"]["nodes"]}
    waiting = [package["id"] for package in data["packages"] if package["name"] == crate]
    seen = set()
    while waiting:
        this = waiting.pop()
        if this in seen:
            continue
        seen.add(this)
        for dependency in nodes[this]["deps"]:
            package = packages[dependency["pkg"]]
            normal = any(kind["kind"] is None for kind in dependency["dep_kinds"])
            # A macro runs in the compiler: nothing of it is linked.
            macro = any("proc-macro" in kind for made in package["targets"] for kind in made["kind"])
            if (normal and not macro) or package["name"] in CARRIED_BY_BUILD:
                waiting.append(package["id"])
    return [packages[this] for this in seen if packages[this]["source"]]


def tidy(text):
    lines = [line.rstrip() for line in text.replace("\r\n", "\n").replace("\f", "").strip().split("\n")]
    return "\n".join(lines)


def texts_of(package):
    folder = Path(package["manifest_path"]).parent
    found = [
        path for path in sorted(folder.iterdir())
        if path.is_file() and path.name.lower().startswith(NAMES) and path.suffix != ".rs"
    ]
    if not found:
        # The text of the project itself first; else, of several licences to
        # choose from, any one will do.
        choices = [Path(package["repository"] or package["name"]).name, *package["license"].replace("/", " OR ").split(" OR ")]
        found = [path for choice in choices if (path := FALLBACKS / f"{choice.strip()}.txt").exists()][:1]
        if not found:
            sys.exit(f"No licence text for {package['name']} ({package['license']}): add it to {FALLBACKS}.")
    return [tidy(path.read_text(encoding="utf-8", errors="replace")) for path in found]


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    packages = {}
    for crate, target in SHIPPED:
        for package in linked(crate, target):
            packages[(package["name"], package["version"])] = package

    # (name, version, licence, address), and the names under each text. Two
    # texts that only differ by their line breaks are one.
    libraries, texts = [], {}

    def file_under(text, name):
        texts.setdefault(" ".join(text.split()), (text, set()))[1].add(name)

    for (name, version), package in packages.items():
        if name in IN_C:
            title, licence, address, text = IN_C[name]
            libraries.append((title, version.partition("+")[2], licence, address))
            source = Path(package["manifest_path"]).parent / text
            file_under(tidy(source.read_text(encoding="utf-8", errors="replace")), title)
        if name in CARRIED_BY_BUILD:
            continue
        address = package["repository"] or f"https://crates.io/crates/{name}"
        libraries.append((name, version, package["license"], address))
        for text in texts_of(package):
            file_under(text, name)
    libraries.append(("The Rust standard library", "", "MIT OR Apache-2.0", "https://github.com/rust-lang/rust"))

    libraries.sort(key=lambda library: (library[0].lower(), library[1]))
    out = ["The libraries inside Chjave", "", "Their sources are at the address of each one, unchanged.", ""]
    for name, version, licence, address in libraries:
        out.append(f"{name} {version}".strip() + f" · {licence}\n{address}\n")
    for text, names in sorted(texts.values(), key=lambda item: (-len(item[1]), sorted(item[1])[0].lower())):
        out += [RULE, ", ".join(sorted(names, key=str.lower)), RULE, "", text, ""]
    target = Path(sys.argv[1])
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text("\n".join(out), encoding="utf-8")
    print(f"      {len(libraries)} libraries, {len(texts)} texts")


main()
