#!/usr/bin/env bash
# Checks whether a new pymobiledevice3 is compatible with PhoneDeck and, if so, updates to it:
# lock, install behind the check.py gate, tests, app build, RUNBOOK version. See RUNBOOK §4.
#
#   make pmd3-check                        analysis only (latest on PyPI), changes nothing
#   make pmd3-update                       analysis, then update if compatible
#   make pmd3-update PMD3_VERSION=11.80.0  a specific version instead of the latest
#
# Options (environment or make variables):
#   ACCEPT=1        go on even if the analysis says "review by hand" (after reading it)
#   CHECK_DEVICE=1  the gate also runs the device checks (connect the iPhone, ideally over USB)
#   INSTALL=1       finish with `make install` (restarts PhoneDeck)
#
# If a step fails, the lock goes back to the committed one and build/python to the previous runtime.
# On success it commits the lock and RUNBOOK.md ("Update pymobiledevice3 to <version>").
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
LOCK=scripts/pymobiledevice3.lock
PY=build/python/bin/python3

die() { echo "✗ $*" >&2; exit 1; }
command -v gh >/dev/null || die "serve gh (brew install gh, poi gh auth login)"
[[ -x "$PY" ]] || die "manca build/python: lancia prima 'make python'"

CUR=$(sed -n 's/^pymobiledevice3==\([^ ]*\).*/\1/p' "$LOCK")
commit_update() {   # $1 = version; commits only the lock and the RUNBOOK
    git commit -q -m "Update pymobiledevice3 to $1" -- "$LOCK" RUNBOOK.md
    echo "✓ Commit: $(git log -1 --format='%h %s')"
}
if [[ "${CHECK_ONLY:-0}" != 1 ]] && ! git diff --quiet -- "$LOCK"; then
    # A previous run that finished but was never committed: the lock matches the installed runtime.
    if [[ "$("$PY" -I -m pymobiledevice3 version 2>/dev/null)" == "$CUR" ]]; then
        echo "Aggiornamento precedente a $CUR completato ma non committato: lo committo."
        commit_update "$CUR"
    else
        die "$LOCK ha modifiche non committate che non corrispondono a build/python: committale o 'git checkout -- $LOCK'"
    fi
fi
NEW="${PMD3_VERSION:-}"
if [[ -z "$NEW" ]]; then
    NEW=$(curl -fsS https://pypi.org/pypi/pymobiledevice3/json \
          | "$PY" -I -c 'import json, sys; print(json.load(sys.stdin)["info"]["version"])') \
        || die "non riesco a leggere l'ultima versione da PyPI"
fi
echo "pymobiledevice3: lock $CUR, candidata $NEW"
[[ "$CUR" == "$NEW" ]] && { echo "Già aggiornato."; exit 0; }

echo
echo "── 1/5 Compatibilità"
set +e
"$PY" -I scripts/pmd3-compat.py "$CUR" "$NEW"
VERDICT=$?
set -e
[[ "${CHECK_ONLY:-0}" == 1 ]] && exit "$VERDICT"
case "$VERDICT" in
    0) ;;
    3) [[ "${ACCEPT:-0}" == 1 ]] || exit 3
       echo "ACCEPT=1: proseguo nonostante il verdetto." ;;
    *) exit "$VERDICT" ;;
esac

SWAPPED=0
restore() {
    echo "✗ Aggiornamento interrotto: ripristino." >&2
    git checkout -- "$LOCK"
    if [[ "$SWAPPED" == 1 ]]; then make -s python-rollback >&2; fi
    echo "Lock e runtime tornati a $CUR. Dettagli sopra; RUNBOOK §4.3." >&2
}
trap restore ERR

echo
echo "── 2/5 Lock"
command -v uv >/dev/null || die "serve uv (brew install uv)"
./scripts/lock-python.sh "$NEW" >/dev/null
echo "Pacchetti cambiati:"
git diff "$LOCK" | grep -E '^[-+][A-Za-z0-9_.-]+==' | sed 's/ \\$//; s/^/  /' || true

echo
echo "── 3/5 Installazione con verifica (check.py)"
./scripts/fetch-python.sh   # swaps build/python only once check.py passed, as its last step
SWAPPED=1
[[ "$("$PY" -I -m pymobiledevice3 version)" == "$NEW" ]] || false

echo
echo "── 4/5 Test e build"
make -s test
make -s app

echo
echo "── 5/5 RUNBOOK"
C=${CUR//./\\.}
sed -i '' -e "s/(currently \`$C\`)/(currently \`$NEW\`)/" -e "s/NEW=$C\$/NEW=$NEW/" \
          -e "s/PMD3_VERSION=$C make lock/PMD3_VERSION=$NEW make lock/" \
          -e "s/Update pymobiledevice3 to $C\"/Update pymobiledevice3 to $NEW\"/" RUNBOOK.md
trap - ERR

commit_update "$NEW"

[[ "${INSTALL:-0}" == 1 ]] && make -s install

echo
echo "✓ pymobiledevice3 $CUR → $NEW pronto (note: build/pmd3-notes-$NEW.md)."
[[ "${INSTALL:-0}" == 1 ]] || echo "Poi: make install   # riavvia PhoneDeck: chiudi prima il mirroring"
echo "Se qualcosa non va: make python-rollback && make install && git revert HEAD"
