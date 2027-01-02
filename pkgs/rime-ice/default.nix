{
  stdenvNoCC,
  lib,
  fetchFromGitHub,
  formats,
  python3,
  schemas ? null,
  defaultPatch ? { },
  schemaSwitches ? { },
  schemaPatches ? { },
  extraFiles ? { },
}:

let
  version = "nightly-unstable-2026-12-23";

  validSchemasCheck =
    if schemas != null && !(builtins.isList schemas && schemas != [ ] && lib.all builtins.isString schemas) then
      throw "rime-ice: 'schemas' must be null or a non-empty list of schema IDs (e.g. [ \"double_pinyin_flypy\" ])."
    else
      true;

  invalidExtraFiles = builtins.filter (
    name: name == "" || lib.hasPrefix "/" name || lib.elem ".." (lib.splitString "/" name)
  ) (builtins.attrNames extraFiles);

  validExtraFilesCheck =
    if invalidExtraFiles != [ ] then
      throw "rime-ice: invalid extraFiles target paths [${lib.concatStringsSep ", " invalidExtraFiles}]. Paths must be relative and cannot contain '..'."
    else
      true;

  yamlFormat = formats.yaml { };

  effectiveDefaultPatch =
    lib.recursiveUpdate
      (lib.optionalAttrs (schemas != null) {
        schema_list = map (s: { schema = s; }) schemas;
      })
      defaultPatch;

  hasDefaultCustom = effectiveDefaultPatch != { };
  defaultCustomFile = yamlFormat.generate "default.custom.yaml" {
    patch = effectiveDefaultPatch;
  };

  allCustomSchemas = lib.unique ((builtins.attrNames schemaSwitches) ++ (builtins.attrNames schemaPatches));
  hasAnySchemaSwitches = lib.any (s: (schemaSwitches.${s} or { }) != { }) allCustomSchemas;

  switchPatchScript = builtins.toFile "gen-rime-ice-custom.py" ''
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
        raise SystemExit(f"rime-ice: schema file not found: {schema_path}")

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
                f"rime-ice: unknown switch '{key}' in {os.path.basename(schema_path)}. "
                f"Available switches: {', '.join(available_keys)}"
            )
        if not isinstance(cfg, dict):
            raise SystemExit(
                f"rime-ice: schemaSwitches.<schema>.{key} must be an attribute set (e.g. {{ reset = 1; }})"
            )
        idx = index_by_key[key]
        for field, val in cfg.items():
            patch[f"switches/@{idx}/{field}"] = val

    for key, val in base_patch.items():
        patch[key] = val

    with open(out_path, "w", encoding="utf-8") as f:
        yaml.safe_dump({"patch": patch}, f, allow_unicode=True, sort_keys=False)
  '';

  schemaVerifyInstall = lib.concatStringsSep "\n" (
    map (
      s:
      let
        schemaFile = "${s}.schema.yaml";
      in
      ''
        if [ ! -f "$out/share/rime-data/"${lib.escapeShellArg schemaFile} ]; then
          printf 'rime-ice: unknown schema %s in schemas (expected %s/share/rime-data/%s)\n' \
            ${lib.escapeShellArg s} "$out" ${lib.escapeShellArg schemaFile} >&2
          exit 1
        fi
      ''
    ) (lib.optionals (schemas != null) schemas)
  );

  schemaCustomInstall = lib.concatStringsSep "\n" (
    map (
      schemaId:
      let
        sw = schemaSwitches.${schemaId} or { };
        sp = schemaPatches.${schemaId} or { };
        hasSw = sw != { };
        hasSp = sp != { };
        schemaFile = "${schemaId}.schema.yaml";
        customFile = "${schemaId}.custom.yaml";
        swJson = builtins.toFile "${schemaId}-switches.json" (builtins.toJSON sw);
        spJson = builtins.toFile "${schemaId}-patch.json" (builtins.toJSON sp);
        generatedFile = yamlFormat.generate customFile {
          patch = sp;
        };
      in
      ''
        if [ ! -f "$out/share/rime-data/"${lib.escapeShellArg schemaFile} ]; then
          printf 'rime-ice: unknown schema %s in schemaSwitches/schemaPatches (expected %s/share/rime-data/%s)\n' \
            ${lib.escapeShellArg schemaId} "$out" ${lib.escapeShellArg schemaFile} >&2
          exit 1
        fi
      ''
      + lib.optionalString hasSw ''
        python3 "${switchPatchScript}" \
          "$out/share/rime-data/"${lib.escapeShellArg schemaFile} \
          "${swJson}" \
          "${spJson}" \
          "$out/share/rime-data/"${lib.escapeShellArg customFile}
      ''
      + lib.optionalString (!hasSw && hasSp) ''
        install -Dm644 "${generatedFile}" "$out/share/rime-data/"${lib.escapeShellArg customFile}
      ''
    ) allCustomSchemas
  );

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
assert validSchemasCheck;
assert validExtraFilesCheck;

stdenvNoCC.mkDerivation {
  pname = "rime-ice";
  inherit version;

  src = fetchFromGitHub {
    owner = "iDvel";
    repo = "rime-ice";
    # version 是展示用的日期字符串, rev 才是实际 commit hash
    # nix-update --version=branch=main 会同时更新两者
    rev = "1b6b7d8f02889df9a7fb17e6597bcb4b3835c8f9";
    fetchSubmodules = true;
    hash = "sha256-JUNXD7Ln8ul8GjBjWc61DzkgSxX682Fd5am8Yr4yD/0=";
  };

  nativeBuildInputs = lib.optional hasAnySchemaSwitches (python3.withPackages (ps: [ ps.pyyaml ]));

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/share/rime-data"
    cp -r --no-preserve=mode ./* "$out/share/rime-data/"
  ''
  + schemaVerifyInstall
  + lib.optionalString hasDefaultCustom ''
    install -Dm644 "${defaultCustomFile}" "$out/share/rime-data/default.custom.yaml"
  ''
  + schemaCustomInstall
  + extraFilesInstall
  + ''
    runHook postInstall
  '';

  meta = with lib; {
    homepage = "https://github.com/iDvel/rime-ice";
    description = "A long-term maintained simplified Chinese RIME schema";
    license = licenses.gpl3;
    platforms = platforms.all;
  };
}
