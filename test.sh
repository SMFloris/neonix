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
{ source, pkgs ? import <nixpkgs> {}, health ? true }:
let
  neonix = import (source + "/neonix.nix") {
    inherit pkgs;
    inherit (pkgs) lib;
    packageSets = { inherit pkgs; custom.nested.tool = pkgs.hello; };
    configPath = ./config;
    package = pkgs.neovim-unwrapped;
    packageManagers.npm.enable = true;
    healthCheck.enable = health;
    extraPackages = [pkgs.hello (pkgs.writeShellScriptBin "neonix-custom" "echo custom")];
  };
in { inherit (neonix) nvim-env nvim-config nvim-wrapped; }
NIX
build() {
  nix-build "$tmp" --arg source "$PWD" -A "$1" -o "$tmp/$1"
}
build nvim-env
build nvim-config
build nvim-wrapped
test -f "$tmp/nvim-config/lua/neonix/health.lua"
nix-build "$tmp" --arg source "$PWD" --arg health false -A nvim-config -o "$tmp/without-health"
test ! -e "$tmp/without-health/lua/neonix/health.lua"
test -f "$tmp/without-health/lua/neonix/progress.lua"
test -x "$tmp/nvim-env/bin/hello"
test "$("$tmp/nvim-env/bin/neonix-custom")" = custom
test ! -e "$tmp/nvim-config/.git"
cmp "$tmp/config/asset with spaces" "$tmp/nvim-config/asset with spaces"
test "$(grep -c '^-- /nix/store/' "$tmp/nvim-config/init.lua")" = 2
grep -Fx -- '-- ${pkgs.hello}' "$tmp/nvim-config/init.lua"
grep -Fx -- '-- ${unknown.value}' "$tmp/nvim-config/init.lua"
# Exercise the generated installer offline using a recording npm executable.
mkdir -p "$tmp/npm-config"
cat > "$tmp/npm-config/init.lua" <<'LUA'
return '${npm.@example/tool@1.2.3}/bin/tool'
-- ${npm.@example/tool}
-- ${npm.name.with.dots}
-- $${npm.not-installed}
-- ${cargo.ripgrep}
-- ${composer.phpstan/phpstan}
-- ${nuget.Newtonsoft.Json}
-- ${luarocks.luasocket}
LUA
cat > "$tmp/npm.nix" <<'NIX'
{source, pkgs ? import <nixpkgs> {}, disabled ? false}:
let
  fakeNpm = pkgs.writeShellScriptBin "npm" ''
    printf '%s\n' "$@" >> "$NPM_CONFIG_PREFIX/calls"
    if [[ "$*" == *name.with.dots@latest* ]]; then
      echo '{"name":"name.with.dots","version":"3.0.0"}' > "$NPM_CONFIG_PREFIX/lib/node_modules/name.with.dots/package.json"
      exit 0
    fi
    mkdir -p "$NPM_CONFIG_PREFIX/lib/node_modules/@example/tool"
    echo '{"name":"@example/tool","version":"1.2.3"}' > "$NPM_CONFIG_PREFIX/lib/node_modules/@example/tool/package.json"
  '';
  node = pkgs.runCommand "test-node" {} ''
    mkdir -p "$out/bin"
    ln -s ${pkgs.nodejs}/bin/node "$out/bin/node"
    ln -s ${fakeNpm}/bin/npm "$out/bin/npm"
  '';
in import (source + "/neonix.nix") {
  inherit pkgs;
  inherit (pkgs) lib;
  configPath = ./npm-config;
  stateHome = toString ./. + "/test state";
  package = pkgs.neovim-unwrapped;
  packageManagers.npm = { enable = !disabled; package = node; };
  ensureInstalled = [ "npm.@example/tool@1.2.3" ];
}
NIX
prefix="$tmp/test state/neonix/npm"
mkdir -p "$prefix/lib/node_modules/"{name.with.dots,@example/tool,manual}
echo '{"name":"name.with.dots","version":"2.0.0"}' > "$prefix/lib/node_modules/name.with.dots/package.json"
echo '{"name":"@example/tool","version":"1.0.0"}' > "$prefix/lib/node_modules/@example/tool/package.json"
touch "$prefix/lib/node_modules/manual/keep"
npmBuild() {
  nix-build "$tmp/npm.nix" --arg source "$PWD" -A "$1" -o "$tmp/npm-$1" "${@:2}"
}
npmBuild nvim-config
npmBuild installer
grep -F -- "$prefix/bin/tool" "$tmp/npm-nvim-config/init.lua"
grep -F -- '${npm.not-installed}' "$tmp/npm-nvim-config/init.lua"
"$tmp/npm-installer"
progress="$tmp/test state/neonix/install-progress.json"
grep -q '"state":"done","total":1,"completed":1' "$progress"
cp "$progress" "$tmp/previous"
"$tmp/npm-installer" --status > /dev/null
"$tmp/npm-installer"
cmp "$tmp/previous" "$progress"
test "$(grep -cFx '@example/tool@1.2.3' "$prefix/calls")" = 1
grep -Fx -- '--ignore-scripts' "$prefix/calls"
if grep -F 'name.with.dots' "$prefix/calls"; then exit 1; fi
test -e "$prefix/lib/node_modules/manual/keep"
cat > "$tmp/health.lua" <<'LUA'
local health = require("neonix.health")
local warnings = {}
vim.health.start = function() end
vim.health.info = function() end
vim.health.ok = function(msg) assert(not msg:find("disabled", 1, true)) end
vim.health.error = error
vim.health.warn = function(msg) table.insert(warnings, msg) end
health.check()
local output = table.concat(warnings, "\n")
for _, manager in ipairs({"cargo", "composer", "nuget", "luarocks"}) do
  assert(output:find(manager .. " is disabled", 1, true), output)
end
assert(output:find("init.lua:5", 1, true))
local disabled = vim.env.DISABLED == "true"
assert(#warnings == (disabled and 6 or 4), output)
assert(health.list("@example/tool"):find(disabled and "disabled" or "1.2.3", 1, true))
assert(vim.fn.executable(vim.env.NEONIX_PROFILE .. "/neonix-tools") == (disabled and 0 or 1))
LUA
cat > "$tmp/update.lua" <<'LUA'
local message
vim.notify = function(text) message = text end
local ok, err = pcall(function()
  vim.cmd("NeonixUpdate")
  assert(vim.wait(10000, function() return message ~= nil end), "Update timed out")
  assert(message == (vim.env.DISABLED == "true" and "No enabled third-party packages declared"
    or "Checked 1 · Updated 1"), message)
end)
if not ok then print(err) vim.cmd("cquit") end
vim.cmd("qa!")
LUA
mkdir -p "$tmp/xdg-npm"
ln -s "$tmp/npm-nvim-config" "$tmp/xdg-npm/nvim"
for disabled in false true; do
  npmBuild nvim-config --arg disabled "$disabled"
  npmBuild nvim-wrapped --arg disabled "$disabled"
  grep -F -- "$prefix/bin/tool" "$tmp/npm-nvim-config/init.lua"
  DISABLED="$disabled" XDG_CONFIG_HOME="$tmp/xdg-npm" XDG_STATE_HOME="$tmp/test state" \
    timeout 15 "$tmp/npm-nvim-wrapped/bin/nvim" --headless -i NONE -l "$tmp/health.lua"
  DISABLED="$disabled" XDG_CONFIG_HOME="$tmp/xdg-npm" XDG_STATE_HOME="$tmp/test state" \
    timeout 15 "$tmp/npm-nvim-wrapped/bin/nvim" --headless -i NONE "+luafile $tmp/update.lua"
done
test "$(grep -cFx '@example/tool@1.2.3' "$prefix/calls")" = 1
test "$(grep -cFx 'name.with.dots@latest' "$prefix/calls")" = 1
if grep -E 'manual|@example/tool@latest' "$prefix/calls"; then exit 1; fi
echo '${npm.@example/tool@2.0.0}' > "$tmp/npm-config/.packages"
if npmBuild installer 2>"$tmp/errors"; then exit 1; fi
grep -F 'conflicting global npm versions' "$tmp/errors"
echo '${npm.foo@file:/tmp/foo}' > "$tmp/npm-config/.packages"
if npmBuild installer 2>"$tmp/errors"; then exit 1; fi
grep -F '.packages:1: expected npm.name' "$tmp/errors"

export HOME="$tmp/home" XDG_STATE_HOME="$tmp/test state" XDG_CONFIG_HOME="$tmp/xdg"
mkdir -p "$HOME" "$XDG_CONFIG_HOME"
ln -s "$tmp/nvim-config" "$XDG_CONFIG_HOME/nvim"
mkdir "$tmp/xdg-off"
ln -s "$tmp/without-health" "$tmp/xdg-off/nvim"
XDG_CONFIG_HOME="$tmp/xdg-off" timeout 15 "$tmp/nvim-wrapped/bin/nvim" --headless -i NONE \
  '+lua if vim.fn.exists(":NeonixWhy") ~= 2 or not require("neonix.packages").list("neonix-custom"):find("extraPackages") then vim.cmd("cquit") end' +qa
cat > "$tmp/check.lua" <<'LUA'
assert(vim.fn.exepath("hello") == vim.env.NEONIX_PROFILE .. "/bin/hello")
assert(vim.trim(vim.fn.system({"npm", "config", "get", "prefix"})) == vim.env.XDG_STATE_HOME .. "/neonix/npm")
assert(require("neonix.health").list("custom.nested.tool"):find("init.lua:1", 1, true))

local progress = require("neonix.progress")
local file = vim.env.XDG_STATE_HOME .. "/progress.json"
vim.fn.mkdir(vim.env.XDG_STATE_HOME, "p")
local function publish(state, completed)
  vim.fn.writefile({vim.json.encode({
    pid = vim.fn.getpid(), total = 2, completed = completed, state = state,
    size = 1, manager = "cargo", name = "example",
  })}, file)
end

local editor = vim.api.nvim_get_current_win()
local function display()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if win ~= editor then
      assert(not vim.api.nvim_win_get_config(win).focusable)
      return table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false))
    end
  end
  return ""
end

publish("installing", 0)
progress.watch(file)
assert(vim.wait(1500, function() return display():find("0/2", 1, true) end))
assert(vim.api.nvim_get_current_win() == editor)
publish("installing", 1)
assert(vim.wait(1500, function() return display():find("1/2", 1, true) end))
publish("done", 2)
assert(vim.wait(1500, function() return display():find("2/2", 1, true) end))
assert(vim.wait(2000, function() return display() == "" end))
LUA
timeout 15 "$tmp/nvim-wrapped/bin/nvim" --headless -i NONE -l "$tmp/check.lua"
echo "Neonix tests passed"
