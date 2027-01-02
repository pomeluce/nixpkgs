{
  stdenvNoCC,
  lib,
  fetchurl,
}:

stdenvNoCC.mkDerivation {
  pname = "rime-vientiane-grammar";
  version = "2026-12-22";

  src = fetchurl {
    url = "https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram";
    hash = "sha256-9SQpnjQneIPzYGjsLNA2uskdFmVsOfZieckUCKoKdCs=";
  };

  dontUnpack = true;

  installPhase = ''
    runHook preInstall

    install -Dm644 "$src" "$out/share/rime-data/wanxiang-lts-zh-hans.gram"

    runHook postInstall
  '';

  meta = {
    homepage = "https://github.com/amzxyz/rime-wanxiang-data";
    description = "Simplified Chinese LTS language grammar model for Rime Wanxiang";
    license = lib.licenses.cc-by-40;
    platforms = lib.platforms.all;
  };
}
