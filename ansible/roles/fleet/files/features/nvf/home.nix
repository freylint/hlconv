# Neovim through nvf, as a home-manager module.
_: {
  programs.nvf = {
    enable = true;

    settings.vim = {
      viAlias = true;
      vimAlias = true;

      options = {
        tabstop = 2;
        shiftwidth = 2;
        expandtab = true;
        relativenumber = true;
      };

      lineNumberMode = "relNumber";
      preventJunkFiles = true;
      searchCase = "smart";
      undoFile.enable = true;

      theme = {
        enable = true;
        name = "catppuccin";
        style = "mocha";
      };

      # Completion / LSP
      autocomplete.blink-cmp.enable = true;
      lsp = {
        enable = true;
        formatOnSave = true;
        lspkind.enable = true;
        trouble.enable = true;
      };

      # Languages
      languages = {
        enableTreesitter = true;
        enableFormat = true;

        nix.enable = true;
        bash.enable = true;
        python.enable = true;
        markdown.enable = true;
      };

      # Editor UI / navigation
      statusline.lualine.enable = true;
      telescope.enable = true;
      filetree.neo-tree.enable = true;
      git.enable = true;
      binds.whichKey.enable = true;
      comments.comment-nvim.enable = true;
      visuals = {
        indent-blankline.enable = true;
        nvim-web-devicons.enable = true;
      };
      treesitter.context.enable = true;
      terminal.toggleterm.enable = true;
    };
  };
}
