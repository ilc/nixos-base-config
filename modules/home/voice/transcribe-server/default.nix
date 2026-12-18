# transcribe-server: keeps a transcribe.cpp model loaded on the GPU (Vulkan) and serves WAV -> text on 127.0.0.1.
{ stdenv, transcribe-cpp }:

stdenv.mkDerivation {
  pname = "transcribe-server";
  version = "0.1";
  src = ./.;
  buildInputs = [ transcribe-cpp ];
  buildPhase = ''
    $CXX -O2 -std=c++17 -Wall -o transcribe-server transcribe-server.cpp \
      -I${transcribe-cpp}/include -L${transcribe-cpp}/lib -ltranscribe -Wl,-rpath,${transcribe-cpp}/lib
  '';
  installPhase = "install -Dm755 transcribe-server $out/bin/transcribe-server";
}
