{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  # CLI tools used by launcher scripts and runtime helpers
  coreutils,
  diffutils,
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
  libxcursor,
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
  # Static CJK fonts for SimSun/SimHei (宋体/黑体) and Qt 5.12 UI compatibility
  # (WPS's bundled Qt 5.12 lacks FC_VARIABLE support and renders -VF fonts as Thin/ExtraLight)
  noto-fonts-cjk-sans-static,
  noto-fonts-cjk-serif-static,
  # Customization knobs (aligned with AUR wps-office-365 PKGBUILD & comments)
  withCloudService ? true,
  withCompatFonts ? true,
  disableForceLogin ? true,
  forceXcb ? true,
  appComponentMode ? null,
}:
let
  sources = import ./sources.nix;
  sourceInfo =
    sources.${stdenv.hostPlatform.system}
      or (throw "wpsoffice: unsupported system ${stdenv.hostPlatform.system}");

  wpsSymbolFonts = fetchurl {
    url = "https://github.com/ferion11/ttf-wps-fonts/archive/refs/tags/v1.0.tar.gz";
    hash = "sha256-9xRTyUVugriOC+k9iGSfjBVcyOHD7kYu2hfbOkwfWUk=";
  };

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

  needsIniHelper = disableForceLogin || appComponentMode != null;

  wrapperPreRun = lib.concatStringsSep "\n" (
    lib.filter (s: s != "") [
      ''
        # Normalize local file:// URIs (e.g. from desktop %U file managers) to decoded local paths.
        # Avoids upstream wps launcher bugs: missing /prometheus in fusion mode on gIsUrl=1,
        # broken fallback when python3/xargs are absent, and mixed URI/path argument drops.
        _wps_decode_file_uri() {
          local uri="$1"
          local raw=""
          if [[ "$uri" =~ ^[Ff][Ii][Ll][Ee]://([^/]*)(/.*)$ ]]; then
            local host_lc="''${BASH_REMATCH[1],,}"
            local local_host_lc="''${HOSTNAME:-}"
            local_host_lc="''${local_host_lc,,}"
            if [[ -z "$host_lc" || "$host_lc" == "localhost" || ( -n "$local_host_lc" && ( "$host_lc" == "$local_host_lc" || "$host_lc" == "''${local_host_lc%%.*}" ) ) ]]; then
              raw="''${BASH_REMATCH[2]}"
            else
              _wps_decoded="$uri"
              return 0
            fi
          else
            _wps_decoded="$uri"
            return 0
          fi

          local out="" hex byte rest="$raw"
          while [[ "$rest" == *%* ]]; do
            out+="''${rest%%%*}"
            rest="''${rest#*%}"
            if [[ "$rest" =~ ^([0-9A-Fa-f]{2}) ]]; then
              hex="''${BASH_REMATCH[1]}"
              rest="''${rest:2}"
              if [[ "$hex" == "00" ]]; then
                out+="%00"
              else
                printf -v byte '%b' "\\x''${hex}"
                out+="$byte"
              fi
            else
              out+="%"
            fi
          done
          _wps_decoded="''${out}''${rest}"
        }

        if (( $# > 0 )); then
          _wps_args=()
          for _wps_arg in "$@"; do
            _wps_decode_file_uri "$_wps_arg"
            _wps_args+=("$_wps_decoded")
          done
          set -- "''${_wps_args[@]}"
          unset _wps_args _wps_arg _wps_decoded
        fi
      ''
      (lib.optionalString forceXcb ''
        unset WAYLAND_DISPLAY
        export QT_QPA_PLATFORM=xcb
        if [[ -z "''${XCURSOR_PATH:-}" ]]; then
          export XCURSOR_PATH="$HOME/.icons:$HOME/.local/share/icons:$HOME/.nix-profile/share/icons:/etc/profiles/per-user/''${USER:-}/share/icons:/run/current-system/sw/share/icons"
        fi
      '')
      ''
        if [[ "''${XMODIFIERS:-}" == "@im=fcitx" || "''${QT_IM_MODULE:-}" == "fcitx5" ]]; then
          export QT_IM_MODULE=fcitx
        fi
      ''
      (lib.optionalString (!withCompatFonts) ''
        if [[ -f "$HOME/.config/Kingsoft/fonts/fonts.conf" ]]; then
          export FONTCONFIG_FILE="$HOME/.config/Kingsoft/fonts/fonts.conf"
        fi
      '')
      (lib.optionalString needsIniHelper ''
        _wps_ensure_ini_entries() {
          local file="$1"
          local section="$2"
          shift 2

          [[ -L "$file" ]] && return 0

          if [[ ! -e "$file" ]]; then
            ${coreutils}/bin/printf '[%s]\n' "$section" > "$file"
            ${coreutils}/bin/printf '%s\n' "$@" >> "$file"
            return 0
          fi

          [[ -w "$file" ]] || return 0

          local desired=""
          local item
          for item in "$@"; do
            desired+="$item"$'\n'
          done

          local tmp
          tmp="$(${coreutils}/bin/mktemp "$(${coreutils}/bin/dirname "$file")/.wps-conf.XXXXXX")" || return 0

          if WPS_SECTION="[$section]" WPS_DESIRED="$desired" ${gawk}/bin/awk '
            BEGIN {
              n = split(ENVIRON["WPS_DESIRED"], raw, "\n")
              count = 0
              for (i = 1; i <= n; i++) {
                if (raw[i] == "") continue
                eq = index(raw[i], "=")
                k = substr(raw[i], 1, eq - 1)
                v = substr(raw[i], eq + 1)
                count++
                keys[count] = k
                vals[k] = v
              }
              in_sec = 0
              found_sec = 0
            }
            function emit_missing(   i, k) {
              for (i = 1; i <= count; i++) {
                k = keys[i]
                if (!seen[k]) {
                  print k "=" vals[k]
                  seen[k] = 1
                }
              }
            }
            {
              line = $0
              sub(/\r$/, "", line)
              if (line ~ /^\[.*\]$/) {
                if (in_sec) {
                  emit_missing()
                  in_sec = 0
                }
                if (line == ENVIRON["WPS_SECTION"]) {
                  in_sec = 1
                  found_sec = 1
                }
                print $0
                next
              }
              if (in_sec) {
                eq = index(line, "=")
                if (eq > 0) {
                  k = substr(line, 1, eq - 1)
                  if (k in vals) {
                    if (!seen[k]) {
                      print k "=" vals[k]
                      seen[k] = 1
                    }
                    next
                  }
                }
              }
              print $0
            }
            END {
              if (in_sec) {
                emit_missing()
              } else if (!found_sec) {
                if (NR > 0) print ""
                print ENVIRON["WPS_SECTION"]
                emit_missing()
              }
            }
          ' "$file" > "$tmp"; then
            if ! ${diffutils}/bin/cmp -s "$file" "$tmp"; then
              ${coreutils}/bin/chmod --reference="$file" "$tmp" 2>/dev/null || true
              ${coreutils}/bin/mv -f "$tmp" "$file"
            else
              ${coreutils}/bin/rm -f "$tmp"
            fi
          else
            ${coreutils}/bin/rm -f "$tmp"
          fi
        }
      '')
      (lib.optionalString (appComponentMode != null) ''
        # WPS binaries (office6/wps, office6/wpsoffice, etc.) read AppComponentMode
        # directly from Office.conf when invoked with file arguments and exit(255)
        # if it conflicts with the launcher binary being executed.
        _wps_sync_component_mode() {
          [[ -n "''${HOME:-}" ]] || return 0
          local conf_dir="$HOME/.config/Kingsoft"
          ${coreutils}/bin/mkdir -p "$conf_dir" 2>/dev/null || return 0

          _wps_ensure_ini_entries "$conf_dir/Office.conf" "6.0" \
            'wpsoffice\Application%20Settings\AppComponentMode=${appComponentMode}'
        }

        _wps_sync_component_mode || true
      '')
      (lib.optionalString disableForceLogin ''
        _wps_disable_force_login() {
          [[ -n "''${HOME:-}" ]] || return 0
          local conf_dir="$HOME/.config/Kingsoft"
          ${coreutils}/bin/mkdir -p "$conf_dir" 2>/dev/null || return 0

          _wps_ensure_ini_entries "$conf_dir/Office.conf" "6.0" \
            'plugins\officespace\flogin\enableForceLogin=false' \
            'plugins\officespace\flogin\enableForceLoginForFirstInstallDevice=false' \
            'plugins\officespace\flogin\enableForceLoginForHasInstallDevice=false' \
            'plugins\officespace\flogin\enableForceLoginFori18n2c=false' \
            'plugins\officespace\flogin\enableSkipForceLogin=true'

          _wps_ensure_ini_entries "$conf_dir/WPSCloud.conf" "userinfo" \
            'forceLoginState=false'
        }

        _wps_disable_force_login || true
        (
          ${coreutils}/bin/sleep 3
          _wps_disable_force_login || true
          ${coreutils}/bin/sleep 7
          _wps_disable_force_login || true
        ) </dev/null >/dev/null 2>&1 &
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
    libxcursor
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
    libxcursor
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

    ${lib.optionalString withCompatFonts ''
      # Bundle WPS symbol fonts (Symbol, Wingdings 1/2/3, Webdings, MT Extra)
      # and register 宋体/SimSun & 黑体/SimHei compatibility aliases via fontconfig
      mkdir -p "$prefix/fonts/symbols" "$prefix/fonts/cjk-serif" "$prefix/fonts/cjk-sans" "$prefix/fontconfig"
      tar -xf "${wpsSymbolFonts}" --strip-components=1 -C "$prefix/fonts/symbols" \
        ttf-wps-fonts-1.0/mtextra.ttf \
        ttf-wps-fonts-1.0/symbol.ttf \
        ttf-wps-fonts-1.0/webdings.ttf \
        ttf-wps-fonts-1.0/wingding.ttf \
        ttf-wps-fonts-1.0/wingdng2.ttf \
        ttf-wps-fonts-1.0/wingdng3.ttf
      (
        shopt -s failglob
        ln -s "${noto-fonts-cjk-serif-static}"/share/fonts/opentype/noto-cjk/NotoSerifCJK*.ttc "$prefix/fonts/cjk-serif/"
        ln -s "${noto-fonts-cjk-sans-static}"/share/fonts/opentype/noto-cjk/NotoSansCJK*.ttc "$prefix/fonts/cjk-sans/"
      )

      cat > "$prefix/fontconfig/fonts.conf" <<EOF
      <?xml version="1.0"?>
      <!DOCTYPE fontconfig SYSTEM "fonts.dtd">
      <fontconfig>
        <include ignore_missing="yes">/etc/fonts/fonts.conf</include>

        <!-- WPS bundles Qt 5.12 which lacks FC_VARIABLE support (QTBUG-74108) and
             mis-parses FcRange weights on variable=true patterns as Normal at the
             thinnest base master (Thin/ExtraLight). Reject variable=true entries
             globally, and reject system Noto CJK -VF files (including their
             Thin,Regular / named-instance entries) in favor of the static OTCs below. -->
        <selectfont>
          <rejectfont>
            <glob>*NotoSansCJK*-VF*</glob>
            <glob>*NotoSerifCJK*-VF*</glob>
            <glob>*NotoSansMonoCJK*-VF*</glob>
            <pattern>
              <patelt name="variable">
                <bool>true</bool>
              </patelt>
            </pattern>
          </rejectfont>
        </selectfont>

        <dir>$prefix/fonts</dir>

        <!-- Alias only Regular+ static faces so 宋体/黑体 never resolve to Thin/ExtraLight/Light -->
        <match target="scan">
          <test name="file" compare="contains">
            <string>$prefix/fonts/cjk-serif/</string>
          </test>
          <test name="family">
            <string>Noto Serif CJK SC</string>
          </test>
          <test name="weight" compare="more_eq">
            <const>regular</const>
          </test>
          <edit name="family" mode="append">
            <string>SimSun</string>
            <string>宋体</string>
            <string>NSimSun</string>
            <string>新宋体</string>
          </edit>
        </match>
        <match target="scan">
          <test name="file" compare="contains">
            <string>$prefix/fonts/cjk-sans/</string>
          </test>
          <test name="family">
            <string>Noto Sans CJK SC</string>
          </test>
          <test name="weight" compare="more_eq">
            <const>regular</const>
          </test>
          <edit name="family" mode="append">
            <string>SimHei</string>
            <string>黑体</string>
          </edit>
        </match>

        <include ignore_missing="yes">~/.config/Kingsoft/fonts/fonts.conf</include>
      </fontconfig>
      EOF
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

      if [[ "$bin" == "wps" ]]; then
        # Quote substring check so relative paths containing spaces in the first 7 chars don't fail
        substituteInPlace "$out/bin/$bin" \
          --replace-fail '[ ''${gFilePath:0:7} = "file://" ]' '[ "''${gFilePath:0:7}" = "file://" ]'
      fi

      wrapArgs=(
        --suffix PATH : "${wrapperBinPath}"
        --run ${lib.escapeShellArg wrapperPreRun}
      )
      ${lib.optionalString withCompatFonts ''
        wrapArgs+=(--set FONTCONFIG_FILE "$prefix/fontconfig/fonts.conf")
      ''}
      wrapProgram "$out/bin/$bin" "''${wrapArgs[@]}"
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
    ${lib.optionalString (forceXcb || withCompatFonts) ''
      if [[ -f "$out/share/applications/wps-office-diagnostictool.desktop" ]]; then
        substituteInPlace "$out/share/applications/wps-office-diagnostictool.desktop" \
          --replace-fail "Exec=$prefix/office6/wpsdiagnostictool" \
          "Exec=${coreutils}/bin/env ${lib.optionalString forceXcb "-u WAYLAND_DISPLAY QT_QPA_PLATFORM=xcb "}${lib.optionalString withCompatFonts "FONTCONFIG_FILE=$prefix/fontconfig/fonts.conf "}$prefix/office6/wpsdiagnostictool"
      fi
    ''}
    sed -i 's|Categories=.*|&Office;|' \
      "$out"/share/applications/wps-office-{wps,et,wpp,pdf,prometheus}.desktop

    runHook postInstall
  '';

  preFixup = ''
    # dlopen dependencies for embedded CEF and X11 cursor theme support (QXcbCursor / CEF / SDL2)
    patchelf --add-needed libudev.so.1 --add-needed libXcursor.so.1 \
      "$out/opt/kingsoft/wps-office/office6/addons/cef/libcef.so"

    for cursorLib in \
      "$out/opt/kingsoft/wps-office/office6/libQt5XcbQpaKso.so.5" \
      "$out/opt/kingsoft/wps-office/office6/nplibs/libQt5XcbQpaKso.so.5" \
      "$out/opt/kingsoft/wps-office/office6/libSDL2-2.0.so.0"
    do
      if [[ -e "$cursorLib" ]]; then
        target="$(readlink -f "$cursorLib")"
        chmod u+w "$target"
        patchelf --add-needed libXcursor.so.1 "$target"
      fi
    done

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
