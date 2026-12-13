{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption mkDefault types;

  cfg = config.programs.neonix;

  managerOptions = name: {
    enable = mkEnableOption "Neonix support for ${name}";
    package = mkOption {
      type = types.nullOr types.package;
      default = null;
      description = "Override the default ${name} package.";
    };
  };

  neonix = import ./neonix.nix {
    inherit pkgs lib;
    stateHome = config.xdg.stateHome;
    inherit
      (cfg)
      package
      configPath
      packageSets
      extraPackages
      packageManagers
      healthCheck
      ensureInstalled
      nvimProfileName
      textExtensions
      excludeNames
      ;
  };
in {
  options.programs.neonix = {
    enable = mkEnableOption "Neonix Neovim wrapper";

    package = mkOption {
      type = types.package;
      default = pkgs.neovim-unwrapped;
      description = "Base Neovim package to wrap.";
    };

    configPath = mkOption {
      type = types.path;
      description = "Directory containing your Neovim configuration.";
    };

    packageManagers = lib.genAttrs ["npm" "cargo" "composer" "nuget" "luarocks"] managerOptions;

    healthCheck.enable = mkEnableOption "the :checkhealth neonix provider" // {default = true;};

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

    nvimProfileName = mkOption {
      type = types.str;
      default = "neonix";
      description = "Name for the writable state directory and read-only environment link.";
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

    home.activation.neonixTools =
      mkIf (neonix.installer != null)
      (lib.hm.dag.entryBetween ["linkGeneration"] ["writeBoundary"] ''
        run ${neonix.installer}
      '');

    xdg.configFile."nvim".source = neonix.nvim-config;
    home.file.".${cfg.nvimProfileName}".source = neonix.nvim-env;
  };
}
