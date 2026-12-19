# transcribe.cpp: one ggml runtime for many speech models (Cohere Transcribe 2 / Nano, Parakeet, Whisper, Granite
# Speech, Canary, ...), built with Vulkan for the Radeon 8060S. Vendored ggml; no network at build or run time.
# Pinned to the reviewed release commit (keeper 12-16: no network code in src/ include/ examples/).
{ lib, stdenv, fetchFromGitHub, cmake, ninja, pkg-config, vulkan-headers, vulkan-loader, shaderc, spirv-headers, python3, patchelf }:

stdenv.mkDerivation {
  pname = "transcribe-cpp";
  version = "0.6.0";
  # per-token confidence (keeper 12-18, kraken-tested): transcripts unchanged, transcribe_get_token() gains p
  patches = [ ./confidence.patch ];
  src = fetchFromGitHub {
    owner = "handy-computer";
    repo = "transcribe.cpp";
    rev = "fcdf11ce393741db1bf7a84c9d3b6d74c6684866";
    hash = "sha256-ExSBAUURQoSt5wpiyPzTqJWJgsoa3u36v8/FHhbw3nY=";
  };
  nativeBuildInputs = [ cmake ninja pkg-config shaderc python3 patchelf ];
  buildInputs = [ vulkan-headers vulkan-loader spirv-headers ];
  cmakeFlags = [
    (lib.cmakeBool "TRANSCRIBE_VULKAN" true)
    (lib.cmakeBool "TRANSCRIBE_BUILD_TESTS" false)
    (lib.cmakeBool "TRANSCRIBE_BUILD_EXAMPLES" true)
    (lib.cmakeBool "TRANSCRIBE_BUILD_TOOLS" true)
    (lib.cmakeBool "TRANSCRIBE_BUILD_SHARED" true)
    # reproducible: no -march=native; Zen 5 tiers named explicitly (the GPU does the heavy work anyway)
    (lib.cmakeBool "GGML_NATIVE" false)
    (lib.cmakeBool "GGML_AVX2" true)
    (lib.cmakeBool "GGML_FMA" true)
    (lib.cmakeBool "GGML_F16C" true)
    (lib.cmakeBool "GGML_AVX512" true)
    (lib.cmakeBool "GGML_AVX512_VNNI" true)
    (lib.cmakeBool "GGML_AVX512_BF16" true)
  ];
  postInstall = ''
    mkdir -p $out/bin
    for b in transcribe-cli transcribe-bench transcribe-quantize; do
      f=$(find .. -type f -name "$b" -perm -u+x | head -1); [ -n "$f" ] && install -m755 "$f" $out/bin/
    done
    # copied from the build tree: point their search path at the installed libs, not /build
    for f in $out/bin/*; do patchelf --set-rpath "$out/lib:${lib.makeLibraryPath [ vulkan-loader stdenv.cc.cc.lib ]}" "$f"; done
    # the libs too, in case any kept a build-tree entry
    for f in $out/lib/*.so*; do [ -L "$f" ] || patchelf --set-rpath "$out/lib:${lib.makeLibraryPath [ vulkan-loader stdenv.cc.cc.lib ]}" "$f"; done
  '';
  meta = { description = "ggml speech-to-text inference for many model families"; license = lib.licenses.mit; platforms = lib.platforms.linux; };
}
