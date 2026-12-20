{
  stdenvNoCC,
  lib,
  fetchurl,
  unzip,
  formats,
  python3,
  withGrammar ? true,
  grammar ? null,
  inputScheme ? null,
  fuzzyPinyin ? [ ],
  reverseStroke ? null,
  switches ? { },
  defaultPatch ? { },
  schemaPatch ? { },
  mixedcodePatch ? { },
  reversePatch ? { },
  extraFiles ? { },
}:

let
  version = "18.4.1";

  schemeMap = {
    quanpin = "全拼";
    wanxiang = "万象双拼";
    zrm = "自然码";
    zrlong = "自然龙";
    hxlong = "汉心龙";
    flypy = "小鹤双拼";
    sogou = "搜狗双拼";
    mspy = "微软双拼";
    znabc = "智能ABC";
    ziguang = "紫光双拼";
    pyjj = "拼音加加";
    gbpy = "国标双拼";
    lxsq = "乱序17";
    ltsp = "蓝天双拼";
    daniusp = "大牛双拼";
    sdpy = "首道双拼";
  };

  # Schemes that have corresponding entries under wanxiang_algebra:/mixed/ and /reverse/
  mixedSchemes = [
    "quanpin"
    "zrm"
    "zrlong"
    "hxlong"
    "flypy"
    "sogou"
    "mspy"
    "znabc"
    "ziguang"
    "pyjj"
    "gbpy"
    "sdpy"
  ];

  reverseSchemes = [
    "quanpin"
    "zrm"
    "zrlong"
    "hxlong"
    "flypy"
    "sogou"
    "mspy"
    "znabc"
    "ziguang"
    "pyjj"
    "gbpy"
    "lxsq"
    "ltsp"
    "daniusp"
    "sdpy"
  ];

  validReverseStrokes = [
    "hspzn"
    "hupvd"
    "hspvd"
    "hslzy"
  ];

  fuzzyMap = {
    nl = "模糊音_nl";
    ry = "模糊音_ry";
    hf = "模糊音_hf";
    rl = "模糊音_rl";
    kg = "模糊音_kg";
    en_eng = "模糊音_en_eng";
    in_ing = "模糊音_in_ing";
    c_ch = "模糊音_c_ch";
    z_zh = "模糊音_z_zh";
    s_sh = "模糊音_s_sh";
  };

  validSchemeCheck =
    if inputScheme != null && !(builtins.isString inputScheme && builtins.hasAttr inputScheme schemeMap) then
      throw "rime-vientiane: invalid inputScheme '${toString inputScheme}'. Valid options: ${lib.concatStringsSep ", " (builtins.attrNames schemeMap)}"
    else
      true;

  validFuzzyCheck =
    if !(builtins.isList fuzzyPinyin && lib.all builtins.isString fuzzyPinyin) then
      throw "rime-vientiane: 'fuzzyPinyin' must be a list of strings."
    else
      let
        invalidFuzzy = builtins.filter (f: !(builtins.hasAttr f fuzzyMap)) fuzzyPinyin;
      in
      if invalidFuzzy != [ ] then
        throw "rime-vientiane: invalid fuzzyPinyin entries [${lib.concatStringsSep ", " invalidFuzzy}]. Valid options: ${lib.concatStringsSep ", " (builtins.attrNames fuzzyMap)}"
      else
        true;

  validReverseStrokeCheck =
    if
      reverseStroke != null
      && !(builtins.isString reverseStroke && builtins.elem reverseStroke validReverseStrokes)
    then
      throw "rime-vientiane: invalid reverseStroke '${toString reverseStroke}'. Valid options: ${lib.concatStringsSep ", " validReverseStrokes}"
    else
      true;

  invalidExtraFiles = builtins.filter (
    name: name == "" || lib.hasPrefix "/" name || lib.elem ".." (lib.splitString "/" name)
  ) (builtins.attrNames extraFiles);

  validExtraFilesCheck =
    if invalidExtraFiles != [ ] then
      throw "rime-vientiane: invalid extraFiles target paths [${lib.concatStringsSep ", " invalidExtraFiles}]. Paths must be relative and cannot contain '..'."
    else
      true;

  validGrammarCheck =
    if withGrammar && grammar == null then
      throw "rime-vientiane: withGrammar is true but 'grammar' is null. Pass a grammar package/path or set withGrammar = false."
    else
      true;

  yamlFormat = formats.yaml { };

  hasDefaultCustom = defaultPatch != { };
  defaultCustomFile = yamlFormat.generate "default.custom.yaml" {
    patch = defaultPatch;
  };

  algebraPatch =
    if inputScheme != null || fuzzyPinyin != [ ] then
      let
        effectiveScheme = if inputScheme != null then inputScheme else "quanpin";
      in
      {
        "speller/algebra" = {
          __patch =
            (map (f: "wanxiang_algebra:/${fuzzyMap.${f}}") fuzzyPinyin)
            ++ [
              "wanxiang_algebra:/base/${schemeMap.${effectiveScheme}}"
              "wanxiang_algebra:/26jian"
            ];
        };
      }
    else
      { };

  baseSchemaPatch = lib.recursiveUpdate algebraPatch schemaPatch;
  hasSwitchesPatch = switches != { };
  hasBaseSchemaPatch = baseSchemaPatch != { };

  schemaCustomFile = yamlFormat.generate "wanxiang.custom.yaml" {
    patch = baseSchemaPatch;
  };

  mixedcodeAlgebraPatch =
    if inputScheme != null && builtins.elem inputScheme mixedSchemes then
      {
        "speller/algebra" = {
          __patch = [
            "wanxiang_algebra:/mixed/混合派生"
            "wanxiang_algebra:/mixed/${schemeMap.${inputScheme}}"
            "wanxiang_algebra:/26jian"
          ];
        };
      }
    else
      { };

  effectiveMixedcodePatch = lib.recursiveUpdate mixedcodeAlgebraPatch mixedcodePatch;
  hasMixedcodePatch = effectiveMixedcodePatch != { };
  mixedcodeCustomFile = yamlFormat.generate "wanxiang_mixedcode.custom.yaml" {
    patch = effectiveMixedcodePatch;
  };

  hasReverseSchemeAlgebra = inputScheme != null && builtins.elem inputScheme reverseSchemes;
  reverseAlgebraPatch =
    if hasReverseSchemeAlgebra || reverseStroke != null then
      let
        effectiveReverseScheme = if hasReverseSchemeAlgebra then inputScheme else "quanpin";
        effectiveReverseStroke =
          if reverseStroke != null then
            reverseStroke
          else if effectiveReverseScheme == "lxsq" then
            "hslzy"
          else
            "hspzn";
      in
      {
        "speller/algebra" = {
          __patch = [
            "wanxiang_algebra:/reverse/${schemeMap.${effectiveReverseScheme}}"
            "wanxiang_algebra:/reverse/${effectiveReverseStroke}"
            "wanxiang_algebra:/26jian"
          ];
        };
      }
    else
      { };

  effectiveReversePatch = lib.recursiveUpdate reverseAlgebraPatch reversePatch;
  hasReversePatch = effectiveReversePatch != { };
  reverseCustomFile = yamlFormat.generate "wanxiang_reverse.custom.yaml" {
    patch = effectiveReversePatch;
  };

  switchesJson = builtins.toFile "wanxiang-switches.json" (builtins.toJSON switches);
  baseSchemaPatchJson = builtins.toFile "wanxiang-schema-patch.json" (builtins.toJSON baseSchemaPatch);

  switchPatchScript = builtins.toFile "gen-wanxiang-custom.py" ''
    import json
    import os
    import re
    import sys
    import yaml

    def load_switches(schema_path):
        with open(schema_path, "r", encoding="utf-8") as f:
            lines = f.readlines()

        block = []
        in_switches = False
        for line in lines:
            if not in_switches:
                if re.match(r"^switches:\s*(?:#.*)?$", line):
                    in_switches = True
                    block.append(line)
            else:
                if line.strip() and not line.startswith((" ", "\t", "#", "-")):
                    break
                block.append(line)

        if not block:
            return []
        parsed = yaml.safe_load("".join(block)) or {}
        return parsed.get("switches") or []

    schema_path, switches_path, base_patch_path, out_path = sys.argv[1:5]

    if not os.path.isfile(schema_path):
        raise SystemExit(f"rime-vientiane: schema file not found: {schema_path}")

    schema_switches = load_switches(schema_path)
    index_by_key = {}
    available_keys = []
    for idx, item in enumerate(schema_switches):
        if not isinstance(item, dict):
            continue
        name = item.get("name")
        if name:
            index_by_key[name] = idx
            available_keys.append(name)
        options = item.get("options") or []
        for opt in options:
            index_by_key[opt] = idx
        if options:
            available_keys.append("/".join(options))

    with open(switches_path, "r", encoding="utf-8") as f:
        switches_cfg = json.load(f)

    with open(base_patch_path, "r", encoding="utf-8") as f:
        base_patch = json.load(f)

    patch = {}
    for key, cfg in switches_cfg.items():
        if key not in index_by_key:
            raise SystemExit(
                f"rime-vientiane: unknown switch '{key}' in wanxiang.schema.yaml. "
                f"Available switches: {', '.join(available_keys)}"
            )
        if not isinstance(cfg, dict):
            raise SystemExit(
                f"rime-vientiane: switches.{key} must be an attribute set (e.g. {{ reset = 1; }})"
            )
        idx = index_by_key[key]
        for field, val in cfg.items():
            patch[f"switches/@{idx}/{field}"] = val

    for key, val in base_patch.items():
        patch[key] = val

    with open(out_path, "w", encoding="utf-8") as f:
        yaml.safe_dump({"patch": patch}, f, allow_unicode=True, sort_keys=False)
  '';

  extraFilesInstall = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (
      name: value:
      let
        srcFile =
          if builtins.isPath value || lib.isDerivation value then
            value
          else
            builtins.toFile "rime-extra-file" (toString value);
      in
      ''
        install -Dm644 ${lib.escapeShellArg srcFile} "$out/share/rime-data/"${lib.escapeShellArg name}
      ''
    ) extraFiles
  );
in
assert validSchemeCheck;
assert validFuzzyCheck;
assert validReverseStrokeCheck;
assert validGrammarCheck;
assert validExtraFilesCheck;

stdenvNoCC.mkDerivation {
  pname = "rime-vientiane";
  inherit version;

  src = fetchurl {
    url = "https://github.com/amzxyz/rime-wanxiang/releases/download/v${version}/rime-wanxiang-base.zip";
    hash = "sha256-UF+XpM9m/FOjCclBB+ds7CdkktBTm4H1rhiUIdhCtt4=";
  };

  nativeBuildInputs = [
    unzip
  ] ++ lib.optional hasSwitchesPatch (python3.withPackages (ps: [ ps.pyyaml ]));

  unpackPhase = ''
    runHook preUnpack

    mkdir -p source
    unzip -q "$src" -d source

    runHook postUnpack
  '';

  sourceRoot = "source";

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/share/rime-data"
    cp -r --no-preserve=mode ./* "$out/share/rime-data/"
    rm -rf \
      "$out/share/rime-data/README.md" \
      "$out/share/rime-data/AGENTS.md" \
      "$out/share/rime-data/custom"
  ''
  + lib.optionalString withGrammar ''
    if [ -d "${grammar}/share/rime-data" ]; then
      ln -s "${grammar}/share/rime-data/wanxiang-lts-zh-hans.gram" "$out/share/rime-data/wanxiang-lts-zh-hans.gram"
    else
      ln -s "${grammar}" "$out/share/rime-data/wanxiang-lts-zh-hans.gram"
    fi
  ''
  + lib.optionalString hasDefaultCustom ''
    install -Dm644 "${defaultCustomFile}" "$out/share/rime-data/default.custom.yaml"
  ''
  + lib.optionalString hasSwitchesPatch ''
    python3 "${switchPatchScript}" \
      "$out/share/rime-data/wanxiang.schema.yaml" \
      "${switchesJson}" \
      "${baseSchemaPatchJson}" \
      "$out/share/rime-data/wanxiang.custom.yaml"
  ''
  + lib.optionalString (!hasSwitchesPatch && hasBaseSchemaPatch) ''
    install -Dm644 "${schemaCustomFile}" "$out/share/rime-data/wanxiang.custom.yaml"
  ''
  + lib.optionalString hasMixedcodePatch ''
    install -Dm644 "${mixedcodeCustomFile}" "$out/share/rime-data/wanxiang_mixedcode.custom.yaml"
  ''
  + lib.optionalString hasReversePatch ''
    install -Dm644 "${reverseCustomFile}" "$out/share/rime-data/wanxiang_reverse.custom.yaml"
  ''
  + extraFilesInstall
  + ''
    runHook postInstall
  '';

  meta = {
    homepage = "https://github.com/amzxyz/rime-wanxiang";
    changelog = "https://github.com/amzxyz/rime-wanxiang/releases";
    description = "Rime Wanxiang (万象拼音) Base input schema with tonal dictionaries and Lua extensions";
    license = lib.licenses.cc-by-40;
    platforms = lib.platforms.all;
  };
}
