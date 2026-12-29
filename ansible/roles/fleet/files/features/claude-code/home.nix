# Claude Code, as a home-manager module.
{pkgs, ...}: let
  # Pinned blader/humanizer skill (v4.0.0); bump rev and hash together.
  humanizer = pkgs.fetchFromGitHub {
    owner = "blader";
    repo = "humanizer";
    rev = "a32f24407364c74c812b43c15926d638bee1e072";
    hash = "sha256-QlDk018RSGwHeLbPGQXSvtFpQTSsD+3pEVdaigTb3zQ=";
  };
  # Pinned grade-6 text simplification skill from ECNU-ICALK/AutoSkill.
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

      permissions = {
        defaultMode = "auto";
        allow = [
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
    };

    # Link pinned skills into ~/.claude/skills/ instead of runtime plugin installs.
    skills = {
      humanizer = "${humanizer}/SKILL.md";
      text_simplification_grade_6 = autoskillGrade6;
    };

    # Global session instructions written to ~/.claude/CLAUDE.md.
    context = ''
      # Global preferences

      - This machine is configured declaratively with NixOS flakes; prefer
        editing the flake over imperative system changes.
      - Nix formatting: 2-space indent, one attribute per line.
    '';
  };
}
