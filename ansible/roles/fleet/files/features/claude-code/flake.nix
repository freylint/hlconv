{
  description = "Fleet feature 'claude-code'.";

  # Tier 5. The Claude Code CLI. See ./home.nix.
  #
  # A feature flake declares only `module`. The rest of this feature's data is
  # written in ../../../meta/units.yml under `features: claude-code:`. The
  # contract is the closed schemas in ../../../../../compile_manifest.py.
  outputs = _: {
    fleetFeature = _: {
      module = ./home.nix;
    };
  };
}
