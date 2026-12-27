# Quarto: scientific and technical publishing, with the python toolchain that
# executes its code cells. This is a home-manager module, imported per account.
#
# A .qmd with no code in it needs nothing but the CLI, and quarto carries its
# own pandoc, deno, typst and dart-sass in its wrapper. A document with PYTHON
# cells needs an interpreter that can run a Jupyter kernel, and that is the
# half this file is about.
#
# THERE ARE TWO PYTHONS ON THIS ACCOUNT, and they do different jobs:
#
#   - `python3` on PATH, from ../dev/home.nix. That is the one you type at a
#     prompt. Quarto never uses it.
#   - QUARTO_PYTHON, baked into quarto's own wrapper. That is the one that
#     executes a cell. nixpkgs builds it with `jupyter` and `ipython` already
#     in it, so `quarto render` works on a python document with no override.
#
# So `extraPythonPackages` is not what makes python work. It is what makes a
# python cell able to DO anything: the first cell of a real document plots and
# the second holds a table. matplotlib is what a plotting cell imports, pandas
# is what a table cell imports, and pandas brings numpy. Anything past that is
# a per-document dependency and belongs to the project, not to the fleet.
#
# The wrapper sets it with `--set-default`, so a project that exports its own
# QUARTO_PYTHON still wins.
#
# NO R. The default pulls rWrapper and rmarkdown, and this feature claims
# python. Measured on the override below: 159 paths and 1.4 GiB unpacked with
# R, 104 paths and 987.2 MiB without it. Deleting the one line puts it back.
# The null is safe because the derivation only forces the R wrapper inside a
# `lib.optionalString`, and Nix is lazy.
#
# BOTH VERSIONS ARE PINNED. See ../../../../../../docs/upstream-pins.md for why.
# To move either one:
#
#   quarto     nix store prefetch-file \
#                https://github.com/quarto-dev/quarto-cli/releases/download/v<v>/quarto-<v>-linux-amd64.tar.gz
#   extension  curl -sS https://open-vsx.org/api/quarto/quarto   # for <v>
#              nix store prefetch-file <the files.download url it prints>
#
# THE VS CODE EXTENSION gives the editor a render button, a preview pane and
# cell execution. It is only useful where VS Code exists, and VS Code belongs
# to ../dev/home.nix, a DIFFERENT feature. So the condition is read off the
# module system rather than passed through the composer:
# `config.programs.vscode.enable` is true exactly when that feature is also
# imported into this account's home config. An account with `quarto` and no
# `dev` gets the CLI, no extension, and no extension in its closure, because
# `lib.mkIf` drops the whole definition rather than adding an empty list.
#
# Both features write to `programs.vscode.profiles.default.extensions`, and the
# module system merges the two lists. Neither file has to know what the other
# put there.
#
# The extension comes from Open VSX, the vendor-neutral registry, where it is
# MIT. `buildVscodeMarketplaceExtension` takes a `vsix` argument for a source
# of our own, and `mktplcRef` still supplies the publisher, the name and the
# `vscodeExtUniqueId` that home-manager matches on.
#
# NO `quarto.path` SETTING. The extension looks for `quarto` on PATH, and this
# file puts it in the same home profile. ../dev/home.nix leans on the same
# mechanism with `"nix.serverPath" = "nil"`, a bare name.
#
# ── LATEX, for PDF output ────────────────────────────────────────────────────
#
# Quarto renders PDF by running LaTeX, so PDF support IS a TeX install. The set
# below is `scheme-small` plus thirteen packages, and the list was found by
# RENDERING, not guessed: build it, render the demo to PDF, read which `.sty`
# the log asked for, add it, repeat. Three rounds did it.
#
#   lualatex-math            unicode-math wants it under lualatex, which is the
#                            engine quarto picked (the log shows luaotfload)
#   framed                   the shaded box a code block sits in
#   fvextra                  code block line wrapping and highlighting
#   tcolorbox, environ,
#   pdfcol                   callouts
#   footnotehyper            footnotes that survive hyperref
#   luacolor                 colour under lualatex
#   xurl, bookmark,
#   caption, selnolig        the rest of pandoc's lualatex preamble
#
# WHY A CUSTOM SET RATHER THAN A BIGGER SCHEME. Measured closures:
#
#   texliveSmall alone                     592 MiB   cannot render: no
#                                                    lualatex-math
#   this set (scheme-small + 13)           593 MiB   renders
#   texliveMedium                          1.2 GiB unpacked
#
# So the thirteen packages cost ONE mebibyte over the scheme that cannot do the
# job, and half a gigabyte less than the next scheme up. A document that wants
# something not in this list fails with a missing `.sty` naming it, which is
# one line to add here.
#
# The PDF this produces was checked rather than assumed: 4 pages, LuaTeX-1.22.0,
# with the python cells' output in the text and the matplotlib figure embedded
# as VECTOR graphics -- `pdfimages -list` finds no raster image and the plot's
# axis labels come back out of `pdftotext`.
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
    # LaTeX, for `quarto render --to pdf`. See the note above for how this list
    # was arrived at and what it costs.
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
