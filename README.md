# Emerald Seaglass Flicker Removal

**Warning:** VERY experimental. Meant to be used on a new save, it may not be compatible. Do not risk your playthrough!

Simple patch to attempt removing the flickers in battle without glitching. Tested on mGBA and gpSP, not on real hardware. To be applied on Emerald Seaglass 3.0.

The already built patch is available in the releases page and you can apply it to your ROM with any patcher, or you can build it yourself.

## Building the patch

You’ll need Python 3, `clang` on your `PATH` with support for the `armv4t-none-eabi` target, and a clean copy of the **English Pokémon Emerald Seaglass v3.0** `.gba` ROM. The build script checks the input ROM’s SHA-256 before patching. The expected hash is `6098296dca53655bb51493658d74ba206abe6bacbbe60db8d4f497367926809f`.

Keep `seaglass-battle-flicker.s` alongside `build-patch.py`. From the repository root, run the following with the path to your Seaglass ROM.

```sh
python3 build-patch.py "/path/to/Pokemon Emerald Seaglass.gba" \
  Seaglass-v3.0-battle-flicker-v7.bps \
  --stage-uncached-turns
```

The script assembles the Thumb code with Clang and generates the `.bps` using Python’s standard library. No pip packages or separate BPS generator are required.

To also write a playable patched ROM, append `--rom-output Seaglass-v7.gba` to the command. Choose fresh output filenames because the script refuses to overwrite existing files.
