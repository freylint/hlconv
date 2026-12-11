{
  description = "Fleet feature 'nvf'.";

  # Tier 5. Neovim, set up through nvf. See ./home.nix.
  #
  # A feature flake declares only `module`. This feature uses an input it does
  # not own, because nvf's home-manager module has to be imported next to the
  # config that uses it. It does not reach into `inputs` to say so any more.
  # `extraHomeModules` is written in ../../../meta/units.yml under
  # `features: nvf:` as a dotted attribute path, and the generated composer
  # (../../composed.nix) resolves it against the root flake's inputs. The
  # contract is the closed schemas in ../../../../../compile_manifest.py.
  outputs = _: {
    fleetFeature = _: {
      module = ./home.nix;
    };
  };
}
