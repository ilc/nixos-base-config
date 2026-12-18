# parakeet-server: keeps Parakeet loaded on the GPU (libparakeet from whisper.cpp built with its own ggml/Vulkan).
{ stdenv, whisper-cpp-vendored }:

stdenv.mkDerivation {
  pname = "parakeet-server";
  version = "0.1";
  src = ./.;
  buildInputs = [ whisper-cpp-vendored ];
  buildPhase = ''
    $CXX -O2 -std=c++17 -Wall -o parakeet-server parakeet-server.cpp \
      -I${whisper-cpp-vendored}/include -L${whisper-cpp-vendored}/lib -lparakeet -Wl,-rpath,${whisper-cpp-vendored}/lib
  '';
  installPhase = "install -Dm755 parakeet-server $out/bin/parakeet-server";
}
