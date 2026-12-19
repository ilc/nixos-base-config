// transcribe-server: keep one transcribe.cpp model (Cohere Transcribe 2, Parakeet, Granite, ...) loaded on the GPU and
// transcribe WAVs over HTTP. Same protocol as parakeet-server, so dictate and its captions just change the port.
//   transcribe-server -m MODEL [-p PORT] [-l LANG] [--style clean|verbatim] [-t THREADS] [--cpu]
//   POST /inference   body = 16 kHz mono 16-bit PCM WAV (as pw-record writes, even mid-recording) -> 200 text/plain
//   GET  /            -> 200 "ok" (health)
// Listens on 127.0.0.1 only; one request at a time; bodies capped at 64 MiB (~35 min); 10 s socket timeouts so a
// stuck client cannot wedge it. Calls: transcribe_model_load_file, transcribe_session_init, transcribe_run,
// transcribe_full_text (the stable C ABI in <transcribe.h>, as examples/cli/asr.cpp uses it).
#include "transcribe.h"

#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

static const size_t MAX_BODY = 64u << 20;

static bool read_n(int fd, char * buf, size_t n) {
    while (n > 0) { ssize_t r = recv(fd, buf, n, 0); if (r <= 0) return false; buf += r; n -= (size_t) r; }
    return true;
}

static void reply(int fd, int code, const std::string & body) {
    const char * status = code == 200 ? "OK" : code == 400 ? "Bad Request" : code == 404 ? "Not Found" : code == 413 ? "Payload Too Large" : "Internal Server Error";
    std::string h = "HTTP/1.1 " + std::to_string(code) + " " + status + "\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: " +
                    std::to_string(body.size()) + "\r\nConnection: close\r\n\r\n";
    send(fd, h.data(), h.size(), MSG_NOSIGNAL); send(fd, body.data(), body.size(), MSG_NOSIGNAL);
}

// The samples of a PCM16 mono WAV: walk the RIFF chunks to "data". pw-record leaves the data size at 0 or -1 while
// recording, so take everything to the end when the size is missing or too large.
static bool wav_to_f32(const std::string & w, std::vector<float> & out, std::string & err) {
    if (w.size() < 12 || w.compare(0, 4, "RIFF") != 0 || w.compare(8, 4, "WAVE") != 0) { err = "not a RIFF/WAVE file"; return false; }
    size_t p = 12; uint16_t fmt = 0, ch = 0, bits = 0; uint32_t rate = 0;
    while (p + 8 <= w.size()) {
        uint32_t sz; memcpy(&sz, w.data() + p + 4, 4); std::string id = w.substr(p, 4); p += 8;
        if (id == "fmt " && p + 16 <= w.size()) {
            memcpy(&fmt, w.data() + p, 2); memcpy(&ch, w.data() + p + 2, 2); memcpy(&rate, w.data() + p + 4, 4); memcpy(&bits, w.data() + p + 14, 2);
        } else if (id == "data") {
            if (fmt != 1 || bits != 16 || ch != 1 || rate != 16000) { err = "need 16 kHz mono 16-bit PCM"; return false; }
            size_t n = (sz == 0 || sz == 0xffffffffu || p + sz > w.size()) ? w.size() - p : sz;
            out.resize(n / 2);
            for (size_t i = 0; i < out.size(); i++) { int16_t s; memcpy(&s, w.data() + p + 2 * i, 2); out[i] = s / 32768.0f; }
            return true;
        }
        p += sz + (sz & 1);
    }
    err = "no data chunk"; return false;
}

int main(int argc, char ** argv) {
    std::string model, lang = "en", style = "clean"; int port = 8180, threads = 4; bool gpu = true;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        if (a == "-m" && i + 1 < argc) model = argv[++i];
        else if (a == "-p" && i + 1 < argc) port = atoi(argv[++i]);
        else if (a == "-l" && i + 1 < argc) lang = argv[++i];
        else if (a == "--style" && i + 1 < argc) style = argv[++i];
        else if (a == "-t" && i + 1 < argc) threads = atoi(argv[++i]);
        else if (a == "--cpu") gpu = false;
        else { fprintf(stderr, "usage: %s -m MODEL [-p PORT] [-l LANG] [--style clean|verbatim] [-t THREADS] [--cpu]\n", argv[0]); return 2; }
    }
    if (model.empty()) { fprintf(stderr, "transcribe-server: -m MODEL is required\n"); return 2; }

    struct transcribe_model_load_params mp; transcribe_model_load_params_init(&mp);
    mp.backend = gpu ? TRANSCRIBE_BACKEND_VULKAN : TRANSCRIBE_BACKEND_CPU;   // never fall back silently to the CPU
    struct transcribe_model * m = nullptr;
    transcribe_status st = transcribe_model_load_file(model.c_str(), &mp, &m);
    if (st != TRANSCRIBE_OK) { fprintf(stderr, "transcribe-server: load %s: %s\n", model.c_str(), transcribe_status_string(st)); return 1; }
    if ((transcribe_model_roles(m) & TRANSCRIBE_ROLE_ASR) == 0) { fprintf(stderr, "transcribe-server: not a speech recognition model\n"); return 1; }
    struct transcribe_session_params cp; transcribe_session_params_init(&cp);
    cp.n_threads = threads;
    struct transcribe_session * ctx = nullptr;
    st = transcribe_session_init(m, &cp, &ctx);
    if (st != TRANSCRIBE_OK) { fprintf(stderr, "transcribe-server: session: %s\n", transcribe_status_string(st)); return 1; }

    int s = socket(AF_INET, SOCK_STREAM, 0); int one = 1; setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    sockaddr_in a{}; a.sin_family = AF_INET; a.sin_port = htons((uint16_t) port); a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(s, (sockaddr *) &a, sizeof a) != 0 || listen(s, 8) != 0) { perror("transcribe-server: bind/listen"); return 1; }
    fprintf(stderr, "transcribe-server: %s loaded (%s, %s, style %s), listening on 127.0.0.1:%d\n", model.c_str(), gpu ? "Vulkan" : "CPU", lang.c_str(), style.c_str(), port);

    for (;;) {
        int c = accept(s, nullptr, nullptr); if (c < 0) continue;
        timeval tv{10, 0}; setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv); setsockopt(c, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
        std::string head; char ch;
        while (head.size() < 16384 && recv(c, &ch, 1, 0) == 1) { head += ch; if (head.size() >= 4 && head.compare(head.size() - 4, 4, "\r\n\r\n") == 0) break; }
        if (head.rfind("GET / ", 0) == 0) { reply(c, 200, "ok"); close(c); continue; }
        const bool conf = head.rfind("POST /inference?conf=1 ", 0) == 0;   // also return per-token confidence
        if (!conf && head.rfind("POST /inference ", 0) != 0) { reply(c, 404, "POST /inference with a WAV body, or GET /"); close(c); continue; }
        size_t len = 0; { std::string lower = head; for (auto & x : lower) x = (char) tolower((unsigned char) x);
            size_t k = lower.find("content-length:"); if (k != std::string::npos) len = strtoull(lower.c_str() + k + 15, nullptr, 10); }
        if (len == 0) { reply(c, 400, "need Content-Length"); close(c); continue; }
        if (len > MAX_BODY) { reply(c, 413, "body too large"); close(c); continue; }
        std::string body(len, '\0');
        if (!read_n(c, &body[0], len)) { close(c); continue; }
        std::vector<float> pcm; std::string err;
        if (!wav_to_f32(body, pcm, err)) { reply(c, 400, err); close(c); continue; }
        if (pcm.size() < 1600) { reply(c, 200, ""); close(c); continue; }   // under 0.1 s: nothing to say yet
        struct transcribe_run_params rp; transcribe_run_params_init(&rp);
        rp.language = lang.c_str();
        if (transcribe_model_supports(m, TRANSCRIBE_FEATURE_TRANSCRIPT_STYLE))
            rp.transcript_style = style == "verbatim" ? TRANSCRIBE_TRANSCRIPT_STYLE_VERBATIM : TRANSCRIBE_TRANSCRIPT_STYLE_CLEAN;
        st = transcribe_run(ctx, pcm.data(), (int) pcm.size(), &rp);
        if (st != TRANSCRIBE_OK) { reply(c, 500, std::string("transcription failed: ") + transcribe_status_string(st)); close(c); continue; }
        const char * t = transcribe_full_text(ctx);
        std::string out = t ? t : "";
        if (conf) {   // text, then a line with a record separator, then one "token<TAB>p" line per token (p: confidence hint)
            out += "\n\x1e\n";
            int n = transcribe_n_tokens(ctx);
            for (int i = 0; i < n; i++) {
                struct transcribe_token tk; transcribe_token_init(&tk);
                if (transcribe_get_token(ctx, i, &tk) == TRANSCRIBE_OK && tk.text) {
                    char pb[32]; snprintf(pb, sizeof pb, "\t%.3f\n", tk.p); out += tk.text; out += pb; }
            }
        }
        reply(c, 200, out); close(c);
    }
}
