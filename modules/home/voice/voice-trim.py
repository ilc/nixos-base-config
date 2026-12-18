# voice-trim IN.wav OUT.wav: cut quiet audio at the start and end of a 16 kHz mono s16 WAV (also a live, still-growing
# pw-record file), so the model never sees the idle stretch where headset noise suppression leaves faint artifacts and
# every model guesses words ("yeah", "okay"). 30 ms frames; speech = frame RMS above max(FLOOR=60, 12% of the loudest
# frame's RMS); keeps 250 ms of margin each side. Exit 1 (and no OUT) when nothing is loud enough: silence.
import sys, struct, array, math
FLOOR = 60.0; FRAME = 480; PAD = 8; END_PAD = 17   # 480 samples = 30 ms; 8 frames = 240 ms; 17 = 510 ms
d = open(sys.argv[1], 'rb').read()
i = d.find(b'data')
if i < 0: sys.exit(2)
pcm = d[i + 8:]; pcm = pcm[:len(pcm) // 2 * 2]
a = array.array('h'); a.frombytes(pcm)
n = len(a) // FRAME
if n == 0: sys.exit(1)
rms = [math.sqrt(sum(x * x for x in a[k * FRAME:(k + 1) * FRAME]) / FRAME) for k in range(n)]
thr = max(FLOOR, 0.12 * max(rms))
loud = [k for k, r in enumerate(rms) if r >= thr]
stats = 'frames=%d max_rms=%.0f thr=%.0f loud=%d' % (n, max(rms), thr, len(loud))
if not loud: sys.stderr.write(stats + ' -> silence\n'); sys.exit(1)
# the end: sentences trail off, so find the last frame above a much lower bar (5% of the peak, never below FLOOR)
# and keep a longer margin after it, so a soft final word is never clipped
end_thr = max(FLOOR, 0.05 * max(rms))
last = max(k for k, r in enumerate(rms) if r >= end_thr)
s = max(0, loud[0] - PAD) * FRAME; e = min(len(a), (max(last, loud[-1]) + 1 + END_PAD) * FRAME)
sys.stderr.write(stats + ' kept=%.2fs of %.2fs\n' % ((e - s) / 16000, len(a) / 16000))
out = a[s:e].tobytes()
h = b'RIFF' + struct.pack('<I', 36 + len(out)) + b'WAVEfmt ' + struct.pack('<IHHIIHH', 16, 1, 1, 16000, 32000, 2, 16) + b'data' + struct.pack('<I', len(out))
open(sys.argv[2], 'wb').write(h + out)
