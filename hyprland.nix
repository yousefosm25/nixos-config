# NixOS module. Add ./hyprland.nix to the imports in configuration.nix.
{ config, lib, pkgs, ... }:

let
  desktopUser = "yousef"; # The existing login account from your example.
in
{
  programs.hyprland = {
    enable = true;
    withUWSM = true;
    xwayland.enable = true;
  };

  assertions = [{
    assertion = lib.versionAtLeast config.programs.hyprland.package.version "0.55.4";
    message = "This desktop uses the Hyprland Lua API. Use Hyprland 0.55.4 or newer.";
  }];

  # Electron and Chromium can use Ozone's Wayland backend in this session.
  environment.sessionVariables.NIXOS_OZONE_WL = lib.mkDefault "1";

  # The bar reads these services for audio, Wi-Fi, Bluetooth and battery status.
  networking.networkmanager.enable = lib.mkDefault true;
  hardware.bluetooth.enable = lib.mkDefault true;
  services.upower.enable = lib.mkDefault true;
  services.gnome.gnome-keyring.enable = lib.mkDefault true;
  services.pipewire = {
    enable = lib.mkDefault true;
    pulse.enable = lib.mkDefault true;
    wireplumber.enable = lib.mkDefault true;
  };

  # NixOS configures PAM and starts hypridle. Restrict it to Hyprland logins.
  programs.hyprlock.enable = true;
  systemd.user.services.hypridle.unitConfig.ConditionEnvironment = "HYPRLAND_INSTANCE_SIGNATURE";

  # end-4 uses ydotool to paste a selected history item and type from the OSK.
  programs.ydotool.enable = true;
  users.users.${desktopUser}.extraGroups = [ "video" "networkmanager" config.programs.ydotool.group ];
  services.udev.packages = [ pkgs.brightnessctl ];

  fonts.packages = with pkgs; [
    material-symbols
    nerd-fonts.jetbrains-mono
    noto-fonts
    noto-fonts-color-emoji
    rubik
  ];

  environment.systemPackages = with pkgs; [
    kitty kdePackages.dolphin fuzzel adwaita-icon-theme adw-gtk3
    brightnessctl playerctl wireplumber
    grim slurp wl-clipboard
  ];
}
