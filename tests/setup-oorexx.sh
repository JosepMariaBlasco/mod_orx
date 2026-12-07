#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# tests/setup-oorexx.sh -- build and install the ooRexx that mod_orx builds and
# tests against: ooRexx's main/trunk, from its Subversion repository. Linux
# and macOS (Windows: .github/workflows/oorexx-windows.yml).
#
# Usage:  tests/setup-oorexx.sh [PREFIX]          (default PREFIX: /usr/local)
#
# No revision is pinned (the family's rule since 7 Dec 2026, while ooRexx
# 5.3.0 is in alpha): by default it is the newest revision of main/trunk at
# the moment the script runs. To build one given revision (to find which
# commit of ooRexx changed something), set OOREXX_REV to its number.
#
# The sources are exported to build/oorexx/ (ignored by git), built with
# CMake (Release) and installed in PREFIX, with sudo if PREFIX is not
# writable. Nothing is done if PREFIX already has that revision. Under
# GitHub Actions, PREFIX/bin is added to the path, OOREXX_PREFIX and
# OOREXX_REV to the environment of the following steps, and the revision to
# the run's summary.
#
# Needs: svn (installed if missing: apt-get or brew), cmake, make, a C++
# compiler.
#
# Adapted from BSF4ooRexx's scripts/setup-oorexx.sh (5d556cc).
# -----------------------------------------------------------------------------
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PREFIX="${1:-/usr/local}"
SVN_URL="https://svn.code.sf.net/p/oorexx/code-0/main/trunk"
WORK="$ROOT/build/oorexx"

# svn_try COMMAND...: SourceForge now and then refuses a connection; try up
# to five times, with a growing pause in between.
svn_try() {
  local n=1
  until "$@"; do
    [ "$n" -lt 5 ] || { echo "   failed after $n attempts: $*" >&2; return 1; }
    echo "   attempt $n failed, trying again in $((n * 10)) s: $*" >&2
    sleep $((n * 10)); n=$((n + 1))
  done
}

SUDO=""; [ "$(id -u)" = 0 ] || SUDO="sudo"
JOBS=$(getconf _NPROCESSORS_ONLN 2> /dev/null || echo 2)

if ! command -v svn > /dev/null; then
  echo "== installing subversion"
  if command -v apt-get > /dev/null; then
    $SUDO apt-get update -q > /dev/null
    $SUDO apt-get install -y -q subversion > /dev/null
  elif command -v brew > /dev/null; then
    brew install subversion > /dev/null
  else
    echo "no svn, and no apt-get or brew to install it" >&2; exit 1
  fi
fi

REV="${OOREXX_REV:-}"
if [ -z "$REV" ] || [ "$REV" = HEAD ]; then
  REV="$(svn_try svn info --show-item last-changed-revision "$SVN_URL")"
fi
case "$REV" in ''|*[!0-9]*) echo "not a revision number: \"$REV\"" >&2; exit 1 ;; esac

have="$("$PREFIX/bin/rexx" -v 2> /dev/null | sed -n '1s/.* r\([0-9][0-9]*\).*/\1/p' || true)"
if [ "$have" = "$REV" ]; then
  echo "== ooRexx main/trunk r$REV is already in $PREFIX"
else
  echo "== ooRexx main/trunk r$REV -> $PREFIX${have:+ (replacing r$have)}"
  SRC="$WORK/src-r$REV"; BLD="$WORK/bld-r$REV"
  mkdir -p "$WORK"
  if [ ! -f "$SRC/CMakeLists.txt" ]; then
    rm -rf "$SRC.tmp"
    svn_try svn export -q --force -r "$REV" "$SVN_URL" "$SRC.tmp"
    mv "$SRC.tmp" "$SRC"
  fi
  # An export is not a working copy: the revision is given to CMake (without
  # it the build is r0, and the Rexx Parser that comes with ooRexx refuses
  # to load).
  cmake -S "$SRC" -B "$BLD" -DCMAKE_BUILD_TYPE=Release -DBUILD_DOCS=OFF \
        -DCMAKE_INSTALL_PREFIX="$PREFIX" -DORX_BLD_LVL="$REV" > "$WORK/cmake-r$REV.log" 2>&1 \
    || { tail -30 "$WORK/cmake-r$REV.log"; echo "cmake failed: $WORK/cmake-r$REV.log" >&2; exit 1; }
  make -C "$BLD" -j"$JOBS" > "$WORK/make-r$REV.log" 2>&1 \
    || { tail -40 "$WORK/make-r$REV.log"; echo "make failed: $WORK/make-r$REV.log" >&2; exit 1; }

  INSTALL_SUDO=""
  mkdir -p "$PREFIX" 2> /dev/null || true
  [ -w "$PREFIX" ] || INSTALL_SUDO="$SUDO"
  # A package of ooRexx in the same prefix would leave its own files behind.
  if [ "$PREFIX" = /usr/local ] && command -v dpkg > /dev/null && dpkg -s oorexx > /dev/null 2>&1; then
    echo "   removing the installed oorexx package"
    $SUDO dpkg -r oorexx > /dev/null 2>&1
  fi
  $INSTALL_SUDO make -C "$BLD" install > "$WORK/install-r$REV.log" 2>&1 \
    || { tail -20 "$WORK/install-r$REV.log"; echo "make install failed" >&2; exit 1; }
  if [ "$PREFIX" = /usr/local ] && command -v ldconfig > /dev/null; then $SUDO ldconfig 2> /dev/null || true; fi
fi

if [ -n "${GITHUB_PATH:-}" ]; then
  echo "$PREFIX/bin" >> "$GITHUB_PATH"
  { echo "OOREXX_PREFIX=$PREFIX"; echo "OOREXX_REV=$REV"; } >> "$GITHUB_ENV"
  [ -z "${GITHUB_STEP_SUMMARY:-}" ] || echo "ooRexx: main/trunk **r$REV**, built from SVN" >> "$GITHUB_STEP_SUMMARY"
  echo "::notice title=ooRexx::main/trunk r$REV, built from SVN"
fi
"$PREFIX/bin/rexx" -v | head -1
