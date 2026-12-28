# Terminus core provenance

The files under `terminus/` are vendored, unmodified, from
[34306/FilzaJailed27](https://github.com/34306/FilzaJailed27) at commit
`6e575867e472a35708bb88698f2e0ddeb53c793d`.

- `terminus/` — Terminus ANE kernel read/write, KASLR slide, patchfinder,
  bundle and sandbox helpers: GPL-3.0 (`terminus/LICENSE.txt`).
- `terminus/third_party/libgrabkernel2` and `terminus/third_party/partial` —
  MIT (their own `LICENSE` files).
- The bundled HWX carrier templates (`terminus/resources/*.hwx`) ship inside
  the app bundle as resources.

`LICENSE-FilzaJailed27.txt` is the GPL-3.0 license of the parent project.
`terminus_bridge.m` is PinDrop's own bridge and is not part of FilzaJailed27.
