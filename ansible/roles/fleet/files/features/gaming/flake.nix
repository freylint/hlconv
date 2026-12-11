{
  description = "Fleet feature 'gaming'.";

  # Tier 5. Steam under GameMode and gamescope. See ./home.nix.
  #
  # A feature flake declares only `module`. This feature's `units` and its
  # `requires`, which are the capabilities tier 1 grants it, are written in
  # ../../../meta/units.yml under `features: gaming:`, each with its reason.
  # The contract is the closed schemas in ../../../../../compile_manifest.py.
  outputs = _: {
    fleetFeature = _: {
      module = ./home.nix;
    };
  };
}
