# transcribe: audio/video files to text on the GPU, locally. Writes <file>.txt and <file>.srt next to each input.
#   transcribe [-l <lang>] FILE...     (default: English; -l auto to detect)
set -u
M=${WHISPER_MODEL:-$HOME/.local/share/whisper-models/ggml-large-v3-turbo.bin}; L=en
[ "${1:-}" = -l ] && { L=$2; shift 2; }
[ $# -gt 0 ] || { echo "usage: transcribe [-l lang] FILE..."; exit 2; }
for f in "$@"; do
  echo "== $f"
  if whisper-cli -m "$M" -l "$L" -t 8 -np --prompt "$(voice-fix --prompt)" -otxt -osrt -of "${f%.*}" -f "$f" >/dev/null 2>"${f%.*}.whisper.log"; then
    for x in txt srt; do voice-fix < "${f%.*}.$x" > "${f%.*}.$x.fixed" && mv "${f%.*}.$x.fixed" "${f%.*}.$x"; done
    echo "   ${f%.*}.txt, ${f%.*}.srt"; rm -f "${f%.*}.whisper.log"
  else echo "   FAILED: see ${f%.*}.whisper.log"; fi
done
