# Breeze Dark, the palette this fleet looks like. The names say what job each
# colour does, so one edit here changes every use of it.
#
# THIS FILE IS THE ORIGINAL. A byte-identical copy is written into the fleet's
# flake, at ansible/roles/fleet/files/breeze.nix, every time the fleet's gate
# runs. Edit this one. An edit to the copy is wiped on the next `fleet check`,
# and the gate will show you the diff it wiped.
#
# The copy exists because a flake cannot name a file above its own root, and
# the fleet's flake root is ansible/roles/fleet/files. The two modules that
# read the palette are inside that root, so the palette has to be inside it
# too. Measured, from the flake as Nix sees it in the store: `../..` from the
# flake source is /nix/store itself, and an absolute path outside the store is
# refused in pure evaluation. So either the palette lives in one flake and
# nothing else can see it, or it lives here and the gate carries it in. It
# lives here, and the monorepo role's flake.nix exports it as `lib.breeze`,
# which is a reader the fleet is not.
#
# ONE FILE, because two had to agree. These values were written out twice, in
# the fleet's users/default.nix for the niri session (the bar, the launcher,
# the terminal, the lock screen) and in its features/dev/home.nix for VS Code.
# Ten names held the same ten colours in both places, and each file carried a
# comment pointing at the other saying so. A comment is not a check. Nothing
# compared the two lists, so an edit to one was a silent drift from the other,
# and the thing that drifts is what the desktop looks like.
#
# Those two names are written WITHOUT a leading ./ on purpose, and so is every
# other file named in this comment. This text exists at two paths, and a
# relative path that resolves from one of them does not resolve from the
# other. ../../fleet/tasks/graph/refs.yml checks every relative path in the
# prose, from the directory the file sits in, so a path here would have to be
# wrong in one of the two places. A bare name is not a path and is not checked;
# the paths to the consumers are in this directory's README.md, which exists
# in one place and may use them freely.
#
# A feature could not import this before. Each feature was its own flake, and
# a flake cannot name a file above its own root, so the only way to share a
# value with the session was to write it down again. No unit is a flake now,
# so a feature's home.nix is a plain module inside the fleet's flake and
# reaches the copy of this file by path like anything else.
#
# Not every colour here has both readers. The session uses ten of them; VS
# Code uses all fourteen. A name with one reader still belongs here, because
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
