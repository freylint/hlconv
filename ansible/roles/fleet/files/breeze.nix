# Breeze Dark, the palette this fleet looks like. The names say what job each
# colour does, so one edit here changes every use of it.
#
# ONE FILE, because two had to agree. These values were written out twice, in
# ./users/default.nix for the niri session (the bar, the launcher, the
# terminal, the lock screen) and in ./features/dev/home.nix for VS Code. Ten
# names held the same ten colours in both places, and each file carried a
# comment pointing at the other saying so. A comment is not a check. Nothing
# compared the two lists, so an edit to one was a silent drift from the other,
# and the thing that drifts is what the desktop looks like.
#
# A feature could not import this before. Each feature was its own flake, and
# a flake cannot name a file above its own root, so the only way to share a
# value with the session was to write it down again. No unit is a flake now,
# so a feature's home.nix is a plain module inside this flake and reaches this
# file by path like anything else.
#
# Not every colour here has both readers. The session uses ten of them; VS
# Code uses all fifteen. A name with one reader still belongs here, because
# the question a reader asks is "what is Breeze's view background", and the
# answer should not depend on which file they opened.
#
# Kate still ships the palette as a Kate scheme, which is where these came
# from. An eight-digit form built from one of these is the same colour with an
# alpha channel.
{
  # Window background: title bars, the bar, menus, side panels.
  window = "#31363b";
  # View background: text views, the editor surface, the lock screen.
  view = "#1b1e20";
  # Alternate background: current line, hovers, inset blocks, and the empty
  # workspace behind the windows, which is where Plasma's plain-colour
  # wallpaper was.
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
