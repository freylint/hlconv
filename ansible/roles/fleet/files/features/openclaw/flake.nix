{
  description = "Fleet feature 'openclaw'.";

  # Tier 5. The OpenClaw assistant daemon. See ./home.nix.
  #
  # A feature flake declares only `module`. This feature's `units` and its
  # `requires` are written in ../../../meta/units.yml under
  # `features: openclaw:`. That includes why a user service which has to outlive
  # the login session asks for `linger`. The contract is the closed schemas in
  # ../../../../../compile_manifest.py.
  outputs = _: {
    fleetFeature = _: {
      module = ./home.nix;
    };
  };
}
