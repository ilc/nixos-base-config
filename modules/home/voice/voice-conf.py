# voice-conf: read a cohere-server ?conf=1 reply on stdin (text, a \x1e line, then "token<TAB>p" lines).
#   --show            print the last dictations with low-confidence words marked (from /run)
#   --text            print only the text (what dictate types)
#   --apply FIXED     print FIXED (the text after voice-fix) with its still-unchanged low-confidence words marked
#   --annotate FILE   append the text with low-confidence words marked word[0.52] to FILE (keeps the last 10 lines)
# Word confidence = the lowest token p inside the word. Marked below VOICE_CONF_MARK (default 0.8).
import sys, re, os, time
if sys.argv[1:2] == ["--show"]:   # the last dictations with low-confidence words marked (the log lives in /run)
    f = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/run/user/%d" % os.getuid()), "dictate", "conf.log")
    print(open(f).read().rstrip() if os.path.exists(f) else "no dictations with confidence yet"); sys.exit(0)
raw = sys.stdin.read()
text, _, rest = raw.partition("\n\x1e\n")
if sys.argv[1:2] == ["--text"]:
    sys.stdout.write(text); sys.exit(0)
toks = [l.rsplit("\t", 1) for l in rest.splitlines() if "\t" in l]
cp, pos = {}, 0
for t, p in toks:
    j = text.find(t, pos) if t else -1
    if j < 0: continue
    for k in range(j, j + len(t)): cp[k] = min(cp.get(k, 1.0), float(p))
    pos = j + len(t)
mark = float(os.environ.get("VOICE_CONF_MARK", "0.8"))
out = []
for m in re.finditer(r"\S+", text):
    ps = [cp[k] for k in range(m.start(), m.end()) if k in cp]
    w = m.group(); p = min(ps) if ps else 1.0
    out.append(f"{w}[{p:.2f}]" if p < mark else w)
line = time.strftime("%H:%M:%S ") + " ".join(out)
if sys.argv[1:2] == ["--apply"]:
    # argv[2] = the text after voice-fix: mark its words that are still the same low-confidence words the model wrote
    # (a word the dictionary changed is left unmarked: the dictionary already decided it)
    import difflib
    fixed = sys.argv[2]
    orig_w = [m.group() for m in re.finditer(r"\S+", text)]
    orig_p = [w.endswith("]") and float(w[w.rindex("[")+1:-1]) or 1.0 for w in out]
    fw = fixed.split(" ")
    res = list(fw)
    for op, i1, i2, j1, j2 in difflib.SequenceMatcher(None, orig_w, fw, autojunk=False).get_opcodes():
        if op == "equal":
            for k in range(i2 - i1):
                if orig_p[i1 + k] < mark:
                    res[j1 + k] = (f"\033[1;33m{fw[j1 + k]}\033[0;33m[{orig_p[i1 + k]:.2f}]\033[0m"   # yellow (Ira: red-weak)
                                   if os.environ.get("VOICE_CONF_COLOR") else f"{fw[j1 + k]}[{orig_p[i1 + k]:.2f}]")
    sys.stdout.write(" ".join(res)); sys.exit(0)
if sys.argv[1:2] == ["--annotate"]:
    f = sys.argv[2]
    old = open(f).read().splitlines()[-9:] if os.path.exists(f) else []
    open(f, "w").write("\n".join(old + [line]) + "\n")
else:
    print(line)
