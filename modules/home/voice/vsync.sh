# vsync: keep the private dictionary (~/.config/voice: vocab.txt, replace.tsv, tests.tsv) the same on every machine.
# It is a git repo whose origin is a PRIVATE bare repo on slime, never GitHub: it records how you talk about work.
# Commits local changes, then pull --rebase and push. vfix runs it after each fix.
set -u
C=${XDG_CONFIG_HOME:-$HOME/.config}/voice
g(){ git -C "$C" "$@"; }
g rev-parse --git-dir >/dev/null 2>&1 || { echo "vsync: $C is not a git repo yet (one-time setup: see voice.nix)"; exit 1; }
g add -A
g diff --cached --quiet || g commit -qm "dictionary: $(hostname) $(date -Iminutes)"
if g pull -q --rebase && g push -q; then echo "vsync: in step with $(g remote get-url origin)"
else echo "vsync: FAILED (unreachable, or both machines changed the same line: fix it in $C, then vsync)"; exit 1; fi
