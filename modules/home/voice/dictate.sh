# dictate: push-to-talk with live captions (Mod+K in niri). First press: remember the focused window, record from the
# mic, open a small floating caption window. Second press: stop, close the captions, refocus, transcribe on the local
# whisper-server and TYPE the text into the original window. No Enter is pressed: read it, fix it, send it yourself.
# `dictate cancel` (Mod+Shift+K) stops and discards without typing.
# DICTATE_SOURCE=<pipewire node name or id> picks the mic (default: PipeWire's default source). Silence is not typed.
set -u
R=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/dictate; mkdir -p "$R"; chmod 700 "$R"
APP=dev.ira.dictate
URL=http://127.0.0.1:8178/inference
# One toggle at a time, and none within 0.7 s of the last: a held key or a double press must never fan out.
exec 9>"$R/lock"; flock -n 9 || exit 0
NOW=$(date +%s%N); LAST=$(cat "$R/last-toggle" 2>/dev/null || echo 0)
[ "${1:-}" = cancel ] || [ $(( (NOW - LAST) / 1000000 )) -ge 700 ] || exit 0
echo "$NOW" > "$R/last-toggle"
capwin(){ niri msg -j windows 2>/dev/null | jq -r --arg a "$APP" '.[] | select(.app_id==$a) | .id' | head -1; }
if [ "${1:-}" = cancel ]; then   # Mod+Shift+K: stop, close the captions, discard, type nothing
  exec 9>&-
  [ -f "$R/pid" ] && kill -INT "$(cat "$R/pid")" 2>/dev/null; rm -f "$R/pid"
  W=$(capwin); [ -n "$W" ] && niri msg action close-window --id "$W"
  [ -s "$R/focus" ] && niri msg action focus-window --id "$(cat "$R/focus")"
  sleep 0.2; rm -f "$R/rec.wav" "$R/snap.wav"; echo "dictate: cancelled, nothing typed" > "$R/last.txt"; exit 0
fi
if [ -f "$R/pid" ] && kill -0 "$(cat "$R/pid")" 2>/dev/null; then
  # keep recording a moment after the press: Bluetooth delivers audio ~0.2 s late and the press often lands on the
  # last syllable; without this the final word can be cut off
  P=$(cat "$R/pid"); rm -f "$R/pid"; sleep "${DICTATE_TAIL:-0.4}"; kill -INT "$P"
  exec 9>&-   # release the toggle lock now: anything started below (wl-copy serves the clipboard for a long time) must not hold it
  sleep 0.2
  W=$(capwin); [ -n "$W" ] && niri msg action close-window --id "$W"
  [ -s "$R/focus" ] && niri msg action focus-window --id "$(cat "$R/focus")"
  PEAK=$(python3 -I -c 'import sys,struct;d=open(sys.argv[1],"rb").read()[44:];n=len(d)//2;print(max((abs(x) for x in struct.unpack("<%dh"%n,d[:n*2])),default=0))' "$R/rec.wav" 2>/dev/null || echo 0)
  if [ "${PEAK:-0}" -lt 300 ]; then
    echo "dictate: the mic gave silence (peak $PEAK) from ${DICTATE_SOURCE:-the default source}; nothing typed" | tee "$R/last.txt" >&2
    rm -f "$R/rec.wav" "$R/snap.wav"; exit 1
  fi
  # DICTATE_ENGINE=cohere (default): Cohere Transcribe 2 (2B, clean style) on cohere-server (127.0.0.1:8180, GPU,
  # model kept loaded, ~0.2 s); else one transcribe-cli run (~1 s); then parakeet-server (:8179), then whisper-server.
  # DICTATE_ENGINE=parakeet skips Cohere; DICTATE_ENGINE=whisper goes straight to whisper-server.
  OUT=""; USED=""
  if [ "${DICTATE_ENGINE:-cohere}" = cohere ]; then
    CM=${COHERE_MODEL:?the voice module sets COHERE_MODEL}
    # cohere-server (127.0.0.1:8180, model kept loaded, ~0.2 s) first; else one transcribe.cpp run (~1 s)
    # cut the idle stretches first (voice-trim): the model never sees the silence it would guess words into
    if ! voice-trim "$R/rec.wav" "$R/trim.wav" 2>>"$R/trim.log"; then
      echo "dictate: only silence after trimming; nothing typed" | tee "$R/last.txt" >&2
      rm -f "$R/rec.wav" "$R/snap.wav" "$R/trim.wav"; exit 0
    fi
    # ?conf=1: the server also returns per-token confidence; voice-conf keeps the text to type and logs it with shaky
    # words marked word[p] in $R/conf.log (see: voice-conf --show). An old server answers the plain request below.
    if CONF=$(curl -sf --max-time 30 --data-binary @"$R/trim.wav" 'http://127.0.0.1:8180/inference?conf=1') &&
       OUT=$(printf '%s' "$CONF" | voice-conf --text) && [ -n "${OUT// }" ]; then
      printf '%s' "$CONF" | voice-conf --annotate "$R/conf.log" 2>/dev/null || true
      USED=cohere
    elif OUT=$(curl -sf --max-time 30 --data-binary @"$R/trim.wav" http://127.0.0.1:8180/inference) && [ -n "${OUT// }" ]; then
      USED=cohere
    elif transcribe-cli --backend vulkan -q --timestamps none -m "$CM" -l en --style clean -o "$R/cohere.txt" "$R/trim.wav" >/dev/null 2>"$R/cohere.log"; then
      OUT=$(tr '\n' ' ' < "$R/cohere.txt"); rm -f "$R/cohere.txt"; USED=cohere-cli
    else OUT=""; fi
  fi
  if [ -z "$OUT" ] && [ "${DICTATE_ENGINE:-cohere}" != whisper ]; then
    OUT=$(curl -sf --max-time 60 --data-binary @"$R/rec.wav" http://127.0.0.1:8179/inference) && USED=parakeet || OUT=""
  fi
  [ -n "$OUT" ] || USED=whisper
  if [ -z "$OUT" ] && ! OUT=$(curl -sf --max-time 60 -F file=@"$R/rec.wav" -F response_format=text -F temperature=0 -F language=en -F prompt="$(voice-fix --prompt)" "$URL"); then
    echo "dictate: whisper-server is not answering on $URL (systemctl --user status whisper-server); nothing typed" | tee "$R/last.txt" >&2
    rm -f "$R/rec.wav" "$R/snap.wav"; exit 1
  fi
  printf '%s %s: %s\n' "$(date +%T)" "$USED" "$(printf '%s' "$OUT" | tr '\n' ' ')" >> "$R/raw.log"   # before fixes
  T=$(printf '%s' "$OUT" | tr '\n' ' ' | voice-fix | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
  [ -n "$T" ] || T=$(printf '%s' "$OUT" | tr '\n' ' ' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')   # fix step returned nothing: type the raw text
  # DICTATE_MARKS=1: also TYPE low-confidence words marked word[0.56] (off by default: the marks belong in the caption
  # window). Marked after the dictionary, only on words it left unchanged.
  if [ "${DICTATE_MARKS:-0}" = 1 ] && [ -n "${CONF:-}" ] && [ "$USED" = cohere ]; then
    M=$(printf '%s' "$CONF" | voice-conf --apply "$T" 2>/dev/null) && [ -n "$M" ] && T=$M
  fi
  # What is kept (Ira 12-21, voice-keep): by default the last 10 dictations (audio and text) in /scratch, a small test
  # set for speech models on his own voice; `voice-keep on` keeps every one (capped), `voice-keep none` keeps nothing.
  # Local only, never backed up. Never in the way of typing: a failure here is ignored.
  KW="$R/trim.wav"; [ -s "$KW" ] || KW="$R/rec.wav"
  KC=""; [ -n "${CONF:-}" ] && printf '%s' "$CONF" > "$R/conf.reply" && KC="$R/conf.reply"
  voice-keep capture "$KW" "$USED" "$OUT" "$T" "$KC" >/dev/null 2>&1 || true
  rm -f "$R/conf.reply"
  # $R is in /run (gone at logout or reboot) and its logs keep only the last 10 lines: enough to catch a mishearing
  # and fix the dictionary, no more
  for f in raw.log trim.log cap-trim.log cap-empty.log conf.log; do
    [ -f "$R/$f" ] && tail -n 10 "$R/$f" > "$R/$f.new" && mv "$R/$f.new" "$R/$f"
  done
  rm -f "$R/rec.wav" "$R/snap.wav" "$R/trim.wav"
  case "$T" in ""|"[BLANK_AUDIO]") exit 0 ;; esac
  printf '%s' "$T" > "$R/last.txt"
  sleep 0.15
  # If the window focused at the first press has since closed, focus-window above failed and this types into
  # whatever has focus now. Accepted: the text is also in $R/last.txt.
  # DICTATE_OUTPUT=paste (opt-in; failed on niri 26.04 12-16, the paste keystroke never landed): put the text on the clipboard, send ONE paste keystroke (all at once, so an early
  # Enter can't split it), then restore the previous clipboard with its type. DICTATE_OUTPUT=type (default): wtype.
  if [ "${DICTATE_OUTPUT:-type}" = paste ] && command -v wl-copy >/dev/null; then
    APPID=$(niri msg -j focused-window 2>/dev/null | jq -r '.app_id // ""')
    SAVED=""; TYPE=$(wl-paste --list-types 2>/dev/null | head -1)
    if [ -n "$TYPE" ]; then SAVED="$R/clip.saved"; wl-paste --no-newline --type "$TYPE" > "$SAVED" 2>/dev/null || SAVED=""; fi
    printf '%s' "$T" | wl-copy --type text/plain
    sleep 0.05
    case "$APPID" in
      *ghostty*|*foot*|*kitty*|*wezterm*|*Alacritty*|*alacritty*|*konsole*) wtype -M ctrl -M shift -k v -m shift -m ctrl ;;
      *) wtype -M ctrl -k v -m ctrl ;;
    esac
    ( sleep 0.5; if [ -n "$SAVED" ] && [ -s "$SAVED" ]; then wl-copy --type "$TYPE" < "$SAVED"; else wl-copy --clear; fi; rm -f "$R/clip.saved" ) >/dev/null 2>&1 &
  else
    wtype -- "$T"
  fi
else
  niri msg -j focused-window 2>/dev/null | jq -r '.id // empty' > "$R/focus"
  pw-record ${DICTATE_SOURCE:+--target "$DICTATE_SOURCE"} --rate 16000 --channels 1 --format s16 "$R/rec.wav" 9>&- &
  echo $! > "$R/pid"
  exec 9>&-   # release the toggle lock before anything long-running starts (children would hold it)
  if [ -z "$(capwin)" ]; then
    foot --app-id="$APP" --title=dictate --window-size-chars=90x8 -o colors-dark.background=000000 -o colors-dark.foreground=ffffff dictate-caption >/dev/null 2>&1 &
  fi
  for _ in $(seq 1 20); do [ -n "$(capwin)" ] && break; sleep 0.1; done
  [ -s "$R/focus" ] && niri msg action focus-window --id "$(cat "$R/focus")"
fi
