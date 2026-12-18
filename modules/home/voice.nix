# Local speech recognition on the GPU (Vulkan); nothing leaves the machine.
#   dictate         Mod+K: push-to-talk with live captions; types the text, never presses Enter. Mod+Shift+K cancels.
#   transcribe      transcribe FILE...: <file>.txt + <file>.srt
#   meeting         meeting start|stop|retry|find|list: two-track meeting transcripts; the audio is always deleted
#   voice-fix       the fixes applied to all of the above (numbers, instance types, versions, then the dictionary)
#   vfix / vtest / vsync   add a fix, run the fix tests, sync the dictionary between machines
# Engines (user services, 127.0.0.1 only):
#   parakeet-server  :8179  Parakeet TDT 0.6B v3, used first for dictation (faster, more accurate for English)
#   whisper-server   :8178  whisper large-v3-turbo, the fallback; whisper-cli does transcribe and meeting
# whisper.cpp is built with its own ggml: nixpkgs links llama-cpp's, and Parakeet GGML_ASSERTs on it.
#
# Not in the store, put in place once per machine:
#   ~/.local/share/whisper-models/  ggml-large-v3-turbo.bin, ggml-parakeet-tdt-0.6b-v3.bin, ggml-silero-v5.1.2.bin
#     (copy from another machine; each service waits for its model)
#   ~/.config/voice/                the dictionary: PRIVATE, never in this repo. A git clone of a bare repo on slime:
#     slime:   git init --bare ~/git/voice-dict.git && git clone ~/git/voice-dict.git ~/.config/voice
#     others:  git clone slime:git/voice-dict.git ~/.config/voice
{ config, pkgs, lib, hostname, ... }:

let
  enabled = builtins.elem hostname [ "kraken" "slime" ];
  whisper = pkgs.callPackage ./voice/whisper-cpp-vendored.nix { };
  parakeet-server = pkgs.callPackage ./voice/parakeet-server { whisper-cpp-vendored = whisper; };
  models = "${config.xdg.dataHome}/whisper-models";
  script = name: deps: pkgs.writeShellScriptBin name ''
    export PATH=${lib.makeBinPath deps}:$PATH
    exec ${pkgs.bash}/bin/bash ${./voice + "/${name}.sh"} "$@"
  '';
  voice-fix = pkgs.writeShellScriptBin "voice-fix" ''
    exec ${pkgs.python3}/bin/python3 -I ${./voice/voice-fix.py} "$@"
  '';
  base = [ pkgs.coreutils pkgs.curl pkgs.jq pkgs.python3 voice-fix ];
  dictate-caption = script "dictate-caption" (base ++ [ pkgs.ncurses ]);
  dictate = script "dictate" (base ++ [ pkgs.pipewire pkgs.wtype pkgs.util-linux pkgs.foot dictate-caption ]);
  transcribe = script "transcribe" [ pkgs.coreutils whisper voice-fix ];
  meeting = script "meeting" (base ++ [ pkgs.pipewire pkgs.pulseaudio pkgs.foot pkgs.findutils pkgs.gawk pkgs.gnused pkgs.gnugrep whisper ]);
  vsync = script "vsync" [ pkgs.coreutils pkgs.git pkgs.openssh ];
  vfix = script "vfix" [ pkgs.coreutils pkgs.gnugrep pkgs.util-linux voice-fix vsync ];
  vtest = script "vtest" [ pkgs.coreutils voice-fix ];
  service = desc: model: exec: {
    Unit = { Description = desc; ConditionPathExists = model; };
    Service = { ExecStart = exec; Restart = "on-failure"; MemoryMax = "8G"; };
    Install.WantedBy = [ "default.target" ];
  };
in
lib.mkIf enabled {
  home.packages = [ dictate dictate-caption transcribe meeting voice-fix vfix vtest vsync whisper parakeet-server ];

  systemd.user.services.whisper-server = service "local whisper speech recognition (Vulkan, large-v3-turbo)"
    "${models}/ggml-large-v3-turbo.bin"
    "${whisper}/bin/whisper-server -m ${models}/ggml-large-v3-turbo.bin --host 127.0.0.1 --port 8178 -t 8 -l en --no-timestamps";

  systemd.user.services.parakeet-server = service "local Parakeet speech recognition (Vulkan, TDT 0.6B v3)"
    "${models}/ggml-parakeet-tdt-0.6b-v3.bin"
    "${parakeet-server}/bin/parakeet-server -m ${models}/ggml-parakeet-tdt-0.6b-v3.bin -p 8179 -t 4";
}
