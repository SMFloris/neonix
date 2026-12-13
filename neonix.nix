{
  pkgs,
  lib,
  packageSets ? {inherit pkgs;},
  ensureInstalled ? [],
  extraPackages ? [],
  package ? pkgs.neovim-unwrapped,
  configPath,
  nvimProfileName ? "neonix",
  packageManagers ? {},
  healthCheck ? {},
  stateHome ? null,
  textExtensions ? [".lua" ".vim" ".json" ".toml" ".yaml" ".yml" ".fnl" ".scm" ".packages"],
  excludeNames ? [".git" ".cache" "node_modules"],
}:
assert lib.assertMsg (builtins.match "[A-Za-z0-9_-][A-Za-z0-9._-]*" nvimProfileName != null) "Invalid Neonix profile name"; let
  healthEnabled = healthCheck.enable or true;
  reservedFiles =
    ["lua/neonix/packages.lua" "lua/neonix/progress.lua" "plugin/neonix.lua"]
    ++ lib.optional healthEnabled "lua/neonix/health.lua";

  collect = path: prefix:
    lib.concatLists (lib.mapAttrsToList (
      name: kind: let
        abs = path + "/${name}";
        rel = prefix + name;
      in
        if builtins.elem name excludeNames
        then []
        else if builtins.elem rel reservedFiles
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

  files = collect configPath "";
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

  defaults = {
    npm = pkgs.nodejs;
    inherit (pkgs) cargo nuget;
    composer = pkgs.phpPackages.composer;
    luarocks = pkgs.luajitPackages.luarocks;
  };
  managers = lib.mapAttrs (name: default: let
    override = packageManagers.${name}.package or null;
  in
    if override == null
    then default
    else override)
  (lib.filterAttrs (name: _: packageManagers.${name}.enable or false) defaults);

  stateDir = "${stateHome}/${nvimProfileName}";
  component = "[a-zA-Z0-9][a-zA-Z0-9._-]*";
  names = {
    npm = "(@${component}/)?${component}";
    cargo = "[a-zA-Z0-9][a-zA-Z0-9_-]*";
    composer = "[a-z0-9][a-z0-9._-]*/[a-z0-9][a-z0-9._-]*";
    nuget = component;
    luarocks = "[a-z0-9][a-z0-9._-]*";
  };
  toolRef = manager: origin: ref: let
    disabled = !(builtins.hasAttr manager managers);
    spec = lib.removePrefix "${manager}." ref;
    # A leading @ belongs to the scope. Only the last @ can introduce a version.
    parts = lib.splitString "@" spec;
    pinned =
      builtins.length parts
      > (
        if lib.hasPrefix "@" spec
        then 2
        else 1
      );
    rawName =
      if pinned
      then lib.concatStringsSep "@" (lib.init parts)
      else spec;
    name =
      if manager == "nuget"
      then lib.toLower rawName
      else rawName;
    version =
      if pinned
      then lib.last parts
      else null;
    versionPattern =
      if manager == "luarocks"
      then "[0-9][0-9A-Za-z._-]*"
      else
        "[0-9]+[.][0-9]+[.][0-9]+(-[0-9A-Za-z]+([.-][0-9A-Za-z]+)*)?"
        + lib.optionalString (manager == "npm" || manager == "cargo") "([+][0-9A-Za-z.-]+)?";
    fail = msg: throw "Neonix: ${origin}: ${msg} '${ref}'";
  in
    if
      builtins.match names.${manager} name
      == null
      || (version != null && builtins.match versionPattern version == null)
      || (manager == "nuget" && lib.hasSuffix ".config" name)
    then fail "expected ${manager}.name or ${manager}.name@x.y.z"
    else if stateHome == null && !disabled
    then fail "set stateHome for"
    else {
      inherit ref origin manager name version disabled;
      text =
        if stateHome == null
        then "\${${ref}}"
        else "${stateDir}/${manager}";
    };

  reference = origin: ref: let
    root = builtins.head (lib.splitString "." ref);
  in
    if builtins.hasAttr root defaults && lib.hasPrefix "${root}." ref
    then toolRef root origin ref
    else let
      drv = resolve origin ref;
    in {
      inherit ref origin drv;
      text = toString drv;
    };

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
        else if builtins.length keys >= 2 && (builtins.hasAttr (builtins.head keys) defaults || builtins.hasAttr (builtins.head keys) packageSets)
        then reference origin ref
        else {text = token;};
  in
    map parse parts;

  process = f: let
    lines = lib.splitString "\n" (builtins.readFile f.abs);
    parsed = lib.imap1 (parseLine f.rel) lines;
    refs = builtins.filter (part: part ? ref) (lib.concatLists parsed);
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
    ++ map (reference "ensureInstalled") ensureInstalled
    ++ map (drv: {
      ref = lib.getName drv;
      origin = "extraPackages";
      inherit drv;
    })
    extraPackages;
  packages = lib.unique (map (r: r.drv) (builtins.filter (r: r ? drv) references));
  toolRefs = builtins.filter (r: r ? manager && !r.disabled) references;
  groups = lib.groupBy (r: "${r.manager}.${r.name}") toolRefs;
  requests =
    lib.mapAttrsToList (_: refs: let
      inherit (builtins.head refs) manager name;
      versions = lib.unique (builtins.filter (v: v != null) (map (r: r.version) refs));
      origins = lib.concatMapStringsSep ", " (r: "${r.ref} at ${r.origin}") refs;
    in {
      inherit manager name;
      version =
        if versions == []
        then null
        else if builtins.length versions == 1
        then builtins.head versions
        else throw "Neonix: conflicting global ${manager} versions: ${origins}";
    })
    groups;

  requested = lib.unique (map (r: r.manager) toolRefs);
  support =
    lib.optionals (managers ? cargo) [pkgs.rustc pkgs.stdenv.cc]
    ++ lib.optionals (managers ? composer) [pkgs.php pkgs.unzip]
    ++ lib.optionals (managers ? luarocks) [pkgs.gnumake pkgs.stdenv.cc pkgs.unzip pkgs.curl];
  installer =
    if requests == []
    then null
    else let
      lockPackage =
        if pkgs.stdenv.hostPlatform.isLinux
        then pkgs.util-linux
        else pkgs.flock;
      config = pkgs.writeText "neonix-tools.json" (builtins.toJSON {
        inherit requests stateDir;
        binaries = lib.genAttrs requested (name: "${managers.${name}}/bin/${name}");
      });
    in
      pkgs.writeShellScript "neonix-tools" ''
        export PATH="${lib.makeBinPath ([pkgs.coreutils] ++ support ++ builtins.attrValues managers)}:$PATH"
        set -e
        if [[ "''${1:-}" != --status ]]; then
          state=${lib.escapeShellArg stateDir}
          mkdir -p "$state"
          exec 9>"$state/installer.lock"
          flock=${lockPackage}/bin/flock
          if [[ "''${1:-}" == --update ]]; then
            "$flock" -n 9 || exit 75
            # Ignore project-local manager configuration in the editor's cwd.
            cd "$state"
          else
            "$flock" 9
          fi
        fi
        exec ${pkgs.nodejs}/bin/node ${./neonix-tools.js} ${config} "$@"
      '';

  manifest = pkgs.writeText "neonix.json" (builtins.toJSON (map (r:
    {inherit (r) ref origin;}
    // (
      if r ? manager
      then {
        inherit (r) manager name version disabled;
        path = r.text;
      }
      else {
        path = toString r.drv;
        version = r.drv.version or null;
      }
    ))
  references));

  env = pkgs.buildEnv {
    name = "${nvimProfileName}-env";
    paths = packages;
    pathsToLink = ["/bin"];
    postBuild = ''
      mkdir -p "$out/bin"
      ${lib.optionalString (installer != null) "ln -s ${installer} $out/neonix-tools"}
      ln -s ${manifest} "$out/manifest-neonix.json"
    '';
  };

  state =
    ''
      export NEONIX_STATE=${
        if requests == []
        then ''"''${XDG_STATE_HOME:-$HOME/.local/state}/${nvimProfileName}"''
        else lib.escapeShellArg stateDir
      }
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
      export LUA_PATH="$NEONIX_STATE/luarocks/share/lua/5.1/?.lua;$NEONIX_STATE/luarocks/share/lua/5.1/?/init.lua;''${LUA_PATH:-;}"
      export LUA_CPATH="$NEONIX_STATE/luarocks/lib/lua/5.1/?.so;''${LUA_CPATH:-;}"
    '';

  wrappers = lib.mapAttrsToList (name: pkg:
    pkgs.writeShellScriptBin name ''
      ${state}
      ${lib.optionalString (support != []) ''export PATH="$PATH:${lib.makeBinPath support}"''}
      ${lib.optionalString (name == "nuget") ''
        if [[ "''${1,,}" == install ]]; then
          output=("-OutputDirectory" "$NUGET_PACKAGES")
          for arg in "$@"; do
            case "''${arg,,}" in -outputdirectory|-outputdirectory=*|-o) output=();; esac
          done
          set -- "$@" "''${output[@]}"
        fi
      ''}
      exec ${pkg}/bin/${name} ${lib.optionalString (name == "luarocks") ''--tree="$NEONIX_STATE/luarocks"''} "$@"
    '')
  managers;
  path = lib.makeBinPath (wrappers ++ [env] ++ lib.optional (managers ? npm) managers.npm);
  wrappedNvimBin = pkgs.writeShellScriptBin "nvim" ''
    ${state}
    export PATH="${path}:$PATH${lib.optionalString (managers ? composer) ":${pkgs.php}/bin"}"
    exec ${package}/bin/nvim "$@"
  '';
in {
  inherit installer;
  nvim-env = env;
  nvim-config = pkgs.runCommand "rewritten-nvim-config" {} ''
    mkdir -p "$out/lua/neonix" "$out/plugin"
    install -m644 ${./neonix.lua} "$out/lua/neonix/packages.lua"
    ${lib.optionalString healthEnabled ''
      echo 'return require("neonix.packages")' > "$out/lua/neonix/health.lua"
    ''}
    install -m644 ${./neonix-progress.lua} "$out/lua/neonix/progress.lua"
    cat > "$out/plugin/neonix.lua" <<'LUA'
    vim.api.nvim_create_autocmd("VimEnter", {
      once = true,
      callback = function()
        local dir = vim.env.NEONIX_STATE
        if dir and #vim.api.nvim_list_uis() > 0 then
          local file = dir .. "/install-progress.json"
          if (vim.uv or vim.loop).fs_stat(file) then
            require("neonix.progress").watch(file)
          end
        end
      end,
    })
    vim.api.nvim_create_user_command("NeonixUpdate", function()
      require("neonix.packages").update()
    end, { desc = "Update unpinned tools declared in Neonix" })
    vim.api.nvim_create_user_command("NeonixPackages", function()
      print(require("neonix.packages").list())
    end, {})
    vim.api.nvim_create_user_command("NeonixWhy", function(opts)
      print(require("neonix.packages").list(opts.args))
    end, { nargs = 1 })
    LUA
    ${lib.concatMapStrings (f: ''
        install -Dm644 ${f.src} "$out"/${lib.escapeShellArg f.rel}
      '')
      processed}
  '';
  nvim-wrapped = pkgs.symlinkJoin {
    name = "${package.pname or "neovim"}-${package.version or "wrapped"}";
    paths = [package];
    postBuild = ''
      ln -sfn ${wrappedNvimBin}/bin/nvim "$out/bin/nvim"
    '';
    lua = package.lua;
    meta = package.meta;
    passthru = package.passthru or {};
  };
}
