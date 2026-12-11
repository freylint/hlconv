{
  description = "Fleet feature 'vpn'.";

  # Tier 5. The Proton VPN desktop app. See ./home.nix.
  #
  # A feature flake declares only `module`. This feature's `requires`, the one
  # capability tier 1 grants it, is written in ../../../meta/units.yml under
  # `features: vpn:`. The contract is the closed schemas in
  # ../../../../../compile_manifest.py.
  outputs = _: {
    fleetFeature = _: {
      module = ./home.nix;
    };
  };
}
