#!/usr/bin/env bash
# mic-reset: put the Shure MV6 back to the dictation settings after a call (Chrome/Zoom auto-gain moves them).
#  - PipeWire input volume back to MIC_RESET_VOLUME (default 88%, what dictation was tuned at)
#  - the mic's own settings: preset slot $MIC_RESET_PRESET if set (save it in shurectl first), else manual mode + MIC_RESET_GAIN dB
set -u
VOL=${MIC_RESET_VOLUME:-88%}; SLOT=${MIC_RESET_PRESET:-}; GAIN=${MIC_RESET_GAIN:-25}
SHURECTL=${SHURECTL:-shurectl}
src=$(pactl list short sources | awk '$2 ~ /^alsa_input\.usb-Shure.*MV6/ {print $2; exit}')
if [ -z "$src" ]; then echo "mic-reset: no MV6 input found (unplugged?)" >&2; exit 1; fi
before=$(pactl get-source-volume "$src" | grep -o '[0-9]*%' | head -1)
pactl set-source-volume "$src" "$VOL"
echo "PipeWire volume: $before -> $VOL"
if [ -n "$SLOT" ] && "$SHURECTL" --preset "$SLOT" >/dev/null 2>&1; then echo "MV6: loaded preset $SLOT"
else "$SHURECTL" --mode manual --gain "$GAIN" >/dev/null && echo "MV6: manual, gain $GAIN dB (no preset; low-cut/denoise/popper unchanged)"; fi
"$SHURECTL" --json | python3 -I -c 'import json,sys; s=json.load(sys.stdin)["settings"]; print("now: mode %s gain %s dB, low-cut %s, denoise %s (%s), popper %s" % (s["mode"], s["gain_db"], s["hpf"], s["denoiser_enabled"], s["denoiser_level"], s["popper_stopper_enabled"]))'
