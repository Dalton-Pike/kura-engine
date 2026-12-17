# Kura's series for CodeWeavers' Wine (CrossOver 26.3.0's published source)

Kura's engine is CodeWeavers' Wine as published with CrossOver 26.3.0 (`bases/cx-26.3.0`,
Wine 11.0 plus their changes), with CodeWeavers' MoltenVK 1.2.10 built from the same source
archive (`tools/build-moltenvk.sh`, given to `build.sh` with `--moltenvk`), plus the patches
below. Each of Kura's upstream-11.23 patches is either here or covered by CodeWeavers' code;
each line says which, and how that was checked.

## Kept

| Patch | Class | Why it's here |
|---|---|---|
| 0001 `names-loader-bundle` | names | The loader's bundle shows Wine's name, not CodeWeavers' product |
| 0002 `names-crash-dialog-links` | names | The crash dialog doesn't send people to CodeWeavers' support pages |
| 0003 `names-browser` | names | The built-in browser and its uninstall entry are Wine's, not "CrossOver Web Browser" |
| 0004 `winecoreaudio-silent-output` | original | upstream-11.23's 0005, fitted to CodeWeavers' coreaudio.c: `KURA_SILENT_AUDIO=1` plays silence for test runs |
| 0005 `names-windows-user-is-the-mac-user` | names | New. Takes out CrossOver Hack 12735: the Windows user is the Mac user (as with WineHQ's Wine and every bottle Kura made so far), not `crossover` |

## Left out: CodeWeavers' code already does it

| upstream-11.23 patch | Covered by (checked in `sources/wine`) |
|---|---|
| 0001 `wow64cpu-rosetta-far-jump` | It's their fix: "CW HACK 20760" in `dlls/wow64cpu/cpu.c` |
| 0002 `wined3d-vulkan-for-d3d10-11-on-moltenvk` | "CW HACK 18311" in `dlls/wined3d/adapter_vk.c` and `directx.c` puts Direct3D 10/11 on Vulkan, 32-bit programs too. With CodeWeavers' MoltenVK (geometryShader, pipelineStatisticsQuery, shaderCullDistance reported), AidealRays (64-bit) and Aokana (32-bit) get feature level 11_1 (bake-off arm cx-mvk) |
| 0003 `wined3d-gl-d3d10-without-polygon-offset-clamp` | Their `adapter_gl.c` feature-level check doesn't ask for `ARB_polygon_offset_clamp` (cx arm: OpenGL-only Unity games at 10_1) |
| 0004 `wined3d-gl-shader-model-4-without-integer-mix` | It's their "HACK 23019" in `dlls/wined3d/glsl_shader.c` |
| 0006 `winemac-surface-flush-without-waiting-for-window-data` | Their `macdrv_surface_flush()` (Wine 11.0) never takes the window data, so the lock-order deadlock (upstream's 1a1d1f3f38) isn't there |
| 0007 `wined3d-vulkan-descriptor-pools-sized-for-their-sets` | Not needed with their MoltenVK: 1.2.10 returns VK_ERROR_OUT_OF_POOL_MEMORY when a pool runs out (`MVKDescriptorSet.mm`), as Vulkan says, and wined3d moves to a new pool. The cx-mvk arm's logs had none of the warnings MoltenVK 1.4.0 writes |

## Rebasing on a new CrossOver source drop

1. Add `bases/cx-<version>`, with the archive's URL, size and SHA-256. CodeWeavers' server keeps only the newest archive, so keep a copy with every release.
2. Copy this folder to `patches/cx-<version>/` and run `build.sh cx-<version> --configure-only`. The first patch that doesn't apply stops it.
3. For each patch that doesn't apply: refit it, or drop it if CodeWeavers' code now covers it. Update the tables above.
4. Check the left-out list again. Search the new source for each CW HACK number above, and for "crossover" and "CrossOver" strings. build.sh's names check fails the build if a known name is still shown.
5. Build CodeWeavers' MoltenVK from the same archive (`tools/build-moltenvk.sh --base cx-<version>`). Its `ExternalRevisions` may name new SPIRV-Cross or Vulkan-Headers revisions, which the script fetches and checks.
