# Dev toolchains, which here means Python, Rust, Node.js and C/C++, plus VS
# Code. This is a home-manager module, imported by the users who need them.
{pkgs, ...}: let
  # Breeze Dark, the palette this fleet looks like. These are the same values
  # the shared niri session gives the bar, the launcher and the terminal (see
  # ../../users/default.nix), and Kate still ships the palette as a Kate
  # scheme. The names below say what job each colour does, so one edit here
  # changes every use of it. An eight-digit form built from one of these is the
  # same colour with an alpha channel.
  breeze = {
    # Window background: title bars, menus, side panels.
    window = "#31363b";
    # View background: the editor surface and other text views.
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
    # Selection and focus.
    highlight = "#3daee9";
    link = "#1d99f3";
    # The positive, neutral and negative set: added, changed, error.
    positive = "#27ae60";
    neutral = "#f67400";
    negative = "#da4453";
    # Breeze yellow: control-flow keywords and match hints.
    yellow = "#fdbc4b";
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

        # Leave the window decoration to the compositor. Under KWin this
        # meant "make the title bar Breeze too". Under niri it means no title
        # bar at all. The session asks clients not to draw their own
        # (`prefer-no-csd` in ../../users/default.nix), and a tiling
        # compositor draws none itself. So this setting is now what stops VS
        # Code spending a row on one. The menu bar is a separate thing and
        # stays inside the window.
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
            {
              scope = ["comment" "punctuation.definition.comment"];
              settings = {
                foreground = "#7a7c7d";
                fontStyle = "italic";
              };
            }
            {
              scope = ["comment.block.documentation" "keyword.other.documentation"];
              settings.foreground = breeze.negative;
            }
            {
              scope = ["keyword" "storage.modifier" "storage.type.function" "keyword.operator.new"];
              settings = {
                foreground = breeze.code;
                fontStyle = "bold";
              };
            }
            {
              scope = ["keyword.control" "keyword.control.flow"];
              settings = {
                foreground = breeze.yellow;
                fontStyle = "bold";
              };
            }
            {
              scope = ["keyword.operator" "punctuation" "meta.brace"];
              settings.foreground = breeze.code;
            }
            {
              scope = ["storage.type" "support.type" "entity.name.type" "entity.name.class" "entity.name.namespace" "entity.other.inherited-class"];
              settings.foreground = "#2980b9";
            }
            {
              scope = ["entity.name.function" "support.function" "meta.function-call"];
              settings.foreground = "#8e44ad";
            }
            {
              scope = ["variable" "variable.other" "meta.definition.variable"];
              settings.foreground = "#27aeae";
            }
            {
              scope = ["variable.parameter"];
              settings.foreground = breeze.code;
            }
            {
              scope = ["variable.language" "support.variable" "support.class.builtin" "support.function.builtin"];
              settings = {
                foreground = breeze.textDim;
                fontStyle = "bold";
              };
            }
            {
              scope = ["constant.language" "constant.other" "support.constant"];
              settings.foreground = "#27aeae";
            }
            {
              scope = ["constant.numeric"];
              settings.foreground = breeze.neutral;
            }
            {
              scope = ["string" "string.quoted"];
              settings.foreground = "#f44f4f";
            }
            {
              scope = ["string.regexp" "string.quoted.docstring" "string.unquoted.heredoc"];
              settings.foreground = breeze.negative;
            }
            {
              scope = ["constant.character" "constant.character.escape"];
              settings.foreground = breeze.highlight;
            }
            {
              scope = ["keyword.control.import" "keyword.control.at-rule" "meta.preprocessor" "entity.name.function.preprocessor"];
              settings.foreground = breeze.positive;
            }
            {
              scope = ["entity.other.attribute-name" "meta.attribute" "support.type.property-name" "variable.other.member"];
              settings.foreground = "#2980b9";
            }
            {
              scope = ["entity.name.tag"];
              settings.foreground = breeze.code;
            }
            {
              scope = ["markup.heading"];
              settings = {
                foreground = breeze.highlight;
                fontStyle = "bold";
              };
            }
            {
              scope = ["markup.bold"];
              settings.fontStyle = "bold";
            }
            {
              scope = ["markup.italic"];
              settings.fontStyle = "italic";
            }
            {
              scope = ["markup.inserted"];
              settings.foreground = breeze.positive;
            }
            {
              scope = ["markup.deleted"];
              settings.foreground = breeze.negative;
            }
            {
              scope = ["markup.changed"];
              settings.foreground = breeze.neutral;
            }
            {
              scope = ["invalid" "invalid.illegal"];
              settings = {
                foreground = breeze.negative;
                fontStyle = "underline";
              };
            }
          ];
        };
      };
    };
  };
}
