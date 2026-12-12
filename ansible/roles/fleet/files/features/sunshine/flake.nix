{
  description = "Fleet feature 'sunshine'.";

  # Tier 5. Sunshine, the game-stream host Moonlight clients connect to. See
  # ./home.nix.
  #
  # A feature flake declares only `module`. This feature's `requires`, the one
  # capability tier 1 grants it, is written in ../../../meta/units.yml under
  # `features: sunshine:`. The contract is the closed schemas in
  # ../../../vars/main.yml.
  outputs = _: {
    fleetFeature = _: {
      module = ./home.nix;
    };
  };
}
