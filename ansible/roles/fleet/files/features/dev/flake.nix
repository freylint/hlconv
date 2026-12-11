{
  description = "Fleet feature 'dev'.";

  # Tier 5. Editors and language tools. See ./home.nix.
  #
  # A feature flake declares only `module`. This feature's `units`, and the
  # reason for the one it names, are written in ../../../meta/units.yml under
  # `features: dev:`. The contract is the closed schemas in
  # ../../../../../compile_manifest.py.
  outputs = _: {
    fleetFeature = _: {
      module = ./home.nix;
    };
  };
}
