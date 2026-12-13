# Neonix

Keep Neovim configuration in Lua and declare Nix dependencies where you use them.
Neonix replaces package references with store paths and adds their executables to
Neovim's PATH. Home Manager owns the read-only environment at `~/.neonix`.
Rebuilding does not run `nix profile` or reinstall packages one by one.

## Home Manager

With a checkout at `./neonix` and your own configuration at `./nvim`, use this
Home Manager module.

```nix
{ pkgs, ... }: {
  imports = [ ./neonix ];
  programs.neonix = {
    enable = true;
    nvimConfigPath = ./nvim;
    nvimPackage = pkgs.neovim-unwrapped;
    extraPackages = [ pkgs.ripgrep ];
  };
}
```

## Language servers

List servers and formatters in `nvim/.packages`, one reference per line.

```text
${pkgs.pyright}
${pkgs.nil}
${pkgs.alejandra}
```

With Neovim 0.11+ and `nvim-lspconfig` loaded, enable Python and Nix support
and use Alejandra for Nix formatting.

```lua
vim.lsp.config('nil_ls', {
  settings = { ['nil'] = { formatting = { command = { 'alejandra' } } } },
})
vim.lsp.enable({ 'pyright', 'nil_ls' })
```

Neonix adds the executables to Neovim's PATH. To reference a binary directly,
use its store path in Lua.

```lua
vim.lsp.config('clangd', { cmd = { '${pkgs.clang-tools}/bin/clangd' } })
vim.lsp.enable('clangd')
```

Use `ensureInstalled = [ "pkgs.nil" ];` for extra tools or supply additional
package sets with `packageSets = { inherit pkgs; unstable = unstablePkgs; };`.
Nested attributes such as `${pkgs.python3Packages.black}` work. Use
`$${pkgs.hello}` to write a literal reference. Unknown roots are preserved.

Neonix scans text by suffix (`textExtensions`), including comments. It copies
other regular files verbatim and rejects symlinks. Use `excludeNames` to skip
files or subdirectories. Keep secrets out of the config directory as the Nix
store is readable by other users. Configure a writable lockfile in your plugin
manager if it updates one. The generated config reserves `plugin/neonix.lua`
and `lua/neonix/health.lua` for diagnostics.

## Inspect the environment

- `:checkhealth neonix` checks packages and executable resolution.
- `:NeonixPackages` lists references, versions and source locations.
- `:NeonixWhy black` filters by package name or store path.

The editor exports `NEONIX_PROFILE` and `NEONIX_STATE`. npm uses
`$XDG_STATE_HOME/neonix/npm` (normally `~/.local/state/neonix/npm`).
Set `impureNpmPackage = null;` to disable the npm wrapper. Cargo, Composer,
NuGet and LuaRocks wrappers are opt-in through the corresponding
`impure…Package` options. Nix tools take precedence over writable installs.

## Upgrading

If `~/.neonix` already points to a mutable Nix profile, back up that link
before the first switch so Home Manager can create its own link. Declare any
additional tools in your configuration and verify them with `:checkhealth neonix`.

## Tests

Run `bash test.sh` with `<nixpkgs>` available. Tests use a temporary home
and exercise the generated environment, wrappers and config.
