# The nixpkgs config, for the host and for this flake's own `pkgs`.
#
# One copy, and two readers that have to agree:
#
#   ./flake.nix                   imports it as `config` for its own `pkgs`
#   ./systems/base.nix            sets it as `nixpkgs.config` for the host
#
# The second one could import this file itself. A system is a plain module that
# ./composed.nix imports, and it has no flake root of its own, so nothing stops
# it. We keep the `nixpkgsConfig` module argument anyway. With it,
# ./composed.nix is the one place the host's nixpkgs config is picked, so no
# other system module can quietly import a different file and win the merge.
# Both readers agree because both read this file. One copy of it, and two
# imports: ./flake.nix has one for its own `pkgs`, and ./composed.nix has one
# for the host.
#
# If they ever disagreed, a package allowed in one and not the other would
# evaluate for the host and refuse to build from the command line, or the other
# way round.
{
  # Steam, VS Code, Claude Desktop, Chrome.
  allowUnfree = true;

  # nixpkgs marks openclaw insecure, which makes it `available = false`. It
  # cannot be built unless it is named here. Here is the reason nixpkgs gives,
  # word for word:
  #
  #   "Project uses LLMs to parse untrusted content, making it vulnerable to
  #    prompt injection, while having full access to system by default."
  #
  # We accept that on purpose. An agent that reads untrusted text and can act
  # on this machine is the whole point of the thing. The limits come from
  # openclaw itself (see ./features/openclaw/home.nix), not from a nixpkgs
  # allowlist.
  #
  # The exact version is pinned on purpose. This string is tied to the package
  # version in nixpkgs, so a bump means editing two files. A bump to 2026.6.x
  # fails the build with
  #
  #   Package 'openclaw-2026.6.0' ... has been marked as insecure
  #
  # and names the new version. That forces a decision about that version's
  # problems instead of handing it a blanket pass. The rejected option was
  # `allowInsecurePredicate` matching any openclaw. That survives bumps and
  # quietly allows whatever the next release is flagged for. A loud break on
  # upgrade is the cheaper failure.
  #
  # When it does break, read `nix eval
  # <flake>#nixosConfigurations.nixos.pkgs.openclaw.meta.knownVulnerabilities`
  # again before editing the string. A changed reason is new information, not
  # paperwork.
  permittedInsecurePackages = [
    "openclaw-2026.5.7"
  ];
}
