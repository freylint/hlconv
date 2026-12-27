# Shared Nix values and repo packages.
# Kept lock-free (no inputs) so the fleet keeps the only tracked flake.lock.
{
  description = "The hlconv monorepo's own Nix: shared values, and the repo's own packages";

  outputs = _: let
    # Target platform; this repo only builds for x86_64-linux.
    system = "x86_64-linux";
  in {
    # Plain colour strings exported via `lib` (not derivations).
    # Checked by ../tasks/check.yml.
    lib.breeze = import ./breeze.nix;

    # Declared empty so `nix flake show` reports no packages yet.
    packages.${system} = {};
  };
}
