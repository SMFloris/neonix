# Neonix

Declare tools in your Neovim config. Neonix resolves Nix and npm references,
puts executables on Neovim's PATH, and installs missing tools through Home Manager.

## Quick start

### 1. Install from GitHub

Run these commands in the directory containing `home.nix`. If you use flakes,
see the alternative below before cloning.

```sh
git clone https://github.com/SMFloris/neonix.git
mkdir -p nvim
```

Move any existing `~/.config/nvim` files into `./nvim` before switching. Home
Manager links the generated config to `~/.config/nvim`. Keep secrets out of
the source directory because Nix copies it to the store.

Merge this into `home.nix`. The example uses npm for TypeScript support.

```nix
{
  imports = [ ./neonix ];

  programs.neonix = {
    enable = true;
    configPath = ./nvim;
    packageManagers.npm.enable = true;
  };
}
```

<details>
<summary>Using flakes? Import Neonix directly from GitHub</summary>

Skip the clone and add this input to `flake.nix`.

```nix
inputs.neonix = {
  url = "github:SMFloris/neonix";
  flake = false;
};
```

Include `neonix` in your `outputs` arguments and add the module to your
Home Manager configuration. Omit `imports = [ ./neonix ];` from `home.nix`.

```nix
modules = [ (neonix + "/home-manager.nix") ./home.nix ];
```

Track your `nvim/` files in Git and commit `flake.lock` to pin the revision.

</details>

### 2. Add an npm language server

Put one reference per line in `nvim/.packages`. Use `${npm.package}` for
a regular package, `${npm.@scope/package}` for a scoped one, or append
`@version` to pin an exact version.

```text
${npm.prettier}
${npm.@vtsls/language-server}
${pkgs.ripgrep}
```

In `nvim/init.lua`, enable the TypeScript server with Neovim 0.11+.

```lua
vim.lsp.config('vtsls', {
  cmd = { 'vtsls', '--stdio' },
  filetypes = { 'typescript', 'typescriptreact', 'javascript', 'javascriptreact' },
  root_markers = { 'tsconfig.json', 'package.json', '.git' },
})
vim.lsp.enable('vtsls')
```

You can also declare a package directly in Lua. For example, replace the
`cmd` line above with the following and remove the vtsls line from `.packages`.

```lua
cmd = { '${npm.@vtsls/language-server}/bin/vtsls', '--stdio' },
```

The reference expands to Neonix's npm prefix, normally
`~/.local/state/neonix/npm`. To pin Prettier, use `${npm.prettier@3.5.3}`.

### 3. Apply and verify

```sh
home-manager switch
nvim example.ts
```

For flakes, use your usual `home-manager switch --flake` command. With Home
Manager integrated into NixOS, rebuild the system instead.
In Neovim, run `:checkhealth neonix` to verify the tools and
`:checkhealth vim.lsp` to check that vtsls attached.

## More language servers

Add Nix packages to `nvim/.packages`, one reference per line.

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

## Home Manager options

Only `enable` and `configPath` are required. Add these options inside
`programs.neonix` as needed. For `${unstable.gopls}`, pass an imported
`nixpkgs-unstable` package set to your module.

```nix
package = pkgs.neovim-unwrapped;
packageSets = { inherit pkgs; unstable = nixpkgs-unstable; };
extraPackages = with pkgs; [ ripgrep fd tree-sitter (callPackage ./my-tool.nix {}) ];
healthCheck.enable = true;
```

`extraPackages` accepts Nix derivations directly. Neonix scans comments too.
Write `$${pkgs.hello}` to keep a literal reference.

## Package managers

Managers are off by default. Enable each with `packageManagers.<name>.enable`.
References expand to the manager's shared directory under `~/.local/state/neonix`.

| Reference | Example path inside that directory |
| --- | --- |
| `${npm.@vtsls/language-server@0.3.0}` | `bin/vtsls` |
| `${cargo.ripgrep}` | `bin/rg` |
| `${composer.phpstan/phpstan}` | `vendor/bin/phpstan` |
| `${nuget.Newtonsoft.Json@13.0.3}` | `Newtonsoft.Json.13.0.3/` |
| `${luarocks.luasocket}` | `share/lua/5.1/` |

Removing a reference leaves the shared install in place. Only use trusted
packages, since builds can run code. Open Neovim during installation to see progress.

## Inspect and update

Reapply Home Manager after changing declarations. Restart running language
servers after updating their binaries.

- `:NeonixUpdate` updates only unpinned references from enabled managers in the
  background. It skips Nix packages and manual installs.
- `:checkhealth neonix` warns about disabled managers and checks installed tools.
- `:NeonixPackages` lists packages and versions.
- `:NeonixWhy prettier` shows where a tool was declared.

Set `healthCheck.enable = false;` to disable the health provider. The other
commands still work.
