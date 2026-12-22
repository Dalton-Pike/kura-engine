#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Use the staged engine in a dedicated bottle, without inheriting Intel Wine paths.
set -euo pipefail
if [[ $# -lt 2 || "${WINEPREFIX:-}" != /* || "$WINEPREFIX" = / ]]; then
  echo 'Usage: WINEPREFIX=/absolute/prefix tools/run-mach9.sh <engine-root> <wine arguments...>' >&2
  exit 2
fi
root="$(cd -- "$1" && pwd -P)"
shift
if [[ ! -x "$root/bin/wineserver" || ! -x "$root/bin/wine" ||
      ! -f "$root/lib/wine/aarch64-unix/libwow64fex.so" ]]; then
  echo "Incomplete Mach9 engine at $root" >&2
  exit 2
fi

unset WINEARCH WINELOADER WINEDLLPATH WINE_COMPATDB WINE_COMPATDB_FILE \
  DYLD_LIBRARY_PATH DYLD_FALLBACK_LIBRARY_PATH DYLD_INSERT_LIBRARIES \
  VK_DRIVER_FILES VK_ICD_FILENAMES VK_ADD_DRIVER_FILES CX_BOTTLE CX_ROOT CX_GRAPHICS_BACKEND
export WINESERVER="$root/bin/wineserver"
export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:-winemenubuilder.exe=d}"
# The DirectDraw fallback is separate from the built-in mtld3d and DXMT bridges.
export WINE_D3D_CONFIG=renderer=gdi
exec "$root/bin/wine" "$@"
