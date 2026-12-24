# Niri window manager configuration
{ config, pkgs, lib, hostname, ... }:

let
  # Mod+Shift+P: dark until pressed again. The first press powers the
  # monitors off and starts a loop that powers them off again every 2 s, so a
  # stray key or pointer movement (boards left on the desk) lights them only
  # for a moment. The next press stops the loop and powers them back on.
  niri = "${pkgs.niri}/bin/niri";
  dark-toggle = pkgs.writeShellScript "dark-toggle" ''
    pidfile="''${XDG_RUNTIME_DIR:-/tmp}/dark-toggle.pid"
    if [ -f "$pidfile" ] && kill -0 "$(cat "$pidfile")" 2>/dev/null; then
      kill "$(cat "$pidfile")"
      rm -f "$pidfile"
      exec ${niri} msg action power-on-monitors
    fi
    (
      while :; do
        ${niri} msg action power-off-monitors >/dev/null 2>&1
        sleep 2
      done
    ) &
    echo $! > "$pidfile"
  '';
in
{
  # Niri config file
  xdg.configFile."niri/config.kdl".text = ''
    // Input configuration
    input {
        keyboard {
            xkb {
                layout "us"
            }
        }

        touchpad {
            tap
            natural-scroll
        }

        // Flat: pointer travel follows hand travel at any speed, no
        // libinput adaptive acceleration curve.
        mouse {
            accel-profile "flat"
        }

        warp-mouse-to-focus mode="center-xy-always"
        focus-follows-mouse max-scroll-amount="0%"
    }

    // Layout. OLED: black background, no gaps, thin dim borders (same colours
    // as sway's), so little stays lit between windows.
    layout {
        gaps 0
        background-color "#000000"

        center-focused-column "never"

        // Three terminals across a 4K-at-1.5 output (2560 px logical).
        preset-column-widths {
            proportion 0.33333
            proportion 0.5
            proportion 0.66667
            proportion 1.0
        }

        default-column-width { proportion 0.33333; }

        focus-ring {
            off
        }

        border {
            width 2
            active-color "#553322"
            inactive-color "#111111"
            urgent-color "#553311"
        }

        struts {}
    }

    overview {
        backdrop-color "#000000"
    }

    // No hot corner: the pointer in the top-left corner opened the overview.
    gestures {
        hot-corners {
            off
        }
    }

    // A still cursor is a static bright spot on an OLED.
    cursor {
        hide-when-typing
        hide-after-inactive-ms 3000
    }

    hotkey-overlay {
        skip-at-startup
    }

    // Window rules
    window-rule {
        match app-id="com.mitchellh.ghostty"
        default-column-width { proportion 0.33333; }
    }

    // Browsers open at half width; everything else at a third.
    window-rule {
        match app-id=r#"^(chromium|chromium-browser|google-chrome|firefox|brave-browser)$"#
        default-column-width { proportion 0.5; }
    }

    window-rule {
        match app-id=r#"^org\.wezfurlong\.wezterm$"#
        default-column-width {}
    }

    window-rule {
        clip-to-geometry true
    }

    // dictate's captions and meeting's notice (voice.nix): floating, centred, never take focus.
    window-rule {
        match app-id=r#"^dev\.ira\.(dictate|meeting)$"#
        open-floating true
        open-focused false
    }

    // Startup
    spawn-at-startup "kanshi"
    // niri passes arguments as-is, so a "~" here would reach waybar unexpanded.
    spawn-at-startup "waybar" "-c" "${config.xdg.configHome}/waybar/config-niri"
    spawn-at-startup "blueman-applet"

    // Preferences
    prefer-no-csd
    screenshot-path "~/Pictures/Screenshots/Screenshot from %Y-%m-%d %H-%M-%S.png"

    animations {}

    // Keybindings
    binds {
        Mod+Shift+Slash { show-hotkey-overlay; }

        // Same keys as sway where they don't clash with niri's own. Arrow keys
        // only (no vi keys); Alt where niri's defaults use Ctrl.
        Mod+Return { spawn "ghostty"; }
        Mod+T { spawn "sh" "-c" "~/.local/bin/waybar-toggle"; }
        Mod+D { spawn "rofi" "-show" "run"; }${lib.optionalString (builtins.elem hostname [ "kraken" "slime" ]) ''

        // Push-to-talk dictation (voice.nix): press, speak, press again; the text is typed, Enter is yours.
        // repeat=false: a held key must not start dozens of recordings.
        Mod+K repeat=false { spawn "dictate"; }
        Mod+Shift+K repeat=false { spawn "dictate" "cancel"; }''}
        Mod+Shift+Q { close-window; }
        Mod+Shift+Z { spawn "swaylock" "--color" "000000"; }
        Super+Alt+L { spawn "swaylock"; }
        Mod+Shift+S { screenshot; }

        // Volume
        XF86AudioRaiseVolume allow-when-locked=true { spawn "wpctl" "set-volume" "@DEFAULT_AUDIO_SINK@" "0.1+"; }
        XF86AudioLowerVolume allow-when-locked=true { spawn "wpctl" "set-volume" "@DEFAULT_AUDIO_SINK@" "0.1-"; }
        XF86AudioMute allow-when-locked=true { spawn "wpctl" "set-mute" "@DEFAULT_AUDIO_SINK@" "toggle"; }
        XF86AudioMicMute allow-when-locked=true { spawn "wpctl" "set-mute" "@DEFAULT_AUDIO_SOURCE@" "toggle"; }

        // Focus. Left and right cross to the next screen at the edge, as in sway.
        Mod+Left { focus-column-or-monitor-left; }
        Mod+Right { focus-column-or-monitor-right; }
        Mod+Up { focus-window-up; }
        Mod+Down { focus-window-down; }
        Mod+Home { focus-column-first; }
        Mod+End { focus-column-last; }

        // Move the window. Left and right carry it onto the next screen at the edge.
        Mod+Shift+Left { move-column-left-or-to-monitor-left; }
        Mod+Shift+Right { move-column-right-or-to-monitor-right; }
        Mod+Shift+Up { move-window-up; }
        Mod+Shift+Down { move-window-down; }
        Mod+Alt+Home { move-column-to-first; }
        Mod+Alt+End { move-column-to-last; }

        // Between screens: the whole workspace, or just the window.
        Mod+Alt+Left { move-workspace-to-monitor-left; }
        Mod+Alt+Right { move-workspace-to-monitor-right; }
        Mod+Alt+Shift+Left { move-column-to-monitor-left; }
        Mod+Alt+Shift+Right { move-column-to-monitor-right; }

        // Workspaces (each screen has its own stack)
        Mod+Page_Down { focus-workspace-down; }
        Mod+Page_Up { focus-workspace-up; }
        Mod+U { focus-workspace-down; }
        Mod+I { focus-workspace-up; }
        Mod+Alt+Page_Down { move-column-to-workspace-down; }
        Mod+Alt+Page_Up { move-column-to-workspace-up; }
        Mod+Alt+U { move-column-to-workspace-down; }
        Mod+Alt+I { move-column-to-workspace-up; }
        Mod+Shift+Page_Down { move-workspace-down; }
        Mod+Shift+Page_Up { move-workspace-up; }
        Mod+Shift+U { move-workspace-down; }
        Mod+Shift+I { move-workspace-up; }

        Mod+WheelScrollDown cooldown-ms=150 { focus-workspace-down; }
        Mod+WheelScrollUp cooldown-ms=150 { focus-workspace-up; }
        Mod+Alt+WheelScrollDown cooldown-ms=150 { move-column-to-workspace-down; }
        Mod+Alt+WheelScrollUp cooldown-ms=150 { move-column-to-workspace-up; }
        Mod+WheelScrollRight { focus-column-right; }
        Mod+WheelScrollLeft { focus-column-left; }
        Mod+Alt+WheelScrollRight { move-column-right; }
        Mod+Alt+WheelScrollLeft { move-column-left; }

        // Numbered workspaces on the focused screen; Shift sends the window, as in sway.
        Mod+1 { focus-workspace 1; }
        Mod+2 { focus-workspace 2; }
        Mod+3 { focus-workspace 3; }
        Mod+4 { focus-workspace 4; }
        Mod+5 { focus-workspace 5; }
        Mod+6 { focus-workspace 6; }
        Mod+7 { focus-workspace 7; }
        Mod+8 { focus-workspace 8; }
        Mod+9 { focus-workspace 9; }
        Mod+0 { focus-workspace 10; }
        Mod+Shift+1 { move-column-to-workspace 1; }
        Mod+Shift+2 { move-column-to-workspace 2; }
        Mod+Shift+3 { move-column-to-workspace 3; }
        Mod+Shift+4 { move-column-to-workspace 4; }
        Mod+Shift+5 { move-column-to-workspace 5; }
        Mod+Shift+6 { move-column-to-workspace 6; }
        Mod+Shift+7 { move-column-to-workspace 7; }
        Mod+Shift+8 { move-column-to-workspace 8; }
        Mod+Shift+9 { move-column-to-workspace 9; }
        Mod+Shift+0 { move-column-to-workspace 10; }

        // Column and window sizing
        Mod+BracketLeft { consume-or-expel-window-left; }
        Mod+BracketRight { consume-or-expel-window-right; }
        Mod+Comma { consume-window-into-column; }
        Mod+Period { expel-window-from-column; }
        Mod+R { switch-preset-column-width; }
        Mod+Shift+R { switch-preset-window-height; }
        Mod+Alt+R { reset-window-height; }
        Mod+F { maximize-column; }
        Mod+Shift+F { fullscreen-window; }
        Mod+C { center-column; }
        Mod+Minus { set-column-width "-10%"; }
        Mod+Equal { set-column-width "+10%"; }
        Mod+Shift+Minus { set-window-height "-10%"; }
        Mod+Shift+Equal { set-window-height "+10%"; }

        // Screenshots
        Print { screenshot; }
        Ctrl+Print { screenshot-screen; }
        Alt+Print { screenshot-window; }

        // System
        Mod+Shift+E { quit; }
        Ctrl+Alt+Delete { quit; }
        Mod+Shift+P { spawn "${dark-toggle}"; }
    }
  '';
}
