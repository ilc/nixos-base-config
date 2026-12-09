# Editor configuration (neovim, emacs, zed, JetBrains)
{ config, pkgs, lib, ... }:

{
  # Neovim
  programs.neovim = {
    enable = true;
    viAlias = true;
    vimAlias = true;
    # No Python/Ruby remote plugins in use (config is treesitter only) — take
    # the new home-manager default and drop both providers from the closure.
    withPython3 = false;
    withRuby = false;
    plugins = with pkgs.vimPlugins; [
      nvim-treesitter
      nvim-treesitter.withAllGrammars
    ];
  };

  # Emacs - symlink existing config
  home.file.".emacs.d" = {
    source = ../../dotfiles/emacs.d;
    recursive = true;
  };

  # Editor packages
  home.packages = with pkgs; [
    # Emacs
    emacs

    # Zed
    zed-editor

    # JetBrains (daily/weekly use)
    pycharm
    # CLion dropped 2026-12-09: nixpkgs marks 2026.2.4.1 insecure (CVE-2026-111497,
    # CVE-2026-114938) and can't package the fixed 2026.3, which needs the removed
    # libsoup_2_4 and webkitgtk_4_0 (nixpkgs#590447). Restore when that's resolved.

    # LSP servers and tools
    pyright
    ccls
    gopls
    go-tools

    # Debuggers
    gdb
    delve
  ];
}
