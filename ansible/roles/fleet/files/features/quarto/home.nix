# Quarto CLI with Python cell support (matplotlib, pandas) and minimal LaTeX.
#
# Both versions are pinned; see ../../../../../../docs/upstream-pins.md for why.
# To update:
#   quarto     nix store prefetch-file https://github.com/quarto-dev/quarto-cli/releases/download/v<v>/quarto-<v>-linux-amd64.tar.gz
#   extension  curl -sS https://open-vsx.org/api/quarto/quarto  (then nix store prefetch-file <files.download>)
{
  config,
  lib,
  pkgs,
  ...
}: let
  quartoVersion = "1.9.16";
  extensionVersion = "1.141.0";
in {
  home.packages = [
    # Minimal LaTeX package set needed by `quarto render --to pdf`.
    (pkgs.texlive.withPackages (ps:
      with ps; [
        scheme-small
        lualatex-math
        framed
        fvextra
        tcolorbox
        environ
        pdfcol
        footnotehyper
        luacolor
        xurl
        bookmark
        caption
        selnolig
      ]))

    ((pkgs.quarto.override {
        rWrapper = null;
        extraPythonPackages = ps: with ps; [matplotlib pandas];
      })
      .overrideAttrs (_: {
        version = quartoVersion;
        src = pkgs.fetchurl {
          url = "https://github.com/quarto-dev/quarto-cli/releases/download/v${quartoVersion}/quarto-${quartoVersion}-linux-amd64.tar.gz";
          hash = "sha256-Up/4/WTP2MYCNWfIf3Og0TthNYyk1sYPHNNksqKvJU8=";
        };
      }))
  ];

  programs.vscode.profiles.default.extensions = lib.mkIf config.programs.vscode.enable [
    (pkgs.vscode-utils.buildVscodeMarketplaceExtension {
      mktplcRef = {
        publisher = "quarto";
        name = "quarto";
        version = extensionVersion;
      };
      vsix = pkgs.fetchurl {
        url = "https://open-vsx.org/api/quarto/quarto/${extensionVersion}/file/quarto.quarto-${extensionVersion}.vsix";
        hash = "sha256-M7i4NxLleG1ToqNdUBeNpJTHmjyIWMwf0jvGwMaNg+0=";
      };
    })
  ];
}
