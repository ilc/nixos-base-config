# Ghostty terminal configuration
{ config, pkgs, lib, ... }:

{
  # Ctrl+Shift+U unicode entry (e.g. a key that types U+1F983). No input
  # method runs here, so GTK4's default "wayland" module drops it and
  # Ghostty sends the hex digits as plain text; GTK's built-in "simple"
  # module implements it. Set for the systemd user environment too, because
  # Ghostty runs as a single-instance user service started by D-Bus.
  # Affects every GTK app, which is harmless without an input method.
  home.sessionVariables.GTK_IM_MODULE = "simple";
  systemd.user.sessionVariables.GTK_IM_MODULE = "simple";

  programs.ghostty = {
    enable = true;
    enableBashIntegration = true;

    settings = {
      font-family = "JetBrainsMono Nerd Font";
      font-size = 9;

      scrollback-limit = 10000000;

      background = "000000";
      foreground = "ffffff";

      # Cursor: solid block, dimmed color. Block matches the convention
      # (hollow = unfocused, solid = focused); a single cell at #bbbbbb is
      # negligible OLED area vs the visibility win.
      cursor-style = "block";
      cursor-color = "bbbbbb";
      # Shell integration forces a bar cursor at the prompt by default,
      # overriding cursor-style. Disable just the cursor part of shell
      # integration so our underline setting actually applies.
      shell-integration-features = "no-cursor";

      # Colorblind-friendly red remapping
      palette = [
        "1=#ff6432"  # red → red-orange
        "9=#ff55c8"  # bright red → hot pink
      ];
    };
  };
}
