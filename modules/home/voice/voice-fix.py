# voice-fix: apply ~/.config/voice/replace.tsv to text on stdin (whole words/phrases, case-insensitive); or, with
# --prompt, print the initial prompt built from ~/.config/voice/vocab.txt.
import os, re, sys
cfg = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"), "voice")
def lines(name):
    try: return [l.rstrip("\n") for l in open(os.path.join(cfg, name)) if l.strip() and not l.lstrip().startswith("#")]
    except FileNotFoundError: return []
if sys.argv[1:] == ["--prompt"]:
    # vocab.txt is shared (synced); vocab-work.txt is work-only and stays on the machine it was written on
    words = [w.strip() for w in lines("vocab.txt") + lines("vocab-work.txt")]
    print(("Glossary: " + ", ".join(words) + ".") if words else "")
    sys.exit(0)
text = sys.stdin.buffer.read().decode("utf-8", "replace")
ORIG = text
try:

    # --- spoken numbers -> digits, only in two safe shapes (everything else stays as words) ---
    UNITS = "zero one two three four five six seven eight nine".split()
    TEENS = "ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split()
    TENS = "_ _ twenty thirty forty fifty sixty seventy eighty ninety".split()
    DIGIT = r"(?:zero|one|two|three|four|five|six|seven|eight|nine)"
    NUM99 = r"(?:(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:[- ](?:one|two|three|four|five|six|seven|eight|nine))?|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|" + DIGIT + r")"
    def n99(w):
        w = w.lower().replace("-", " ").split()
        if len(w) == 2: return TENS.index(w[0]) * 10 + UNITS.index(w[1])
        w = w[0]
        if w in UNITS: return UNITS.index(w)
        if w in TEENS: return 10 + TEENS.index(w)
        return TENS.index(w) * 10
    # 0. cloud instance types (before the generic number rules, which would turn "M five" into M5).
    #    Components may come out as digits or words: "m five two XL", "M5 2XL", "D four s v five", "n2 standard 8".
    # 3-digit counts inside instance names: "one twenty-eight", "one hundred twenty-eight", "four sixteen" -> 128/416
    NUM999 = DIGIT + r"\s+(?:hundred\s+(?:and\s+)?)?(?:" + NUM99 + r")"
    NUMTOK = r"(?:\d+|" + NUM999 + r"|" + NUM99 + r")"
    def num(t):
        t = t.strip()
        if t.isdigit(): return int(t)
        w = re.match(r"(" + DIGIT + r")\s+(?:hundred\s+(?:and\s+)?)?(" + NUM99 + r")$", t, flags=re.IGNORECASE)
        if w and n99(w.group(2)) >= 10: return UNITS.index(w.group(1).lower()) * 100 + n99(w.group(2))
        return n99(t)
    # AWS: <family letter(s)><gen digit><suffix letters> [N] XL|large|medium|metal  ->  m5.2xlarge
    # Suffix letters AWS actually uses after the generation digit, and mishearings of them seen in practice.
    # Only suffixes seen in real AWS family names (c5d, m5ad, c6gd, c6gn, m6id, c6in, m6idn, m5dn, x2iedn, x2iezn,
    # m5zn, x1e, r7iz, r5b). Conservative on purpose; "-flex" families (m7i-flex) are not handled yet.
    AWS_SUFFIX_OK = {"", "a", "d", "e", "g", "i", "n", "ad", "dn", "gd", "gn", "id", "in", "idn", "iedn", "iezn",
                     "zn", "en", "a", "iz", "b"}
    AWS_SUFFIX_HEARD = {"iad": "in", "inn": "in", "ian": "in"}
    def aws(m):
        suf = (m.group(3) or "").replace(" ", "").lower()
        suf = AWS_SUFFIX_HEARD.get(suf, suf)
        if suf not in AWS_SUFFIX_OK:
            return m.group(0)      # not a real AWS family: leave it as heard rather than invent a name
        fam = (m.group(1) + str(num(m.group(2))) + suf).lower()
        size = m.group(5).lower().replace(" ", "")
        size = {"xl": "xlarge", "xlarge": "xlarge", "extralarge": "xlarge"}.get(size, size)
        return fam + "." + ((str(num(m.group(4))) if m.group(4) else "") + size)
    text = re.sub(r"\b([b-hj-zB-HJ-Z]{1,2})\s*(" + NUMTOK + r")\s*((?:[a-zA-Z]\s?){0,3}?)\s*(?:(" + NUMTOK + r")\s*)?(XL|x\s?large|extra\s?large|large|medium|metal)\b",
                  aws, text, flags=re.IGNORECASE)
    # Azure: <family><vCPUs><suffix letters> v<generation>  ->  Standard_D4s_v5 ("Standard" is never said)
    def azure(m):
        return "Standard_" + m.group(1).upper() + str(num(m.group(2))) + (m.group(3) or "").replace(" ", "").lower() + "_v" + str(num(m.group(4)))
    text = re.sub(r"\b(?:standard\s+)?([A-Z]{1,2})\s*(" + NUMTOK + r")\s*((?:[a-zA-Z]\s?){0,4}?)\s*\b[vV]\s*(" + NUMTOK + r")\b",
                  azure, text)
    text = re.sub(r"\b([Aa])n (Standard_)", r"\1 \2", text)   # "an Standard_..." -> "a Standard_..."
    # GCP: <family letter><gen digit>[suffix] <type word> <size>  ->  n2-standard-8
    def gcp(m):
        return (m.group(1) + str(num(m.group(2))) + (m.group(3) or "")).lower() + "-" + m.group(4).lower() + "-" + str(num(m.group(5)))
    text = re.sub(r"\b([a-zA-Z])\s*(" + NUMTOK + r")([a-zA-Z]?)\s+(standard|highmem|highcpu|highgpu|megamem|ultramem|medium|small|micro)\s+(" + NUMTOK + r")\b",
                  gcp, text, flags=re.IGNORECASE)
    # 1. identifiers: S zero -> S0, S one A -> S1A, G six -> G6 (a lone capital letter, not I/A, then spoken digits)
    def ident(m):
        return m.group(1) + "".join(str(UNITS.index(d.lower())) for d in m.group(2).split()) + (m.group(3) or "")
    text = re.sub(r"\b([B-HJ-Z])\s+(" + DIGIT + r"(?:\s+" + DIGIT + r")*)(?:\s+([A-Z])\b)?(?![\w-])", ident, text)
    # 2. numbers after a cue word: job thirty-nine eighty-two -> job 3982; pound/hash fifty-one sixty-seven -> #5167
    def cued(m):
        groups = re.findall(NUM99, m.group(2), flags=re.IGNORECASE)
        digits = "".join(("%02d" % n99(g)) if i else str(n99(g)) for i, g in enumerate(groups))
        cue = m.group(1)
        return ("#" + digits) if cue.lower() in ("pound", "hash") else (cue + " " + digits)
    # 3. versions said with point/dot: twenty-six point twelve -> 26.12 (a spoken number on BOTH sides)
    text = re.sub(r"\b(" + NUM99 + r")\s+(?:point|dot)\s+(" + NUM99 + r")\b",
                  lambda m: "%d.%d" % (n99(m.group(1)), n99(m.group(2))), text, flags=re.IGNORECASE)
    # 2a. "oh" for zero inside a four-digit number: "twenty one oh five" -> 2105, "nineteen oh five" -> 1905,
    #     also when the first pair already came out as digits ("21 oh five"). Bare or after a cue word.
    PAIR10 = r"(?:(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:[- ](?:one|two|three|four|five|six|seven|eight|nine))?|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|[1-9]\d)"
    text = re.sub(r"\b(" + PAIR10 + r")\s+(?:oh|zero)\s+(" + DIGIT + r"|\d)\b",
                  lambda m: "%s0%s" % (m.group(1) if m.group(1).isdigit() else n99(m.group(1)),
                                       m.group(2) if m.group(2).isdigit() else UNITS.index(m.group(2).lower())),
                  text, flags=re.IGNORECASE)
    CUES = r"(job|jobs|issue|issues|ticket|mark|PR|number|pound|hash|release)"
    NUMS = r"(" + NUM99 + r"(?:\s+" + NUM99 + r")*)"
    text = re.sub(r"\b" + CUES + r"\s+" + NUMS + r"\b", cued, text, flags=re.IGNORECASE)
    # 4. bare four-digit numbers said as two pairs, both 10-99: "fifty one twenty-five" -> 5125, "thirty-nine eighty-two"
    #    -> 3982. A single pair ("fifty one") or a digit pair ("five one") stays as words.
    PAIR = r"(?:(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:[- ](?:one|two|three|four|five|six|seven|eight|nine))?|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen)"
    text = re.sub(r"\b(" + PAIR + r")\s+(" + PAIR + r")\b", lambda m: "%d%02d" % (n99(m.group(1)), n99(m.group(2))), text, flags=re.IGNORECASE)
    # ranges keep the cue: "jobs 188 through one ninety" -> "jobs 188 through 190"
    def spoken_digits(words):
        groups = re.findall(NUM99, words, flags=re.IGNORECASE)
        return "".join(("%02d" % n99(g)) if i else str(n99(g)) for i, g in enumerate(groups))
    RANGE = re.compile(r"(\b" + CUES + r"\s+#?\d+(?:\s*,\s*#?\d+)*\s+(?:through|to|and|or)\s+)" + NUMS + r"\b", re.IGNORECASE)
    for _ in range(3):
        text = RANGE.sub(lambda m: m.group(1) + spoken_digits(m.group(3)), text)
    # decades: "nineteen eighties" -> 1980s, "twenty twenties" -> 2020s
    DECADES = {"twenties": 2, "thirties": 3, "forties": 4, "fifties": 5, "sixties": 6, "seventies": 7, "eighties": 8, "nineties": 9}
    text = re.sub(r"\b(" + PAIR + r")\s+(twenties|thirties|forties|fifties|sixties|seventies|eighties|nineties)\b",
                  lambda m: "%d%d0s" % (n99(m.group(1)), DECADES[m.group(2).lower()]), text, flags=re.IGNORECASE)
    # 5. Ira writes numbers as digits: any spelled-out number left over becomes digits. "fifty two hundred" -> 5200,
    #    "one hundred and five" -> 105, "three thousand" -> 3000, "twenty-five" -> 25, "twelve" -> 12. The single
    #    words one..nine stay as words ("one of those", "no one", "two of us").
    # millions and up keep the scale word, as Ira writes them: "one hundred million" -> 100 million, "five billion"
    # -> 5 billion (one..nine are fine here: no idioms before million/billion/trillion)
    SCALE = r"(million|billion|trillion)"
    text = re.sub(r"\b(" + NUM99 + r")\s+hundred(?:\s+(?:and\s+)?(" + NUM99 + r"))?\s+" + SCALE + r"\b",
                  lambda m: "%d %s" % (n99(m.group(1)) * 100 + (n99(m.group(2)) if m.group(2) else 0), m.group(3)), text, flags=re.IGNORECASE)
    text = re.sub(r"\b(" + NUM99 + r")\s+" + SCALE + r"\b", lambda m: "%d %s" % (n99(m.group(1)), m.group(2)), text, flags=re.IGNORECASE)
    # "three hundred thousand" -> 300000, like "three thousand" -> 3000
    text = re.sub(r"\b(" + NUM99 + r")\s+hundred\s+thousand\b", lambda m: str(n99(m.group(1)) * 100000), text, flags=re.IGNORECASE)
    text = re.sub(r"\b(" + NUM99 + r")\s+thousand(?:\s+(?:and\s+)?(" + NUM99 + r"))?\b",
                  lambda m: str(n99(m.group(1)) * 1000 + (n99(m.group(2)) if m.group(2) else 0)), text, flags=re.IGNORECASE)
    text = re.sub(r"\b(" + NUM99 + r")\s+hundred(?:\s+(?:and\s+)?(" + NUM99 + r"))?\b",
                  lambda m: str(n99(m.group(1)) * 100 + (n99(m.group(2)) if m.group(2) else 0)), text, flags=re.IGNORECASE)
    # three digits said as digit + pair: "one fifty" -> 150, "four twenty-five" -> 425 (the pair must be 10..99)
    text = re.sub(r"\b(" + DIGIT + r")\s+(" + PAIR + r")\b", lambda m: str(UNITS.index(m.group(1).lower()) * 100 + n99(m.group(2))), text, flags=re.IGNORECASE)
    text = re.sub(r"\b(" + PAIR + r")\b", lambda m: str(n99(m.group(1))), text, flags=re.IGNORECASE)
    # replace-work.tsv: work-only fixes (employer terms), kept on this machine like vocab-work.txt, never synced
    for l in lines("replace.tsv") + lines("replace-work.tsv"):
        if "\t" not in l: continue
        parts = l.split("\t")
        heard, meant = parts[0].strip(), parts[1].strip()
        # "=heard" matches only that exact case ("=Nics" leaves a correct "NICs" alone)
        flags = re.IGNORECASE
        if heard.startswith("="): heard, flags = heard[1:], 0
        pat = re.compile(r"(?<!\w)" + re.escape(heard) + r"(?!\w)", flags)
        # keep a capital the speaker had when the fix starts with the same word ("Ask turn" -> "Ask tern", not "ask tern");
        # a fix that changes the first word ("Nyx" -> "nix") uses its own spelling
        # a fix written "^word" keeps the speaker's capital on its first word too ("Turn, owl" -> "Tern, owl");
        # identifiers (shurectl, claude-code-nix) don't use it and stay lowercase
        keepcap = meant.startswith("^")
        meant = meant.lstrip("^")
        def sub_meant(m, meant=meant, heard=heard, keepcap=keepcap):
            got = m.group(0)
            if keepcap and got[:1].isupper():
                return meant[:1].upper() + meant[1:]
            if got[:1].isupper() and meant[:1].islower() and meant.split()[0].lower() == heard.split()[0].lower() and len(heard.split()) > 1:
                return meant[:1].upper() + meant[1:]
            return meant
        cues = [c.strip() for c in parts[2].split(",") if c.strip()] if len(parts) > 2 else []
        if not cues:
            text = pat.sub(sub_meant, text)
            continue
        # A leaning fix: only inside sentences that also contain one of its context words.
        cue = re.compile(r"(?<!\w)(?:" + "|".join(re.escape(c) for c in cues) + r")(?!\w)", re.IGNORECASE)
        text = "".join(pat.sub(sub_meant, sent) if cue.search(sent) else sent
                       for sent in re.split(r"(?<=[.!?])(\s+)", text))
    sys.stdout.write(text)

except Exception as e:
    sys.stderr.write("voice-fix: %s; passing text through unchanged\n" % e)
    sys.stdout.write(ORIG)
