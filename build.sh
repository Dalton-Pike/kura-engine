#!/bin/bash
# build.sh: prepare the signed Apple silicon runtime or build Intel Wine from source.
#   ./build.sh mach9-0.4.0 [--work <folder>] [--smoke] [--graphics]
#   ./build.sh mach9-0.4.0 --verify-root <installed-engine-folder>
#
# Intel builds
#
#   ./build.sh <base> [--id <engine id>] [--work <folder>] [--jobs <n>] [--keep-build]
#                     [--runtime-from <folder>] [--moltenvk <dylib>] [--smoke] [--sources]
#
#   <base>            a file in bases/ (upstream-11.23, cx-26.3.0, ...)
#   --id              the engine's id (default: the base file's id). Never reuse one: a fix is a
#                     new id.
#   --work            where downloads, sources, objects and outputs go (default: ./work)
#   --keep-build      reuse the object folder of an earlier run (a quick rebuild after a patch)
#   --runtime-from    an unpacked copy of the runtime archive in deps/runtime (its
#                     "Wine Devel.app/Contents/Resources/wine" folder), instead of downloading it
#   --moltenvk        a libMoltenVK.dylib to ship instead of the runtime's (CodeWeavers' MoltenVK
#                     from tools/build-moltenvk.sh, for the cx bases; its BUILD.txt and
#                     MoltenVK_icd.json beside it)
#   --smoke           after packing, start the engine once in a throwaway prefix: its version, a
#                     new prefix, and one 64-bit and one 32-bit program
#   --sources         also gather the release's complete sources in <work>/out/<id>-sources
#   --configure-only  stop after configure (a quick check of the tools and libraries)
#
# Steps: fetch the base (checked by SHA-256), unpack it fresh, apply the series strictly (the
# first patch that doesn't apply stops the build), configure Intel Unix code plus i386 and
# x86_64 Windows code built with clang (never mingw-gcc: 32-bit x87 math is slow under
# Rosetta), build, install, bundle the runtime libraries beside it, check, pack.
#
# Needs: Xcode's command-line tools (clang, the macOS SDK), LLVM's clang and lld (lld-link) for
# the Windows side, GNU bison 3 or newer, flex, gettext's msgfmt, curl, xz, and the headers of
# FreeType, GnuTLS and SDL2 (Homebrew's are fine: their libraries aren't linked, only their
# headers are read). On an Apple silicon Mac the Unix side is still built for Intel.
#
# License: GPL-3.0-or-later (this script). The patches are LGPL-2.1-or-later, as Wine.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
say() { printf '== %s\n' "$*"; }
die() { printf 'build.sh: %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------------------------------------
# Arguments.
[ $# -ge 1 ] || die "usage: build.sh <base> [--id <id>] [--work <folder>] [--jobs <n>] [--keep-build] [--runtime-from <folder>] [--series <file>] [--smoke] [--sources]"
base="$1"; shift
[[ "$base" =~ ^[a-z0-9][a-z0-9.-]*$ ]] || die "bad base: $base"
[ -f "$here/bases/$base" ] || die "no base named $base in bases/"
# The Apple silicon loader carries its own signature and entitlements. Never
# pass it through the Intel build's library replacement or ad hoc signing.
if [ "$base" = mach9-0.4.0 ]; then
  exec python3 "$here/tools/mach9.py" "$@"
fi
id=""; work="$here/work"; jobs="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"; keep=0
runtime_from=""; moltenvk=""; smoke=0; sources=0; configure_only=0; series_file=""; stage_only=0
while [ $# -gt 0 ]; do
  case "$1" in
    --id) id="$2"; shift 2 ;;
    --work) work="$2"; shift 2 ;;
    --jobs) jobs="$2"; shift 2 ;;
    --keep-build) keep=1; shift ;;
    --runtime-from) runtime_from="$2"; shift 2 ;;
    --moltenvk) moltenvk="$2"; shift 2 ;;
    --series) series_file="$2"; shift 2 ;;   # another list of patches/<base>/ (experiments)
    --smoke) smoke=1; shift ;;
    --sources) sources=1; shift ;;
    --configure-only) configure_only=1; shift ;;
    --stage-only) stage_only=1; shift ;;   # stop at the finished folder: no archive (experiments)
    *) die "unknown option $1" ;;
  esac
done

# A base file and a deps file are plain key=value lines; nothing in them is run.
read_kv() { # read_kv <file> <prefix>: sets <prefix><key> for each key=value line
  local line k v
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    k="${line%%=*}"; v="${line#*=}"
    [[ "$k" =~ ^[a-z_0-9]+$ ]] || die "$1: bad line: $line"
    printf -v "$2$k" '%s' "$v"
  done < "$1"
}
read_kv "$here/bases/$base" b_
read_kv "$here/deps/runtime" rt_
read_kv "$here/deps/gstreamer-devel" gst_
: "${b_kind:?}" "${b_wine:?}" "${b_url:?}" "${b_sha256:?}" "${b_strip:?}"
id="${id:-${KURA_ENGINE_ID:-$b_id}}"
[[ "$id" =~ ^[a-z0-9][a-z0-9.-]*$ ]] || die "bad engine id: $id"
[[ "$id" != mach9-* ]] || die "reserved Apple silicon engine id: $id"
mvk_json=""
if [ -n "$moltenvk" ]; then
  for f in BUILD.txt MoltenVK_icd.json; do
    [ -f "$moltenvk" ] && [ -f "$(dirname "$moltenvk")/$f" ] || die "--moltenvk wants a libMoltenVK.dylib with its $f beside it (tools/build-moltenvk.sh)"
  done
  [ "$(otool -D "$moltenvk" | tail -1)" = libMoltenVK.dylib ] || die "$moltenvk's install name isn't libMoltenVK.dylib"
  lipo -archs "$moltenvk" | grep -qw x86_64 || die "$moltenvk has no x86_64 code"
fi
case "$id" in *crossover*|*codeweavers*|*cx*) die "an engine id never names CodeWeavers or their product: $id" ;; esac
min_macos="${KURA_MIN_MACOS:-10.15}"

case "$work$here" in *' '*) die "make can't build in a path with spaces ($here, $work): run build.sh and give --work through links without any" ;; esac
dl="$work/dl"; src="$work/src/$base"; obj="$work/build/$base"; deps="$work/deps"
stage="$work/stage/$id"; out="$work/out"
wine_dir="$stage/Contents/Resources/wine"
mkdir -p "$dl" "$deps" "$out"

# ---------------------------------------------------------------------------------------------
# Tools.
host_cc="${HOST_CC:-xcrun clang}"
$host_cc -arch x86_64 --version >/dev/null 2>&1 || die "Xcode's clang is missing (xcode-select --install)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
brew_prefix() { command -v brew >/dev/null && brew --prefix "$1" 2>/dev/null || true; }
pe_cc="${PE_CC:-}"
if [ -z "$pe_cc" ]; then
  for c in "$(brew_prefix llvm)/bin/clang" /usr/local/opt/llvm/bin/clang /opt/homebrew/opt/llvm/bin/clang; do
    [ -x "$c" ] && { pe_cc="$c"; break; }
  done
fi
[ -n "$pe_cc" ] && [ -x "$pe_cc" ] || die "LLVM's clang is missing (brew install llvm lld), or set PE_CC"
llvm_bin="$(dirname "$pe_cc")"
lld_bin=""
for d in "$llvm_bin" "$(brew_prefix lld)/bin" /usr/local/opt/lld/bin /opt/homebrew/opt/lld/bin /opt/homebrew/opt/lld@*/bin /usr/local/opt/lld@*/bin; do
  [ -x "$d/lld-link" ] && { lld_bin="$d"; break; }
done
[ -n "$lld_bin" ] || die "lld-link is missing (brew install lld)"
# LLVM's tools go after the system's, so plain `clang` stays Xcode's.
export PATH="$PATH:$lld_bin:$llvm_bin"
bison_ok() { "$1" --version 2>/dev/null | head -1 | grep -qE ' ([3-9]|[1-9][0-9])\.[0-9]'; }
if [ -z "${BISON:-}" ]; then
  for b in "$(brew_prefix bison)/bin/bison" /usr/local/opt/bison/bin/bison /opt/homebrew/opt/bison/bin/bison bison; do
    command -v "$b" >/dev/null 2>&1 && bison_ok "$b" && { BISON="$(command -v "$b")"; break; }
  done
fi
[ -n "${BISON:-}" ] && bison_ok "$BISON" || die "GNU bison 3.0 or newer is needed (brew install bison, or set BISON=...)"
FLEX="${FLEX:-$(command -v flex || true)}"; [ -n "$FLEX" ] || die "flex is missing"
msgfmt="$(command -v msgfmt || true)"
[ -n "$msgfmt" ] || for m in "$(brew_prefix gettext)/bin/msgfmt" /opt/homebrew/bin/msgfmt /usr/local/bin/msgfmt; do [ -x "$m" ] && { msgfmt="$m"; break; }; done
[ -n "$msgfmt" ] && export PATH="$PATH:$(dirname "$msgfmt")"
inc="${KURA_DEPS_INCLUDE:-}"
if [ -z "$inc" ]; then
  for p in "$(brew_prefix freetype)" /opt/homebrew /usr/local; do
    [ -n "$p" ] && [ -f "$p/include/freetype2/ft2build.h" ] && { inc="$(dirname "$p/include/freetype2")"; break; }
  done
fi
[ -n "$inc" ] && [ -f "$inc/freetype2/ft2build.h" ] || die "FreeType's headers are missing (brew install freetype, or set KURA_DEPS_INCLUDE)"
inc_gnutls="${KURA_GNUTLS_INCLUDE:-$(p="$(brew_prefix gnutls)"; [ -n "$p" ] && echo "$p/include" || echo "$inc")}"
inc_sdl="${KURA_SDL2_INCLUDE:-$(p="$(brew_prefix sdl2)"; [ -n "$p" ] && echo "$p/include/SDL2" || echo "$inc/SDL2")}"
[ -f "$inc_gnutls/gnutls/gnutls.h" ] || die "GnuTLS's headers are missing (brew install gnutls)"
[ -f "$inc_sdl/SDL.h" ] || die "SDL2's headers are missing (brew install sdl2)"

sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }
fetch() { # fetch <url> <sha256> <file name>: into $dl, checked; a file already there is checked too
  local url="$1" want="$2" name="$3" f="$dl/$3"
  if [ ! -f "$f" ] || [ "$(sha256 "$f")" != "$want" ]; then
    say "Fetching $name"
    curl -fL --retry 3 --proto '=https' -o "$f.part" "$url"
    mv "$f.part" "$f"
  fi
  [ "$(sha256 "$f")" = "$want" ] || die "$name is not the file pinned ($(sha256 "$f"), want $want): stopping"
}

# ---------------------------------------------------------------------------------------------
# The base, fresh, and the series.
base_file="$(basename "$b_url")"
fetch "$b_url" "$b_sha256" "$base_file"
series="${series_file:-$here/patches/$base/series}"; [ -f "$series" ] || die "no series file $series"
patch_list() { [ -f "$series" ] && grep -vE '^[[:space:]]*(#|$)' "$series" || true; }
# What the source tree is made of: the base and each patch's bytes. With --keep-build, a tree
# made of exactly the same is kept (so make rebuilds only what changed since); a tree of the
# same base with other patches gets its patches swapped in place (the old ones, kept in
# .kura-applied, taken back out in reverse order), so make rebuilds only what they touch.
stamp="$( { echo "$b_sha256"; for p in $(patch_list); do echo "$p $(sha256 "$here/patches/$base/$p")"; done; } | shasum -a 256 | cut -d' ' -f1)"
patches_json=""
for p in $(patch_list); do
  f="$here/patches/$base/$p"
  [ -f "$f" ] || die "the series names $p, which isn't in patches/$base/"
  patches_json="$patches_json${patches_json:+,}
    { \"name\": \"$p\", \"sha256\": \"$(sha256 "$f")\" }"
done
applied="$src/.kura-applied"
apply_series() { # apply_series [<n kept>]: apply the series (after its first <n> patches, already
  # in the tree) and keep a copy of each patch, in order, in $applied
  local keep_n="${1:-0}" i=0 p f
  [ "$keep_n" -gt 0 ] || { rm -rf "$applied"; mkdir -p "$applied"; }
  for p in $(patch_list); do
    i=$((i + 1)); [ "$i" -le "$keep_n" ] && continue
    f="$here/patches/$base/$p"
    say "Applying $p"
    (cd "$src" && git apply --check "$f" 2>&1) || die "$p doesn't apply to $base: stopping"
    (cd "$src" && git apply --whitespace=nowarn "$f")
    cp "$f" "$applied/"; echo "$p" >> "$applied/order"
  done
  echo "$b_sha256" > "$src/.kura-base"; echo "$stamp" > "$src/.kura-stamp"
}
if [ "$keep" = 1 ] && [ "$(cat "$src/.kura-stamp" 2>/dev/null)" = "$stamp" ]; then
  say "Keeping the source tree in $src (same base and patches)"
elif [ "$keep" = 1 ] && [ "$(cat "$src/.kura-base" 2>/dev/null)" = "$b_sha256" ] && [ -f "$applied/order" ]; then
  say "Keeping the source tree in $src (same base): swapping the patches that changed"
  rm -f "$src/.kura-stamp"
  # The patches both series start with, unchanged, stay in.
  same=0; new_list=($(patch_list)); old_list=($(cat "$applied/order"))
  while [ "$same" -lt "${#old_list[@]}" ] && [ "$same" -lt "${#new_list[@]}" ] \
        && [ "${old_list[$same]}" = "${new_list[$same]}" ] \
        && cmp -s "$applied/${old_list[$same]}" "$here/patches/$base/${new_list[$same]}"; do same=$((same + 1)); done
  for ((i = ${#old_list[@]} - 1; i >= same; i--)); do
    p="${old_list[$i]}"; say "Taking out $p"
    (cd "$src" && git apply -R --check "$applied/$p" 2>&1) || die "$p won't come out of $src cleanly: rebuild without --keep-build"
    (cd "$src" && git apply -R --whitespace=nowarn "$applied/$p")
    rm -f "$applied/$p"
  done
  head -n "$same" "$applied/order" > "$applied/order.new"; mv "$applied/order.new" "$applied/order"
  apply_series "$same"
else
  say "Unpacking $base_file"
  rm -rf "$src"; mkdir -p "$src"
  if [ -n "${b_subdir:-}" ]; then
    tar xzf "$dl/$base_file" -C "$src" --strip-components "$b_strip" "$b_subdir"
  else
    tar xzf "$dl/$base_file" -C "$src" --strip-components "$b_strip"
  fi
  grep -q "Wine version $b_wine\$" "$src/VERSION" || die "the base says $(cat "$src/VERSION"), not Wine $b_wine"
  apply_series
fi

# ---------------------------------------------------------------------------------------------
# The runtime libraries (linked against and bundled), and GStreamer's headers.
rt="$deps/runtime"
if [ -n "$runtime_from" ]; then
  [ -x "$runtime_from/bin/wine" ] && [ -d "$runtime_from/lib/GStreamer.framework" ] || die "--runtime-from isn't an unpacked runtime ($runtime_from)"
  rt_src="$runtime_from (a local copy of $rt_url)"
  if [ ! -f "$rt/.from-local" ]; then
    rm -rf "$rt"; mkdir -p "$rt"
    cp -cR "$runtime_from/lib" "$rt/lib" 2>/dev/null || cp -R "$runtime_from/lib" "$rt/lib"
    mkdir -p "$rt/share/wine"; cp -R "$runtime_from/share/wine/mono" "$runtime_from/share/wine/gecko" "$rt/share/wine/"
    cp -R "$runtime_from/share/vulkan" "$rt/share/vulkan"
    rm -rf "$rt/lib/wine"; : > "$rt/.from-local"
  fi
else
  fetch "$rt_url" "$rt_sha256" "$(basename "$rt_url")"
  rt_src="$rt_url"
  if [ ! -f "$rt/.from-$rt_sha256" ]; then
    say "Unpacking the runtime libraries"
    rm -rf "$rt" "$deps/runtime-unpack"; mkdir -p "$deps/runtime-unpack" "$rt"
    tar xJf "$dl/$(basename "$rt_url")" -C "$deps/runtime-unpack"
    r="$deps/runtime-unpack/$rt_root"
    [ -d "$r/lib" ] || die "the runtime archive has no $rt_root/lib"
    mv "$r/lib" "$rt/lib"; mkdir -p "$rt/share/wine"; mv "$r/share/wine/mono" "$r/share/wine/gecko" "$rt/share/wine/"
    rm -rf "$deps/runtime-unpack" "$rt/lib/wine"; : > "$rt/.from-$rt_sha256"
  fi
fi
rtlib="$rt/lib"
gst="$deps/gstreamer-devel"
if [ ! -f "$gst/.from-$gst_sha256" ]; then
  fetch "$gst_url" "$gst_sha256" "$(basename "$gst_url")"
  say "Unpacking GStreamer's headers"
  rm -rf "$gst" "$deps/gst-unpack"; mkdir -p "$gst"
  pkgutil --expand-full "$dl/$(basename "$gst_url")" "$deps/gst-unpack"
  for p in "$deps/gst-unpack"/*/Payload; do
    [ -d "$p/include" ] && cp -R "$p/include" "$gst/" 2>/dev/null || true
    [ -d "$p/lib/glib-2.0/include" ] && { mkdir -p "$gst/lib/glib-2.0"; cp -R "$p/lib/glib-2.0/include" "$gst/lib/glib-2.0/"; }
  done
  rm -rf "$deps/gst-unpack"; : > "$gst/.from-$gst_sha256"
fi
# Wine opens FreeType, GnuTLS, SDL2 and Vulkan by name at run time, and configure takes each
# name from the library it links against. The runtime's copies carry bare install names
# (libgnutls.dylib), which configure can't read, so it links against copies named
# @rpath/<versioned name>: the names Wine then opens, which the runtime folder also holds.
ll="$deps/linklibs"; mkdir -p "$ll"
for pair in freetype:libfreetype.6.dylib gnutls:libgnutls.30.dylib SDL2:libSDL2-2.0.0.dylib \
            vulkan:libvulkan.1.dylib MoltenVK:libMoltenVK.dylib; do
  short="${pair%%:*}"; name="${pair#*:}"
  [ -f "$rtlib/$name" ] || die "the runtime has no $name"
  if [ ! -f "$ll/$name" ]; then
    cp "$rtlib/$name" "$ll/.$name"; chmod u+w "$ll/.$name"
    install_name_tool -id "@rpath/$name" "$ll/.$name" 2>/dev/null
    mv "$ll/.$name" "$ll/$name"
  fi
  ln -sfn "$name" "$ll/lib$short.dylib"
done
gstlib="$rtlib/GStreamer.framework/Libraries"
[ -d "$gstlib" ] || gstlib="$rtlib/GStreamer.framework/Versions/1.0/lib"
[ -f "$gst/include/gstreamer-1.0/gst/gst.h" ] || die "GStreamer's headers weren't found in the devel package"

# ---------------------------------------------------------------------------------------------
# Configure. The Unix side is Intel (x86_64), for macOS $min_macos and newer; the Windows side
# is i386 and x86_64, built with LLVM's clang and lld. Each library's flags are given, so
# nothing from the build Mac's own library folders is linked.
X86="-arch x86_64 -mmacosx-version-min=$min_macos"
if [ "$keep" = 1 ] && [ -f "$obj/Makefile" ]; then
  say "Reusing $obj"
else
  rm -rf "$obj"; mkdir -p "$obj"
  # The build's own folders don't go into the files (assertion and debug messages name source
  # files): they read wine/… instead, and PE files carry no link time.
  pmap="-ffile-prefix-map=$src=wine -ffile-prefix-map=$obj=wine"
  say "Configuring $base for $id"
  (cd "$obj" && env \
    ac_cv_func_pipe2=no \
    PKG_CONFIG=/usr/bin/false \
    CC="$host_cc $X86" CXX="$host_cc++ $X86" OBJC="$host_cc $X86" \
    CFLAGS="-O2 -isysroot $sdk $pmap" OBJCFLAGS="-O2 -isysroot $sdk $pmap" \
    LDFLAGS="-isysroot $sdk -Wl,-rpath,@loader_path/../../ -Wl,-rpath,@loader_path/../../GStreamer.framework/Libraries -L$ll" \
    CROSSCFLAGS="-O2 -g0 $pmap" CROSSLDFLAGS="-Wl,--no-insert-timestamp" \
    BISON="$BISON" FLEX="$FLEX" \
    FREETYPE_CFLAGS="-I$inc/freetype2" FREETYPE_LIBS="-L$ll -lfreetype" \
    GNUTLS_CFLAGS="-I$inc_gnutls" GNUTLS_LIBS="-L$ll -lgnutls" \
    SDL2_CFLAGS="-I$inc_sdl" SDL2_LIBS="-L$ll -lSDL2" \
    GSTREAMER_CFLAGS="-I$gst/include/gstreamer-1.0 -I$gst/include/glib-2.0 -I$gst/lib/glib-2.0/include -I$gst/include" \
    GSTREAMER_LIBS="-L$gstlib -lgstvideo-1.0 -lgstaudio-1.0 -lgsttag-1.0 -lgstbase-1.0 -lgstreamer-1.0 -lgobject-2.0 -lglib-2.0 -lintl" \
    FFMPEG_CFLAGS="-I$gst/include" FFMPEG_LIBS="-L$gstlib -lavutil -lavformat -lavcodec" \
    "$src/configure" --host=x86_64-apple-darwin --prefix=/kura-engine \
      --enable-archs=i386,x86_64 --disable-tests --disable-winebth_sys \
      --with-mingw="$pe_cc" \
      --without-alsa --without-capi --with-coreaudio --with-cups --without-dbus --with-ffmpeg \
      --without-fontconfig --with-freetype --with-gettext --without-gettextpo --without-gphoto \
      --with-gnutls --without-gssapi --with-gstreamer --without-inotify --without-krb5 \
      --without-netapi --with-opencl --without-opengl --without-oss --without-pcap \
      --with-pcsclite --with-pthread --without-pulse --without-sane --with-sdl --without-udev \
      --without-usb --without-v4l2 --with-vulkan --without-wayland --without-x \
      > "$obj/configure.out" 2>&1) || { tail -30 "$obj/configure.out"; die "configure failed (see $obj/config.log)"; }
  grep -E "^configure: (WARNING|error)" "$obj/configure.out" | grep -v "unrecognized options" || true
fi
# What the engine can't do without, checked in what configure found.
for want in SONAME_LIBFREETYPE SONAME_LIBGNUTLS SONAME_LIBSDL2 SONAME_LIBVULKAN HAVE_FFMPEG; do
  grep -q "#define $want" "$obj/include/config.h" || die "configure didn't find $want (see $obj/config.log)"
done
grep -q "^GSTREAMER_LIBS = .*gstreamer" "$obj/Makefile" || die "configure didn't take GStreamer (see $obj/config.log)"
[ "$configure_only" = 1 ] && { say "Configured $base in $obj"; exit 0; }

# ---------------------------------------------------------------------------------------------
# Build and install.
# Wine's own build tools run during the build; sfnt2fon opens FreeType through the same rpath
# as the engine (@loader_path/../../), which in the object folder is its top.
ln -sfn "$rtlib/libfreetype.6.dylib" "$obj/libfreetype.6.dylib"
say "Building with $jobs jobs"
make -C "$obj" -j"$jobs" > "$obj/make.out" 2>&1 || { tail -40 "$obj/make.out"; die "the build failed (see $obj/make.out)"; }
say "Installing"
rm -rf "$stage" "$work/stage/.install-$id"; mkdir -p "$work/stage/.install-$id"
make -C "$obj" install-lib DESTDIR="$work/stage/.install-$id" > "$obj/install.out" 2>&1 || { tail -20 "$obj/install.out"; die "make install-lib failed"; }
mkdir -p "$(dirname "$wine_dir")"
mv "$work/stage/.install-$id/kura-engine" "$wine_dir"
rm -rf "$work/stage/.install-$id" "$wine_dir/include" "$wine_dir/share/man" "$wine_dir/share/applications"

# Trap 1: the 32-bit Windows side must use SSE math, not x87 (slow under Rosetta).
dsound="$wine_dir/lib/wine/i386-windows/dsound.dll"
sse="$("$llvm_bin/llvm-objdump" -d "$dsound" | grep -cE '[[:space:]](cvtsi2ss|mulss|addss)[[:space:]]' || true)"
[ "${sse:-0}" -gt 0 ] || die "the 32-bit dsound.dll has no SSE code: the Windows side wasn't built with clang"

# ---------------------------------------------------------------------------------------------
# Bundle: the runtime libraries beside lib/wine, wine-mono and wine-gecko in share/wine.
say "Bundling the runtime libraries"
for f in "$rtlib"/*; do
  n="$(basename "$f")"; [ "$n" = wine ] && continue
  cp -R "$f" "$wine_dir/lib/$n"
done
mkdir -p "$wine_dir/share/wine"
cp -R "$rt/share/wine/mono" "$rt/share/wine/gecko" "$wine_dir/share/wine/"
# Another MoltenVK in place of the runtime's (GStreamer.framework's own copy, which only its
# Vulkan plugin loads, stays). Its API version goes into the ICD manifests below.
if [ -n "$moltenvk" ]; then
  say "Bundling $moltenvk"
  rm -f "$wine_dir/lib/libMoltenVK.dylib"; cp "$moltenvk" "$wine_dir/lib/libMoltenVK.dylib"
  mvk_sha="$(sha256 "$moltenvk")"; mvk_from="$(head -1 "$(dirname "$moltenvk")/BUILD.txt" | sed 's/"/\\"/g')"
  mvk_json="
  \"moltenvk\": { \"from\": \"$mvk_from\", \"sha256\": \"$mvk_sha\" },"
fi
# The Vulkan loader finds MoltenVK through an ICD manifest. Without one Vulkan is off (no
# instance: VK_ERROR_INCOMPATIBLE_DRIVER) and wined3d leaves every d3d10/11 game on OpenGL.
# On macOS the loader doesn't look in share/vulkan/icd.d: it looks in the main executable's
# bundle resources, which for Wine is lib/wine/x86_64-unix (then ~/.config, /etc, ~/.local/share,
# /opt/local/share, /usr/local/share, /usr/share). So the manifest goes there, beside the
# usual share/vulkan copy (which Kura names in VK_DRIVER_FILES since join-11 b0d2e4f).
# Both say "is_portability_driver": false: the loader hides portability drivers (MoltenVK) from
# an instance that doesn't enable VK_KHR_portability_enumeration, and neither WineHQ's nor
# CodeWeavers' win32u enables it ("Found drivers that contain devices which support the
# portability subset, but the instance does not enumerate portability"; Gcenx's build carries
# a patch that does).
[ -f "$rt/share/vulkan/icd.d/MoltenVK_icd.json" ] || die "the runtime has no share/vulkan/icd.d/MoltenVK_icd.json"
cp -R "$rt/share/vulkan" "$wine_dir/share/vulkan"
icd_dir="$wine_dir/lib/wine/x86_64-unix/vulkan/icd.d"; mkdir -p "$icd_dir"
sed 's|"library_path" *: *"[^"]*"|"library_path": "../../../../libMoltenVK.dylib"|' \
  "$rt/share/vulkan/icd.d/MoltenVK_icd.json" > "$icd_dir/MoltenVK_icd.json"
sed -i '' 's/"is_portability_driver" *: *true/"is_portability_driver" : false/' \
  "$wine_dir/share/vulkan/icd.d/MoltenVK_icd.json" "$icd_dir/MoltenVK_icd.json"
if [ -n "$moltenvk" ]; then
  mvk_api="$(sed -n 's/.*"api_version" *: *"\([0-9.]*\)".*/\1/p' "$(dirname "$moltenvk")/MoltenVK_icd.json")"
  [ -n "$mvk_api" ] || die "no api_version in $(dirname "$moltenvk")/MoltenVK_icd.json"
  sed -i '' "s/\"api_version\" *: *\"[0-9.]*\"/\"api_version\" : \"$mvk_api\"/" \
    "$wine_dir/share/vulkan/icd.d/MoltenVK_icd.json" "$icd_dir/MoltenVK_icd.json"
fi
for m in "$wine_dir/share/vulkan/icd.d/MoltenVK_icd.json" "$icd_dir/MoltenVK_icd.json"; do
  icd_lib="$(sed -n 's/.*"library_path" *: *"\([^"]*\)".*/\1/p' "$m")"
  [ -f "$(dirname "$m")/$icd_lib" ] || die "$m points at $icd_lib, which isn't in the engine"
  grep -q '"is_portability_driver" *: *true' "$m" && die "$m still says is_portability_driver: true"
done
# The wine-mono this Wine asks for (appwiz.cpl's MONO_VERSION), when it isn't the runtime's.
want_mono="$(sed -n 's/^#define MONO_VERSION "\(.*\)"/\1/p' "$src/dlls/appwiz.cpl/addons.c")"
if [ ! -d "$wine_dir/share/wine/mono/wine-mono-$want_mono" ]; then
  [ "${b_mono:-}" = "$want_mono" ] && [ -n "${b_mono_url:-}" ] || die "this Wine asks for wine-mono $want_mono: name it in bases/$base (mono, mono_url, mono_sha256)"
  fetch "$b_mono_url" "$b_mono_sha256" "$(basename "$b_mono_url")"
  rm -rf "$wine_dir/share/wine/mono"; mkdir -p "$wine_dir/share/wine/mono"
  tar xJf "$dl/$(basename "$b_mono_url")" -C "$wine_dir/share/wine/mono"
  [ -d "$wine_dir/share/wine/mono/wine-mono-$want_mono" ] || die "the wine-mono archive has no wine-mono-$want_mono folder"
fi
for f in COPYING.LIB LICENSE AUTHORS; do [ -f "$src/$f" ] && cp "$src/$f" "$wine_dir/share/wine/$f"; done
cp "$here/NOTICE.md" "$wine_dir/share/wine/KURA-ENGINE-NOTICE.md"
# Every Mach-O file is signed ad hoc again (the linker's signature is replaced the same way on
# every build).
find "$wine_dir/bin" "$wine_dir/lib/wine/x86_64-unix" -type f | while read -r f; do
  file -b "$f" | grep -q Mach-O && codesign --force --sign - "$f" 2>/dev/null || true
done

# Names: nothing the engine shows may name CodeWeavers' product or send people to them. The
# strings below are the ones their source shows (in ASCII or in Windows' UTF-16); copyright
# lines and debug messages may keep their names.
named="$(find "$wine_dir/bin" "$wine_dir/lib/wine" "$wine_dir/share/wine" -type f \
  -not -path '*/mono/*' -not -path '*/gecko/*' -print0 | xargs -0 perl -0777 -ne '
  for my $s ("CrossOver Web Browser", "CrossOver HTML engine", "CrossOver-Hosted", "com.codeweavers",
             "codeweavers.com/support", "codeweavers.com/compatibility") {
    (my $w = $s) =~ s/(.)/$1\0/g;
    if (index($_, $s) >= 0 || index($_, $w) >= 0) { print "$ARGV: $s\n"; last }
  }')"
[ -z "$named" ] || { printf '%s\n' "$named"; die "a built file still shows CodeWeavers' names: add a names patch"; }

[ "$stage_only" = 1 ] && { say "Built $stage (no archive: --stage-only)"; exit 0; }

# ---------------------------------------------------------------------------------------------
# Pack.
archive="$out/$id.tar.xz"
say "Packing $(basename "$archive")"
files="$(find "$stage" -type f | wc -l | tr -d ' ')"
unpacked="$(du -sk "$stage" | cut -f1)"
(cd "$work/stage" && COPYFILE_DISABLE=1 tar --uid 0 --gid 0 --uname root --gname wheel -cf - "$id" | xz -T0 -9 > "$archive.part")
mv "$archive.part" "$archive"
archive_sha="$(sha256 "$archive")"; archive_size="$(stat -f %z "$archive")"
printf '%s  %s\n' "$archive_sha" "$(basename "$archive")" > "$archive.sha256"

tool() { "$@" 2>/dev/null | head -1 | sed 's/"/\\"/g'; }
cat > "$out/$id.manifest.json" <<JSON
{
  "id": "$id",
  "wine": "$b_wine",
  "arch": "x86_64",
  "min_macos": "$min_macos",
  "base": { "name": "$base", "kind": "$b_kind", "url": "$b_url", "sha256": "$b_sha256", "subdir": "${b_subdir:-}" },
  "patches": [$patches_json
  ],$mvk_json
  "runtime": { "from": "$rt_src", "sha256": "$rt_sha256", "licences": "deps/runtime-sources" },
  "gstreamer_headers": { "url": "$gst_url", "sha256": "$gst_sha256" },
  "wine_mono": { "version": "$want_mono", "url": "${b_mono_url:-$rt_url}", "sha256": "${b_mono_sha256:-$rt_sha256}" },
  "tools": {
    "host_cc": "$(tool $host_cc --version)",
    "sdk": "$(basename "$sdk")",
    "pe_cc": "$(tool "$pe_cc" --version)",
    "lld": "$(tool "$lld_bin/lld-link" --version)",
    "bison": "$(tool "$BISON" --version)",
    "flex": "$(tool "$FLEX" --version)",
    "build_mac": "$(sw_vers -productVersion) $(uname -m)"
  },
  "archive": { "file": "$(basename "$archive")", "size": $archive_size, "sha256": "$archive_sha", "root": "$id", "bin": "Contents/Resources/wine/bin", "files": $files, "unpacked_kib": $unpacked },
  "licences": [
    { "covers": "Wine and Kura's patches", "name": "LGPL-2.1-or-later", "text": "COPYING.LIB" },
    { "covers": "build.sh and the workflow", "name": "GPL-3.0-or-later", "text": "COPYING" },
    { "covers": "The bundled runtime libraries (FreeType, GnuTLS, SDL2, MoltenVK, the Vulkan loader, GStreamer, FFmpeg and their dependencies)", "name": "Various: LGPL-2.1-or-later, MIT, Apache-2.0, zlib, BSD and others", "text": "deps/runtime-sources" }
  ]
}
JSON
say "Built $id: $(basename "$archive") ($archive_size bytes, $archive_sha)"

# ---------------------------------------------------------------------------------------------
# Optional: a smoke test in a throwaway prefix, with Wine's own add-on prompts off.
if [ "$smoke" = 1 ]; then
  say "Smoke test"
  pfx="$work/smoke-$id"; rm -rf "$pfx"
  wine="$wine_dir/bin/wine"
  "$wine" --version
  WINEPREFIX="$pfx" WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml,winemenubuilder.exe=d" "$wine" wineboot -i
  WINEPREFIX="$pfx" WINEDEBUG=-all "$wine" cmd /c echo 64-bit ok
  WINEPREFIX="$pfx" WINEDEBUG=-all "$wine" 'C:\windows\syswow64\cmd.exe' /c echo 32-bit ok
  WINEPREFIX="$pfx" "$wine_dir/bin/wineserver" -k || true
  rm -rf "$pfx"
fi

# Optional: the release's complete sources (the LGPL's duty): the base as fetched, the series,
# this repository's scripts, and the bundled libraries' sources.
if [ "$sources" = 1 ]; then
  s="$out/$id-sources"; rm -rf "$s"; mkdir -p "$s"
  cp "$dl/$base_file" "$s/"
  tar -C "$here" -czf "$s/kura-engine-scripts-and-patches.tar.gz" --exclude ./work --exclude ./.git .
  "$here/deps/fetch-runtime-sources.sh" "$dl" "$s"
  if [ -n "${b_mono_source:-}" ]; then
    curl -fL --retry 3 --proto '=https' -o "$s/$(basename "$b_mono_source")" "$b_mono_source"
    printf '%s | %s | %s | %s | %s | %s\n' wine-mono "$b_mono" "LGPL-2.1-or-later, MIT and others" "$(basename "$b_mono_source")" "$(sha256 "$s/$(basename "$b_mono_source")")" "$b_mono_source" >> "$s/SOURCES.txt"
  fi
  say "Sources in $s"
fi
