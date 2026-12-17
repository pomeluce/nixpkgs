{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  # CLI tools used by launcher scripts and runtime helpers
  coreutils,
  gawk,
  gnugrep,
  gnused,
  xdg-utils,
  # WPS Office build/link dependencies (aligned with nixpkgs wpsoffice-cn & AUR wps-office-365)
  alsa-lib,
  at-spi2-core,
  fontconfig,
  freetype,
  gtk3,
  libgbm,
  libjpeg,
  libmysqlclient,
  libpng,
  libtiff,
  libtool,
  libusb1,
  libva,
  libxdamage,
  libxkbcommon,
  libxscrnsaver,
  libxslt,
  libxtst,
  libxv,
  libsForQt5,
  nspr,
  sqlite,
  udev,
  unixodbc,
  # Runtime dlopen dependencies
  cups,
  dbus,
  libpulseaudio,
  pango,
  # Customization knobs (aligned with AUR wps-office-365 PKGBUILD & comments)
  withCloudService ? true,
  disableForceLogin ? true,
  forceXcb ? true,
  appComponentMode ? null,
}:
let
  sources = import ./sources.nix;
  sourceInfo =
    sources.${stdenv.hostPlatform.system}
      or (throw "wpsoffice: unsupported system ${stdenv.hostPlatform.system}");

  validComponentModes = [
    "prome_independ"
    "prome_fushion"
  ];

  wrapperBinPath = lib.makeBinPath [
    coreutils
    gawk
    gnugrep
    gnused
    xdg-utils
  ];

  oldAwkLine = ''currentMode=$(awk -v line=$(awk '/\[6.0\]/{print NR}' "''${gConfigPath}")  -F"=" '$1=="wpsoffice\\Application%20Settings\\AppComponentMode" {if(NR>=line){print $2}}' "''${gConfigPath}")'';
  fixedAwkLine = ''currentMode=$(awk -F"=" '/^\[6\.0\]/{found=1; next} /^\[/{found=0} found && $1=="wpsoffice\\Application%20Settings\\AppComponentMode"{print $2; exit}' "''${gConfigPath}")'';
  oldConfigDirLine = ''local configDir=$(dirname "''${gConfigPath}")'';
  fixedConfigDirLine = ''
    if [ -e "''${gConfigPath}" ] && [ ! -w "''${gConfigPath}" ]; then return 0; fi
      local configDir=$(dirname "''${gConfigPath}")'';
  oldSectionLine = ''local section_line=$(awk '/^\[6.0\]/{print NR}' "''${gConfigPath}")'';
  fixedSectionLine = ''local section_line=$(awk '/^\[6\.0\]/{print NR; exit}' "''${gConfigPath}")'';

  wrapperPreRun = lib.concatStringsSep "\n" (
    lib.filter (s: s != "") [
      (lib.optionalString forceXcb ''
        unset WAYLAND_DISPLAY
        export QT_QPA_PLATFORM=xcb
      '')
      ''
        if [[ "''${XMODIFIERS:-}" == "@im=fcitx" || "''${QT_IM_MODULE:-}" == "fcitx5" ]]; then
          export QT_IM_MODULE=fcitx
        fi
        if [[ -f "$HOME/.config/Kingsoft/fonts/fonts.conf" ]]; then
          export FONTCONFIG_FILE="$HOME/.config/Kingsoft/fonts/fonts.conf"
        fi
      ''
      (lib.optionalString disableForceLogin ''
        if [[ -w "$HOME/.config/Kingsoft/Office.conf" ]]; then
          ${gnused}/bin/sed -i 's/enableForceLogin=true/enableForceLogin=false/' "$HOME/.config/Kingsoft/Office.conf"
        fi
      '')
    ]
  );
in
assert lib.assertMsg (appComponentMode == null || lib.elem appComponentMode validComponentModes)
  "wpsoffice: appComponentMode must be null or one of ${lib.concatStringsSep ", " validComponentModes}";
stdenv.mkDerivation {
  pname = "wpsoffice";
  inherit (sources) version;

  src = fetchurl {
    inherit (sourceInfo) url hash;
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    alsa-lib
    at-spi2-core
    fontconfig
    freetype
    gtk3
    libgbm
    libjpeg
    libpng
    libpulseaudio
    libtiff
    libtool
    libusb1
    libva
    libxdamage
    libxkbcommon
    libxscrnsaver
    libxslt
    libxtst
    libxv
    libsForQt5.qtbase
    nspr
    sqlite
    udev
    unixodbc
  ];

  runtimeDependencies = map lib.getLib [
    cups
    dbus
    libpulseaudio
    pango
  ];

  dontWrapQtApps = true;

  stripAllList = [ "opt" ];

  autoPatchelfIgnoreMissingDeps = [
    "libksailite.so"
  ];

  unpackPhase = ''
    runHook preUnpack

    ar x "$src"
    tar -xf data.tar.xz

    # Exclude Xiezuo and files already excluded by AUR wps-office-365 / nixpkgs wpsoffice-cn
    rm -rf opt/xiezuo
    find usr -name '*xiezuo*' -exec rm -rf {} +
    find usr -name '*uninstall.desktop' -exec rm -rf {} +
    rm -rf usr/share/{desktop-directories,fonts,locale,templates}
    rm -rf opt/kingsoft/wps-office/{desktops,INSTALL,templates}
    rm -f usr/bin/misc

    # Prefer system (nixpkgs) libraries over outdated/conflicting bundled copies
    rm -f opt/kingsoft/wps-office/office6/lib{peony-wpsprint-menu-plugin,bz2,jpeg,stdc++,gcc_s,odbc*,dbus-1}.so*
    ${lib.optionalString stdenv.hostPlatform.isAarch64 ''
      # Per AUR wps-office-365: avoid broken bundled libm/libfreetype on aarch64
      rm -f opt/kingsoft/wps-office/office6/addons/cef/libm.so*
      rm -f opt/kingsoft/wps-office/office6/libfreetype.so*
    ''}

    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall

    prefix="$out/opt/kingsoft/wps-office"
    mkdir -p "$out"
    cp -r opt "$out"
    cp -r usr/{bin,share} "$out"

    ${lib.optionalString (!withCloudService) ''
      # Per AUR wps-office-365 pinned note: disable background cloud daemon
      chmod -x "$prefix/office6/wpscloudsvr"
    ''}

    # Patch hardcoded installation paths in launcher scripts and OA helper
    for bin in wps wpp et wpspdf; do
      substituteInPlace "$out/bin/$bin" \
        --replace-fail "/opt/kingsoft/wps-office" "$prefix"

      # Fix upstream awk parsing bug when Office.conf lacks [6.0] or has multiple matches
      substituteInPlace "$out/bin/$bin" \
        --replace-fail ${lib.escapeShellArg oldAwkLine} ${lib.escapeShellArg fixedAwkLine}

      # Avoid sed failure when user locks Office.conf read-only (e.g. chmod 444)
      substituteInPlace "$out/bin/$bin" \
        --replace-fail ${lib.escapeShellArg oldConfigDirLine} ${lib.escapeShellArg fixedConfigDirLine} \
        --replace-fail ${lib.escapeShellArg oldSectionLine} ${lib.escapeShellArg fixedSectionLine}

      ${lib.optionalString (appComponentMode != null) ''
        # Force requested component mode (e.g. prome_independ) without relying on Office.conf
        substituteInPlace "$out/bin/$bin" \
          --replace-fail \
            'if [ -z "$currentMode" ]; then' \
            $'currentMode="${appComponentMode}"\n\tif [ -z "$currentMode" ]; then'
      ''}

      wrapProgram "$out/bin/$bin" \
        --suffix PATH : "${wrapperBinPath}" \
        --run ${lib.escapeShellArg wrapperPreRun}
    done

    if [[ -f "$prefix/office6/oa/wpsoaassist.sh" ]]; then
      substituteInPlace "$prefix/office6/oa/wpsoaassist.sh" \
        --replace-fail "/opt/kingsoft/wps-office" "$prefix"
    fi

    # Patch desktop entries (/usr/bin and /opt/kingsoft/wps-office) and add Office category
    for desktop in "$out"/share/applications/*.desktop; do
      substituteInPlace "$desktop" \
        --replace-quiet "/usr/bin/" "$out/bin/" \
        --replace-quiet "/opt/kingsoft/wps-office" "$prefix"
    done
    ${lib.optionalString forceXcb ''
      if [[ -f "$out/share/applications/wps-office-diagnostictool.desktop" ]]; then
        substituteInPlace "$out/share/applications/wps-office-diagnostictool.desktop" \
          --replace-fail "Exec=$prefix/office6/wpsdiagnostictool" \
          "Exec=${coreutils}/bin/env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=xcb $prefix/office6/wpsdiagnostictool"
      fi
    ''}
    sed -i 's|Categories=.*|&Office;|' \
      "$out"/share/applications/wps-office-{wps,et,wpp,pdf,prometheus}.desktop

    runHook postInstall
  '';

  preFixup = ''
    # dlopen dependency for embedded CEF
    patchelf --add-needed libudev.so.1 "$out/opt/kingsoft/wps-office/office6/addons/cef/libcef.so"

    # libmysqlclient dependency for libFontWatermark.so
    patchelf --replace-needed libmysqlclient.so.18 libmysqlclient.so \
      "$out/opt/kingsoft/wps-office/office6/libFontWatermark.so"
    patchelf --add-rpath "${lib.getLib libmysqlclient}/lib/mariadb" \
      "$out/opt/kingsoft/wps-office/office6/libFontWatermark.so"
  '';

  meta = {
    description = "WPS Office 365 productivity suite";
    homepage = "https://365.wps.cn";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    hydraPlatforms = [ ];
    license = lib.licenses.unfreeRedistributable;
    mainProgram = "wps";
    maintainers = [ "pomeluce" ];
  };
}
