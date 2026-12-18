# vtest: run every case in ~/.config/voice/tests.tsv through voice-fix; print failures; exit 1 if any.
C=${XDG_CONFIG_HOME:-$HOME/.config}/voice; F=voice-fix; n=0; bad=0
while IFS=$'\t' read -r in want; do
  case "$in" in ''|'#'*) continue ;; esac; n=$((n+1))
  got=$(printf '%s' "$in" | "$F" 2>&1)
  [ "$got" = "$want" ] || { bad=$((bad+1)); printf 'FAIL: %s\n  want: %s\n  got:  %s\n' "$in" "$want" "$got"; }
done < "$C/tests.tsv"
echo "vtest: $((n-bad))/$n pass"; [ $bad = 0 ]
