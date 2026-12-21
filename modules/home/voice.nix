# Local speech recognition on the GPU (Vulkan); nothing leaves the machine.
#   dictate         Mod+K: push-to-talk with live captions; types the text, never presses Enter. Mod+Shift+K cancels.
#                   Silence is trimmed first (voice-trim); the logs in /run keep the last 10 lines.
#   voice-keep      what dictate keeps for testing models on your voice: the last 10 dictations (default), every one
#                   (voice-keep on, capped), or nothing (voice-keep none). In /scratch/$USER/voice-bench, never backed up.
#   transcribe      transcribe FILE...: <file>.txt + <file>.srt
#   meeting         meeting start|stop|retry|find|list: two-track meeting transcripts; the audio is always deleted
#   voice-fix       the fixes applied to all of the above (numbers, instance types, versions, then the dictionary)
#   vfix / vtest / vsync   add a fix, run the fix tests, sync the dictionary between machines
#   voice-conf      voice-conf --show: recent dictations with the words Cohere was unsure of marked word[0.56]
#   mic-reset       after a call: the Shure MV6 back to the dictation settings (browsers' auto-gain moves them)
# Engines (user services, 127.0.0.1 only):
#   cohere-server    :8180  Cohere Transcribe 2 (2B, clean style) via transcribe.cpp, used first for dictation and captions
#                           (best on Ira's speech, 12-17: 51 dictations, 20 model setups). Sandboxed (outside code):
#                           read-only filesystem, GPU device only, connect() refused (no outgoing connections at all)
#   parakeet-server  :8179  Parakeet TDT 0.6B v3, the first fallback
#   whisper-server   :8178  whisper large-v3-turbo, the fallback; whisper-cli does transcribe and meeting
# whisper.cpp is built with its own ggml: nixpkgs links llama-cpp's, and Parakeet GGML_ASSERTs on it.
#
# Not in the store, put in place once per machine:
#   ~/.local/share/whisper-models/  ggml-large-v3-turbo.bin, ggml-parakeet-tdt-0.6b-v3.bin, ggml-silero-v5.1.2.bin,
#                                   cohere-transcribe-2.0-Q8_0.gguf (Q8 = BF16 on Ira's speech; from kraken's /scratch/ira/llm/asr)
#     (copy from another machine; each service waits for its model)
#   ~/.config/voice/                the dictionary: PRIVATE, never in this repo. A git clone of a bare repo on slime:
#     slime:   git init --bare ~/git/voice-dict.git && git clone ~/git/voice-dict.git ~/.config/voice
#     others:  git clone slime:git/voice-dict.git ~/.config/voice
#   vocab-work.txt and replace-work.tsv in it are work-only (employer terms): gitignored, kept on kraken, never synced
{ config, pkgs, lib, hostname, ... }:

let
  enabled = builtins.elem hostname [ "kraken" "slime" ];
  whisper = pkgs.callPackage ./voice/whisper-cpp-vendored.nix { };
  parakeet-server = pkgs.callPackage ./voice/parakeet-server { whisper-cpp-vendored = whisper; };
  transcribe-cpp = pkgs.callPackage ./voice/transcribe-cpp { };
  transcribe-server = pkgs.callPackage ./voice/transcribe-server { inherit transcribe-cpp; };
  shurectl = pkgs.callPackage ./voice/shurectl.nix { };
  # only the command goes in the profile: transcribe.cpp and whisper.cpp each ship their own ggml libs, which clash
  transcribe-cli = pkgs.runCommand "transcribe-cli" { } ''
    mkdir -p $out/bin && ln -s ${transcribe-cpp}/bin/transcribe-cli $out/bin/transcribe-cli
  '';
  models = "${config.xdg.dataHome}/whisper-models";
  cohereModel = "${models}/cohere-transcribe-2.0-Q8_0.gguf";
  script = name: deps: pkgs.writeShellScriptBin name ''
    export PATH=${lib.makeBinPath deps}:$PATH
    export COHERE_MODEL=''${COHERE_MODEL:-${cohereModel}}
    exec ${pkgs.bash}/bin/bash ${./voice + "/${name}.sh"} "$@"
  '';
  voice-fix = pkgs.writeShellScriptBin "voice-fix" ''
    exec ${pkgs.python3}/bin/python3 -I ${./voice/voice-fix.py} "$@"
  '';
  voice-conf = pkgs.writeShellScriptBin "voice-conf" ''
    exec ${pkgs.python3}/bin/python3 -I ${./voice/voice-conf.py} "$@"
  '';
  voice-trim = pkgs.writeShellScriptBin "voice-trim" ''
    exec ${pkgs.python3}/bin/python3 -I ${./voice/voice-trim.py} "$@"
  '';
  voice-keep = script "voice-keep" [ pkgs.coreutils pkgs.gnused ];
  base = [ pkgs.coreutils pkgs.curl pkgs.jq pkgs.python3 voice-fix voice-trim voice-conf voice-keep transcribe-cpp ];
  dictate-caption = script "dictate-caption" (base ++ [ pkgs.ncurses ]);
  dictate = script "dictate" (base ++ [ pkgs.pipewire pkgs.wtype pkgs.util-linux pkgs.foot dictate-caption ]);
  transcribe = script "transcribe" [ pkgs.coreutils whisper voice-fix ];
  meeting = script "meeting" (base ++ [ pkgs.pipewire pkgs.pulseaudio pkgs.foot pkgs.findutils pkgs.gawk pkgs.gnused pkgs.gnugrep whisper ]);
  vsync = script "vsync" [ pkgs.coreutils pkgs.git pkgs.openssh ];
  vfix = script "vfix" [ pkgs.coreutils pkgs.gnugrep pkgs.util-linux voice-fix vsync ];
  vtest = script "vtest" [ pkgs.coreutils voice-fix ];
  mic-reset = script "mic-reset" [ pkgs.coreutils pkgs.gawk pkgs.gnugrep pkgs.pulseaudio pkgs.python3 shurectl ];
  service = desc: model: exec: {
    Unit = { Description = desc; ConditionPathExists = model; };
    Service = { ExecStart = exec; Restart = "on-failure"; MemoryMax = "8G"; };
    Install.WantedBy = [ "default.target" ];
  };
in
lib.mkIf enabled {
  home.packages = [ dictate dictate-caption transcribe meeting voice-fix voice-trim voice-conf voice-keep vfix vtest vsync mic-reset
                    whisper parakeet-server transcribe-cli transcribe-server shurectl ];

  # Outside code (transcribe.cpp, pinned + reviewed): sandboxed per the house rule. A user manager cannot enforce
  # IPAddressDeny (no BPF), so outgoing connections are refused at the syscall: connect() returns EPERM. The server
  # only accepts on 127.0.0.1. Residual: an unconnected UDP sendto() is not blocked (nothing in it sends one).
  systemd.user.services.cohere-server = lib.recursiveUpdate
    (service "local Cohere Transcribe 2 speech recognition (Vulkan, transcribe.cpp)" cohereModel
      "${transcribe-server}/bin/transcribe-server -m ${cohereModel} -p 8180 -l en --style clean -t 4")
    { Service = {
        MemoryMax = "6G";
        NoNewPrivileges = true; PrivateTmp = true; ProtectSystem = "strict"; ProtectHome = "read-only";
        RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
        DevicePolicy = "closed"; DeviceAllow = [ "char-drm rw" ];
        SystemCallFilter = [ "~connect" ]; SystemCallErrorNumber = "EPERM";
        LockPersonality = true; RestrictRealtime = true; SystemCallArchitectures = "native";
      }; };

  # Whisper and Parakeet servers: defined but NOT started at login. Cohere does the dictation, and if its server is
  # down dictate runs transcribe-cli once instead, so these two only held ~3 GiB of GPU memory idle. Start one by hand
  # (systemctl --user start parakeet-server) when wanted. transcribe and meeting use whisper-cli and need neither.
  systemd.user.services.whisper-server = lib.recursiveUpdate
    (service "local whisper speech recognition (Vulkan, large-v3-turbo)"
      "${models}/ggml-large-v3-turbo.bin"
      "${whisper}/bin/whisper-server -m ${models}/ggml-large-v3-turbo.bin --host 127.0.0.1 --port 8178 -t 8 -l en --no-timestamps")
    { Install.WantedBy = lib.mkForce [ ]; };

  systemd.user.services.parakeet-server = lib.recursiveUpdate
    (service "local Parakeet speech recognition (Vulkan, TDT 0.6B v3)"
      "${models}/ggml-parakeet-tdt-0.6b-v3.bin"
      "${parakeet-server}/bin/parakeet-server -m ${models}/ggml-parakeet-tdt-0.6b-v3.bin -p 8179 -t 4")
    { Install.WantedBy = lib.mkForce [ ]; };
}
