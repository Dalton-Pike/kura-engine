#!/bin/bash
# fetch-runtime-sources.sh <download folder> <sources folder>: downloads the source of each
# bundled library listed in deps/runtime-sources into <download folder> (kept between runs),
# copies them into <sources folder>, and writes SOURCES.txt there (name, version, license,
# file, SHA-256, where it came from). Stops while any version is unconfirmed ("?").
# License: GPL-3.0-or-later.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; dl="$1"; out="$2"
list="$here/runtime-sources"
if grep -v '^#' "$list" | cut -d'|' -f2 | grep -qx '?'; then
  echo "fetch-runtime-sources.sh: these versions aren't confirmed yet:" >&2
  grep -v '^#' "$list" | awk -F'|' '$2=="?" {print "  " $1}' >&2
  exit 1
fi
mkdir -p "$dl/runtime-sources" "$out"
{ echo "# The bundled runtime libraries' sources, as fetched for this release."
  echo "# name | version | license | file | SHA-256 | from"; } > "$out/SOURCES.txt"
grep -v '^#' "$list" | while IFS='|' read -r name version url license; do
  [ -n "$name" ] || continue
  f="$dl/runtime-sources/$(basename "$url")"
  [ -s "$f" ] || curl -fL --retry 3 --proto '=https' -o "$f.part" "$url" && { [ -s "$f" ] || mv "$f.part" "$f"; }
  cp "$f" "$out/"
  printf '%s | %s | %s | %s | %s | %s\n' "$name" "$version" "$license" "$(basename "$f")" \
    "$(shasum -a 256 "$f" | cut -d' ' -f1)" "$url" >> "$out/SOURCES.txt"
done
