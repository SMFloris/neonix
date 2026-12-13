#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/config/.git"
printf '%s\n' '-- ${custom.nested.tool}' '-- ${pkgs.hello}' '-- $${pkgs.hello}' '-- ${unknown.value}' > "$tmp/config/init.lua"
printf 'a\0b' > "$tmp/config/asset with spaces"
echo '${pkgs.noSuchPackage}' > "$tmp/config/.git/ignored.lua"
cat > "$tmp/default.nix" <<'NIX'
{ source, pkgs ? import <nixpkgs> {} }:
let
  neonix = import (source + "/neonix.nix") {
    inherit pkgs;
    inherit (pkgs) lib;
    packageSets = { inherit pkgs; custom.nested.tool = pkgs.hello; };
    nvimConfigPath = ./config;
    nvimPackage = pkgs.neovim-unwrapped;
    extraPackages = [pkgs.hello];
  };
in { inherit (neonix) nvim-env nvim-config nvim-wrapped; }
NIX
build() {
  nix-build "$tmp" --arg source "$PWD" -A "$1" -o "$tmp/$1"
}
build nvim-env
build nvim-config
build nvim-wrapped
test -x "$tmp/nvim-env/bin/hello"
test ! -e "$tmp/nvim-config/.git"
cmp "$tmp/config/asset with spaces" "$tmp/nvim-config/asset with spaces"
test "$(grep -c '^-- /nix/store/' "$tmp/nvim-config/init.lua")" = 2
grep -Fx -- '-- ${pkgs.hello}' "$tmp/nvim-config/init.lua"
grep -Fx -- '-- ${unknown.value}' "$tmp/nvim-config/init.lua"
export HOME="$tmp/home" XDG_STATE_HOME="$tmp/test state" XDG_CONFIG_HOME="$tmp/xdg"
mkdir -p "$HOME" "$XDG_CONFIG_HOME"
ln -s "$tmp/nvim-config" "$XDG_CONFIG_HOME/nvim"
cat > "$tmp/check.lua" <<'LUA'
assert(vim.fn.exepath("hello") == vim.env.NEONIX_PROFILE .. "/bin/hello")
assert(vim.trim(vim.fn.system({"npm", "config", "get", "prefix"})) == vim.env.XDG_STATE_HOME .. "/neonix/npm")
assert(require("neonix.health").list("custom.nested.tool"):find("init.lua:1", 1, true))
LUA
timeout 15 "$tmp/nvim-wrapped/bin/nvim" --headless -i NONE -l "$tmp/check.lua"
echo "Neonix tests passed"
