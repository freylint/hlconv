{
  description = "Fleet feature 'communications'.";

  # Tier 5. Chat clients. See ./home.nix.
  #
  # A feature flake declares only `module`. The rest of this feature's data is
  # written in ../../../meta/units.yml under `features: communications:`. The
  # contract is the closed schemas in ../../../../../compile_manifest.py.
  outputs = _: {
    fleetFeature = _: {
      module = ./home.nix;
    };
  };
}
