# Home Manager module. Add ./kitty.nix to the imports in home.nix.
{ config, pkgs, ... }:

{
  home.packages = [ pkgs.zsh ];

  # Kitty resolves globinclude patterns relative to its configuration directory.
  xdg.configFile."kitty/end4-generated".source =
    config.lib.file.mkOutOfStoreSymlink "${config.xdg.stateHome}/quickshell/user/generated/terminal";

  programs.kitty = {
    enable = true;
    font.name = "JetBrainsMono Nerd Font";

    # Let Kitty load its Zsh integration alongside your existing .zshrc.
    shellIntegration.mode = null;
    # The file appears after the first wallpaper is processed.
    extraConfig = ''
      globinclude end4-generated/kitty-theme.conf
    '';
    settings = {
      shell = "${pkgs.zsh}/bin/zsh";
      shell_integration = "enabled";

      background_opacity = 0.6;
      window_border_width = "0pt";
      remember_window_size = false;
      initial_window_width = "92c";
      initial_window_height = "28c";
      window_padding_width = 10;
    };
  };
}
