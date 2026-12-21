# voice-keep: how much of your dictation dictate keeps, as a test set for speech models on your own voice.
# Local only: never synced, and never backed up (it lives in /scratch/$USER, outside the backup; the fallback under
# ~/.local/share is excluded from the backup too).
#   voice-keep on        keep every dictation in live/ (capped: newest 2000 clips and 1 GB, oldest removed first;
#                        a file live/HOLD lifts the cap: nothing in live/ is removed while it is there)
#   voice-keep off       the default: only the last 10 dictations, in ring/
#   voice-keep none      keep nothing at all, and empty ring/ now (live/ and gold/ are left alone)
#   voice-keep status    (or no argument) the mode and what is held
#   voice-keep last [N]  copy the newest N ring clips (default 1) into live/, e.g. after a mishearing worth testing
#   voice-keep mode      print the mode: keep, ring or none
#   voice-keep capture WAV ENGINE RAW TYPED [CONF]   (dictate calls this after every dictation)
# Per clip, named by time: STAMP.wav (the trimmed audio, 16 kHz mono), STAMP.tsv (a header line, then engine, raw model
# text, typed text after the dictionary, and an empty truth column for hand correction), and STAMP.conf (Cohere's
# per-token confidence) when there is one. gold/ is for hand-corrected clips; nothing here ever removes from it.
set -u
B=${VOICE_BENCH:-}
if [ -z "$B" ]; then
  if [ -d "/scratch/$USER" ]; then B=/scratch/$USER/voice-bench; else B=${XDG_DATA_HOME:-$HOME/.local/share}/voice-bench; fi
fi
RING=10; MAXN=2000; MAXKB=$((1024 * 1024))
umask 077
mode(){
  case "$(cat "$B/mode" 2>/dev/null)" in
    keep) echo keep ;; none) echo none ;; ring) echo ring ;;
    *) if [ -e "$B/live/KEEP" ]; then echo keep; else echo ring; fi ;;   # live/KEEP: kraken's earlier switch
  esac
}
setmode(){ mkdir -p "$B" && chmod 700 "$B" && printf '%s\n' "$1" > "$B/mode.new" && mv "$B/mode.new" "$B/mode"; }
dir(){ mkdir -p "$B/$1" && chmod 700 "$B" "$B/$1"; }
clips(){ ls "$1"/*.wav 2>/dev/null | sort; }   # oldest first: STAMP sorts by time
drop(){ rm -f "${1%.wav}.wav" "${1%.wav}.tsv" "${1%.wav}.conf" "${1%.wav}.txt"; }   # .txt: kraken's earlier format
held(){ [ -e "$B/live/HOLD" ]; }
capl(){ held || cap "$B/live" "$MAXN" "$MAXKB"; }
cap(){   # cap DIR COUNT [KB]: keep the newest COUNT clips, then remove oldest until DIR is under KB
  local w
  clips "$1" | head -n -"$2" | while read -r w; do drop "$w"; done
  [ "${3:-0}" -gt 0 ] || return 0
  while [ "$(du -sk "$1" | cut -f1)" -gt "$3" ]; do
    w=$(clips "$1" | head -1); [ -n "$w" ] || break; drop "$w"
  done
}
one(){ printf '%s' "$1" | tr '\t\r\n' '   '; }
show(){
  local d n kb
  echo "voice-keep: $(mode) ($( case "$(mode)" in keep) echo "every dictation kept in live/" ;;
    ring) echo "last $RING dictations only" ;; none) echo "nothing kept" ;; esac )), in $B"
  held && echo "  live/HOLD: no cap on live/, nothing there is removed"
  for d in ring live gold; do
    n=$(clips "$B/$d" | wc -l); kb=$(du -sk "$B/$d" 2>/dev/null | cut -f1)
    printf '  %-5s %5d clips  %s\n' "$d/" "$n" "$(numfmt --to=iec --from-unit=1024 "${kb:-0}")"
  done
}
case "${1:-status}" in
  on)   setmode keep; show ;;
  off)  setmode ring; show ;;
  none) setmode none; rm -f "$B"/ring/*; show ;;
  status) show ;;
  mode) mode ;;
  last)
    N=${2:-1}; case "$N" in ''|*[!0-9]*) echo "voice-keep: last N: N is a number" >&2; exit 2 ;; esac
    dir live
    clips "$B/ring" | tail -n "$N" | while read -r w; do
      cp -n "${w%.wav}".* "$B/live/" && echo "kept $(basename "${w%.wav}")"
    done
    capl ;;
  capture)
    [ $# -ge 5 ] || { echo "usage: voice-keep capture WAV ENGINE RAW TYPED [CONF]" >&2; exit 2; }
    M=$(mode); [ "$M" = none ] && exit 0
    [ -s "$2" ] || exit 0
    dir ring; S=$B/ring/$(date +%Y%m%d-%H%M%S-%3N)
    cp "$2" "$S.wav"
    printf 'engine\traw\ttyped\ttruth\n%s\t%s\t%s\t\n' "$(one "$3")" "$(one "$4")" "$(one "$5")" > "$S.tsv"
    [ -n "${6:-}" ] && [ -s "$6" ] && cp "$6" "$S.conf"
    if [ "$M" = keep ]; then dir live; cp "$S".* "$B/live/"; capl; fi
    cap "$B/ring" "$RING" ;;
  *) sed -n '1,/^set -u/p' "$0" | sed -e '/^set -u/d' -e 's/^# \{0,1\}//'; exit 2 ;;
esac
