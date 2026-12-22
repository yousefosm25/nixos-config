# Home Manager module. Add ./kitty.nix to the imports in home.nix.
{ config, lib, pkgs, ... }:

let
  # Keep the search kitten and its scroll helper at the same end-4 revision.
  dots = builtins.fetchGit {
    url = "https://github.com/end-4/dots-hyprland.git";
    rev = "cbd6bd02f80547431d0e68b095f1d3ae4aeab201";
    submodules = true;
    shallow = true;
  };
in
{
  home.packages = [ pkgs.zsh pkgs.xdg-terminal-exec ];
  # Set Kitty for terminal-aware launchers and desktop applications.
  home.sessionVariables.TERMINAL = lib.mkDefault "kitty";
  xdg.configFile."xdg-terminals.list".text = "kitty.desktop\n";
  xdg.configFile."hyprland-xdg-terminals.list".text = "kitty.desktop\n";
  dconf.settings."org/gnome/desktop/default-applications/terminal" = {
    exec = lib.mkDefault "kitty";
    exec-arg = lib.mkDefault "-e";
  };


  # Also support a Zsh configuration managed directly by Home Manager.
  programs.zsh.initContent = lib.mkIf config.programs.zsh.enable (lib.mkAfter ''
    if [[ -r ${lib.escapeShellArg "${config.xdg.configHome}/zshrc.d/end4-desktop.zsh"} ]]; then
      source ${lib.escapeShellArg "${config.xdg.configHome}/zshrc.d/end4-desktop.zsh"}
    fi
  '');

  xdg.configFile."kitty/end4-search/search.py".source = "${dots}/dots/.config/kitty/search.py";
  xdg.configFile."kitty/end4-search/scroll_mark.py".source = "${dots}/dots/.config/kitty/scroll_mark.py";

  programs.kitty = {
    enable = true;
    font.name = "JetBrainsMono Nerd Font";

    # Let Kitty load its Zsh integration alongside your existing .zshrc.
    shellIntegration.mode = null;
    # The file appears after the first wallpaper is processed.
    extraConfig = ''
      # A fixed file works across Nix store symlinks and reloads in existing windows.
      include ${config.xdg.stateHome}/quickshell/user/generated/terminal/kitty-theme.conf

      # end-4 search, copy, paging and font-size shortcuts.
      map ctrl+c copy_or_interrupt
      map ctrl+f launch --location=hsplit --allow-remote-control kitty +kitten "${config.xdg.configHome}/kitty/end4-search/search.py" @active-kitty-window-id
      map kitty_mod+f launch --location=hsplit --allow-remote-control kitty +kitten "${config.xdg.configHome}/kitty/end4-search/search.py" @active-kitty-window-id
      map page_up scroll_page_up
      map page_down scroll_page_down
      map ctrl+plus change_font_size all +1
      map ctrl+equal change_font_size all +1
      map ctrl+kp_add change_font_size all +1
      map ctrl+minus change_font_size all -1
      map ctrl+underscore change_font_size all -1
      map ctrl+kp_subtract change_font_size all -1
      map ctrl+0 change_font_size all 0
      map ctrl+kp_0 change_font_size all 0
    '';
    settings = {
      shell = "${pkgs.zsh}/bin/zsh";
      shell_integration = "enabled";

      cursor_shape = "beam";
      cursor_trail = 1;
      background_opacity = 0.6;
      window_border_width = "0pt";
      remember_window_size = false;
      initial_window_width = "92c";
      initial_window_height = "28c";
      window_padding_width = 10;
    };
  };
}
