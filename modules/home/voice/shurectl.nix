# shurectl: configure Shure USB mics (MV6 Gen 2 etc.) on Linux. https://github.com/Humblemonk/shurectl
# Pinned to the reviewed release (keeper read the source 12-16: no firmware writes, one firmware-version lookup to
# Shure's archive search, udev rule scoped to Shure's USB IDs).
{ lib, rustPlatform, fetchFromGitHub, pkg-config, alsa-lib, udev, libpulseaudio }:

rustPlatform.buildRustPackage rec {
  pname = "shurectl";
  version = "2.21.2";
  src = fetchFromGitHub {
    owner = "Humblemonk";
    repo = "shurectl";
    rev = "v${version}";
    hash = "sha256-KxVPK5ffjRCk2S1f0TIgCluNbBIXGlwc4Jcn/HwKOrY=";
  };
  cargoLock.lockFile = "${src}/Cargo.lock";
  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ alsa-lib udev libpulseaudio ];
  postInstall = ''
    install -Dm644 62-shure.rules $out/lib/udev/rules.d/62-shure.rules
  '';
  meta = {
    description = "Terminal UI for configuring Shure USB microphones and interfaces";
    homepage = "https://github.com/Humblemonk/shurectl";
    license = lib.licenses.gpl3Only;
    mainProgram = "shurectl";
    platforms = lib.platforms.linux;
  };
}
