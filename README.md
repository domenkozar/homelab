My workstations built with [Nix](https://nixos.org/), cached with [Cachix](https://cachix.org/) and deployed with [Cachix Deploy](https://docs.cachix.org/deploy) using GitHub Actions as a CI.

To get started: https://docs.cachix.org/deploy/

## Hex dictation on cherimoya

NixOS links `~/.config/niri/homelab-hex.kdl` to the [Hex binding](cherimoya/hex.kdl).
On a new setup, add this line once to `~/.config/niri/config.kdl` after deployment
and remove any existing Alt+Space binding.

```kdl
include "homelab-hex.kdl"
```

Press **Alt+Space** once to start dictation and again to stop and paste.
Niri runs `hex dictation toggle` directly because the GNOME shortcut portal
[fails to register Hex shortcuts on Niri](https://github.com/anomalyco/hex/issues/1014).
If the shortcut does nothing, check `hex status` and enable the listener in Hex
if it is disabled.

