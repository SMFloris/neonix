{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption mkDefault types;

  cfg = config.programs.neonix;

  neonix = import ./neonix.nix {
    inherit pkgs lib;
    inherit (cfg) packageSets extraPackages textExtensions excludeNames;
    ensureInstalled = cfg.ensureInstalled;
    nvimPackage = cfg.nvimPackage;
    nvimConfigPath = cfg.nvimConfigPath;
    nvimProfileName = cfg.nvimProfileName;
    impureNpmPackage = cfg.impureNpmPackage;
    impureCargoPackage = cfg.impureCargoPackage;
    impureNugetPackage = cfg.impureNugetPackage;
    impureComposerPackage = cfg.impureComposerPackage;
    impureLuaRocksPackage = cfg.impureLuaRocksPackage;
  };
in {
  options.programs.neonix = {
    enable = mkEnableOption "Neonix Neovim wrapper";

    packageSets = mkOption {
      type = types.attrsOf types.raw;
      default = {pkgs = pkgs;};
      description = "Package sets available for \$\{...\} interpolation inside the nvim config.";
    };

    ensureInstalled = mkOption {
      type = types.listOf types.str;
      default = [];
      description = "Extra package references to install into the Neonix profile.";
    };

    extraPackages = mkOption {
      type = types.listOf types.package;
      default = [];
      description = "Additional packages on Neovim's PATH.";
    };
    textExtensions = mkOption {
      type = types.listOf types.str;
      default = [".lua" ".vim" ".json" ".toml" ".yaml" ".yml" ".fnl" ".scm" ".packages"];
      description = "File suffixes to scan and rewrite. Other files are copied verbatim.";
    };
    excludeNames = mkOption {
      type = types.listOf types.str;
      default = [".git" ".cache" "node_modules"];
      description = "File and directory names ignored at every level.";
    };
    nvimPackage = mkOption {
      type = types.package;
      default = pkgs.neovim;
      description = "Base Neovim package to wrap.";
    };

    nvimConfigPath = mkOption {
      type = types.path;
      description = "Path to the source nvim config directory.";
    };

    nvimProfileName = mkOption {
      type = types.str;
      default = "neonix";
      description = "Name for the writable state directory and read-only environment link.";
    };

    impureNpmPackage = mkOption {
      type = types.nullOr types.package;
      default = pkgs.nodejs;
      description = "Enable wrapped npm with a per-profile prefix.";
    };

    impureCargoPackage = mkOption {
      type = types.nullOr types.package;
      default = null;
      description = "Enable wrapped cargo with per-profile CARGO_HOME/RUSTUP_HOME.";
    };

    impureNugetPackage = mkOption {
      type = types.nullOr types.package;
      default = null;
      description = "Enable wrapped nuget with a per-profile package directory.";
    };

    impureComposerPackage = mkOption {
      type = types.nullOr types.package;
      default = null;
      description = "Enable wrapped composer with a per-profile COMPOSER_HOME.";
    };

    impureLuaRocksPackage = mkOption {
      type = types.nullOr types.package;
      default = null;
      description = "Wrap LuaRocks with a per-profile tree.";
    };

    enableVimAlias = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to enable the vim alias in programs.neovim.";
    };

    enableNodeJs = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to enable Node.js support in programs.neovim.";
    };
  };

  config = mkIf cfg.enable {
    programs.neovim = {
      enable = mkDefault true;
      sideloadInitLua = mkDefault true;
      package = mkDefault neonix.nvim-wrapped;
      vimAlias = mkDefault cfg.enableVimAlias;
      withNodeJs = mkDefault cfg.enableNodeJs;
    };

    xdg.configFile."nvim".source = neonix.nvim-config;
    home.file.".${cfg.nvimProfileName}".source = neonix.nvim-env;
  };
}
