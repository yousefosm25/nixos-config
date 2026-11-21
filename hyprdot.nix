# Home Manager module. Add ./hyprdot.nix to your home.nix imports.
# Requires Home Manager 26.05+ and the UWSM session from hyprland.nix.
{ config, lib, pkgs, ... }:

let
  # These are a matched pair. The Quickshell revision is the one end-4 pins
  # in sdata/dist-arch/illogical-impulse-quickshell-git/PKGBUILD at this commit.
  dots = builtins.fetchGit {
    url = "https://github.com/end-4/dots-hyprland.git";
    rev = "21733c3ca7f4edc20faafedea844dc96002c6f7f";
    submodules = true; # The Material shapes are a separate QML repository.
    shallow = true;
  };
  qsRev = "4f508be500dea6e5732cc3d50382a0048b17e7b1";
  qsSource = builtins.fetchGit {
    url = "https://github.com/quickshell-mirror/quickshell.git";
    rev = qsRev;
    shallow = true;
  };
  upstream = "${dots}/dots/.config";
  configDir = config.xdg.configHome;
  generated = "${config.xdg.stateHome}/quickshell/user/generated";

  # Build Quickshell against the same Qt as its QML modules.
  engine = pkgs.callPackage "${qsSource}/default.nix" { gitRev = qsRev; };
  quickshell = engine.withModules (with pkgs.kdePackages; [
    qt5compat qtimageformats qtmultimedia qtpositioning qtlocation qtsensors
    qtsvg qtquicktimeline qtquick3d qtvirtualkeyboard qttools qttranslations qtwayland kimageformats
    (kirigami.unwrapped or kirigami) syntax-highlighting
  ]);

  python = pkgs.python3.withPackages (p: with p; [
    pillow materialyoucolor numpy opencv4 pygobject3 click loguru tqdm
  ]);
  # Several upstream scripts source bin/activate before spawning helpers.
  venv = pkgs.symlinkJoin {
    name = "end4-python";
    paths = [ python (pkgs.writeTextDir "bin/activate" ''
      export VIRTUAL_ENV="${python}"
      export PATH="${python}/bin:$PATH"
      deactivate() { :; }
    '') ];
  };

  # Keep wallpaper-generated files writable. Matugen loads its own config
  # for this desktop, so users can also keep a personal matugen/config.toml.
  template = source: target: {
    input_path = "${upstream}/matugen/templates/${source}";
    output_path = target;
  };
  matugenConfig = (pkgs.formats.toml { }).generate "end4-matugen.toml" {
    config.version_check = false;
    templates = {
      shell = template "colors.json" "${generated}/colors.json";
      borders = template "hyprland/colors.lua" "${configDir}/hypr/hyprland/colors.lua";
      lock = template "hyprland/hyprlock-colors.conf" "${configDir}/hypr/hyprlock/colors.conf";
      wallpaper = template "wallpaper.txt" "${generated}/wallpaper/path.txt";
    };
  };

  assets = pkgs.runCommand "end4-desktop-files" { } ''
    mkdir -p "$out"
    cp -R ${upstream}/quickshell/ii "$out/ii"
    cp -R ${upstream}/hypr/hyprland/scripts "$out/hypr-scripts"
    cp -R ${upstream}/hypr/hyprlock "$out/hyprlock"
    chmod -R u+w "$out"

    # Some Python helpers have a distro-specific virtualenv shebang.
    find "$out" -type f -name '*.py' -exec sed -i '1s|^#!.*|#!${python}/bin/python3|' {} +
    find "$out" -type f -name '*.sh' -exec sed -i \
      -e '1s|^#!/usr/bin/env bash$|#!${pkgs.bash}/bin/bash|' \
      -e 's|^#!/bin/bash$|#!${pkgs.bash}/bin/bash|' {} +
    # Apply the private palette and reload the compositor when its colors are ready.
    substituteInPlace "$out/ii/scripts/colors/switchwall.sh" \
      --replace-fail 'matugen "''${matugen_args[@]}"' \
                     '${pkgs.matugen}/bin/matugen -c ${matugenConfig} "''${matugen_args[@]}"' \
      --replace-fail 'post_process "$max_width_desired" "$max_height_desired" "$imgpath"' \
                     'hyprctl reload config-only >/dev/null'
    # UWSM owns logout for this session.
    substituteInPlace "$out/ii/modules/common/functions/Session.qml" \
      --replace-fail '["pkill", "-i", "Hyprland"]' '["uwsm", "stop"]'
    test -s "$out/ii/shell.qml"
    test -s "$out/ii/modules/common/widgets/shapes/ShapeCanvas.qml"
  '';

  # Programs launched by the shell's buttons and scripts.
  shellTools = with pkgs; [
    bash bc jq curl which psmisc procps inetutils libnotify libsecret glib
    xdg-utils xdg-user-dirs networkmanager bluez blueman btop lxqt.pavucontrol-qt
    playerctl brightnessctl ddcutil cava libqalculate cliphist wl-clipboard
    imagemagick ffmpeg mpvpaper hyprpicker hyprsunset hyprshot grim slurp
    swappy wf-recorder tesseract translate-shell songrec kdePackages.kdialog
  ];
  qs = pkgs.runCommand "end4-quickshell" { nativeBuildInputs = [ pkgs.makeWrapper ]; } ''
    mkdir -p "$out/bin"
    makeWrapper ${quickshell}/bin/qs "$out/bin/qs" \
      --set qsConfig ii \
      --set ILLOGICAL_IMPULSE_VIRTUAL_ENV "${venv}" \
      --prefix PATH : "$out/bin:${lib.makeBinPath shellTools}" \
      --prefix GI_TYPELIB_PATH : "${lib.makeSearchPath "lib/girepository-1.0" (with pkgs; [
        gnome-desktop glib gobject-introspection gdk-pixbuf gsettings-desktop-schemas gtk4 pango graphene
      ])}"
    ln -s qs "$out/bin/quickshell"
  '';

  # These defaults are copied once. Changes made in the shell's settings persist.
  firstSettings = pkgs.writeText "end4-first-login.json" (builtins.toJSON {
    appearance.fonts = {
      main = "Rubik"; numbers = "Rubik"; title = "Rubik"; expressive = "Rubik";
      reading = "Noto Sans"; monospace = "JetBrainsMono Nerd Font"; iconNerd = "JetBrainsMono Nerd Font";
    };
    appearance.wallpaperTheming = { enableQtApps = false; enableTerminal = false; };
    background.wallpaperPath = "${configDir}/quickshell/ii/assets/images/default_wallpaper.png";
    apps = {
      terminal = "kitty"; taskManager = "kitty btop"; bluetooth = "blueman-manager";
      network = "kitty nmtui"; networkEthernet = "kitty nmtui"; volumeMixer = "pavucontrol-qt";
      changePassword = "kitty --hold passwd"; update = "kitty --hold nixos-rebuild dry-build";
    };
    lock.useHyprlock = true;
    updates.enableCheck = false;
  });

  # UWSM starts these services with the graphical session and stops them at logout.
  sessionService = description: command: {
    Unit = {
      Description = description;
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
      ConditionEnvironment = "HYPRLAND_INSTANCE_SIGNATURE";
    };
    Service = { ExecStart = command; Restart = "on-failure"; RestartSec = 2; };
    Install.WantedBy = [ "graphical-session.target" ];
  };
  storeClipboard = pkgs.writeShellScript "end4-store-clipboard" ''
    ${pkgs.cliphist}/bin/cliphist store || exit $?
    ${qs}/bin/qs -c ii ipc call cliphistService update >/dev/null 2>&1 || true
  '';

  # Home Manager renders these as hl.bind(...) calls in hyprland.lua.
  lua = lib.generators.mkLuaInline;
  quote = lib.generators.toLua { };
  run = command: lua "hl.dsp.exec_cmd(${quote command})";
  panel = name: lua "hl.dsp.global(${quote "quickshell:${name}"})";
  bindWith = keys: action: options: { _args = [ keys action options ]; };
  bind = keys: action: description: bindWith keys action { inherit description; };
  repeatKey = key: command: bindWith key (run command) { locked = true; repeating = true; };
  search = run "${qs}/bin/qs -c ii ipc call search toggle || fuzzel";
in
{
  home.packages = [ qs ];
  home.pointerCursor = {
    package = lib.mkDefault pkgs.bibata-cursors;
    name = lib.mkDefault "Bibata-Modern-Classic";
    size = lib.mkDefault 24;
  };

  xdg.dataFile."icons/hicolor/scalable/apps/illogical-impulse.svg".source =
    "${dots}/dots/.local/share/icons/illogical-impulse.svg";

  xdg.configFile = {
    "quickshell/ii".source = "${assets}/ii";
    "hypr/hyprland/scripts".source = "${assets}/hypr-scripts";
    "hypr/hyprlock/check-capslock.sh".source = "${assets}/hyprlock/check-capslock.sh";
    "hypr/hyprlock/status.sh".source = "${assets}/hyprlock/status.sh";
    "hypr/hyprlock.conf".text = builtins.replaceStrings
      [ "~/.config/hypr/hyprlock/colors.conf" ] [ "${configDir}/hypr/hyprlock/colors.conf" ]
      (builtins.readFile "${upstream}/hypr/hyprlock.conf");
    "hypr/hypridle.conf".text = ''
      general {
          lock_cmd = pgrep -x hyprlock >/dev/null || hyprlock
          before_sleep_cmd = loginctl lock-session
          inhibit_sleep = 3
      }
      listener {
          timeout = 600
          on-timeout = loginctl lock-session
      }
    '';
  };

  home.activation.end4Defaults = lib.hm.dag.entryBetween [ "reloadSystemd" ] [ "linkGeneration" ] ''
    seed() {
      if [[ ! -e "$2" && ! -L "$2" ]]; then
        run ${pkgs.coreutils}/bin/install -Dm644 "$1" "$2"
      fi
    }
    seed ${firstSettings} ${lib.escapeShellArg "${configDir}/illogical-impulse/config.json"}
    seed ${upstream}/hypr/hyprland/colors.lua ${lib.escapeShellArg "${configDir}/hypr/hyprland/colors.lua"}
    seed ${upstream}/hypr/hyprland/shellOverrides/main.lua ${lib.escapeShellArg "${configDir}/hypr/hyprland/shellOverrides/main.lua"}
    seed ${assets}/hyprlock/colors.conf ${lib.escapeShellArg "${configDir}/hypr/hyprlock/colors.conf"}
    run ${pkgs.coreutils}/bin/mkdir -p ${lib.escapeShellArg "${configDir}/hypr/custom/scripts"} ${lib.escapeShellArg "${generated}/wallpaper"}

    # Give the wallpaper picker an image on a fresh account.
    pictures="$(${pkgs.xdg-user-dirs}/bin/xdg-user-dir PICTURES)"
    if [[ "$pictures" == "$HOME" && ! -f ${lib.escapeShellArg "${configDir}/user-dirs.dirs"} ]]; then
      pictures="$HOME/Pictures"
    fi
    if [[ -n "$pictures" && "$pictures" != "$HOME" ]]; then
      seed ${assets}/ii/assets/images/default_wallpaper.png "$pictures/Wallpapers/illogical-impulse.png"
    fi
  '';

  systemd.user.services = {
    end4-shell = sessionService "end-4 desktop shell" "${qs}/bin/qs -c ii";
  } // lib.listToAttrs (map (type: lib.nameValuePair "end4-clipboard-${type}"
    (sessionService "end-4 clipboard history (${type})"
      "${pkgs.wl-clipboard}/bin/wl-paste --type ${type} --watch ${storeClipboard}"))
    [ "text" "image" ]);

  wayland.windowManager.hyprland = {
    enable = true;
    package = null;
    portalPackage = null;
    systemd.enable = false; # UWSM owns the session.
    configType = "lua";
    settings = {
      monitor = { output = ""; mode = "preferred"; position = "auto"; scale = "auto"; };
      config = {
        general = {
          layout = "dwindle"; gaps_in = 4; gaps_out = 6;
          border_size = 1; resize_on_border = true;
        };
        decoration = {
          rounding = 18; rounding_power = 2.5;
          blur = { enabled = true; size = 4; passes = 2; };
          shadow = { enabled = true; range = 12; render_power = 3; };
        };
        animations.enabled = true;
        dwindle.preserve_split = true;
        misc.disable_hyprland_logo = true;
        input = {
          kb_layout = "us,ara";
          kb_options = "grp:alt_shift_toggle";
          follow_mouse = 1;
          touchpad = { natural_scroll = true; disable_while_typing = true; };
        };
      };
      gesture = { fingers = 3; direction = "horizontal"; action = "workspace"; };
      curve._args = [ "materialDecel" { type = "bezier"; points = [ [ 0.05 0.7 ] [ 0.1 1 ] ]; } ];
      animation = [
        { leaf = "windowsIn"; enabled = true; speed = 3; bezier = "materialDecel"; style = "popin 85%"; }
        { leaf = "windowsOut"; enabled = true; speed = 2; bezier = "materialDecel"; style = "popin 92%"; }
        { leaf = "workspaces"; enabled = true; speed = 4; bezier = "materialDecel"; style = "slide"; }
      ];
      layer_rule = [
        { match.namespace = "quickshell:(bar|sidebarLeft|sidebarRight|overview|dock)"; blur = true; ignore_alpha = 0.6; }
        { match.namespace = "quickshell:sidebarLeft"; animation = "slide left"; }
        { match.namespace = "quickshell:sidebarRight"; animation = "slide right"; }
        { match.namespace = "quickshell:wallpaperSelector"; animation = "slide top"; }
        { match.namespace = "quickshell:regionSelector"; no_anim = true; }
      ];
      bind = [
        (bind "SUPER + Return" (run "uwsm app -- kitty") "Apps: Terminal")
        (bind "SUPER + E" (run "uwsm app -- dolphin") "Apps: File manager")
        (bindWith "SUPER + SUPER_L" search { release = true; description = "Shell: Search apps"; })
        (bindWith "SUPER + SUPER_R" search { release = true; })
        (bind "SUPER + R" search "Shell: Search apps")
        (bind "SUPER + Tab" (panel "overviewWorkspacesToggle") "Shell: Workspace overview")
        (bind "SUPER + A" (panel "sidebarLeftToggle") "Shell: Left sidebar")
        (bind "SUPER + N" (panel "sidebarRightToggle") "Shell: Notifications and quick settings")
        (bind "SUPER + I" (run "${qs}/bin/qs -p ${assets}/ii/settings.qml") "Shell: Desktop settings")
        (bind "SUPER + V" (panel "overviewClipboardToggle") "Shell: Clipboard history")
        (bind "SUPER + Slash" (panel "cheatsheetToggle") "Shell: Shortcut list")
        (bind "CTRL + SUPER + T" (panel "wallpaperSelectorToggle") "Shell: Choose wallpaper")
        (bind "SUPER + SHIFT + S" (panel "regionScreenshot") "Capture: Screenshot a region")
        (bind "CTRL + ALT + Delete" (panel "sessionToggle") "Session: Power menu")
        (bind "SUPER + L" (run "loginctl lock-session") "Session: Lock")
        (bind "SUPER + SHIFT + R" (run "hyprctl reload config-only") "Session: Reload Hyprland")
        (bind "CTRL + SUPER + R" (run "systemctl --user restart end4-shell.service") "Session: Restart shell")
        (bind "SUPER + Q" (lua "hl.dsp.window.close()") "Window: Close")
        (bind "SUPER + F" (lua ''hl.dsp.window.fullscreen({mode="fullscreen", action="toggle"})'') "Window: Fullscreen")
        (bind "SUPER + ALT + Space" (lua ''hl.dsp.window.float({action="toggle"})'') "Window: Float or tile")
        (bindWith "SUPER + mouse:272" (lua "hl.dsp.window.drag()") { mouse = true; description = "Window: Drag"; })
        (bindWith "SUPER + mouse:273" (lua "hl.dsp.window.resize()") { mouse = true; description = "Window: Resize"; })
        (repeatKey "XF86AudioRaiseVolume" "wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+")
        (repeatKey "XF86AudioLowerVolume" "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-")
        (repeatKey "XF86MonBrightnessUp" "brightnessctl -c backlight set +5%")
        (repeatKey "XF86MonBrightnessDown" "brightnessctl -c backlight --min-value=1 set 5%-")
        (bind "XF86AudioMute" (run "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle") "Media: Mute")
        (bind "XF86AudioMicMute" (run "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle") "Media: Mute microphone")
        (bind "XF86AudioPlay" (run "playerctl play-pause") "Media: Play or pause")
        (bind "XF86AudioNext" (run "playerctl next") "Media: Next")
        (bind "XF86AudioPrev" (run "playerctl previous") "Media: Previous")
      ] ++ lib.concatMap (direction: [
        (bind "SUPER + ${direction}" (lua ''hl.dsp.focus({direction="${direction}"})'') "Window: Focus ${direction}")
        (bind "SUPER + SHIFT + ${direction}" (lua ''hl.dsp.window.move({direction="${direction}"})'') "Window: Move ${direction}")
      ]) [ "left" "right" "up" "down" ]
      ++ lib.concatMap (i: let
        ws = toString i;
        key = if i == 10 then "0" else ws;
      in [
        (bind "SUPER + ${key}" (lua "hl.dsp.focus({workspace=${ws}})") "Workspace: Go to ${ws}")
        (bind "SUPER + SHIFT + ${key}" (lua "hl.dsp.window.move({workspace=${ws}})") "Workspace: Move window to ${ws}")
      ]) (lib.range 1 10);
    };

    # The shell updates these two small, writable Lua files from its UI.
    extraConfig = ''
      require("hyprland.colors")
      require("hyprland.shellOverrides.main")
    '';
  };
}
