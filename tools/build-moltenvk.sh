#!/bin/bash
# build-moltenvk.sh: builds the MoltenVK in CodeWeavers' published CrossOver sources (Apache-2.0;
# CrossOver 26.3.0: MoltenVK 1.2.10 with CodeWeavers' changes, e.g. geometryShader,
# pipelineStatisticsQuery and shaderCullDistance reported, which wined3d's Vulkan renderer needs
# for Direct3D 10/11) as an Intel libMoltenVK.dylib, with the Command Line Tools' clang and no
# Xcode project: the source list and settings below are the ones MoltenVK's Xcode projects use.
#
#   tools/build-moltenvk.sh [--base cx-26.3.0] [--work <folder>] [--jobs <n>]
#
# Output: <work>/stage/moltenvk-<base>/libMoltenVK.dylib (install name libMoltenVK.dylib, like
# the runtime's), its .sha256, BUILD.txt and MoltenVK's own MoltenVK_icd.json. To use it:
# build.sh <base> --moltenvk <work>/stage/moltenvk-<base>/libMoltenVK.dylib.
#
# Left out, as Wine doesn't use them: glslang (VK_NV_glsl_shader: GLSL shader modules; see
# tools/moltenvk/GLSLToSPIRVConverter-none.cpp) and SPIRV-Tools (only for logging disassembled
# SPIR-V: MVK_EXCLUDE_SPIRV_TOOLS).
#
# License: GPL-3.0-or-later.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
say() { printf '== %s\n' "$*"; }
die() { printf 'build-moltenvk.sh: %s\n' "$*" >&2; exit 1; }

base=cx-26.3.0; work="$here/work"; jobs="$(sysctl -n hw.ncpu)"
while [ $# -gt 0 ]; do
  case "$1" in
    --base) base="$2"; shift 2 ;;
    --work) work="$2"; shift 2 ;;
    --jobs) jobs="$2"; shift 2 ;;
    *) die "unknown option $1" ;;
  esac
done
case "$work" in *' '*) die "the work folder's path has a space; use a link without one" ;; esac
read_kv() { sed -n "s/^$2=//p" "$1" | head -1; }
bf="$here/bases/$base"; [ -f "$bf" ] || die "no base named $base"
[ "$(read_kv "$bf" kind)" = cx ] || die "$base isn't a CrossOver source base"
url="$(read_kv "$bf" url)"; want="$(read_kv "$bf" sha256)"; strip="$(read_kv "$bf" strip)"

# MoltenVK's own dependencies, at the revisions its ExternalRevisions name (checked below).
VKH_REV=fc6c06ac529e4b4b6e34c17cc650a8f62dee2eb0
VKH_SHA=6784d0df61144e5e08e16bfa110e1d287c2a0e3d41ef6a394cfef4b8f03da4c3
CEREAL_REV=51cbda5f30e56c801c07fe3d3aba5d7fb9e6cca4
CEREAL_SHA=26361b539fe50eee308b564faa2742166d2922a7ab0bd4870ac55708581228c8

dl="$work/dl"; mkdir -p "$dl"
sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }
fetch() { # fetch <url> <sha256> <file name>
  local f="$dl/$3"
  if [ ! -f "$f" ] || [ "$(sha256 "$f")" != "$2" ]; then
    say "Fetching $3"; curl -fL --retry 3 --proto '=https' -o "$f.part" "$1"; mv "$f.part" "$f"
  fi
  [ "$(sha256 "$f")" = "$2" ] || die "$3 isn't the file pinned (SHA-256 $2)"
}
fetch "$url" "$want" "$(basename "$url")"
fetch "https://github.com/KhronosGroup/Vulkan-Headers/archive/$VKH_REV.tar.gz" "$VKH_SHA" "Vulkan-Headers-${VKH_REV:0:8}.tar.gz"
fetch "https://github.com/USCiLab/cereal/archive/$CEREAL_REV.tar.gz" "$CEREAL_SHA" "cereal-${CEREAL_REV:0:8}.tar.gz"

# Sources: MoltenVK from the CrossOver archive, plus the two header-only dependencies.
src="$work/src/moltenvk-$base"
if [ ! -f "$src/.from-$want" ]; then
  say "Unpacking MoltenVK from $(basename "$url")"
  rm -rf "$src"; mkdir -p "$src"
  # Beside the base's Wine (subdir sources/wine, strip 2): sources/moltenvk.
  sub="$(read_kv "$bf" subdir)"; sub="${sub%/*}/moltenvk"
  tar xzf "$dl/$(basename "$url")" -C "$src" --strip-components="$strip" "$sub"
  mkdir -p "$src/External/Vulkan-Headers" "$src/External/cereal"
  tar xzf "$dl/Vulkan-Headers-${VKH_REV:0:8}.tar.gz" -C "$src/External/Vulkan-Headers" --strip-components=1
  tar xzf "$dl/cereal-${CEREAL_REV:0:8}.tar.gz" -C "$src/External/cereal" --strip-components=1
  touch "$src/.from-$want"
fi
[ "$(cat "$src/ExternalRevisions/Vulkan-Headers_repo_revision")" = "$VKH_REV" ] || die "MoltenVK names another Vulkan-Headers revision"
[ "$(cat "$src/ExternalRevisions/cereal_repo_revision")" = "$CEREAL_REV" ] || die "MoltenVK names another cereal revision"
version="$(sed -n 's/^#define MVK_VERSION_MAJOR *//p;s/^#define MVK_VERSION_MINOR *//p;s/^#define MVK_VERSION_PATCH *//p' "$src/MoltenVK/MoltenVK/API/mvk_private_api.h" | paste -sd. -)"
grep -q "_features.geometryShader = true" "$src/MoltenVK/MoltenVK/GPUObjects/MVKDevice.mm" \
  || die "this MoltenVK doesn't report geometryShader: not CodeWeavers' version"

# Compile: the settings of MoltenVK's Xcode projects (Release), for x86_64 and macOS 10.15.
obj="$work/build/moltenvk-$base"; rm -rf "$obj"; mkdir -p "$obj/gen"
# The revision header Xcode's build script makes from git (no git here): the archive's name.
printf '// Made by build-moltenvk.sh\nstatic const char* mvkRevString = "%s";\n' "${base}-$version" > "$obj/gen/mvkGitRevDerived.h"
cc="$(xcrun --find clang)"; sdk="$(xcrun --sdk macosx --show-sdk-path)"
incs=(-I"$obj/gen" -I"$src/MoltenVK/include" -I"$src/MoltenVKShaderConverter" -I"$src/External/SPIRV-Cross"
      -I"$src/External/cereal/include" -I"$src/Common" -I"$src/MoltenVKShaderConverter/MoltenVKShaderConverter")
for d in "$src"/MoltenVK/MoltenVK/*/; do incs+=(-I"${d%/}"); done
flags=(-arch x86_64 -mmacosx-version-min=10.15 -isysroot "$sdk" -Os -g0 -fvisibility=hidden -fno-common -w
       -DNDEBUG=1 -DSPIRV_CROSS_NAMESPACE_OVERRIDE=MVK_spirv_cross -DMVK_FRAMEWORK_VERSION="$version"
       -DMVK_EXCLUDE_SPIRV_TOOLS=1 "${incs[@]}")
list="$obj/sources.txt"
{
  find "$src/MoltenVK/MoltenVK" "$src/Common" -type f \( -name '*.mm' -o -name '*.m' -o -name '*.cpp' \)
  for f in FileSupport.mm GLSLConversion.mm SPIRVConversion.mm SPIRVSupport.cpp SPIRVToMSLConverter.cpp; do
    echo "$src/MoltenVKShaderConverter/MoltenVKShaderConverter/$f"
  done
  echo "$here/tools/moltenvk/GLSLToSPIRVConverter-none.cpp"
  for f in spirv_cfg spirv_cross spirv_cross_parsed_ir spirv_glsl spirv_msl spirv_parser spirv_reflect; do
    echo "$src/External/SPIRV-Cross/$f.cpp"
  done
} | sort > "$list"
say "Compiling MoltenVK $version ($(wc -l < "$list" | tr -d ' ') files, $jobs jobs)"
export CC="$cc" OBJ="$obj"
printf '%s\n' "${flags[@]}" > "$obj/flags.txt"
compile_one() {
  local f="$1" o; o="$OBJ/$(echo "$f" | shasum | cut -c1-12)-$(basename "${f%.*}").o"
  local lang=()
  case "$f" in
    *.mm) lang=(-x objective-c++ -std=c++17 -stdlib=libc++) ;;
    *.m) lang=(-x objective-c) ;;
    *.cpp) lang=(-x c++ -std=c++17 -stdlib=libc++) ;;
  esac
  local fl=(); while IFS= read -r l; do fl+=("$l"); done < "$OBJ/flags.txt"
  "$CC" "${lang[@]}" "${fl[@]}" -c "$f" -o "$o" 2> "$o.log" || { echo "FAILED: $f"; tail -20 "$o.log"; return 1; }
}
export -f compile_one
tr '\n' '\0' < "$list" | xargs -0 -n1 -P "$jobs" bash -c 'compile_one "$0"' || die "compiling failed"

# Link a dylib with the runtime's install name and MoltenVK's frameworks.
out="$work/stage/moltenvk-$base"; rm -rf "$out"; mkdir -p "$out"
say "Linking libMoltenVK.dylib"
"$cc" -arch x86_64 -mmacosx-version-min=10.15 -isysroot "$sdk" -dynamiclib -o "$out/libMoltenVK.dylib" "$obj"/*.o \
  -install_name libMoltenVK.dylib -current_version 1.0.0 -compatibility_version 1.0.0 \
  -framework Metal -framework Foundation -framework QuartzCore -framework IOSurface -framework IOKit \
  -framework CoreGraphics -framework AppKit -lobjc -lc++ -Wl,-dead_strip
nm -gU "$out/libMoltenVK.dylib" | grep -q " _vkGetInstanceProcAddr$" || die "vkGetInstanceProcAddr isn't exported"
nm -gU "$out/libMoltenVK.dylib" | grep -q " _vk_icdGetInstanceProcAddr$" || die "vk_icdGetInstanceProcAddr isn't exported"
codesign -f -s - "$out/libMoltenVK.dylib" 2>/dev/null
sha256 "$out/libMoltenVK.dylib" > "$out/libMoltenVK.dylib.sha256"
# Its own ICD manifest, for the API version it reports (build.sh --moltenvk reads it).
cp "$src/MoltenVK/icd/MoltenVK_icd.json" "$out/MoltenVK_icd.json"
{
  echo "MoltenVK $version from $(basename "$url") (sources/moltenvk; SHA-256 $want)"
  echo "Vulkan-Headers $VKH_REV, cereal $CEREAL_REV, SPIRV-Cross as in the archive"
  echo "Built with: $("$cc" --version | head -1), SDK $(basename "$sdk"); without glslang and SPIRV-Tools"
  echo "License: Apache-2.0 (MoltenVK, SPIRV-Cross, Vulkan-Headers), BSD-3-Clause (cereal)"
} > "$out/BUILD.txt"
say "Built $out/libMoltenVK.dylib ($(cut -c1-16 < "$out/libMoltenVK.dylib.sha256")…)"
