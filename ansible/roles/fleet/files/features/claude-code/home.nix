# Claude Code, as a home-manager module.
{pkgs, ...}: let
  # blader/humanizer, pinned to the commit behind the 4.0.0 tag.
  #
  # It is pinned instead of tracked because of the nixpkgs wrapper. That
  # wrapper pins the CLI with DISABLE_AUTOUPDATER=1, then sets
  # FORCE_AUTOUPDATE_PLUGINS=1. So a marketplace checkout of this repo would
  # git-fetch upstream at startup. That is 11k tokens of somebody else's
  # instructions changing outside flake.lock and outside review. A
  # fetchFromGitHub cannot do that.
  #
  # Bump rev and hash together, on purpose, after reading the diff.
  humanizer = pkgs.fetchFromGitHub {
    owner = "blader";
    repo = "humanizer";
    rev = "a32f24407364c74c812b43c15926d638bee1e072";
    hash = "sha256-QlDk018RSGwHeLbPGQXSvtFpQTSsD+3pEVdaigTb3zQ=";
  };
  # One file out of ECNU-ICALK/AutoSkill. This is the grade-6 text simplifier
  # listed at
  # https://www.skillsdirectory.com/skills/ecnu-icalk-text-simplification-grade-6
  #
  # This is a fetchurl of one raw file, not a fetchFromGitHub of the repo.
  # AutoSkill is a research project of 16,673 files, and the skill is 1,512
  # bytes of it. The commit is in the URL and the hash covers the bytes, so it
  # is pinned the same way the humanizer is, for the same reason.
  #
  # Know what it is before you trust it. The path says
  # SkillBank/ConvSkill/english_gpt3.5_8, so GPT-3.5 wrote this file during the
  # paper's skill self-evolution run. No person checked it. The repo states no
  # license. Its content is 13 lines of plain guidance, which is the only
  # reason it is here: read it, do not assume it.
  #
  # The directory's name matches the `name` in the file's own frontmatter, so
  # the skill Claude Code loads and the directory it loads from agree.
  autoskillGrade6 = pkgs.fetchurl {
    url = "https://raw.githubusercontent.com/ECNU-ICALK/AutoSkill/94c47ca488d4ba4117d20272e66d49b9877e68cf/SkillBank/ConvSkill/english_gpt3.5_8/text_simplification_grade_6/SKILL.md";
    hash = "sha256-YKXQYnBvwdaXJ0Kkf09QO8IcwtLYc8jO83NKCtmiYLs=";
  };
in {
  programs.claude-code = {
    enable = true;
    enableMcpIntegration = true;

    settings = {
      theme = "dark";
      effortLevel = "medium";
      includeCoAuthoredBy = false;

      permissions.defaultMode = "auto";
      permissions.allow = [
        "Bash(git status)"
        "Bash(git diff:*)"
        "Bash(git log:*)"
        "Bash(nix flake check)"
        "Bash(nixos-rebuild build:*)"
        "Bash(openclaw gateway:*)"
        "Bash(openclaw doctor:*)"
        "Bash(openclaw status)"
      ];
    };

    # The humanizer skill.
    #
    # This file used to use `settings.enabledPlugins` plus
    # `settings.extraKnownMarketplaces`. Those two keys only grant permission
    # and flip the enable bit. Nothing in home-manager does the install.
    #
    # The install is work Claude Code does at runtime. It clones the
    # marketplace, copies the plugin into
    # ~/.claude/plugins/cache/<marketplace>/<plugin>/<version>/, and records it
    # in installed_plugins.json. A later step writes settings.json. But
    # home-manager owns settings.json as a read-only symlink into the store, so
    # that write fails with EROFS:
    #
    #   Failed to read raw settings from /home/gen/.claude/settings.json:
    #   EROFS: read-only file system
    #
    # Measured on this machine before the change: the registry entry was there
    # and the cache directory was not. `claude plugin list` reported "4.0.0,
    # enabled" for a path that did not exist, and no session ever loaded the
    # skill. On a fresh machine it was worse: the enable bit was set, with no
    # clone and no registry entry at all.
    #
    # `skills` needs none of that. It symlinks a store path to
    # ~/.claude/skills/humanizer/SKILL.md, and Claude Code loads that as
    # humanizer@skills-dir. There is no marketplace, no cache, and no writable
    # state to go stale.
    #
    # The path points at SKILL.md, not at the repo root. The root also holds
    # .claude-plugin/ and agents/, which Claude Code would take as plugin
    # parts. SKILL.md links to nothing next to it, so the rest is noise.
    skills.humanizer = "${humanizer}/SKILL.md";
    skills.text_simplification_grade_6 = autoskillGrade6;

    # Guidance that applies to any repo, added to every session. It lands in
    # ~/.claude/CLAUDE.md.
    context = ''
      # Global preferences

      - This machine is configured declaratively with NixOS flakes; prefer
        editing the flake over imperative system changes.
      - Nix formatting: 2-space indent, one attribute per line.
    '';
  };
}
