# Breeze Dark, the palette this fleet looks like. The names say what job each
# colour does, so one edit here changes every use of it.
#
# The fleet does not read this file. A flake cannot name a file above its own
# root, so the fleet's own modules hold their own colours. This file is
# exported as `lib.breeze` by the monorepo role's flake.nix, for readers
# outside the fleet.
{
  # Window background: title bars, menus, side panels.
  window = "#31363b";
  # View background: text views, the editor surface, the terminal.
  view = "#1b1e20";
  # Alternate background: current line, hovers, inset blocks.
  alternate = "#232629";
  # Between those two, which is what Breeze gives a side bar.
  sidebar = "#2a2e32";
  # Border / separator.
  border = "#4d4d4d";
  text = "#fcfcfc";
  # Inactive or disabled text.
  textDim = "#7f8c8d";
  # Source-code text: the default foreground inside a file.
  code = "#cfcfc2";
  # Selection and focus: the focus ring, and the bar's active workspace.
  highlight = "#3daee9";
  link = "#1d99f3";
  # The positive, neutral and negative set: added, changed, error.
  positive = "#27ae60";
  neutral = "#f67400";
  negative = "#da4453";
  # Breeze yellow: control-flow keywords and match hints.
  yellow = "#fdbc4b";
}
