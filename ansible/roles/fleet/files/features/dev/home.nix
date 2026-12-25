# Dev toolchains, which here means Python, Rust, Node.js and C/C++, plus VS
# Code. This is a home-manager module, imported by the users who need them.
{pkgs, ...}: let
  # Breeze Dark, the palette this fleet looks like. The terminal in
  # ../../users/default.nix uses two of these same colours.
  breeze = {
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
  };

  # One VS Code textMate rule: the scopes it matches, a colour, and sometimes a
  # fontStyle. These four build the rule so the table below can be a table.
  #
  # Written out as attrsets, the 25 rules came to 120 lines, and four fifths of
  # that was the same three keys over and over. What a reader wants from a
  # theme is the scope-to-colour mapping, one row per rule, which is what it is
  # now. The value is the same either way: `settings.foreground = x` and
  # `settings = {foreground = x;}` are one expression in Nix.
  #
  # `style` is for a rule that sets no colour at all, only bold or italic.
  # markup.bold and markup.italic are the two, and they must not name a
  # foreground, because markdown emphasis keeps the colour of the text around
  # it.
  tok = scope: foreground: {
    inherit scope;
    settings = {inherit foreground;};
  };
  styled = fontStyle: scope: foreground: {
    inherit scope;
    settings = {inherit foreground fontStyle;};
  };
  bold = styled "bold";
  italic = styled "italic";
  underline = styled "underline";
  style = fontStyle: scope: {
    inherit scope;
    settings = {inherit fontStyle;};
  };
in {
  home.packages = with pkgs; [
    # Nix tools, shared by VS Code and Neovim. nvf wraps its own copies for
    # Neovim, so these put them on PATH for everything else. Neovim itself is
    # not here. ../nvf/home.nix installs a configured one that also owns
    # bin/nvim, bin/vi and bin/vim in the profile, so a second plain copy was
    # weight nothing could reach. git comes from environment.systemPackages in
    # ../../systems/base.nix, which every account already gets.
    nil
    alejandra

    # Python
    python3
    uv

    # Rust
    rustc
    cargo
    rust-analyzer
    clippy
    rustfmt

    # Node.js
    nodejs
    pnpm
    typescript
    typescript-language-server

    # C / C++
    gcc
    gnumake
    cmake
    gdb
    clang-tools
    pkg-config
  ];

  # VS Code. It is unfree, and allowUnfree is set in ../../systems/base.nix.
  # It is declared here rather than in home.packages so the settings are part
  # of the flake. That makes ~/.config/Code/User/settings.json a read-only
  # symlink, so every setting goes below, not in the GUI.
  programs.vscode = {
    enable = true;

    profiles.default = {
      extensions = with pkgs.vscode-extensions; [
        anthropic.claude-code
        jnoortheen.nix-ide
      ];

      userSettings = {
        # nix-ide ships no server or formatter of its own, and it defaults to
        # nixd and nixfmt. So point it at the nil and alejandra pair above.
        # Alejandra is also nvf's formatter and the flake's `formatter` output,
        # so a save here, a save in Neovim and `nix fmt` all produce the same
        # text.
        "nix.enableLanguageServer" = true;
        "nix.serverPath" = "nil";
        "nix.formatterPath" = "alejandra";

        "claudeCode.preferredLocation" = "panel";

        # The minimap repeats what the scrollbar already shows, and it eats
        # editor width.
        "editor.minimap.enabled" = false;

        # Breeze Dark, to match the session theme and the foot colours in
        # ../../users/default.nix. Nixpkgs has no Breeze extension worth
        # using, so the palette is spelled out here. "Default Dark Modern" is
        # only the base theme these changes are painted over.
        "workbench.colorTheme" = "Default Dark Modern";

        # Leave the window decoration to the compositor, so VS Code does not
        # draw a title bar of its own on top of COSMIC's. The menu bar is a
        # separate thing and stays inside the window.
        "window.titleBarStyle" = "native";

        # Breeze is a Kate syntax-highlighting scheme, which means it works
        # from the grammar. So the TextMate rules below are the whole story.
        # Semantic highlighting would re-colour identifiers on top of them and
        # break the match.
        "editor.semanticHighlighting.enabled" = false;

        "workbench.colorCustomizations" = {
          "foreground" = breeze.text;
          "disabledForeground" = breeze.textDim;
          "descriptionForeground" = breeze.textDim;
          "errorForeground" = breeze.negative;
          "focusBorder" = breeze.highlight;
          "contrastBorder" = breeze.border;
          "widget.border" = breeze.border;
          "sash.hoverBorder" = breeze.highlight;
          "selection.background" = breeze.highlight;
          "textLink.foreground" = breeze.link;
          "textLink.activeForeground" = breeze.highlight;
          "textBlockQuote.background" = breeze.alternate;
          "textCodeBlock.background" = breeze.alternate;
          "textPreformat.foreground" = breeze.neutral;

          "titleBar.activeBackground" = breeze.window;
          "titleBar.activeForeground" = breeze.text;
          "titleBar.inactiveBackground" = breeze.window;
          "titleBar.inactiveForeground" = breeze.textDim;
          "menu.background" = breeze.window;
          "menu.foreground" = breeze.text;
          "menu.selectionBackground" = breeze.highlight;
          "menu.selectionForeground" = breeze.text;
          "menu.separatorBackground" = breeze.border;
          "menubar.selectionBackground" = breeze.highlight;
          "menubar.selectionForeground" = breeze.text;

          "activityBar.background" = breeze.window;
          "activityBar.foreground" = breeze.text;
          "activityBar.inactiveForeground" = breeze.textDim;
          "activityBar.border" = breeze.border;
          "activityBar.activeBorder" = breeze.highlight;
          "activityBarBadge.background" = breeze.highlight;
          "activityBarBadge.foreground" = breeze.text;

          "sideBar.background" = breeze.sidebar;
          "sideBar.foreground" = breeze.text;
          "sideBar.border" = breeze.border;
          "sideBarTitle.foreground" = breeze.text;
          "sideBarSectionHeader.background" = breeze.window;
          "sideBarSectionHeader.foreground" = breeze.text;
          "sideBarSectionHeader.border" = breeze.border;

          "editor.background" = breeze.view;
          "editor.foreground" = breeze.code;
          "editorLineNumber.foreground" = breeze.textDim;
          "editorLineNumber.activeForeground" = breeze.text;
          "editorCursor.foreground" = breeze.text;
          "editor.selectionBackground" = "${breeze.highlight}66";
          "editor.inactiveSelectionBackground" = "${breeze.highlight}33";
          "editor.selectionHighlightBackground" = "${breeze.highlight}33";
          "editor.wordHighlightBackground" = "${breeze.highlight}2b";
          "editor.wordHighlightStrongBackground" = "${breeze.highlight}44";
          "editor.findMatchBackground" = "${breeze.neutral}66";
          "editor.findMatchHighlightBackground" = "${breeze.neutral}33";
          "editor.lineHighlightBackground" = breeze.alternate;
          "editor.rangeHighlightBackground" = "${breeze.alternate}8c";
          "editorWhitespace.foreground" = breeze.border;
          "editorIndentGuide.background1" = breeze.window;
          "editorIndentGuide.activeBackground1" = breeze.textDim;
          "editorRuler.foreground" = breeze.window;
          "editorBracketMatch.background" = "${breeze.highlight}33";
          "editorBracketMatch.border" = breeze.highlight;
          "editorCodeLens.foreground" = breeze.textDim;
          "editorError.foreground" = breeze.negative;
          "editorWarning.foreground" = breeze.neutral;
          "editorInfo.foreground" = breeze.highlight;
          "editorHint.foreground" = breeze.positive;
          "editorGutter.background" = breeze.view;
          "editorGutter.addedBackground" = breeze.positive;
          "editorGutter.modifiedBackground" = breeze.neutral;
          "editorGutter.deletedBackground" = breeze.negative;
          "editorOverviewRuler.border" = breeze.window;
          "editorWidget.background" = breeze.window;
          "editorWidget.border" = breeze.border;
          "editorHoverWidget.background" = breeze.window;
          "editorHoverWidget.border" = breeze.border;
          "editorSuggestWidget.background" = breeze.window;
          "editorSuggestWidget.border" = breeze.border;
          "editorSuggestWidget.selectedBackground" = breeze.highlight;
          "editorSuggestWidget.highlightForeground" = breeze.yellow;
          "editorGroupHeader.tabsBackground" = breeze.window;
          "editorGroupHeader.tabsBorder" = breeze.border;
          "editorGroup.border" = breeze.border;
          "diffEditor.insertedTextBackground" = "${breeze.positive}33";
          "diffEditor.removedTextBackground" = "${breeze.negative}33";

          "tab.activeBackground" = breeze.view;
          "tab.activeForeground" = breeze.text;
          "tab.activeBorderTop" = breeze.highlight;
          "tab.inactiveBackground" = breeze.window;
          "tab.inactiveForeground" = breeze.textDim;
          "tab.border" = breeze.border;
          "tab.hoverBackground" = breeze.alternate;

          "panel.background" = breeze.view;
          "panel.border" = breeze.border;
          "panelTitle.activeForeground" = breeze.text;
          "panelTitle.inactiveForeground" = breeze.textDim;
          "panelTitle.activeBorder" = breeze.highlight;

          "statusBar.background" = breeze.window;
          "statusBar.foreground" = breeze.text;
          "statusBar.border" = breeze.border;
          "statusBar.noFolderBackground" = breeze.window;
          "statusBar.debuggingBackground" = breeze.neutral;
          "statusBar.debuggingForeground" = breeze.alternate;
          "statusBarItem.remoteBackground" = breeze.highlight;
          "statusBarItem.remoteForeground" = breeze.text;
          "statusBarItem.hoverBackground" = "${breeze.highlight}33";

          "button.background" = breeze.highlight;
          "button.foreground" = breeze.text;
          "button.hoverBackground" = breeze.link;
          "button.secondaryBackground" = breeze.window;
          "button.secondaryForeground" = breeze.text;
          "badge.background" = breeze.highlight;
          "badge.foreground" = breeze.text;
          "progressBar.background" = breeze.highlight;
          "input.background" = breeze.view;
          "input.foreground" = breeze.text;
          "input.border" = breeze.border;
          "input.placeholderForeground" = breeze.textDim;
          "inputOption.activeBorder" = breeze.highlight;
          "inputValidation.errorBackground" = "${breeze.negative}33";
          "inputValidation.errorBorder" = breeze.negative;
          "inputValidation.warningBackground" = "${breeze.neutral}33";
          "inputValidation.warningBorder" = breeze.neutral;
          "inputValidation.infoBackground" = "${breeze.highlight}33";
          "inputValidation.infoBorder" = breeze.highlight;
          "dropdown.background" = breeze.window;
          "dropdown.foreground" = breeze.text;
          "dropdown.border" = breeze.border;
          "checkbox.background" = breeze.view;
          "checkbox.border" = breeze.border;
          "scrollbarSlider.background" = "${breeze.textDim}4d";
          "scrollbarSlider.hoverBackground" = "${breeze.textDim}80";
          "scrollbarSlider.activeBackground" = breeze.highlight;

          "list.activeSelectionBackground" = breeze.highlight;
          "list.activeSelectionForeground" = breeze.text;
          "list.inactiveSelectionBackground" = breeze.window;
          "list.inactiveSelectionForeground" = breeze.text;
          "list.hoverBackground" = breeze.alternate;
          "list.highlightForeground" = breeze.highlight;
          "list.errorForeground" = breeze.negative;
          "list.warningForeground" = breeze.neutral;
          "tree.indentGuidesStroke" = breeze.border;

          "notifications.background" = breeze.window;
          "notifications.foreground" = breeze.text;
          "notifications.border" = breeze.border;
          "notificationsErrorIcon.foreground" = breeze.negative;
          "notificationsWarningIcon.foreground" = breeze.neutral;
          "notificationsInfoIcon.foreground" = breeze.highlight;
          "quickInput.background" = breeze.window;
          "quickInputList.focusBackground" = breeze.highlight;
          "pickerGroup.border" = breeze.border;
          "pickerGroup.foreground" = breeze.highlight;
          "peekViewTitle.background" = breeze.window;
          "peekViewEditor.background" = breeze.alternate;
          "peekViewResult.background" = breeze.window;
          "peekView.border" = breeze.highlight;

          "gitDecoration.addedResourceForeground" = breeze.positive;
          "gitDecoration.modifiedResourceForeground" = breeze.neutral;
          "gitDecoration.deletedResourceForeground" = breeze.negative;
          "gitDecoration.untrackedResourceForeground" = "#1abc9c";
          "gitDecoration.ignoredResourceForeground" = breeze.textDim;
          "gitDecoration.conflictingResourceForeground" = "#9b59b6";

          # The same ANSI palette as foot's in ../../users/default.nix, which
          # is the Konsole "Breeze" scheme that file used to carry.
          "terminal.background" = breeze.view;
          "terminal.foreground" = breeze.text;
          "terminalCursor.foreground" = breeze.text;
          "terminal.selectionBackground" = "${breeze.highlight}66";
          "terminal.ansiBlack" = "#232627";
          "terminal.ansiRed" = "#ed1515";
          "terminal.ansiGreen" = "#11d116";
          "terminal.ansiYellow" = breeze.neutral;
          "terminal.ansiBlue" = breeze.link;
          "terminal.ansiMagenta" = "#9b59b6";
          "terminal.ansiCyan" = "#1abc9c";
          "terminal.ansiWhite" = breeze.text;
          "terminal.ansiBrightBlack" = breeze.textDim;
          "terminal.ansiBrightRed" = "#c0392b";
          "terminal.ansiBrightGreen" = "#1cdc9a";
          "terminal.ansiBrightYellow" = breeze.yellow;
          "terminal.ansiBrightBlue" = breeze.highlight;
          "terminal.ansiBrightMagenta" = "#8e44ad";
          "terminal.ansiBrightCyan" = "#16a085";
          "terminal.ansiBrightWhite" = "#ffffff";
        };

        # Syntax colours taken from the Breeze Dark text styles Kate and
        # KSyntaxHighlighting use, mapped onto TextMate scopes.
        "editor.tokenColorCustomizations" = {
          "textMateRules" = [
            (italic ["comment" "punctuation.definition.comment"] "#7a7c7d")
            (tok ["comment.block.documentation" "keyword.other.documentation"] breeze.negative)
            (bold ["keyword" "storage.modifier" "storage.type.function" "keyword.operator.new"] breeze.code)
            (bold ["keyword.control" "keyword.control.flow"] breeze.yellow)
            (tok ["keyword.operator" "punctuation" "meta.brace"] breeze.code)
            (tok ["storage.type" "support.type" "entity.name.type" "entity.name.class" "entity.name.namespace" "entity.other.inherited-class"] "#2980b9")
            (tok ["entity.name.function" "support.function" "meta.function-call"] "#8e44ad")
            (tok ["variable" "variable.other" "meta.definition.variable"] "#27aeae")
            (tok ["variable.parameter"] breeze.code)
            (bold ["variable.language" "support.variable" "support.class.builtin" "support.function.builtin"] breeze.textDim)
            (tok ["constant.language" "constant.other" "support.constant"] "#27aeae")
            (tok ["constant.numeric"] breeze.neutral)
            (tok ["string" "string.quoted"] "#f44f4f")
            (tok ["string.regexp" "string.quoted.docstring" "string.unquoted.heredoc"] breeze.negative)
            (tok ["constant.character" "constant.character.escape"] breeze.highlight)
            (tok ["keyword.control.import" "keyword.control.at-rule" "meta.preprocessor" "entity.name.function.preprocessor"] breeze.positive)
            (tok ["entity.other.attribute-name" "meta.attribute" "support.type.property-name" "variable.other.member"] "#2980b9")
            (tok ["entity.name.tag"] breeze.code)
            (bold ["markup.heading"] breeze.highlight)
            (style "bold" ["markup.bold"])
            (style "italic" ["markup.italic"])
            (tok ["markup.inserted"] breeze.positive)
            (tok ["markup.deleted"] breeze.negative)
            (tok ["markup.changed"] breeze.neutral)
            (underline ["invalid" "invalid.illegal"] breeze.negative)
          ];
        };
      };
    };
  };
}
