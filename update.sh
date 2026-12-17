#!/usr/bin/env bash
# ============================================================
# nixpkgs 自动更新脚本
#
# 用法:
#   ./update.sh              # 更新所有可自动更新的包
#   ./update.sh ccline       # 只更新指定包
#   ./update.sh --check      # 只检查更新，不实际修改文件
#   ./update.sh --commit     # 更新后自动 git commit（Conventional Commits 格式）
#
# 依赖:
#   nix-update (>= 1.16.0)   # nix shell nixpkgs#nix-update
# ============================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

# Determinate Nix 默认启用 lazy-trees，会导致 nix-update 内部获取的
# /nix/store/...-source 路径未实际物化到磁盘；在 nix-update 原地修改
# 包文件后，后续 nix-build 调用 builtins.getFlake 会因路径不存在而失败。
if nix config show 2>/dev/null | grep -x 'lazy-trees = true' >/dev/null; then
  if [[ -n "${NIX_CONFIG:-}" ]]; then
    export NIX_CONFIG="${NIX_CONFIG}"$'\n'"lazy-trees = false"
  else
    export NIX_CONFIG="lazy-trees = false"
  fi
fi

CHECK_ONLY=false
AUTO_COMMIT=false
TARGET=""

for arg in "$@"; do
  case "$arg" in
  --check) CHECK_ONLY=true ;;
  --commit) AUTO_COMMIT=true ;;
  *) TARGET="$arg" ;;
  esac
done

# 颜色输出
green() { printf '\033[32m%s\033[0m\n' "$1"; }
yellow() { printf '\033[33m%s\033[0m\n' "$1"; }
cyan() { printf '\033[36m%s\033[0m\n' "$1"; }

# Keep the flake source alive while nix-update evaluates it.  A temporary
# `nix shell` can otherwise allow the source path to be collected before the
# subsequent nix-instantiate call.
FLAKE_ROOT_DIR=$(mktemp -d "${TMPDIR:-/tmp}/nixpkgs-flake-root.XXXXXX")

cleanup_flake_root() {
  rm -rf "$FLAKE_ROOT_DIR"
}

trap cleanup_flake_root EXIT

refresh_flake_root() {
  local flake_path
  flake_path=$(nix flake archive --json . | python3 -c 'import json, sys; print(json.load(sys.stdin)["path"])')
  rm -f "$FLAKE_ROOT_DIR/source"
  nix-store --realise --add-root "$FLAKE_ROOT_DIR/source" --indirect "$flake_path" >/dev/null
}

# nix-update 基础参数（不使用 --commit，由本脚本控制 commit 格式）
NIX_UPDATE_FLAGS=("--flake")

# -----------------------------------------------------------
# 从 diff 中提取旧版本号和新版本号
# -----------------------------------------------------------
extract_versions() {
  local pkg_dir="$1"
  local old_ver="" new_ver=""

  # 查找 version = "..." 行（支持 stdenv.mkDerivation 和 let binding 两种模式）
  while IFS= read -r file; do
    # 旧版本：以 - 开头（被删除的行）
    old_ver=$(git diff "$file" | grep -E '^-\s*(version\s*=\s*)"' | head -1 | sed -E 's/^-\s*version\s*=\s*"([^"]*)".*/\1/')
    # 新版本：以 + 开头（新增的行）
    new_ver=$(git diff "$file" | grep -E '^\+\s*(version\s*=\s*)"' | head -1 | sed -E 's/^\+\s*version\s*=\s*"([^"]*)".*/\1/')

    if [[ -n "$old_ver" && -n "$new_ver" && "$old_ver" != "$new_ver" ]]; then
      printf '%s\n%s\n' "$old_ver" "$new_ver"
      return 0
    fi
  done < <(git diff --name-only -- "$pkg_dir")

  return 1
}

# -----------------------------------------------------------
# 按 Conventional Commits 格式提交
# -----------------------------------------------------------
commit_if_changed() {
  local pkg="$1"
  local pkg_dir="pkgs/${pkg}"

  # 对于 scripts 子目录的包做特殊处理
  if [[ ! -d "$pkg_dir" ]]; then
    pkg_dir="pkgs/scripts/${pkg}"
  fi

  if ! git diff --quiet -- "$pkg_dir"; then
    local versions
    versions=$(extract_versions "$pkg_dir") || true

    if [[ -n "$versions" ]]; then
      local old_ver new_ver
      old_ver=$(echo "$versions" | head -1)
      new_ver=$(echo "$versions" | tail -1)
      git add "$pkg_dir"
      git commit -m "chore(${pkg}): update ${old_ver} → ${new_ver}"
      green "  committed: chore(${pkg}): update ${old_ver} → ${new_ver}"
    else
      # 兜底：没能解析版本号时使用简单描述
      git add "$pkg_dir"
      git commit -m "chore(${pkg}): update to latest"
      green "  committed: chore(${pkg}): update to latest"
    fi
  fi
}

# -----------------------------------------------------------
# 执行 nix-update + 可选的 Conventional Commits commit
# -----------------------------------------------------------
run_nix_update() {
  local pkg="$1"
  shift
  local extra_flags=("$@")

  refresh_flake_root
  if nix-update "${NIX_UPDATE_FLAGS[@]}" "${extra_flags[@]}" "$pkg"; then
    if $AUTO_COMMIT && ! $CHECK_ONLY; then
      commit_if_changed "$pkg"
    fi
  else
    yellow "  $pkg 更新失败，跳过"
    return 1
  fi
}

# -----------------------------------------------------------
# 分类 1: 标准 GitHub Release 包
# -----------------------------------------------------------
update_github_release() {
  local pkg="$1"
  shift
  local extra_flags=("$@")
  cyan ">>> 检查 $pkg (GitHub Release)..."
  if $CHECK_ONLY; then
    refresh_flake_root
    nix-update --flake "${extra_flags[@]}" "$pkg" --build 2>&1 | tail -3 || true
  else
    run_nix_update "$pkg" "${extra_flags[@]}"
  fi
}

# -----------------------------------------------------------
# 分类 1b: 通过 Release Asset 摘要同步 LTS 滚动语法模型
# -----------------------------------------------------------
update_rime_vientiane_grammar() {
  local grammar_nix="pkgs/rime-vientiane/grammar.nix"
  local assets_url="https://github.com/amzxyz/rime-wanxiang-data/releases/expanded_assets/LTS"
  cyan ">>> 检查 rime-vientiane-grammar (GitHub LTS Asset Digest)..."

  local metadata
  if ! metadata=$(curl -sSfL "$assets_url" | python3 -c '
import base64, re, sys

html = sys.stdin.read()
for block in re.findall(r"<li\b.*?</li>", html, re.S):
    if "/releases/download/LTS/wanxiang-lts-zh-hans.gram" not in block:
        continue
    digest_m = re.search(r"sha256:([0-9a-f]{64})", block)
    date_m = re.search(r"datetime=\"([0-9]{4}-[0-9]{2}-[0-9]{2})T", block)
    if not digest_m or not date_m:
        sys.stderr.write("error: failed to parse digest or date from LTS asset entry\n")
        sys.exit(1)
    sri = "sha256-" + base64.b64encode(bytes.fromhex(digest_m.group(1))).decode()
    print(f"{date_m.group(1)}|{sri}")
    sys.exit(0)

sys.stderr.write("error: wanxiang-lts-zh-hans.gram not found in LTS assets\n")
sys.exit(1)
'); then
    yellow "  rime-vientiane-grammar 检查失败，跳过"
    return 1
  fi

  local new_ver new_hash old_ver old_hash
  new_ver="${metadata%%|*}"
  new_hash="${metadata#*|}"
  old_ver=$(sed -nE 's/^[[:space:]]*version[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "$grammar_nix" | head -1)
  old_hash=$(sed -nE 's/^[[:space:]]*hash[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "$grammar_nix" | head -1)

  if [[ -z "$old_ver" || -z "$old_hash" ]]; then
    yellow "  无法从 ${grammar_nix} 解析当前 version 或 hash，跳过"
    return 1
  fi

  if [[ "$new_hash" == "$old_hash" ]]; then
    echo "  rime-vientiane-grammar 已是最新 (${old_ver})"
    return 0
  fi

  if $CHECK_ONLY; then
    yellow "  rime-vientiane-grammar 有可用更新: ${old_ver} -> ${new_ver}"
    return 0
  fi

  python3 - "$grammar_nix" "$new_ver" "$new_hash" <<'PYEOF'
import re, sys

path, new_ver, new_hash = sys.argv[1:4]
with open(path, "r", encoding="utf-8") as f:
    content = f.read()

content, n1 = re.subn(r'(version\s*=\s*)"[^"]+"', rf'\g<1>"{new_ver}"', content, count=1)
content, n2 = re.subn(r'(hash\s*=\s*)"[^"]+"', rf'\g<1>"{new_hash}"', content, count=1)
if n1 != 1 or n2 != 1:
    sys.stderr.write("error: failed to update version or hash in grammar.nix\n")
    sys.exit(1)

with open(path, "w", encoding="utf-8") as f:
    f.write(content)
PYEOF

  green "  updated rime-vientiane-grammar: ${old_ver} -> ${new_ver}"

  if $AUTO_COMMIT; then
    git add "$grammar_nix"
    git commit -m "chore(rime-vientiane-grammar): update ${old_ver} → ${new_ver}"
    green "  committed: chore(rime-vientiane-grammar): update ${old_ver} → ${new_ver}"
  fi
}

# -----------------------------------------------------------
# 分类 1c: 通过 WPS 365 官方下载策略 API 同步 wpsoffice
# -----------------------------------------------------------
update_wpsoffice() {
  local sources_nix="pkgs/wpsoffice/sources.nix"
  local api_url="https://plus.wps.cn/ops/opsd/api/v1/policy?window_key=wps365_download_pc_muti"
  cyan ">>> 检查 wpsoffice (WPS 365 Linux API)..."

  local metadata
  if ! metadata=$(curl -sSfL --connect-timeout 15 --max-time 60 "$api_url" | python3 -c '
import json, re, sys

data = json.load(sys.stdin)
x64_url = arm64_url = ""
for item in data.get("data", []):
    if item.get("key") != "downloadcontent":
        continue
    for entry in json.loads(item["value"]):
        if entry.get("downloadtype") != "linuxintegrate":
            continue
        for link in entry.get("links", []):
            arch = link.get("arch")
            pkgs = link.get("packageList") or []
            deb_pkg = next(
                (p for p in pkgs if p.get("type") == "deb" or str(p.get("link", "")).endswith(".deb")),
                None,
            )
            if not deb_pkg:
                continue
            url = deb_pkg.get("link", "")
            if arch == "X64":
                x64_url = url
            elif arch == "ARM64":
                arm64_url = url

if not x64_url or not arm64_url:
    sys.stderr.write("error: failed to locate X64/ARM64 deb URLs in WPS 365 API response\n")
    sys.exit(1)

m_x64 = re.search(r"wps-office_(\d+\.\d+\.\d+\.\d+)\.", x64_url)
m_arm = re.search(r"wps-office_(\d+\.\d+\.\d+\.\d+)\.", arm64_url)
if not m_x64 or not m_arm or m_x64.group(1) != m_arm.group(1):
    sys.stderr.write(f"error: failed to parse matching version from {x64_url} / {arm64_url}\n")
    sys.exit(1)

print(f"{m_x64.group(1)}|{x64_url}|{arm64_url}")
'); then
    yellow "  wpsoffice 检查失败，跳过"
    return 1
  fi

  local new_ver rest new_x64_url new_arm64_url old_ver old_x64_url old_arm64_url
  new_ver="${metadata%%|*}"
  rest="${metadata#*|}"
  new_x64_url="${rest%%|*}"
  new_arm64_url="${rest#*|}"

  old_ver=$(sed -nE 's/^[[:space:]]*version[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "$sources_nix" | head -1)
  old_x64_url=$(sed -nE '/x86_64-linux/,/\};/s/^[[:space:]]*url[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "$sources_nix" | head -1)
  old_arm64_url=$(sed -nE '/aarch64-linux/,/\};/s/^[[:space:]]*url[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "$sources_nix" | head -1)

  if [[ -z "$old_ver" || -z "$old_x64_url" || -z "$old_arm64_url" ]]; then
    yellow "  无法从 ${sources_nix} 解析当前 version 或 url，跳过"
    return 1
  fi

  if [[ "$new_ver" == "$old_ver" && "$new_x64_url" == "$old_x64_url" && "$new_arm64_url" == "$old_arm64_url" ]]; then
    echo "  wpsoffice 已是最新 (${old_ver})"
    return 0
  fi

  if $CHECK_ONLY; then
    yellow "  wpsoffice 有可用更新: ${old_ver} -> ${new_ver}"
    return 0
  fi

  local x64_hash arm64_hash
  if ! x64_hash=$(nix store prefetch-file --json "$new_x64_url" | python3 -c 'import json, sys; print(json.load(sys.stdin)["hash"])'); then
    yellow "  wpsoffice (x86_64-linux) prefetch 失败，跳过"
    return 1
  fi
  if ! arm64_hash=$(nix store prefetch-file --json "$new_arm64_url" | python3 -c 'import json, sys; print(json.load(sys.stdin)["hash"])'); then
    yellow "  wpsoffice (aarch64-linux) prefetch 失败，跳过"
    return 1
  fi

  cat >"$sources_nix" <<EOF
# Updated by ./update.sh wpsoffice (source: WPS 365 Linux API)
{
  version = "${new_ver}";
  x86_64-linux = {
    url = "${new_x64_url}";
    hash = "${x64_hash}";
  };
  aarch64-linux = {
    url = "${new_arm64_url}";
    hash = "${arm64_hash}";
  };
}
EOF

  green "  updated wpsoffice: ${old_ver} -> ${new_ver}"

  if $AUTO_COMMIT; then
    git add "$sources_nix"
    git commit -m "chore(wpsoffice): update ${old_ver} → ${new_ver}"
    green "  committed: chore(wpsoffice): update ${old_ver} → ${new_ver}"
  fi
}

# -----------------------------------------------------------
# 分类 2: Git 分支跟踪包（无 release tag）
# -----------------------------------------------------------
update_git_branch() {
  local pkg="$1"
  local branch="${2:-main}"
  cyan ">>> 检查 $pkg (Git branch=$branch)..."

  if $CHECK_ONLY; then
    refresh_flake_root
    nix-update --flake --version="branch=$branch" "$pkg" 2>&1 | tail -3 || true
  else
    run_nix_update "$pkg" --version="branch=$branch"
  fi
}

# -----------------------------------------------------------
# 分类 3: 需手动更新的包（仅提示）
# -----------------------------------------------------------
manual_only() {
  local pkg="$1"
  local reason="$2"
  yellow ">>> 跳过 $pkg — $reason（需手动更新）"
}

echo ""
green "============================================"
green "  nixpkgs 包版本自动更新"
green "============================================"
echo ""

# --- 执行更新 ---

if [[ -z "$TARGET" ]] || [[ "$TARGET" == "ccline" ]]; then
  update_github_release "ccline"
fi

if [[ -z "$TARGET" ]] || [[ "$TARGET" == "rime-ice" ]]; then
  update_git_branch "rime-ice" "main"
fi

if [[ -z "$TARGET" ]] || [[ "$TARGET" == "elegant-theme" ]]; then
  update_git_branch "elegant-theme" "main"
fi

if [[ -z "$TARGET" ]] || [[ "$TARGET" == "rime-vientiane" ]]; then
  update_github_release "rime-vientiane" --version-regex '^v([0-9]+\.[0-9]+\.[0-9]+)$'
fi

if [[ -z "$TARGET" ]] || [[ "$TARGET" == "rime-vientiane-grammar" ]]; then
  update_rime_vientiane_grammar
fi

if [[ -z "$TARGET" ]] || [[ "$TARGET" == "wpsoffice" ]]; then
  update_wpsoffice
fi

# --- 需手动更新的包 ---
if [[ -z "$TARGET" ]]; then
  echo ""
  cyan "============================================"
  cyan "  以下包不支持自动更新，需手动操作"
  cyan "============================================"
  echo ""
  manual_only "apple-font-pingfang" "字体包，版本号嵌入在 release asset 名称中"
  manual_only "apple-font-pingfang-relaxed" "字体包，版本号嵌入在 release asset 名称中"
  manual_only "apple-font-pingfang-ui" "字体包，版本号嵌入在 release asset 名称中"
  manual_only "apple-font-pingfang-emoji" "字体包，上游发版节奏不规律"
  manual_only "ccs" "本地脚本，无需更新"
  manual_only "screenshot" "本地脚本，无需更新"
fi

echo ""
green "============================================"
green "  更新检查完成"
green "============================================"
echo ""

if $CHECK_ONLY; then
  cyan "提示: 以上为仅检查模式，未实际修改文件。"
  cyan "      去掉 --check 参数以执行实际更新。"
fi
