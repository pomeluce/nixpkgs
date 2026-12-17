{ pkgs, ... }:
let
  rime-vientiane-grammar = pkgs.callPackage ./rime-vientiane/grammar.nix { };
in
{
  apple-font-pingfang = pkgs.callPackage ./apple-font/ttf-pingfang.nix { };
  apple-font-pingfang-relaxed = pkgs.callPackage ./apple-font/ttf-pingfang-relaxed.nix { };
  apple-font-pingfang-ui = pkgs.callPackage ./apple-font/ttf-pingfang-ui.nix { };
  apple-font-pingfang-emoji = pkgs.callPackage ./apple-font/ttf-pingfang-emoji.nix { };
  ccline = pkgs.callPackage ./ccline { };
  ccs = pkgs.callPackage ./scripts/ccs { };
  elegant-theme = pkgs.callPackage ./elegant-theme { };
  rime-ice = pkgs.callPackage ./rime-ice { };
  rime-vientiane = pkgs.callPackage ./rime-vientiane {
    grammar = rime-vientiane-grammar;
  };
  inherit rime-vientiane-grammar;
  screenshot = pkgs.callPackage ./scripts/screenshot { };
  wpsoffice = pkgs.libsForQt5.callPackage ./wpsoffice { };
}
