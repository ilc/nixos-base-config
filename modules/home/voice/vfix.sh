# vfix "heard" "meant"   add a dictation fix (whole words/phrases, case-insensitive) and show it working.
# vfix                   list the current fixes.   vfix -v WORD   add WORD to the vocabulary instead.
set -u
C=${XDG_CONFIG_HOME:-$HOME/.config}/voice
if [ $# -eq 0 ]; then grep -v '^#' "$C/replace.tsv" | column -t -s $'\t'; exit 0; fi
if [ "$1" = -v ] && [ $# -eq 2 ]; then grep -qxF -- "$2" "$C/vocab.txt" || echo "$2" >> "$C/vocab.txt"; echo "vocabulary: $2"; exit 0; fi
[ $# -eq 2 ] || { echo 'usage: vfix "heard" "meant" | vfix -v WORD | vfix'; exit 2; }
grep -qxF -- "$1	$2" "$C/replace.tsv" || printf '%s\t%s\n' "$1" "$2" >> "$C/replace.tsv"
echo "added: $1 -> $2"
printf 'test: '; printf 'and then %s again.' "$1" | voice-fix; echo
vsync >/dev/null 2>&1 || echo "(saved here; not synced: run vsync)"
