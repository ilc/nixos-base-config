# whisper.cpp built with its OWN ggml (Vulkan), not llama-cpp's: nixpkgs sets WHISPER_USE_SYSTEM_LLAMA, and the
# parakeet code GGML_ASSERTs (view_size) against llama-cpp 1.1.1's ggml, even with whisper.cpp's own test model.
{ whisper-cpp, lib, vulkan-headers, vulkan-loader, shaderc, spirv-headers }:

whisper-cpp.overrideAttrs (old: {
  pname = "whisper-cpp-vendored";
  propagatedBuildInputs = [ ];
  # talk-llama would FetchContent llama.cpp without the system one; not needed here.
  postPatch = (old.postPatch or "") + ''
    sed -i '/add_subdirectory(talk-llama)/d' examples/CMakeLists.txt
  '';
  buildInputs = (old.buildInputs or [ ]) ++ [ vulkan-headers vulkan-loader spirv-headers ];
  nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ shaderc ];
  cmakeFlags = (lib.filter (f: !(lib.hasInfix "WHISPER_USE_SYSTEM_LLAMA" f)) old.cmakeFlags) ++ [
    (lib.cmakeBool "WHISPER_USE_SYSTEM_LLAMA" false)
    (lib.cmakeBool "WHISPER_USE_SYSTEM_GGML" false)
    (lib.cmakeBool "GGML_VULKAN" true)
  ];
})
