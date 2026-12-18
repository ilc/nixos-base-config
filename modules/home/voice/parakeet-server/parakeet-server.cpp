// parakeet-server: keep NVIDIA Parakeet (whisper.cpp's libparakeet, ggml/Vulkan) loaded and transcribe WAVs over HTTP.
//   parakeet-server -m MODEL [-p PORT] [-t THREADS] [--cpu]
//   POST /inference   body = 16 kHz mono 16-bit PCM WAV (as pw-record writes)  -> 200 text/plain transcript
//   GET  /            -> 200 "ok" (health)
// Listens on 127.0.0.1 only; one request at a time; bodies capped at 64 MiB (~35 min of audio).
// Same calls as whisper.cpp's examples/parakeet-cli: parakeet_init_from_file_with_params, parakeet_full (greedy),
// parakeet_full_get_segment_text.
#include "parakeet.h"

#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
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
    send(fd, h.data(), h.size(), 0); send(fd, body.data(), body.size(), 0);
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
    std::string model; int port = 8179, threads = 4; bool gpu = true;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        if (a == "-m" && i + 1 < argc) model = argv[++i];
        else if (a == "-p" && i + 1 < argc) port = atoi(argv[++i]);
        else if (a == "-t" && i + 1 < argc) threads = atoi(argv[++i]);
        else if (a == "--cpu") gpu = false;
        else { fprintf(stderr, "usage: %s -m MODEL [-p PORT] [-t THREADS] [--cpu]\n", argv[0]); return 2; }
    }
    if (model.empty()) { fprintf(stderr, "parakeet-server: -m MODEL is required\n"); return 2; }

    struct parakeet_context_params cp = parakeet_context_default_params();
    cp.use_gpu = gpu; cp.gpu_device = 0;
    struct parakeet_context * ctx = parakeet_init_from_file_with_params(model.c_str(), cp);
    if (!ctx) { fprintf(stderr, "parakeet-server: failed to load %s\n", model.c_str()); return 1; }

    int s = socket(AF_INET, SOCK_STREAM, 0); int one = 1; setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    sockaddr_in a{}; a.sin_family = AF_INET; a.sin_port = htons((uint16_t) port); a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(s, (sockaddr *) &a, sizeof a) != 0 || listen(s, 8) != 0) { perror("parakeet-server: bind/listen"); return 1; }
    fprintf(stderr, "parakeet-server: model loaded (%s), listening on 127.0.0.1:%d\n", gpu ? "GPU" : "CPU", port);

    for (;;) {
        int c = accept(s, nullptr, nullptr); if (c < 0) continue;
        std::string head; char ch;
        while (head.size() < 16384 && recv(c, &ch, 1, 0) == 1) { head += ch; if (head.size() >= 4 && head.compare(head.size() - 4, 4, "\r\n\r\n") == 0) break; }
        if (head.rfind("GET / ", 0) == 0) { reply(c, 200, "ok"); close(c); continue; }
        if (head.rfind("POST /inference ", 0) != 0) { reply(c, 404, "POST /inference with a WAV body, or GET /"); close(c); continue; }
        size_t len = 0; { std::string lower = head; for (auto & x : lower) x = (char) tolower((unsigned char) x);
            size_t k = lower.find("content-length:"); if (k != std::string::npos) len = strtoull(lower.c_str() + k + 15, nullptr, 10); }
        if (len == 0) { reply(c, 400, "need Content-Length"); close(c); continue; }
        if (len > MAX_BODY) { reply(c, 413, "body too large"); close(c); continue; }
        std::string body(len, '\0');
        if (!read_n(c, &body[0], len)) { close(c); continue; }
        std::vector<float> pcm; std::string err;
        if (!wav_to_f32(body, pcm, err)) { reply(c, 400, err); close(c); continue; }
        struct parakeet_full_params fp = parakeet_full_default_params(PARAKEET_SAMPLING_GREEDY);
        fp.n_threads = threads;
        if (parakeet_full(ctx, fp, pcm.data(), (int) pcm.size()) != 0) { reply(c, 500, "transcription failed"); close(c); continue; }
        std::string text; int n = parakeet_full_n_segments(ctx);
        for (int i = 0; i < n; i++) text += parakeet_full_get_segment_text(ctx, i);
        reply(c, 200, text); close(c);
    }
}
