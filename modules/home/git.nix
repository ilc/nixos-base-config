# Git configuration
{ config, pkgs, lib, ... }:

{
  programs.git = {
    enable = true;
    signing.format = null;

    # User info left unconfigured (set per-repo or globally outside Nix)
    # userName = "Ira Cooper";
    # userEmail = "your@email.com";

    settings = {
      init.defaultBranch = "main";
      pull.rebase = false;
      push.autoSetupRemote = true;

      # Use delta for diffs
      core.pager = "delta";
      interactive.diffFilter = "delta --color-only";
      delta = {
        navigate = true;
        light = false;
        line-numbers = true;
        # Colorblind-friendly diffs (no red vs green): removed lines on navy,
        # added on dark green, changed words bold on a brighter shade; the
        # +/- markers stay as a non-colour cue. Exact colours bypass the
        # terminal palette, so they are chosen here, not in ghostty.
        keep-plus-minus-markers = true;
        syntax-theme = "ansi";
        minus-style = ''syntax "#001a33"'';
        minus-emph-style = ''syntax "#0a4a8c" bold'';
        plus-style = ''syntax "#0c2200"'';
        plus-emph-style = ''syntax "#24500a" bold'';
        line-numbers-minus-style = "#5cb4ff";
        line-numbers-plus-style = "#7ccf3c";
      };

      merge.conflictstyle = "diff3";
      diff.colorMoved = "default";
    };
  };

  # GitHub CLI
  programs.gh = {
    enable = true;
    settings = {
      git_protocol = "ssh";
    };
  };
}
