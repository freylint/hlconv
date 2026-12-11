{
  description = "Fleet feature 'ai'.";

  # Tier 5. AI assistants with a window. See ./home.nix.
  #
  # A feature flake declares only `module`. That is a path inside this flake,
  # which is why it is the one piece that stayed in Nix. The rest of this
  # feature's data is written in ../../../meta/units.yml under `features: ai:`.
  # The contract is the closed schemas in ../../../../../compile_manifest.py.
  outputs = _: {
    fleetFeature = _: {
      module = ./home.nix;
    };
  };
}
