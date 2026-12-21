# dictate-caption: runs in dictate's floating window. Every ~1 s the audio recorded so far is re-transcribed on the
# local whisper-server and shown. Display only: dictate types the final text.
set -u
R=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/dictate
snap(){ python3 -I - "$R/rec.wav" "$R/snap.wav" <<'PY'
import sys,struct
d=open(sys.argv[1],'rb').read()[44:]; d=d[:len(d)//2*2]
h=b'RIFF'+struct.pack('<I',36+len(d))+b'WAVEfmt '+struct.pack('<IHHIIHH',16,1,1,16000,32000,2,16)+b'data'+struct.pack('<I',len(d))
open(sys.argv[2],'wb').write(h+d)
PY
}
printf '\033[?25l'
PROMPT=$(voice-fix --prompt)
# A Bluetooth headset sends exact digital zeros until its mic link is up; real audio is never all zeros.
# Show amber "waiting" until the first non-zero sample arrives, polling fast so the switch is immediate.
live(){ python3 -I -c 'import sys;d=open(sys.argv[1],"rb").read()[44:];sys.exit(0 if any(d) else 1)' "$R/rec.wav" 2>/dev/null; }
while [ -f "$R/pid" ] && ! live; do
  printf '\033[H\033[2J\033[1;33m◌ waiting for the mic…\033[0m  (Bluetooth link starting; wait for blue)\n'
  sleep 0.1
done
case "$(voice-keep mode 2>/dev/null)" in keep) KEEPING="   [keeping: voice-keep on]" ;; *) KEEPING="" ;; esac
[ -f "$R/pid" ] && printf '\033[H\033[2J\033[1;34m● listening — speak\033[0m%s\n' "$KEEPING"
while [ -f "$R/pid" ]; do
  if [ -s "$R/rec.wav" ] && snap 2>/dev/null; then
    # DICTATE_ENGINE=cohere: captions from the same engine that types the final text (what you see is what you get).
    # cohere-server (8180, ~0.2 s) reads the live recording directly; if it is down, one transcribe.cpp run per refresh (~0.9 s).
    if [ "${DICTATE_ENGINE:-cohere}" = cohere ] && ! voice-trim "$R/rec.wav" "$R/cap-trim.wav" 2>>"$R/cap-trim.log"; then
      T="[cohere] … (no speech yet)"      # only quiet audio so far: nothing for any model to guess at
    elif [ "${DICTATE_ENGINE:-cohere}" = cohere ] && CONF=$(curl -sf --max-time 5 --data-binary @"$R/cap-trim.wav" 'http://127.0.0.1:8180/inference?conf=1') &&
         OUT=$(printf '%s' "$CONF" | voice-conf --text); then
      # the server answered: show only what cohere heard. Empty = no speech yet (cohere does not guess at silence;
      # parakeet does, so it is NOT used as a stand-in here). Words it is unsure of show in yellow with their
      # confidence, word[0.56], so a mishearing is visible before it is typed; the typed text stays clean.
      if [ -n "$(printf '%s' "$OUT" | tr -d '[:space:]')" ]; then
        F=$(printf '%s' "$OUT" | tr '\n' ' ' | voice-fix)
        T="[cohere] $(printf '%s' "$CONF" | VOICE_CONF_COLOR=1 voice-conf --apply "$F" 2>/dev/null || printf '%s' "$F")"
      else T="[cohere] … (no speech yet)"; fi
    elif [ "${DICTATE_ENGINE:-cohere}" = cohere ] && ! curl -sf --max-time 1 http://127.0.0.1:8180/ >/dev/null &&
       transcribe-cli --backend vulkan -q --timestamps none \
         -m "$COHERE_MODEL" -l en --style clean \
         -o "$R/cap.txt" "$R/snap.wav" >/dev/null 2>"$R/cap.log" && [ -n "$(tr -d '[:space:]' < "$R/cap.txt")" ]; then
      OUT=$(cat "$R/cap.txt"); T="[cohere] $(printf '%s' "$OUT" | tr '\n' ' ' | voice-fix)"
      ENG=cohere
    elif { [ "${DICTATE_ENGINE:-cohere}" != whisper ] && OUT=$(curl -sf --max-time 5 --data-binary @"$R/snap.wav" http://127.0.0.1:8179/inference); } ||
       OUT=$(curl -sf --max-time 5 -F file=@"$R/snap.wav" -F response_format=text -F temperature=0 -F language=en -F prompt="$PROMPT" http://127.0.0.1:8178/inference); then
      T=$(printf '%s' "$OUT" | tr '\n' ' ' | voice-fix)
      # cohere was asked for but gave nothing (quiet/garbled audio, or still loading): say so, show parakeet's guess
      [ "${DICTATE_ENGINE:-cohere}" = cohere ] && { T="[parakeet; cohere heard no speech yet] $T"; echo "$(date +%T) cohere caption empty ($(stat -c %s "$R/snap.wav") bytes)" >> "$R/cap-empty.log"; }
    else
      T="(whisper-server is not answering: systemctl --user status whisper-server)"
    fi
    printf '\033[H\033[2J\033[1;34m● listening\033[0m  Mod+K = type it (you press Enter)   Mod+Shift+K = cancel%s\n\n%s\n' "$KEEPING" "$T" | fold -s -w "$(tput cols)"
  fi
  sleep 0.5
done
