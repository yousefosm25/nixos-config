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

  qt = {
    enable = true;
    platformTheme = lib.mkDefault "qt5ct";
    style = lib.mkDefault "breeze";
  };

  # UWSM exports these to launchers, D-Bus and systemd-activated KDE applications.
  environment.etc."xdg/uwsm/env-hyprland".text = ''
    export QT_QPA_PLATFORMTHEME=qt5ct
    export QT_STYLE_OVERRIDE=Breeze
  '';

  # The bar reads these services for audio, Wi-Fi, Bluetooth and battery status.
  networking.networkmanager.enable = lib.mkDefault true;
  hardware.bluetooth.enable = lib.mkDefault true;
  # The shell's Bluetooth "Details" button opens blueman-manager. It needs blueman's background services
  # (the applet, which also answers pairing prompts, and its D-Bus services); the package alone is not enough.
  services.blueman.enable = lib.mkDefault true;
  services.upower.enable = lib.mkDefault true;
  services.power-profiles-daemon.enable = lib.mkDefault
    (!(config.services.tlp.enable || config.services.auto-cpufreq.enable || config.services.tuned.enable));
  services.gnome.gnome-keyring.enable = lib.mkDefault true;
  # The wallpaper switcher writes the desktop's light/dark preference here.
  programs.dconf.enable = true;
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
    kdePackages.plasma-integration kdePackages.plasma-integration.qt5
    kitty kdePackages.dolphin kdePackages.breeze-icons fuzzel adwaita-icon-theme adw-gtk3
    brightnessctl playerctl wireplumber (lib.getBin pulseaudio)
    grim slurp wl-clipboard
  ];
}
