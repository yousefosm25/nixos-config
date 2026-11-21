# Home Manager module. Add ./kitty.nix to the imports in home.nix.
{ pkgs, ... }:

{
  home.packages = [ pkgs.zsh ];

  programs.kitty = {
    enable = true;
    font.name = "JetBrainsMono Nerd Font";

    # Let Kitty load its Zsh integration alongside your existing .zshrc.
    shellIntegration.mode = null;
    settings = {
      shell = "${pkgs.zsh}/bin/zsh";
      shell_integration = "enabled";

      # Hyprland controls the blur strength in hyprdot.nix.
      background_opacity = 0.82;
      background_blur = 1;
      background = "#191a20";
      foreground = "#e4e1e9";
      window_padding_width = 8;
    };
  };
}
