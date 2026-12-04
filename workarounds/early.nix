# Workarounds that must be visible to the overlays in ../flake/nixpkgs.nix
# themselves, because those overlays build on the fixed attributes.
{ channelsOf }:
[
  (final: _prev: {
    # maintained packages
    godns = (channelsOf final).latest.godns;
  })
]
