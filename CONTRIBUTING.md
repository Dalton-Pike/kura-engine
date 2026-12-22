# Contributing to Kura Engine

Start with the [No Claude contribution policy](NO-CLAUDE.md). Confirm that you followed it in the pull request or patch cover note. Keep the existing license and attribution for each component.

## Report a failure

Include the engine ID, Mac model, macOS version, program architecture and the first failing step. A failure during a movie or gameplay can be invisible at the title screen. Give the shortest route to the affected scene and the result with the previous engine. For a slowdown, compare the same scene, resolution and settings.

A short, redacted Wine log and Kura’s `--why-start` output help. Remove personal paths and credentials. Keep game files, saves and private media out of reports. Bottle setup, fonts, installer recipes and launcher UI belong in [Kura](https://github.com/Dalton-Pike/Kura).

## Change the engine

1. Reproduce the problem on an unmodified build. Check WineHQ, the upstream component and existing patches for a fix.
2. For native changes, compare the signed upstream input and prepared tree with Kura Preview. Use a new engine ID for changed output. Keep the loader and provisioning profile intact. Never update a checksum just to make a failing check pass.
3. For an Intel patch, add a numbered file in `patches/<base>/` and list it in `series`. Record provenance, license, failure and rationale. The patch classes are `port`, `fix`, `workaround`, `original`, `names` and `debug`. Keep debug patches and `test-patches/` out of the release series.
4. For a new Intel base, carry the series over and apply each patch without fuzz. Retire upstreamed patches to `superseded/` and document the reason.
5. Run the checks below. Report what you ran, any remaining failures and which hardware was available.

```sh
python3 -m unittest discover -s tests -v
bash -n build.sh
shellcheck tools/run-mach9.sh
actionlint
```

On supported Apple silicon hardware run `./build.sh mach9-0.4.0 --graphics`. For Intel changes use the [source build](README.md#build-intel-wine-from-source) with `--smoke`. Before promoting an engine, maintainers compare three launches of each title in the visual novel test library against the previous engine. Check movie playback, in-game transitions, audio, saves and clean exit in affected titles. Record regressions separately from the automated probe results.
