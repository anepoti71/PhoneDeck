"""Is pymobiledevice3 NEW compatible with PhoneDeck, coming from CUR? Analysis only: changes nothing.

    build/python/bin/python3 -I scripts/pmd3-compat.py <CUR> <NEW>

Reads, with `gh`, the release notes of every version in (CUR, NEW] and the upstream diff
vCUR...vNEW, and crosses them with what PhoneDeck uses: the CLI and APIS lists of scripts/check.py.
The notes are saved in build/pmd3-notes-<NEW>.md.

Exit code: 0 = compatible, 2 = not now (major version or downgrade), 3 = review by hand
(something the app uses removed, "BREAKING" in the notes, or a diff too big to read).
This is the early warning; `make python` (check.py on the installed version) stays the real gate.
"""

import importlib.util
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO = "doronz88/pymobiledevice3"


def gh(*args: str) -> str:
    return subprocess.run(["gh", *args], check=True, capture_output=True, text=True).stdout


def version(v: str) -> tuple[int, ...] | None:
    m = re.fullmatch(r"v?(\d+)\.(\d+)\.(\d+)", v.strip())
    return tuple(int(x) for x in m.groups()) if m else None


def app_usage() -> tuple[set[str], set[str], set[str], set[str], list[list[str]]]:
    """(command words, options, Python names, modules, commands) PhoneDeck relies on, from scripts/check.py."""
    spec = importlib.util.spec_from_file_location("check", ROOT / "scripts" / "check.py")
    check = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(check)
    commands = {w for cmd, _ in check.CLI for w in cmd}
    options = {o for _, opts in check.CLI for o in opts}
    names = {n for module, attr, members in check.APIS for n in [attr.split(".")[-1], *members]}
    names -= {n for n in names if n.startswith("__")}  # __aenter__ & co. aren't removed by name
    modules = {module for module, _, _ in check.APIS}
    return commands, options, names, modules, [cmd for cmd, _ in check.CLI]


# Upstream paths PhoneDeck depends on besides the APIS modules: every CLI command it spawns,
# and serve-web (the mirror window), which lives in remote/core_device and resources/serve_web.
APP_PATHS = ("pymobiledevice3/cli/", "pymobiledevice3/remote/core_device/", "pymobiledevice3/resources/serve_web/",
             "pymobiledevice3/usbmux", "pymobiledevice3/lockdown")


def is_app_dependency(path: str, modules: set[str]) -> bool:
    return path.startswith(APP_PATHS) or path.removesuffix(".py").replace("/", ".") in modules


def net_removed(pattern: str, removed: list[str], added: list[str]) -> set[str]:
    """Names matching pattern on removed lines and on no added line of the whole diff (so not moved)."""
    rx = re.compile(pattern)
    gone = {m for line in removed for m in rx.findall(line)}
    back = {m for line in added for m in rx.findall(line)}
    return gone - back


def main() -> int:
    cur_s, new_s = sys.argv[1], sys.argv[2]
    cur, new = version(cur_s), version(new_s)
    if not cur or not new:
        print(f"Versioni non riconosciute: {cur_s} → {new_s}. Valuta a mano (RUNBOOK §4.2).")
        return 3
    if new <= cur:
        print(f"{new_s} non è più recente di {cur_s}: niente da fare.")
        return 2
    if new[0] != cur[0]:
        print(f"Nuova major ({cur_s} → {new_s}): NON ORA. Valuta a mano (RUNBOOK §4.2).")
        return 2

    review: list[str] = []
    commands, options, names, modules, commands_full = app_usage()

    # 1. Release notes of every version in (CUR, NEW]
    tags = json.loads(gh("release", "list", "-R", REPO, "-L", "100", "--json", "tagName"))
    between = sorted((t["tagName"] for t in tags if (v := version(t["tagName"])) and cur < v <= new),
                     key=version, reverse=True)
    if not any(version(t["tagName"]) == cur for t in tags):
        review.append(f"v{cur_s} non è tra le ultime 100 release: note incomplete")
    notes = "\n\n".join(f"## {t}\n" + json.loads(gh("release", "view", t, "-R", REPO, "--json", "body"))["body"]
                        for t in between)
    notes_file = ROOT / "build" / f"pmd3-notes-{new_s}.md"
    notes_file.parent.mkdir(exist_ok=True)
    notes_file.write_text(notes)
    print(f"Release: {len(between)} ({', '.join(between)})")
    print(f"Note complete: {notes_file}")

    breaking = [l.strip() for l in notes.splitlines() if re.search(r"breaking", l, re.I)]
    if breaking:
        review.append("le note citano BREAKING: " + " | ".join(breaking[:5]))

    # Leaf phrases of the commands the app spawns: "serve-web", "auto-mount", "crash parse", "syslog live"
    phrases = sorted({cmd[-1] if "-" in cmd[-1] else " ".join(cmd[-2:]) for cmd in commands_full if len(cmd) > 1})
    mentions = [l.strip() for l in notes.splitlines()
                if not l.lstrip().startswith(("#", "pymobiledevice3 ", "```"))
                and any(re.search(rf"(?<![\w-]){re.escape(p)}(?![\w-])", l) for p in phrases)]
    if mentions:
        print("\nDalle note, righe sui comandi usati dall'app (leggile, non bloccano):")
        for l in mentions[:30]:
            print(f"  · {l[:160]}")

    # 2. Upstream diff, crossed with what the app uses
    compare = json.loads(gh("api", f"repos/{REPO}/compare/v{cur_s}...v{new_s}"))
    files = compare.get("files", [])
    if len(files) >= 300:
        review.append(f"il diff ha {len(files)} file: GitHub ne mostra al massimo 300")
    code = [f for f in files if f["filename"].startswith("pymobiledevice3/")]
    no_patch = [f["filename"] for f in code if "patch" not in f and f.get("status") != "removed"
                and is_app_dependency(f["filename"], modules)]
    if no_patch:
        review.append("diff troppo grande da leggere per: " + ", ".join(no_patch))
    removed_files = [f["filename"] for f in code if f.get("status") == "removed"]
    lines = [l for f in code for l in f.get("patch", "").splitlines()]
    minus = [l[1:] for l in lines if l.startswith("-") and not l.startswith("---")]
    plus = [l[1:] for l in lines if l.startswith("+") and not l.startswith("+++")]

    gone_cmds = net_removed(r'\.command\(\s*"([\w-]+)"', minus, plus) | \
                net_removed(r'add_typer\(.*name="([\w-]+)"', minus, plus)
    gone_opts = net_removed(r'"(--[\w-]+)"', minus, plus)
    gone_names = net_removed(r"\b(?:def|class)\s+(\w+)", minus, plus) | \
                 net_removed(r"^([A-Z][A-Z0-9_]+)\s*=", minus, plus)
    hits = sorted(gone_cmds & commands) + sorted(gone_opts & options) + sorted(gone_names & names)
    print(f"\nFile cambiati: {len(files)} ({len(code)} nel pacchetto)")
    print(f"Rimossi a monte: {len(gone_cmds)} comandi, {len(gone_opts)} opzioni, {len(gone_names)} def/class")
    if hits:
        review.append("rimossi a monte e usati dall'app: " + ", ".join(hits))
    gone_modules = [f for f in removed_files if f.removesuffix(".py").replace("/", ".") in modules]
    if gone_modules:
        review.append("moduli usati dall'app rimossi: " + ", ".join(gone_modules))

    deps: list[str] = []
    pyproject = next((f for f in files if f["filename"] == "pyproject.toml"), None)
    if pyproject:
        deps = [l for l in pyproject.get("patch", "").splitlines()
                if re.match(r'^[-+]\s*"[\w.\[\]-]+\s*[<>=~!]', l)]
    if deps:
        print("\nDipendenze cambiate in pyproject.toml (attese nel lock):")
        for l in deps:
            print(f"  {l.strip()}")

    print()
    if review:
        print("VERDETTO: DA VALUTARE A MANO (RUNBOOK §4.2)")
        for r in review:
            print(f"  ! {r}")
        print("Se dopo la lettura è tutto a posto: ACCEPT=1 make pmd3-update")
        return 3
    print(f"VERDETTO: COMPATIBILE ({cur_s} → {new_s}): niente di ciò che l'app usa è stato rimosso.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
