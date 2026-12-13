#!/usr/bin/env bash
# Real CLIs and local package sources. No public registries needed.
set -euo pipefail
cd "$(dirname "$0")"
src=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir fixture
cat > fixture/.packages <<'PACKAGES'
${cargo.neonix-test@1.2.3}
${composer.test/neonix@1.2.3}
${nuget.Neonix.Test@1.2.3}
${luarocks.neonix-test@1.2.3-1}
${cargo.neonix-test}
PACKAGES
cat > fixture/init.lua <<'LUA'
return { '${cargo.neonix-test}/bin/neonix-test', '${composer.test/neonix}/vendor/bin/demo' }
LUA
cat > default.nix <<'NIX'
{source, pkgs ? import <nixpkgs> {}}:
let
  neonix = import (source + "/neonix.nix") {
    inherit pkgs;
    inherit (pkgs) lib;
    configPath = ./fixture;
    stateHome = toString ./. + "/test state";
    package = pkgs.neovim-unwrapped;
    packageManagers = {
      cargo.enable = true;
      composer.enable = true;
      nuget.enable = true;
      luarocks.enable = true;
    };
  };
in {
  inherit (neonix) installer nvim-config nvim-wrapped;
  tools = pkgs.buildEnv {
    name = "neonix-fixtures";
    paths = [pkgs.nuget pkgs.luajitPackages.luarocks];
    pathsToLink = ["/bin"];
  };
}
NIX
for attr in tools installer nvim-config nvim-wrapped; do
  nix-build default.nix --arg source "$src" -A "$attr" -o "$attr"
done

# Build a second generation with the same packages unpinned.
sed -i 's/@1.2.3\(-1\)\?//g' fixture/.packages
nix-build default.nix --arg source "$src" -A installer -o update

export HOME="$tmp/home" XDG_DATA_HOME="$tmp/home/.local/share" XDG_CONFIG_HOME="$tmp/home/.config"
export XDG_CACHE_HOME="$tmp/cache" CARGO_NET_OFFLINE=true COMPOSER_DISABLE_NETWORK=1
export LUAROCKS_CONFIG="$tmp/rocks.lua"
root="$tmp/test state/neonix"
mkdir -p "$root"/{cargo,composer} neonix-test-1.2.3/src registry/index/ne/on php-src nu-feed rocks \
  "$HOME/.config/NuGet" "$HOME/.nuget/NuGet"
ln -s "$tmp/nvim-config" "$XDG_CONFIG_HOME/nvim"

echo 'fn main(){println!("ok");}' > neonix-test-1.2.3/src/main.rs
printf '[package]\nname="neonix-test"\nversion="1.2.3"\nedition="2021"\n' > neonix-test-1.2.3/Cargo.toml
tar -czf registry/neonix-test-1.2.3.crate neonix-test-1.2.3
checksum=$(sha256sum registry/*.crate | cut -d' ' -f1)
echo '{"name":"neonix-test","vers":"1.2.3","deps":[],"cksum":"'"$checksum"'","features":{},"yanked":false}' > registry/index/ne/on/neonix-test
printf '[source.crates-io]\nreplace-with = "local"\n[source.local]\nlocal-registry = "%s/registry"\n' "$tmp" > "$root/cargo/config.toml"
touch "$root/cargo/.crates2.json"

echo '{"name":"test/neonix","version":"1.2.3","description":"local test","bin":["demo"]}' > php-src/composer.json
printf '#!/usr/bin/env php\n<?php echo "ok";\n' > php-src/demo
echo '{"repositories":[{"type":"path","url":"'"$tmp"'/php-src"},{"packagist.org":false}]}' > "$root/composer/composer.json"

cat > Neonix.Test.nuspec <<'XML'
<package>
  <metadata><id>Neonix.Test</id><version>1.2.3</version><authors>Test</authors><description>Test</description></metadata>
  <files><file src="php-src/demo" target="tools/" /></files>
</package>
XML
echo '<configuration><packageSources><clear/><add key="local" value="'"$tmp"'/nu-feed" /></packageSources></configuration>' > NuGet.Config
cp NuGet.Config "$HOME/.config/NuGet/"
cp NuGet.Config "$HOME/.nuget/NuGet/"
tools/bin/nuget pack Neonix.Test.nuspec -OutputDirectory nu-feed

echo 'rocks_servers={"file://'"$tmp"'/rocks"}' > rocks.lua
cat > rocks/neonix-test-1.2.3-1.rockspec <<ROCK
package="neonix-test"
version="1.2.3-1"
source={url="file://$tmp/hello.lua"}
build={type="builtin",modules={hello="hello.lua"}}
ROCK
echo 'return true' > hello.lua
tools/bin/luarocks-admin make_manifest rocks

./installer
./installer > second.log 2>&1
test ! -s second.log
grep -F "$root/cargo/bin/neonix-test" nvim-config/init.lua
grep -F "$root/composer/vendor/bin/demo" nvim-config/init.lua
cat > check.lua <<'LUA'
local health = require("neonix.health")
for _, manager in ipairs({"cargo","composer","luarocks","nuget"}) do
  assert(vim.fn.executable(manager) == 1, manager)
  assert(health.list(manager .. "."):find("  1.2.3", 1, true), manager)
end
assert(require("hello"))
assert(vim.trim(vim.fn.system({"neonix-test"})) == "ok")
assert(vim.trim(vim.fn.system({"demo"})) == "ok")
LUA
timeout 30 ./nvim-wrapped/bin/nvim --headless -i NONE -l check.lua
./installer --update | grep -F 'No unpinned'
# Publish the next version to each local package source.
cp -r neonix-test-1.2.3 neonix-test-1.2.4
sed -i 's/1.2.3/1.2.4/' neonix-test-1.2.4/Cargo.toml
tar -czf registry/neonix-test-1.2.4.crate neonix-test-1.2.4
next=$(sha256sum registry/neonix-test-1.2.4.crate | cut -d' ' -f1)
sed "s/1.2.3/1.2.4/;s/$checksum/$next/" registry/index/ne/on/neonix-test > next.json
cat next.json >> registry/index/ne/on/neonix-test
sed -i 's/1.2.3/1.2.4/' php-src/composer.json Neonix.Test.nuspec
tools/bin/nuget pack Neonix.Test.nuspec -OutputDirectory nu-feed
sed 's/1.2.3-1/1.2.4-1/' rocks/neonix-test-1.2.3-1.rockspec > rocks/neonix-test-1.2.4-1.rockspec
tools/bin/luarocks-admin make_manifest rocks
./update --update
./update --status > versions
cat versions
test "$(grep -o '"actual":"1.2.4' versions | wc -l)" = 4
echo "Manager tests passed"
