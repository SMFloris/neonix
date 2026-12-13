{
  pkgs,
  lib,
  packageSets ? {inherit pkgs;},
  ensureInstalled ? [],
  extraPackages ? [],
  nvimPackage ? pkgs.neovim,
  nvimConfigPath,
  nvimProfileName ? "neonix",
  impureNpmPackage ? pkgs.nodejs,
  impureCargoPackage ? null,
  impureNugetPackage ? null,
  impureComposerPackage ? null,
  impureLuaRocksPackage ? null,
  textExtensions ? [".lua" ".vim" ".json" ".toml" ".yaml" ".yml" ".fnl" ".scm" ".packages"],
  excludeNames ? [".git" ".cache" "node_modules"],
}:
assert lib.assertMsg (builtins.match "[A-Za-z0-9_-][A-Za-z0-9._-]*" nvimProfileName != null) "Invalid Neonix profile name"; let
  collect = path: prefix:
    lib.concatLists (lib.mapAttrsToList (
      name: kind: let
        abs = path + "/${name}";
        rel = prefix + name;
      in
        if builtins.elem name excludeNames
        then []
        else if builtins.elem rel ["lua/neonix/health.lua" "plugin/neonix.lua"]
        then throw "Neonix: ${rel} is reserved for diagnostics"
        else if kind == "directory"
        then collect abs "${rel}/"
        else if kind != "regular"
        then throw "Neonix: unsupported ${kind} at ${rel}, exclude it or use a regular file"
        else [
          {
            inherit abs rel;
            rewrite = lib.any (suffix: lib.hasSuffix suffix name) textExtensions;
          }
        ]
    ) (builtins.readDir path));

  files = collect nvimConfigPath "";
  resolve = origin: ref: let
    keys = lib.splitString "." ref;
    fail = msg: throw "Neonix: ${origin}: ${msg} '${ref}'";
    drv = lib.attrByPath keys (fail "unknown package") packageSets;
  in
    if builtins.length keys < 2 || builtins.elem "" keys
    then fail "invalid reference"
    else if !lib.isDerivation drv
    then fail "expected a package for"
    else drv;

  # Split each line once. Unknown roots are ordinary Lua or shell strings.
  parseLine = rel: line: value: let
    parts = builtins.split ''([$]?[$][{]([^}]+)[}])'' value;
    parse = part:
      if builtins.isString part
      then {text = part;}
      else let
        token = builtins.head part;
        ref = builtins.elemAt part 1;
        keys = lib.splitString "." ref;
        origin = "${rel}:${toString line}";
      in
        if lib.hasPrefix "$$" token
        then {text = lib.removePrefix "$" token;}
        else if builtins.length keys < 2 || !(builtins.hasAttr (builtins.head keys) packageSets)
        then {text = token;}
        else let
          drv = resolve origin ref;
        in {
          inherit ref origin drv;
          text = toString drv;
        };
  in
    map parse parts;

  process = f: let
    lines = lib.splitString "\n" (builtins.readFile f.abs);
    parsed = lib.imap1 (parseLine f.rel) lines;
    refs = builtins.filter (part: part ? drv) (lib.concatLists parsed);
    content = lib.concatMapStringsSep "\n" (lib.concatMapStrings (part: part.text)) parsed;
  in
    if !f.rewrite
    then
      f
      // {
        refs = [];
        src = builtins.path {
          path = f.abs;
          name = "neonix-asset";
        };
      }
    else
      f
      // {
        inherit refs;
        src = pkgs.writeText "neonix-text" content;
      };

  processed = map process files;
  references =
    lib.concatMap (f: f.refs) processed
    ++ map (ref: {
      inherit ref;
      origin = "ensureInstalled";
      drv = resolve "ensureInstalled" ref;
    })
    ensureInstalled
    ++ map (drv: {
      ref = lib.getName drv;
      origin = "extraPackages";
      inherit drv;
    })
    extraPackages;
  packages = lib.unique (map (r: r.drv) references);
  manifest = pkgs.writeText "neonix.json" (builtins.toJSON (map (r: {
      inherit (r) ref origin;
      path = toString r.drv;
      version = r.drv.version or null;
    })
    references));

  env = pkgs.buildEnv {
    name = "${nvimProfileName}-env";
    paths = packages;
    pathsToLink = ["/bin"];
    postBuild = ''
      mkdir -p "$out/bin"
      ln -s ${manifest} "$out/manifest-neonix.json"
    '';
  };

  managers = lib.filterAttrs (_: pkg: pkg != null) {
    npm = impureNpmPackage;
    cargo = impureCargoPackage;
    composer = impureComposerPackage;
    nuget = impureNugetPackage;
    luarocks = impureLuaRocksPackage;
  };
  state =
    ''
      export NEONIX_STATE="''${XDG_STATE_HOME:-$HOME/.local/state}/${nvimProfileName}"
      export NEONIX_PROFILE=${env}
    ''
    + lib.optionalString (managers ? npm) ''
      export NPM_CONFIG_PREFIX="$NEONIX_STATE/npm"
      export NODE_PATH="$NPM_CONFIG_PREFIX/lib/node_modules"
      export PATH="$NPM_CONFIG_PREFIX/bin:$PATH"
    ''
    + lib.optionalString (managers ? cargo) ''
      export CARGO_HOME="$NEONIX_STATE/cargo"
      export RUSTUP_HOME="$NEONIX_STATE/rustup"
      export PATH="$CARGO_HOME/bin:$PATH"
    ''
    + lib.optionalString (managers ? composer) ''
      export COMPOSER_HOME="$NEONIX_STATE/composer"
      export PATH="$COMPOSER_HOME/vendor/bin:$PATH"
    ''
    + lib.optionalString (managers ? nuget) ''
      export NUGET_PACKAGES="$NEONIX_STATE/nuget"
    ''
    + lib.optionalString (managers ? luarocks) ''
      export PATH="$NEONIX_STATE/luarocks/bin:$PATH"
    '';

  wrappers = lib.mapAttrsToList (name: pkg:
    pkgs.writeShellScriptBin name ''
      ${state}
      exec ${pkg}/bin/${name} ${lib.optionalString (name == "luarocks") ''--tree="$NEONIX_STATE/luarocks"''} "$@"
    '')
  managers;
  path = lib.makeBinPath (wrappers ++ [env] ++ lib.optional (managers ? npm) managers.npm);
  wrappedNvimBin = pkgs.writeShellScriptBin "nvim" ''
    ${state}
    export PATH="${path}:$PATH"
    exec ${nvimPackage}/bin/nvim "$@"
  '';
in {
  nvim-env = env;
  nvim-config = pkgs.runCommand "rewritten-nvim-config" {} ''
    mkdir -p "$out/lua/neonix" "$out/plugin"
    install -m644 ${./neonix.lua} "$out/lua/neonix/health.lua"
    cat > "$out/plugin/neonix.lua" <<'LUA'
    vim.api.nvim_create_user_command("NeonixPackages", function()
      print(require("neonix.health").list())
    end, {})
    vim.api.nvim_create_user_command("NeonixWhy", function(opts)
      print(require("neonix.health").list(opts.args))
    end, { nargs = 1 })
    LUA
    ${lib.concatMapStrings (f: ''
        install -Dm644 ${f.src} "$out"/${lib.escapeShellArg f.rel}
      '')
      processed}
  '';
  nvim-wrapped = pkgs.symlinkJoin {
    name = "${nvimPackage.pname or "neovim"}-${nvimPackage.version or "wrapped"}";
    paths = [nvimPackage];
    postBuild = ''
      ln -sfn ${wrappedNvimBin}/bin/nvim "$out/bin/nvim"
    '';
    lua = nvimPackage.lua;
    meta = nvimPackage.meta;
    passthru = nvimPackage.passthru or {};
  };
}
