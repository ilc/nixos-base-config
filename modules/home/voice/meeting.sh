# meeting: local two-track meeting transcription. Nothing leaves the machine; the AUDIO IS ALWAYS DELETED after a
# successful transcription (the transcript is the record).
#   meeting start [NAME]   NAME matches a standing notice policy in ~/.config/meeting/standing ("NAME|who approved, when, how
#                          everyone is told"); without one, it asks whether everyone has been told. Then it records your
#                          mic and the call audio (what your speakers play) as two tracks and shows a small window.
#   meeting stop           stop, transcribe both tracks on the GPU, merge by time into one transcript, delete the audio
#   meeting retry          transcribe again if the last stop failed (the audio is kept only until it succeeds)
#   meeting find WORD      search the transcripts
#   meeting list           list the transcripts
# Transcripts: $MEETING_DIR (default ~/Documents/meetings), deleted after $MEETING_RETENTION_DAYS (default 30) days.
# MEETING_SOURCE / MEETING_SINK pick the mic / the output to capture (default: PipeWire's defaults).
set -u
R=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/meeting; mkdir -p "$R"; chmod 700 "$R"
DIR=${MEETING_DIR:-$HOME/Documents/meetings}; KEEP=${MEETING_RETENTION_DAYS:-30}
POL=${XDG_CONFIG_HOME:-$HOME/.config}/meeting/standing
MODELS=$HOME/.local/share/whisper-models
M=${WHISPER_MODEL:-$MODELS/ggml-large-v3-turbo.bin}; VAD=$MODELS/ggml-silero-v5.1.2.bin
APP=dev.ira.meeting
capwin(){ niri msg -j windows 2>/dev/null | jq -r --arg a "$APP" '.[] | select(.app_id==$a) | .id' | head -1; }
running(){ [ -f "$R/mic.pid" ] && kill -0 "$(cat "$R/mic.pid")" 2>/dev/null; }
prune(){ mkdir -p "$DIR"; local n; n=$(find "$DIR" -maxdepth 1 -name '*.md' -mtime +"$KEEP" | wc -l)
  [ "$n" -gt 0 ] && { find "$DIR" -maxdepth 1 \( -name '*.md' -o -name '*.srt' \) -mtime +"$KEEP" -delete; echo "meeting: deleted $n transcript(s) older than $KEEP days"; }; }

transcribe(){   # both tracks -> one merged transcript; audio deleted only after the transcript is written
  local base; base=$(cat "$R/base"); local ok=1
  for t in ira others; do
    [ -s "$R/$t.wav" ] || continue
    whisper-cli -m "$M" -l "${MEETING_LANG:-en}" -t 8 -np --vad -vm "$VAD" --prompt "$(voice-fix --prompt)" -oj -of "$R/$t" -f "$R/$t.wav" >/dev/null 2>"$R/$t.log" || ok=0
  done
  [ $ok = 1 ] || { echo "meeting: transcription FAILED (see $R/*.log); the audio is kept in $R until 'meeting retry' succeeds"; return 1; }
  python3 -I - "$R" "$DIR/$base" <<'PY' || return 1
import json, os, sys, datetime
r, out = sys.argv[1], sys.argv[2]
meta = dict(l.rstrip("\n").split("=", 1) for l in open(os.path.join(r, "meta")) if "=" in l)
segs = []
for track, who in (("ira", "Ira"), ("others", "Others")):
    p = os.path.join(r, track + ".json")
    if not os.path.exists(p): continue
    for s in json.load(open(p)).get("transcription", []):
        t = s["text"].strip()
        if t and t not in ("[BLANK_AUDIO]", "(silence)"):
            segs.append((s["offsets"]["from"], s["offsets"]["to"], who, t))
segs.sort()
start = datetime.datetime.fromisoformat(meta["start"])
def hms(ms): return (start + datetime.timedelta(milliseconds=ms)).strftime("%H:%M:%S")
def srt(ms): h, rem = divmod(ms, 3600000); m, rem = divmod(rem, 60000); s, ms = divmod(rem, 1000); return f"{h:02}:{m:02}:{s:02},{ms:03}"
with open(out + ".md", "w") as f:
    f.write(f"# {meta['name']}: {start:%Y-%m-%d %H:%M}\n\n")
    f.write(f"- Duration: {meta['duration']}\n- Notice: {meta['notice']}\n")
    f.write(f"- Transcribed locally on {os.uname().nodename} (whisper large-v3-turbo); the audio was deleted after transcription.\n")
    f.write("- Speakers: 'Ira' is the local mic; 'Others' is everyone on the call side.\n\n")
    for a, b, who, t in segs: f.write(f"[{hms(a)}] **{who}:** {t}\n\n")
with open(out + ".srt", "w") as f:
    for i, (a, b, who, t) in enumerate(segs, 1): f.write(f"{i}\n{srt(a)} --> {srt(b)}\n{who}: {t}\n\n")
print(f"{out}.md ({len(segs)} lines)")
PY
  for x in md srt; do voice-fix < "$DIR/$base.$x" > "$DIR/$base.$x.fixed" && mv "$DIR/$base.$x.fixed" "$DIR/$base.$x"; done
  rm -f "$R"/*.wav "$R"/*.json "$R"/*.log "$R/base" "$R/meta"
  echo "meeting: audio deleted"
}

case "${1:-}" in
  start)
    running && { echo "meeting: already recording ($(cat "$R/base")); 'meeting stop' first"; exit 1; }
    ls "$R"/*.wav >/dev/null 2>&1 && { echo "meeting: untranscribed audio from the last meeting is still in $R: 'meeting retry' first"; exit 1; }
    prune
    NAME=${2:-meeting}; NOTICE=""
    [ -f "$POL" ] && NOTICE=$(awk -F'|' -v n="$NAME" '$1==n {print $2; exit}' "$POL")
    if [ -n "$NOTICE" ]; then echo "meeting: standing notice for '$NAME': $NOTICE"
    else
      read -r -p "Has everyone in '$NAME' been told it is being transcribed? Type yes: " A
      [ "$A" = yes ] || { echo "meeting: not recording"; exit 1; }
      read -r -p "How were they told (e.g. 'renamed to Ira (Recording) + said so at the start'): " HOW
      NOTICE="asked at start: yes; ${HOW:-not stated}"
    fi
    echo "Reminder: rename yourself in the call to 'Ira (Recording)', and say so out loud for anyone on audio only."
    SINK=${MEETING_SINK:-$(pactl get-default-sink)}
    B="$(date +%Y-%m-%d-%H%M)-$(printf '%s' "$NAME" | tr -c 'A-Za-z0-9_-' '-')"; echo "$B" > "$R/base"
    printf 'name=%s\nstart=%s\nnotice=%s\nsink=%s\n' "$NAME" "$(date -Iseconds)" "$NOTICE" "$SINK" > "$R/meta"
    pw-record ${MEETING_SOURCE:+--target "$MEETING_SOURCE"} --rate 16000 --channels 1 --format s16 "$R/ira.wav" & echo $! > "$R/mic.pid"
    pw-record -P '{ stream.capture.sink = true }' --target "$SINK" --rate 16000 --channels 1 --format s16 "$R/others.wav" & echo $! > "$R/call.pid"
    sleep 0.5; running || { echo "meeting: the mic recorder did not start"; exit 1; }
    foot --app-id="$APP" --title=meeting --window-size-chars=60x4 -o colors-dark.background=000000 -o colors-dark.foreground=ffffff \
      sh -c "printf '\033[?25l\033[1;31m● TRANSCRIBING\033[0m  %s since %s\n\nmeeting stop  ends it and deletes the audio' '$NAME' '$(date +%H:%M)'; sleep infinity" >/dev/null 2>&1 &
    echo "meeting: recording '$NAME' (mic + $SINK). 'meeting stop' when done." ;;
  stop)
    running || { echo "meeting: not recording"; exit 1; }
    for p in mic call; do kill -INT "$(cat "$R/$p.pid")" 2>/dev/null; rm -f "$R/$p.pid"; done; sleep 0.5
    W=$(capwin); [ -n "$W" ] && niri msg action close-window --id "$W"
    S=$(sed -n 's/^start=//p' "$R/meta"); D=$(( $(date +%s) - $(date -d "$S" +%s) ))
    printf 'duration=%dh%02dm%02ds\n' $((D/3600)) $((D%3600/60)) $((D%60)) >> "$R/meta"
    echo "meeting: transcribing $(printf '%dm%02ds' $((D/60)) $((D%60))) of audio on the GPU..."
    transcribe ;;
  retry) ls "$R"/*.wav >/dev/null 2>&1 || { echo "meeting: nothing to retry"; exit 1; }; transcribe ;;
  find)  shift; [ $# -gt 0 ] || { echo "usage: meeting find WORD"; exit 2; }; grep -i -n -- "$*" "$DIR"/*.md 2>/dev/null || echo "no match" ;;
  list)  prune; ls -1t "$DIR"/*.md 2>/dev/null || echo "no transcripts in $DIR" ;;
  *) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
