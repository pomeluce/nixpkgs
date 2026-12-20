# nixpkgs

个人 Nix 包集合 —— 自包含的 Nix flake，提供 overlay 和 packages 两种引入方式。

## 可用包

| 包名                          | 类型 | 描述                                             |
| ----------------------------- | ---- | ------------------------------------------------ |
| `apple-font-pingfang`         | 字体 | Apple 苹方 SC                                    |
| `apple-font-pingfang-relaxed` | 字体 | Apple 苹方 Relaxed                               |
| `apple-font-pingfang-ui`      | 字体 | Apple 苹方 UI                                    |
| `apple-font-pingfang-emoji`   | 字体 | Apple Color Emoji（含 fontconfig）               |
| `ccline`                      | CLI  | CCometixLine —— Rust 终端工具                    |
| `ccs`                         | CLI  | Claude Code Switcher —— 模型配置切换（Nushell）  |
| `elegant-theme`               | 主题 | Elegant GRUB2 主题                               |
| `rime-ice`                    | 数据 | RIME 雾凇拼音输入方案（支持 `.override`）        |
| `rime-vientiane`              | 数据 | RIME 万象拼音 Base 输入方案（支持 `.override`）  |
| `rime-vientiane-grammar`      | 数据 | RIME 万象拼音简体中文 LTS 语法模型               |
| `screenshot`                  | CLI  | 截图工具（wayshot + wl-clipboard + notify-send） |
| `wpsoffice`                   | 应用 | WPS Office 365（deb 重打包，支持 `.override`）   |

## 使用方式

### 方式一：作为 flake packages

```nix
# flake.nix
{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    apkgs ={
      url = "github:pomeluce/nixpkgs";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, apkgs }:
    let
      system = "x86_64-linux";
    in
    {
      # 直接引用
      packages.default = apkgs.packages.${system}.ccline;

      # 或在 devShell 中使用
      devShells.${system}.default = nixpkgs.legacyPackages.${system}.mkShell {
        packages = [
          apkgs.packages.${system}.ccline
        ];
      };
    };
}
```

命令行构建：

```sh
nix build github:pomeluce/nixpkgs#ccline
nix run github:pomeluce/nixpkgs#ccs
```

### 方式二：通过 overlay 混入 nixpkgs

```nix
# flake.nix — NixOS 或 home-manager 配置
{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    apkgs ={
      url = "github:pomeluce/nixpkgs";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, apkgs, ... }:
    {
      nixosConfigurations.myhost = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ({ pkgs, ... }: {
            nixpkgs.overlays = [ apkgs.overlays.default ];
            environment.systemPackages = [
              pkgs.ccline          # 直接用，如同 nixpkgs 原生包
              pkgs.rime-ice
              pkgs.rime-vientiane
            ];
          })
        ];
      };
    };
}
```

#### 在 `fcitx5-rime` 中启用（替换 `rime-data`）

RIME 数据包通过 `fcitx5-rime.override { rimeDataPkgs = ...; }` 引入（直接替换默认的 `pkgs.rime-data`）：

```nix
i18n.inputMethod = {
  enable = true;
  type = "fcitx5";
  fcitx5.addons = [
    (pkgs.fcitx5-rime.override {
      rimeDataPkgs = [ pkgs.rime-vientiane ]; # 或 pkgs.rime-ice / .override 定制包
    })
  ];
};
```

#### `rime-vientiane` 参数化定制（`.override`）

`rime-vientiane` 默认保持纯净上游配置（仅软链挂载 `rime-vientiane-grammar`），可通过 `.override` 按需声明式注入个人习惯：

- `withGrammar ? true` / `grammar ? rime-vientiane-grammar`：是否内置 `wanxiang-lts-zh-hans.gram` 软链
- `inputScheme ? null`：输入方案（如 `"flypy"`、`"zrm"`、`"mspy"` 等），自动生成主方案 `wanxiang.custom.yaml` 以及对应的中英混输 `wanxiang_mixedcode.custom.yaml`、拆分/笔画反查 `wanxiang_reverse.custom.yaml` 的 `wanxiang_algebra` patch（仅对上游 `wanxiang_algebra.yaml` 存在对应转写段落的方案生成，避免非法引用）
- `fuzzyPinyin ? [ ]`：模糊音列表（如 `[ "nl" "en_eng" "z_zh" ]`）
- `reverseStroke ? null`：反查笔画映射（`"hspzn"` / `"hupvd"` / `"hspvd"` / `"hslzy"`；默认 `lxsq` 自动匹配 `"hslzy"`，其余为 `"hspzn"`）
- `switches ? { }`：按开关名精准覆盖 `reset` / `states`（不破坏上游 `switches` 结构）
- `defaultPatch ? { }` / `schemaPatch ? { }` / `mixedcodePatch ? { }` / `reversePatch ? { }`：分别透传写入 `default.custom.yaml`、`wanxiang.custom.yaml`、`wanxiang_mixedcode.custom.yaml`、`wanxiang_reverse.custom.yaml` 的 `patch:`
- `extraFiles ? { }`：额外写入 `$out/share/rime-data/` 的静态文件或字符串

```nix
(pkgs.rime-vientiane.override {
  inputScheme = "flypy";
  switches = {
    ascii_mode = { states = [ "中" "Ａ" ]; reset = 1; };
    emoji = { states = [ "💀" "😄" ]; reset = 1; };
  };
  defaultPatch = {
    "ascii_composer/switch_key/Shift_L" = "clear";
  };
  schemaPatch = {
    "super_tips/tips_key" = "semicolon";
  };
})
```

#### `rime-ice` 参数化定制（`.override`）

`rime-ice` 默认同样保持纯净上游配置，可通过 `.override` 按需声明式生成 `default.custom.yaml` 与各 `<schema>.custom.yaml`：

- `schemas ? null`：启用方案列表（如 `[ "double_pinyin_flypy" ]`，自动生成 `schema_list`）
- `defaultPatch ? { }`：透传写入 `default.custom.yaml` 的 `patch:`
- `schemaSwitches ? { }`：按方案名与开关名精准覆盖 `reset` / `states`（如 `{ double_pinyin_flypy.ascii_mode.reset = 1; }`）
- `schemaPatches ? { }`：按方案名透传写入 `<schema>.custom.yaml` 的 `patch:`
- `extraFiles ? { }`：额外写入 `$out/share/rime-data/` 的静态文件或字符串

> 上游 `rime-ice` 已内置 `select_first_character` / `select_last_character`、`Tab` / `Alt+←→`、`Control+Shift+3/4`、小键盘映射、`emoji.reset = 1` 以及 `save_options` 中的 `search_single_char`，下游只需配置与上游的差异项：

```nix
(pkgs.rime-ice.override {
  schemas = [ "double_pinyin_flypy" ];
  schemaSwitches.double_pinyin_flypy = {
    ascii_mode.reset = 1;
    ascii_punct.reset = 1;
    full_shape.reset = 0;
  };
  defaultPatch = {
    "switcher/hotkeys" = [ "Control+F4" "Control+grave" "Control+Shift+grave" ];
    "ascii_composer/switch_key/Shift_L" = "clear";
    "key_binder/bindings/+" = [
      { when = "paging"; accept = "comma"; send = "Page_Up"; }
      { when = "has_menu"; accept = "period"; send = "Page_Down"; }
      { when = "always"; accept = "Control+comma"; toggle = "full_shape"; }
      { when = "always"; accept = "Control+period"; toggle = "ascii_punct"; }
    ];
  };
})
```

#### `wpsoffice` 参数化定制（`.override`）

`wpsoffice` 打包自 WPS Office 365 Linux 官方 `.deb`（支持 `x86_64-linux` / `aarch64-linux`），结合 AUR `wps-office-365` 与 Nixpkgs `wpsoffice-cn` 的最佳实践，通过 `autoPatchelfHook` 与 `makeWrapper` 封装，支持以下 `.override` 参数：

- `withCloudService ? true`：是否启用 `wpscloudsvr` 云服务后台进程；设为 `false` 将在构建期移除其可执行权限（对应 AUR 置顶说明 `chmod -x wpscloudsvr`）
- `withCompatFonts ? true`：内置 WPS 符号字体（`Symbol` / `Wingdings` / `Wingdings 2` / `Wingdings 3` / `Webdings` / `MT Extra`）并通过独立 fontconfig 将 `宋体`/`SimSun`、`黑体`/`SimHei` 兼容映射到静态版 Noto CJK 字体，同时屏蔽系统 Noto CJK 可变字体及与内置 Qt 5.12 不兼容的 `variable=true` 条目（避免界面与文档字体渲染过细），消除缺失字体提示（同时继承系统与 `~/.config/Kingsoft/fonts/fonts.conf` 配置）
- `disableForceLogin ? true`：启动前及启动后自动将 `~/.config/Kingsoft/Office.conf` 的强制登录项与 `~/.config/Kingsoft/WPSCloud.conf` 的 `forceLoginState` 置为关闭，支持未登录状态下正常编辑
- `forceXcb ? true`：强制使用 `QT_QPA_PLATFORM=xcb` 并取消 `WAYLAND_DISPLAY`（WPS 内置 Qt5 仅含 XCB/Skia 插件，Wayland 桌面建议保持默认；已补齐 `libXcursor.so.1` 动态依赖以跟随系统鼠标主题）
- `appComponentMode ? null`：可选 `"prome_independ"`（独立组件窗口）或 `"prome_fushion"`（整合模式）；指定时会在启动前同步写入 `~/.config/Kingsoft/Office.conf` 的 `AppComponentMode` 以避免文件管理器打开文档时二进制与启动脚本模式不一致导致直接退出，默认 `null` 遵循 `~/.config/Kingsoft/Office.conf`（同时修复了上游启动脚本解析 `[6.0]` 段落与处理 `file://` URI 的缺陷）

```nix
(pkgs.wpsoffice.override {
  withCloudService = false;
  appComponentMode = "prome_independ";
})
```

### 方式三：本地开发

```nix
apkgs.url = "path:/home/user/dev/nixpkgs";
```

修改后运行 `nix flake lock --update-input apkgs` 刷新。

## 结构

```
nixpkgs/
├── flake.nix          # 入口：packages + overlays.default
├── update.sh          # 自动更新脚本
├── pkgs/
│   ├── default.nix    # 包集定义，接受 { pkgs, ... }
│   ├── apple-font/     # 苹果字体四件套
│   ├── ccline/         # CCometixLine
│   ├── elegant-theme/  # GRUB2 主题
│   ├── rime-ice/       # 雾凇拼音
│   ├── rime-vientiane/ # 万象拼音（Base + LTS 语法模型）
│   ├── scripts/        # Nushell 脚本工具
│   └── wpsoffice/      # WPS Office
└── LICENSE
```

## 版本更新

### 自动更新（推荐）

使用 `update.sh` 脚本一键检查并更新所有可自动更新的包：

```sh
# 仅检查可用更新（不修改文件）
./update.sh --check

# 更新所有可自动更新的包
./update.sh

# 只更新指定包
./update.sh ccline

# 更新后自动 git commit（Conventional Commits 格式）
./update.sh --commit
```

`--commit` 会自动生成符合 [Conventional Commits](https://www.conventionalcommits.org) 规范的提交信息：

```
chore(ccline): update 1.1.1 → 1.1.2
chore(rime-ice): update 08e5594 → 6810e89
```

脚本依赖 [`nix-update`](https://github.com/Mic92/nix-update)（≥ 1.16.0）：

```sh
nix shell nixpkgs#nix-update
```

### 更新策略概览

| 包名                     | 更新源                              | 自动化                                                             |
| ------------------------ | ----------------------------------- | ------------------------------------------------------------------ |
| `ccline`                 | GitHub Release                      | ✅ `nix-update --flake`                                            |
| `rime-ice`               | Git main branch                     | ✅ `nix-update --flake --version=branch=main`                      |
| `rime-vientiane`         | GitHub Release                      | ✅ `nix-update --flake --version-regex '^v([0-9]+\.[0-9]+\.[0-9]+)$'` |
| `rime-vientiane-grammar` | GitHub LTS Asset Digest             | ✅ `./update.sh rime-vientiane-grammar`                            |
| `elegant-theme`          | Git main branch                     | ✅ `nix-update --flake --version=branch=main`                      |
| `apple-font-*`           | GitHub Release（版本在 asset 名中） | ❌ 手动                                                            |
| `wpsoffice`              | WPS 365 Linux 下载策略 API          | ✅ `./update.sh wpsoffice`                                         |
| `ccs` / `screenshot`     | 本地脚本                            | — 无需更新                                                         |

### 手动更新字体包

```sh
# 1. 检查上游 release
#    https://github.com/witt-bit/applePingFangFonts/releases

# 2. 修改对应 .nix 文件中的 version 和 sha256
#    pkgs/apple-font/ttf-pingfang.nix

# 3. 获取新 hash
nix-build -A apple-font-pingfang 2>&1 | grep 'got:'
# 或
nix flake prefetch --json 2>&1
```

### 更新 WPS Office 365

```sh
# 仅检查上游 WPS 365 是否有新版本（不下载 deb）
./update.sh --check wpsoffice

# 自动拉取最新 URL 与 SRI hash 并更新 pkgs/wpsoffice/sources.nix
./update.sh wpsoffice

# 本地构建验证（unfree 许可证）
NIXPKGS_ALLOW_UNFREE=1 nix build --impure '.#wpsoffice' --no-link
```

## GitHub Actions 自动更新

仓库配置了两个 GitHub Actions 流水线，实现自动化更新和验证。

> **首次使用前**，需在 repo **Settings → Actions → General → Workflow permissions** 中：
>
> - 勾选 **"Allow GitHub Actions to create and approve pull requests"**
> - 将 **"Read and write permissions"** 设为默认

### 定时自动更新（`.github/workflows/update.yml`）

每天 UTC 6:00 自动执行，也可手动触发：

1. 运行 `./update.sh` 检测并应用更新
2. `nix flake check` 评估验证
3. `nix build` 对每个更新包执行构建，验证 hash 正确性
4. 通过后自动创建 PR（branch: `ci/auto-update`）

手动触发：GitHub → Actions → Auto Update → Run workflow，可指定 `package` 参数只更新单个包。

### PR 构建验证（`.github/workflows/build-check.yml`）

对任何修改 `pkgs/` 目录的 PR 自动执行：

1. `nix flake check` 评估所有 derivation
2. 找出 PR 涉及的包，逐个 `nix build` 验证

> **注意：** 字体包和 WPS Office（unfree license）在 CI 中跳过构建，需本地验证。

## 测试验证

> **`nix build` 和 `nix run` 不会安装任何东西到系统。**  
> 产物只写入 `/nix/store/` 并由 GC 管理，`build` 仅在当前目录创建一个 `result` 符号链接，`run` 临时执行后即退出。真正「安装」需要 `nix profile install` 或在 NixOS/home-manager 配置中声明。

### 快速检查（推荐每次更新后执行）

```sh
# 1. 评估所有包（确认 derivation 合法）
nix flake check

# 1b. 字体包有 unfree 许可证，需要：
NIXPKGS_ALLOW_UNFREE=1 nix flake check --impure

# 2. 构建指定包
nix build '.#ccline'

# 3. 试运行 CLI 类包
nix run '.#ccline' -- --version
```

### 完整验证流程

每次更新版本后，建议按以下顺序验证：

```sh
# === 阶段 1: 评估 ===
# 确保所有 derivation 能正常求值
NIXPKGS_ALLOW_UNFREE=1 nix flake check --impure

# === 阶段 2: 构建 ===
# 逐个构建包（首次或 hash 变更时需要下载依赖，耗时较长）
nix build '.#ccline'                 # Rust 包，有 cargoHash
nix build '.#elegant-theme'          # GRUB 主题
nix build '.#rime-ice'               # RIME 雾凇拼音数据包
nix build '.#rime-vientiane-grammar' # 万象拼音 LTS 语法模型
nix build '.#rime-vientiane'         # RIME 万象拼音数据包
nix build '.#wpsoffice'              # deb 重打包（需 --impure）
nix build '.#screenshot'             # Nushell 脚本
nix build '.#ccs'                    # Nushell 脚本

# === 阶段 3: 功能验证 ===
# 手动验证 CLI 功能：
nix run '.#ccline'                        # 检查状态栏输出
nix run '.#ccs' use-model                 # 检查模型切换
nix run '.#screenshot' -- --help           # 检查截图帮助

# RIME 数据包验证安装内容：
ls "$(nix build '.#rime-ice' --print-out-paths --no-link)"/share/rime-data/
ls -la "$(nix build '.#rime-vientiane' --print-out-paths --no-link)"/share/rime-data/

# GRUB 主题验证主题文件：
nix build '.#elegant-theme' --print-out-paths
ls "$(nix build '.#elegant-theme' --print-out-paths --no-link)"/grub/themes/

# === 阶段 4: 清理 ===
# 验证完成后清理构建缓存
nix store gc --dry-run    # 先看会删什么
nix store gc              # 实际清理
```

### 针对特定包类型的注意事项

**Rust 包（`ccline`）：**

- `cargoHash` 变化时同理，用空字符串构建获取新 hash

**字体包：**

- 字体文件较大（数百 MB），构建和下载耗时较长
- 只需检查文件是否正确安装到 `share/fonts/`

**RIME 数据包（`rime-ice` / `rime-vientiane`）：**

- 默认保持纯净上游配置，建议在下游通过 `.override` 传入个人习惯（生成的 `*.custom.yaml` 在构建期写出）
- 在 `fcitx5-rime` 中通过 `rimeDataPkgs` 直接替代默认 `pkgs.rime-data` 使用，避免全局 `default.yaml` 冲突
- `rime-vientiane` 通过软链挂载独立包 `rime-vientiane-grammar`（约 366 MB），调整 `.override` 参数或升级方案版本时不会重复下载语法模型
- Nix Store 中所有文件的时间戳均固定为 `1970-01-01`，`librime` 可能因 mtime 仍为 `0` 而跳过重建缓存；调整 `.override` 参数后若未生效，建议清理用户目录下的 `build/`（如 `rm -rf ~/.local/share/fcitx5/rime/build`）再重新部署

**WPS Office：**

- 打包参考 AUR `wps-office-365` 与 Nixpkgs `wpsoffice-cn`，已剔除过时内置动态库（`libjpeg`/`libstdc++`/`libgcc_s`/`libdbus-1`/`libodbc*`/`libbz2`/`libpeony*`），无需全局注入 `LD_LIBRARY_PATH`
- 启动脚本已自动兼容 fcitx/fcitx5（`QT_IM_MODULE=fcitx`）、自定义 `~/.config/Kingsoft/fonts/fonts.conf`、只读 `Office.conf` 以及 `[6.0]` 配置解析容错
- 若从旧版 `12.8.x` 升级后出现无法启动或强制登录提示，可先清理 `~/.config/Kingsoft/` 后重试，或在 `.override` 中设置 `appComponentMode = "prome_independ"`
- 构建需设置 `NIXPKGS_ALLOW_UNFREE=1`（CI 中会跳过 unfree 包构建，需本地验证）
