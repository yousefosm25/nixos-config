# NixOS module. Add ./hyprland.nix to the imports in configuration.nix.
{ config, lib, pkgs, ... }:

let
  desktopUser = "yousef";
  # Limit the unfree exceptions to these two clients in this package set.
  clientPkgs = import pkgs.path {
    system = pkgs.stdenv.hostPlatform.system;
    config.allowUnfreePredicate = p: builtins.elem (lib.getName p) [ "spotify" "cloudflare-warp" ];
  };
  # Keep only names and versions. No derivation references or user data are needed.
  packageVersions = packages:
    let
      clean = s: if builtins.isString s then builtins.unsafeDiscardStringContext s else "";
      describe = p: {
        name = clean (lib.getName p);
        version = clean (lib.getVersion p);
      };
      valid = p: p.name != "" && p.version != "";
    in builtins.toJSON (builtins.filter valid (map describe packages));
  iconSource = builtins.fetchGit {
    url = "https://github.com/mjkim0727/breeze-plus.git";
    rev = "a7a9dcb6bcb8045966472744f3e8350905b560da";
    allRefs = true;
  };
  plusIcons = pkgs.runCommand "end4-breeze-plus" { } ''
    mkdir -p "$out/share/icons"
    cp -R ${iconSource}/src/breeze-plus{,-dark} "$out/share/icons/"
  '';
  # Set to true for location-aware widgets if you want to share Wi-Fi location data.
  enableLocation = false;
  # Optional local AI server. Enabling this downloads the small model on first startup.
  enableLocalAI = false;
in
{
  # DDC/CI uses I²C. The NixOS module grants active local seats access via udev.
  hardware.i2c.enable = lib.mkDefault true;
  xdg.portal = {
    enable = lib.mkDefault true;
    extraPortals = [ pkgs.kdePackages.xdg-desktop-portal-kde pkgs.xdg-desktop-portal-gtk ];
    config.hyprland = {
      default = lib.mkDefault [ "hyprland" "gtk" ];
      "org.freedesktop.impl.portal.Settings" = lib.mkDefault [ "gtk" ];
      "org.freedesktop.impl.portal.FileChooser" = lib.mkDefault [ "gtk" "kde" ];
      "org.freedesktop.impl.portal.ScreenCast" = lib.mkDefault [ "hyprland" ];
      "org.freedesktop.impl.portal.Screenshot" = lib.mkDefault [ "hyprland" ];
    };
  };

  # Defer to the first interactive prompt, after any private .zshrc has loaded.
  programs.zsh.enable = lib.mkDefault true;
  programs.zsh.interactiveShellInit = lib.mkAfter ''
    if [[ "$USER" == ${lib.escapeShellArg desktopUser} && -o interactive ]]; then
      function _end4_first_prompt() {
        autoload -Uz add-zsh-hook
        add-zsh-hook -d precmd _end4_first_prompt
        local setup="''${XDG_CONFIG_HOME:-$HOME/.config}/zshrc.d/end4-desktop.zsh"
        [[ ! -r "$setup" ]] || source "$setup"
        return 0
      }
      autoload -Uz add-zsh-hook
      add-zsh-hook precmd _end4_first_prompt
    fi
  '';
  environment.etc."end4/system-packages.json".text = packageVersions config.environment.systemPackages;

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
    # qt6ct selects Darkly. qt5ct uses Breeze with matching colors.
    style = lib.mkDefault null;
  };

  # UWSM exports these to launchers, D-Bus and systemd-activated KDE applications.
  environment.etc."xdg/uwsm/env-hyprland".text = ''
    # Raw gsettings calls in Hyprland and terminals need the GNOME schemas.
    export XDG_DATA_DIRS="${pkgs.glib.getSchemaDataDirPath pkgs.gsettings-desktop-schemas}:''${XDG_DATA_DIRS:-/run/current-system/sw/share:/usr/local/share:/usr/share}"
    export QT_QPA_PLATFORMTHEME=qt5ct
    export TERMINAL=kitty
  '';

  # The bar reads these services for audio, Wi-Fi, Bluetooth and battery status.
  networking.networkmanager.enable = lib.mkDefault true;

  # Start the WARP daemon at boot. Registration and connection stay interactive.
  # The NixOS service installs the desktop client and warp-cli system-wide.
  services.cloudflare-warp = {
    enable = true;
    package = clientPkgs.cloudflare-warp;
    openFirewall = lib.mkDefault false;
  };

  hardware.bluetooth.enable = lib.mkDefault true;
  hardware.bluetooth.powerOnBoot = lib.mkDefault true;
  hardware.enableRedistributableFirmware = lib.mkDefault true;
  services.pipewire.alsa.enable = lib.mkDefault true;
  security.rtkit.enable = lib.mkDefault true;
  # Keep signature data fresh. Use on-demand scans to avoid an always-resident scanner.
  services.clamav.updater.enable = true;
  # Use the system trust roots for the updater, including locally trusted CAs.
  systemd.services.clamav-freshclam.environment.CURL_CA_BUNDLE = "/etc/ssl/certs/ca-certificates.crt";
  systemd.timers.clamav-freshclam.timerConfig = {
    OnActiveSec = "20s";
    OnBootSec = "90s";
    Persistent = true;
  };
  # The shell's Bluetooth "Details" button opens blueman-manager. It needs blueman's background services
  # (the applet, which also answers pairing prompts, and its D-Bus services); the package alone is not enough.
  services.blueman.enable = lib.mkDefault true;
  services.upower.enable = lib.mkDefault true;
  services.geoclue2 = lib.mkIf enableLocation {
    enable = lib.mkDefault true;
    enableDemoAgent = lib.mkDefault true;
  };
  services.power-profiles-daemon.enable = lib.mkDefault
    (!(config.services.tlp.enable || config.services.auto-cpufreq.enable || config.services.tuned.enable));
  services.gnome.gnome-keyring.enable = lib.mkDefault true;
  # The wallpaper switcher writes the desktop's light/dark preference here.
  programs.dconf.enable = true;
  # Both the QuickShell lock screen and native Hyprlock use this PAM service.
  security.pam.services.hyprlock.enableGnomeKeyring = lib.mkDefault true;
  services.accounts-daemon.enable = lib.mkDefault true;
  services.ollama = lib.mkIf enableLocalAI {
    enable = lib.mkDefault true;
    host = lib.mkDefault "127.0.0.1";
    loadModels = [ "llama3.2:1b" ];
  };
  services.pipewire = {
    enable = lib.mkDefault true;
    pulse.enable = lib.mkDefault true;
    wireplumber.enable = lib.mkDefault true;
  };

  # NixOS configures PAM and starts hypridle. Restrict it to Hyprland logins.
  programs.hyprlock.enable = true;
  services.hypridle.enable = lib.mkDefault true;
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
    kdePackages.ffmpegthumbs kdePackages.kdegraphics-thumbnailers
    kitty kdePackages.dolphin kdePackages.breeze-icons fuzzel adwaita-icon-theme adw-gtk3
    darkly kdePackages.breeze kdePackages.breeze.qt5 plusIcons ddcutil
    brightnessctl playerctl wireplumber (lib.getBin pulseaudio)
    grim slurp wl-clipboard bluez util-linux
    xdg-user-dirs ffmpeg
  ] ++ lib.optional (pkgs.stdenv.hostPlatform.system == "x86_64-linux") (lib.lowPrio clientPkgs.spotify);
}
