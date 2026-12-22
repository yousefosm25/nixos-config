# Home Manager module. Add ./hyprdot.nix to your home.nix imports.
# Requires Home Manager 26.05+ and the UWSM session from hyprland.nix.
{ config, lib, pkgs, ... }:

let
  # Keep this revision in sync with kitty.nix. These are a matched pair. The Quickshell revision is the one end-4 pins
  # in sdata/dist-arch/illogical-impulse-quickshell-git/PKGBUILD at this commit.
  dots = builtins.fetchGit {
    url = "https://github.com/end-4/dots-hyprland.git";
    rev = "cbd6bd02f80547431d0e68b095f1d3ae4aeab201";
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
  settingsFile = "${configDir}/illogical-impulse/config.json";
  defaultWallpaper = "${configDir}/quickshell/ii/assets/images/default_wallpaper.png";
  lockImage = "${generated}/lock-wallpaper.png";
  lockDefaults = "end4/xdg-defaults";
  lockConfig = "${lockDefaults}/hypr/hyprlock.conf";

  # Optional presets are only seeded if there is no personal file at that path.
  # Turn these off before installing to keep a smaller system closure.
  installOffice = true;
  installUpscayl = true;
  installSecondaryPresets = true;
  # Set for an unusual configuration path or for a small/custom NixOS channel.
  updateConfig = "/etc/nixos";
  updateChannel = "";
  updateHost = ""; # Empty uses the running hostname for flakes.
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
  kdePython = pkgs.python3;
  busyScript = pkgs.writeText "end4-busy.py" ''
    """Signal the session menu when a local package transaction or rebuild is active."""
    from pathlib import Path
    import os
    import sys

    def busy(argv):
        if not argv:
            return False
        name=os.path.basename(argv[0]).strip(".").removesuffix("-wrapped")
        args=argv[1:]
        if name.startswith(("python","bash","perl","ruby","zsh","dash")) or name=="sh":
            for index,token in enumerate(args[:4]):
                if token in ("-c","-m","--command"):
                    return token == "-m" and any(x.startswith("nixos_rebuild") for x in args[1:3])
                if not token.startswith("-"):
                    name=os.path.basename(token).strip(".").removesuffix("-wrapped")
                    args=args[index+1:]
                    break
        if name in ("nixos-rebuild","nixos-rebuild-ng","nixos-rebuild-ng.py","nixos-rebuild.py","nix-build","nix-collect-garbage"):
            return True
        if name in {"nix","nom"}:
            for i,a in enumerate(args):
                if a in {"build","upgrade-nix","copy"}: return True
                if a in {"flake","profile","store"}:
                    return any(x in {"update","lock","install","remove","upgrade","rollback","delete","gc","optimise","repair"} for x in args[i+1:])
        if name=="home-manager": return any(a in {"build","switch","bootstrap"} for a in args)
        if name=="nh": return any(a in {"build","switch","boot","test","clean"} for a in args)
        if name=="nix-env": return any(a.startswith(("-i","-u","-e","--install","--upgrade","--uninstall","--set")) for a in args)
        if name=="nix-store": return any(a in {"-r","--realise","--gc","--repair-path"} for a in args)
        if name=="nix-channel": return "--update" in args
        return False

    def running(proc=Path("/proc")):
        for p in proc.glob("[0-9]*/cmdline"):
            try:
                raw=p.read_bytes()
                if raw and busy(os.fsdecode(raw.rstrip(b"\0")).split("\0")):
                    return True
            except OSError:
                continue
        return False

    if __name__=="__main__":
        sys.exit(0 if running() else 1)
  '';
  busyTool = pkgs.writeShellScriptBin "end4-busy" ''
    exec ${pkgs.python3}/bin/python3 ${busyScript} "$@"
  '';
  soundTool = pkgs.writeShellScriptBin "end4-sound" ''
    export PATH=${lib.makeBinPath [ pkgs.pipewire (lib.getBin pkgs.pulseaudio) ]}:$PATH
    export END4_FREEDESKTOP=${pkgs.sound-theme-freedesktop}/share
    export END4_OCEAN=${pkgs.kdePackages.ocean-sound-theme}/share
    set -eu
    name=''${1:-}
    theme=''${2:-freedesktop}
    [[ "$theme" =~ ^[a-zA-Z0-9_-]+$ ]] || theme=freedesktop
    [[ "$name" =~ ^[a-zA-Z0-9_-]+$ ]] || exit 2
    case "$name" in
      power-plug) extra=(power-plug-ac device-added) ;;
      power-unplug) extra=(power-unplug-ac device-removed) ;;
      complete) extra=(battery-full dialog-information) ;;
      suspend-error) extra=(battery-caution dialog-error) ;;
      alarm-clock-elapsed) extra=(alarm-clock-elapsed dialog-information) ;;
      *) extra=(dialog-warning) ;;
    esac
    IFS=: read -ra dirs <<< "''${XDG_DATA_DIRS:-/run/current-system/sw/share}"
    dirs=("''${XDG_DATA_HOME:-$HOME/.local/share}" "''${dirs[@]}" "$END4_FREEDESKTOP" "$END4_OCEAN")
    for event in "$name" "''${extra[@]}" dialog-information; do
      for pack in "$theme" freedesktop ocean Ocean; do
        for root in "''${dirs[@]}"; do
          [[ "$root" == /* ]] || continue
          for ext in oga ogg wav; do
            file="$root/sounds/$pack/stereo/$event.$ext"
            [[ -f "$file" ]] || continue
            if [[ "''${3:-}" == --resolve ]]; then printf '%s\n' "$file"; exit 0; fi
            pw-play "$file" 2>/dev/null || paplay "$file"
            exit $?
          done
        done
      done
    done
    exit 1
  '';
  extrasPatch = pkgs.writeText "end4-nixos-desktop.patch" ''
    --- a/ii/services/Audio.qml
    +++ b/ii/services/Audio.qml
    @@ -116,24 +116,5 @@
     
         function playSystemSound(soundName) {
    -        const ogaPath = `/usr/share/sounds/''${root.audioTheme}/stereo/''${soundName}.oga`;
    -        const oggPath = `/usr/share/sounds/''${root.audioTheme}/stereo/''${soundName}.ogg`;
    -
    -        // Try playing .oga first
    -        let command = [
    -            "ffplay",
    -            "-nodisp",
    -            "-autoexit",
    -            ogaPath
    -        ];
    -        Quickshell.execDetached(command);
    -
    -        // Also try playing .ogg (ffplay will just fail silently if file doesn't exist)
    -        command = [
    -            "ffplay",
    -            "-nodisp",
    -            "-autoexit",
    -            oggPath
    -        ];
    -        Quickshell.execDetached(command);
    +        Quickshell.execDetached(["end4-sound", soundName, root.audioTheme]);
         }
     }
    --- a/ii/services/SessionWarnings.qml
    +++ b/ii/services/SessionWarnings.qml
    @@ -24,5 +24,5 @@
         Process {
             id: detectPackageManagerProc
    -        command: ["bash", "-c", "pidof yay paru dnf zypper apt apx xbps snap apk yum epsi pikman || ls /var/lib/pacman/db.lck"]
    +        command: ["bash", "-c", "end4-busy || pidof yay paru dnf zypper apt apx xbps snap apk yum epsi pikman || ls /var/lib/pacman/db.lck"]
             onExited: (exitCode, exitStatus) => {
                 root.packageManagerRunning = (exitCode === 0);
    --- a/ii/modules/ii/bar/BarContent.qml
    +++ b/ii/modules/ii/bar/BarContent.qml
    @@ -325,5 +325,5 @@
                     implicitHeight: Appearance.sizes.baseBarHeight - 5
                     buttonRadius: Appearance.rounding.full
    -                onClicked: Quickshell.execDetached(["bash", "-c", Config.options.apps.update])
    +                onClicked: Quickshell.execDetached((Config.options.apps.update === "kitty --hold end4-updates") ? ["kitty", "--hold", "end4-updates", "--review"] : ["bash", "-c", Config.options.apps.update])
                     StyledText {
                         id: updateText
    @@ -334,5 +334,5 @@
                     }
                     StyledToolTip {
    -                    text: Translation.tr("Changed NixOS sources: %1").arg(Updates.count)
    +                    text: Translation.tr("%1 package updates").arg(Updates.count)
                     }
                 }
    --- a/ii/modules/waffle/bar/UpdatesButton.qml
    +++ b/ii/modules/waffle/bar/UpdatesButton.qml
    @@ -15,8 +15,8 @@
         iconSize: 20 // Needed because the icon appears to have some padding
         iconMonochrome: true
    -    tooltipText: Translation.tr("Changed NixOS sources: %1").arg(Updates.count)
    +    tooltipText: Translation.tr("%1 package updates").arg(Updates.count)
     
         onClicked: {
    -        Quickshell.execDetached(["bash", "-c", Config.options.apps.update]);
    +        Quickshell.execDetached((Config.options.apps.update === "kitty --hold end4-updates") ? ["kitty", "--hold", "end4-updates", "--review"] : ["bash", "-c", Config.options.apps.update]);
         }
     
    --- a/ii/modules/settings/ServicesConfig.qml
    +++ b/ii/modules/settings/ServicesConfig.qml
    @@ -209,5 +209,5 @@
     
             ConfigSwitch {
    -            text: Translation.tr("Check tracked NixOS sources")
    +            text: Translation.tr("Check for package updates")
                 checked: Config.options.updates.enableCheck
                 onCheckedChanged: {
  '';
  profileMigration = pkgs.writeText "end4-konsole.py" ''
    from pathlib import Path
    import os, re, sys, tempfile
    current, stock, new = map(Path, sys.argv[1:])
    if not current.is_file() or current.is_symlink():
        sys.exit(0)
    original = current.read_bytes()
    normalized = re.sub(rb"(?m)^Command=/nix/store/[a-z0-9]{32}-zsh-[^/\r\n]+/bin/zsh$", b"Command=DEFAULT", original)
    if normalized == original or b"ColorScheme=Breeze" not in normalized:
        sys.exit(0)
    expected = re.sub(rb"(?m)^Command=.*$", b"Command=DEFAULT", stock.read_bytes())
    if normalized.replace(b"ColorScheme=Breeze", b"ColorScheme=MaterialYou") != expected:
        sys.exit(0)
    with tempfile.NamedTemporaryFile(dir=current.parent, prefix=".end4-previous-", delete=False) as backup:
        backup.write(original)
    with tempfile.NamedTemporaryFile(dir=current.parent, delete=False) as target:
        target.write(new.read_bytes())
    os.replace(target.name, current)
    print("Original end4 Konsole profile backed up to", backup.name)
  '';


  microtex = pkgs.stdenv.mkDerivation {
    pname = "end4-microtex";
    version = "unstable-e8c6e58";
    src = builtins.fetchGit {
      url = "https://github.com/end-4/MicroTeX.git";
      rev = "e8c6e58b1306119e51297b02f0b449fa7300416d";
      shallow = true;
    };
    nativeBuildInputs = [ pkgs.cmake pkgs.pkg-config ];
    buildInputs = with pkgs; [
      tinyxml-2 fontconfig gtkmm3 gtksourceviewmm gtksourceview3
      cairomm_1_0 glibmm_2_4
    ];
    cmakeFlags = [ "-DHAVE_LOG=OFF" "-DGRAPHICS_DEBUG=OFF" "-DBUILD_SHARED_LIBS=OFF" ];
    installPhase = ''
      runHook preInstall
      install -Dm755 LaTeX "$out/libexec/end4-math/LaTeX"
      cp -R res "$out/libexec/end4-math/"
      runHook postInstall
    '';
  };
  renderMath = pkgs.writeShellScriptBin "end4-math" ''
    set -eu
    umask 077
    export PATH=${pkgs.coreutils}/bin:$PATH
    [[ $# == 4 && "$2" == /*.svg && "$3" =~ ^[0-9]+([.][0-9]+)?$ ]] || exit 2
    mkdir -p -- "$(dirname -- "$2")"
    cd ${microtex}/libexec/end4-math
    temp=$(mktemp --suffix=.svg -- "$2.XXXXXXXX")
    trap 'rm -f -- "$temp"' EXIT
    timeout 12 ./LaTeX -headless "-input=$1" "-output=$temp" "-textsize=$3" \
      -padding=4 "-foreground=$4" -maxwidth=0.85
    test -s "$temp"
    mv -fT -- "$temp" "$2"
  '';

  # Keep Plasma's user control panel scoped to this process. KDE Plasma is not started.
  userPanel = pkgs.writeShellScriptBin "end4-users" ''
    kde=${pkgs.kdePackages.plasma-workspace}
    export XDG_DATA_DIRS="$kde/share:${pkgs.kdePackages.systemsettings}/share:''${XDG_DATA_DIRS:-/usr/share}"
    export QT_PLUGIN_PATH="$kde/${pkgs.kdePackages.qtbase.qtPluginPrefix}''${QT_PLUGIN_PATH:+:$QT_PLUGIN_PATH}"
    export QML_IMPORT_PATH="$kde/${pkgs.kdePackages.qtbase.qtQmlPrefix}''${QML_IMPORT_PATH:+:$QML_IMPORT_PATH}"
    exec ${pkgs.kdePackages.kcmutils}/bin/kcmshell6 kcm_users
  '';

  # Read-only comparisons. A check never switches a generation or rewrites flake.lock.
  updateScript = pkgs.writeText "end4-updates.py" ''
    """Estimate package updates or compare complete NixOS builds, including dependencies."""
    import argparse
    import fcntl
    import hashlib
    import json
    import os
    from pathlib import Path
    import re
    import shlex
    import socket
    import subprocess
    import sys
    import tempfile

    nix = ["nix", "--extra-experimental-features", "nix-command flakes"]
    expr = r"""let
      rev = builtins.getEnv "END4_NIXPKGS_REV";
      source = builtins.getFlake ("github:NixOS/nixpkgs/" + rev);
      lib = source.lib;
      pkgs = source.legacyPackages.''${builtins.currentSystem};
      installed = builtins.fromJSON (builtins.readFile (builtins.getEnv "END4_LIST"));
      lookup = row:
        let
          get = set:
            let
              drv = set.''${row.name} or null;
              version = if lib.isDerivation drv && lib.getName drv == row.name
                        then lib.getVersion drv else "";
              result = builtins.tryEval (builtins.deepSeq version version);
            in if result.success && builtins.isString result.value then result.value else "";
          values = map get [ pkgs pkgs.kdePackages pkgs.qt6Packages pkgs."nerd-fonts" ];
          newest = lib.findFirst (v: v != "") "" values;
        in {
          inherit (row) name version;
          inherit newest;
          newer = newest != "" && builtins.compareVersions newest row.version > 0;
        };
    in map lookup installed
    """
    def output(cmd, timeout=35, **extra):
        process = subprocess.run(cmd, text=True, capture_output=True, timeout=timeout,
            env={**os.environ, "GIT_TERMINAL_PROMPT":"0", "LC_ALL":"C", **extra})
        if process.returncode:
            raise ValueError(process.stderr.strip()[-400:] or "Command failed: "+cmd[0])
        return process.stdout.strip()

    class Offline(Exception):
        pass

    def revision(ref):
        """Fetch a small commit response first. Never substitute another branch."""
        from urllib.parse import quote
        branch=ref or "HEAD"
        def curl(url):
            return output(["curl","-q","-fsSL","--proto","=https","--proto-redir","=https",
                "--connect-timeout","4","--max-time","8","--max-filesize","4000000",
                "-A","end4-nixos-updater/1.1",url],11)
        def api_lookup():
            raw=curl("https://api.github.com/repos/NixOS/nixpkgs/commits/"+quote(branch,safe=""))
            return json.loads(raw)["sha"]
        def git_lookup():
            name="refs/heads/"+ref if ref else "HEAD"
            raw=output(["git","ls-remote","--exit-code","https://github.com/NixOS/nixpkgs.git",name],9)
            for row in raw.splitlines():
                parts=row.split()
                if len(parts)==2 and parts[1]==name:
                    return parts[0]
            return ""
        def channel_lookup():
            return curl("https://channels.nixos.org/"+branch+"/git-revision")
        sources=[api_lookup]
        if re.fullmatch(r"nixos-(?:unstable|\d\d\.\d\d)(?:-small)?",branch):
            sources.append(channel_lookup)
        sources.append(git_lookup)
        for source in sources:
            try:
                candidate=source()
                if isinstance(candidate,str) and re.fullmatch(r"[a-f0-9]{40}",candidate):
                    return candidate
            except (KeyError,IndexError,TypeError,OSError,ValueError,subprocess.SubprocessError):
                continue
        raise Offline("Cannot reach the configured Nixpkgs branch ("+branch+").")

    def report_offline(opt,reason):
        if opt.status:
            print(json.dumps({"count":None,"full":False,"offline":True}))
            return
        if opt.count or opt.build_preview:
            print(reason,file=sys.stderr)
            sys.exit(1)
        print(reason)
        print("No update was staged. Check your connection and retry.")
        try:
            saved=json.loads((cache_path().parent/"last-status.json").read_text())
            if saved["config"]!=str(opt.config.resolve()) or saved["system"]!=str(Path("/run/current-system").resolve()):
                return
            print("Last successful estimate on "+saved["checked"]+" for "+saved["branch"]+
                  " was "+str(saved["count"])+" packages. This is not a live result.")
        except (OSError,TypeError,KeyError,ValueError):
            pass

    def remember(opt,branch,count):
        import datetime
        try:
            directory=cache_path().parent
            with tempfile.NamedTemporaryFile("w",dir=directory,delete=False) as file:
                json.dump(dict(config=str(opt.config.resolve()),system=str(Path("/run/current-system").resolve()),
                               branch=branch,count=count,checked=datetime.datetime.now().astimezone().strftime("%Y-%m-%d %H:%M %Z")),file)
            os.replace(file.name,directory/"last-status.json")
        except OSError:
            pass


    def target(folder):
        lock=folder/"flake.lock"
        if lock.is_file() or (folder/"flake.nix").is_file():
            tree=json.loads(lock.read_text())
            graph=tree["nodes"]
            inputs=graph[tree["root"]].get("inputs",{})
            def resolve(path,seen=()):
                if not path or len(path)>32 or len(seen)>32 or tuple(path) in seen:
                    return None
                nodeid=tree["root"]
                route=[]
                for part in path:
                    if not isinstance(part,str) or not re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]*",part):
                        return None
                    edge=graph.get(nodeid,{}).get("inputs",{}).get(part)
                    if isinstance(edge,list):
                        found=resolve(edge,seen+(tuple(path),))
                        if not found:
                            return None
                        nodeid,route=found
                    elif isinstance(edge,str) and edge in graph:
                        nodeid=edge
                        route.append(part)
                    else:
                        return None
                return nodeid,route
            for alias in sorted(inputs,key=lambda name: name!="nixpkgs"):
                found=resolve([alias])
                if not found:
                    continue
                nodeid,route=found
                key="/".join(route)
                orig=graph[nodeid].get("original",{})
                github=(orig.get("type")=="github" and orig.get("owner","").lower()=="nixos" and
                        orig.get("repo","").lower()=="nixpkgs" and orig.get("host","github.com")=="github.com")
                git=(orig.get("type")=="git" and
                     orig.get("url","").lower().rstrip("/").removesuffix(".git")=="https://github.com/nixos/nixpkgs")
                if not (github or git) or orig.get("dir"):
                    continue
                preview=git or isinstance(inputs[alias],list)
                ref=orig.get("ref","")
                if orig.get("rev") or re.fullmatch(r"[0-9A-Fa-f]{40}",ref):
                    # A fixed revision cannot be advanced by flake update. Compare
                    # a temporary override only. Never edit the pinned input.
                    if ref and not re.fullmatch(r"[0-9A-Fa-f]{40}",ref) and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._/-]*",ref):
                        rev=revision(ref)
                        return key,"pinned vs "+ref,rev
                    _,channel,rev=channel_target()
                    return key,"pinned vs "+channel,rev
                if ref and not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._/-]*",ref):
                    continue
                branch="refs/heads/"+ref if ref else "HEAD"
                rev=revision(ref)
                return key, ("preview vs " if preview else "")+(ref or "HEAD"), rev
            raise ValueError("No supported Nixpkgs input. Use --compare with a local build.")
        return channel_target()

    def channel_target():
        channel=os.environ.get("END4_CHANNEL","")
        if not channel:
            release=json.loads(output(["nixos-version","--json"]))["nixosVersion"]
            channel="nixos-unstable" if "pre" in release or "unstable" in release else "nixos-"+release[:5]
        if not re.fullmatch(r"nixos-(?:unstable|[0-9]{2}[.][0-9]{2})(?:-small)?",channel):
            raise ValueError("Set updateChannel in the module to the channel name.")
        rev=revision(channel)
        return None,channel,rev

    def closure(root):
        # Query the complete runtime graph. This includes unversioned store paths.
        paths=output(["nix-store","--query","--requisites",str(root)],120).splitlines()
        result={s for s in paths if s.startswith("/nix/store/")}
        if not result:
            raise ValueError("Could not enumerate the system closure.")
        return result

    def split_store(path):
        label=re.sub(r"^[a-z0-9]{32}-","",Path(path).name)
        label=re.sub(r"-(dev|out|doc|devdoc|lib|bin|info|man|debug|tools|share|headers)$","",label)
        match=re.match(r"^(.+?)-([0-9][A-Za-z0-9+._~-]*)$",label)
        return (match[1],match[2]) if match else (label,"")

    def indirect_versions():
        try:
            paths=closure("/run/current-system")
        except (OSError,ValueError,subprocess.SubprocessError):
            return set()
        pairs=set()
        for path in paths:
            name,version=split_store(path)
            if version and re.fullmatch(r"[a-zA-Z0-9_.+-]+",name):
                pairs.add((name,version))
        return pairs

    def cache_path():
        directory=Path(os.environ.get("XDG_CACHE_HOME") or Path.home()/".cache")/"end4-updates"
        directory.mkdir(mode=0o700,parents=True,exist_ok=True)
        return directory/"full-comparison.json"

    def identity(folder, rev):
        data=hashlib.sha256()
        for name in (str(folder.resolve()),rev,str(Path("/run/current-system").resolve()),
                     os.getenv("END4_HOST") or socket.gethostname()):
            data.update(name.encode()+b"\0")
        inputs=[folder/"flake.lock",Path(os.environ["END4_HOME_PACKAGES"])]
        inputs+=sorted(folder.rglob("*.nix"))
        for f in inputs:
            if f.is_file():
                data.update(str(f).encode()+b"\0"+f.read_bytes()+b"\0")
        return data.hexdigest()

    def change_set(old,new):
        # Count a version replacement once. Compare all paths even for a rebuild
        # whose version string has stayed the same, or a package with no version.
        added,removed=new-old,old-new
        names=sorted({split_store(p)[0] for p in added | removed})
        return {"count":len(names),"names":names,"added":sorted(added),"removed":sorted(removed),
                "oldSize":len(old),"newSize":len(new)}

    def report_full(doc):
        print(f"Complete system comparison  ·  {doc['oldSize']} → {doc['newSize']} runtime paths")
        print(f"{doc['count']} changed package or output names, including rebuilds and dependencies.")
        print(f"Added {len(doc['added'])} store paths. Removed {len(doc['removed'])}.")
        for flag,items in [("-",doc["removed"]),("+",doc["added"])]:
            for path in items:
                print(flag,path)
        print("No generation was activated or staged.")

    def build_preview(folder,key,rev):
        if not sys.stdin.isatty():
            raise ValueError("Open the comparison from NixOS updates in Settings.")
        if not re.fullmatch("[0-9a-f]{40}",rev):
            raise ValueError("Invalid Nixpkgs revision")
        host=os.getenv("END4_HOST") or socket.gethostname()
        if not re.fullmatch(r"[A-Za-z0-9_-][A-Za-z0-9._-]*",host):
            raise ValueError("Check updateHost.")
        print("This builds a temporary candidate with your configuration. It can take time and disk space.")
        print("The current system, channel and flake.lock stay in place.")
        print("Configuration:",folder,"   Nixpkgs:",rev)
        if input("Type BUILD to compare all runtime paths, or Enter to cancel. ").strip()!="BUILD":
            print("Cancelled.")
            return
        initial=identity(folder,rev)
        source="github:NixOS/nixpkgs/"+rev
        with tempfile.TemporaryDirectory(prefix="end4-compare-") as tmp:
            dest=Path(tmp)/"candidate"
            command=nix+["build","--out-link",str(dest),"--no-write-lock-file"]
            environment=dict(os.environ)
            if key:
                command+=["--override-input",key,source,str(folder.resolve())+'#nixosConfigurations."'+host+'".config.system.build.toplevel']
            else:
                conf=(folder/"configuration.nix").resolve(strict=True)
                environment["END4_PREVIEW_SYSTEM"]=str(conf)
                environment["END4_PREVIEW_SOURCE"]=source
                command+=["--impure","--expr",r"""let
                  src = (builtins.getFlake (builtins.getEnv "END4_PREVIEW_SOURCE")).outPath;
                  config = builtins.toPath (builtins.getEnv "END4_PREVIEW_SYSTEM");
                in (import (src + "/nixos") { configuration = config; }).system"""]
            subprocess.run(command,check=True,env=environment)
            if not (dest/"activate").is_file():
                raise ValueError("The build did not return a NixOS system.")
            doc=change_set(closure("/run/current-system"),closure(dest.resolve(strict=True)))
            if identity(folder,rev)!=initial:
                raise ValueError("System or configuration changed during comparison. Refresh to try again.")
            doc.update(key=initial,candidate=str(dest.resolve()),revision=rev)
            file=cache_path()
            with tempfile.NamedTemporaryFile(dir=file.parent,mode="w",delete=False) as saved:
                json.dump(doc,saved)
            os.replace(saved.name,file)
            report_full(doc)
        try:
            subprocess.run(["qs","-c","ii","ipc","call","end4Updates","refresh"],timeout=3,check=False)
        except (OSError,subprocess.TimeoutExpired):
            pass

    def full_result(folder,rev):
        try:
            file=cache_path()
            if not file.is_file():
                return None
            doc=json.loads(file.read_text())
            if doc.get("key")==identity(folder,rev):
                return doc
        except (OSError,TypeError,ValueError,AttributeError):
            pass
        return None

    def manifest():
        files=[Path("/etc/end4/system-packages.json"),Path(os.environ["END4_HOME_PACKAGES"])]
        packages=set()
        for path in files:
            if path.is_file():
                for p in json.loads(path.read_text()):
                    if p.get("name") and p.get("version"):
                        packages.add((p["name"],p["version"]))
        packages.update(indirect_versions())
        if not packages:
            raise ValueError("No package lists. Activate the NixOS and Home Manager modules first.")
        return [dict(name=k,version=v) for k,v in sorted(packages)]

    def available(rev,installed,refresh):
        if not re.fullmatch("[a-f0-9]{40}",rev):
            raise ValueError("Invalid Nixpkgs revision")
        body=json.dumps(installed)
        key=hashlib.sha256((expr+rev+body).encode()).hexdigest()
        cache=Path(os.getenv("XDG_CACHE_HOME") or Path.home()/".cache")/"end4-updates"
        cache.mkdir(parents=True,exist_ok=True,mode=0o700)
        file=cache/"packages.json"
        with (cache/"lock").open("a") as guard:
            fcntl.flock(guard,fcntl.LOCK_EX)
            if file.is_file() and not refresh:
                try:
                    saved=json.loads(file.read_text())
                    if saved["key"]==key:
                        return saved["rows"]
                except (ValueError,KeyError,TypeError):
                    pass
            with tempfile.NamedTemporaryFile(mode="w",dir=cache) as tmp:
                tmp.write(body)
                tmp.flush()
                result=output(nix+["eval","--impure","--json","--expr",expr],timeout=300,
                    END4_NIXPKGS_REV=rev,END4_LIST=tmp.name)
            rows=json.loads(result)
            if not isinstance(rows,list) or not any(r["newest"] for r in rows):
                raise ValueError("The package index could not be matched.")
            with tempfile.NamedTemporaryFile(mode="w",dir=cache,delete=False) as tmp:
                json.dump(dict(key=key,rows=rows),tmp)
            os.replace(tmp.name,file)
            return rows

    def compare(candidate):
        candidate=candidate.resolve(strict=True)
        if not (candidate/"activate").is_file():
            raise ValueError("Expected a NixOS build result with an activation script")
        changes=output(nix+["store","diff-closures","/run/current-system",str(candidate)],120)
        print(changes)
        print(f"\n{len(changes.splitlines())} change entries in the local build.")

    def stage(folder,key):
        if not sys.stdin.isatty():
            raise ValueError("Run the update in an interactive terminal.")
        if key:
            host=os.getenv("END4_HOST") or socket.gethostname()
            if not re.fullmatch(r"[A-Za-z0-9._-]+",host):
                raise ValueError("Check updateHost.")
            command=["sudo",*nix,"flake","update","--flake",str(folder),key]
            build=["sudo","nixos-rebuild","boot","--flake",str(folder)+"#"+host]
            print("Updates the selected Nixpkgs input and its dependencies. A backup of flake.lock will be made.")
        else:
            if folder!=Path("/etc/nixos"):
                raise ValueError("Use your usual rebuild command for a non-default channel configuration.")
            command=[]
            build=["sudo","nixos-rebuild","boot","--upgrade"]
            print("This updates the system channel and builds the next boot generation.")
        print("The whole NixOS configuration can change. The package list is a preview.")
        for cmd in (command,build):
            if cmd: print(shlex.join(cmd))
        if input("Type BOOT to stage the update, or press Enter to cancel. ").strip()!="BOOT":
            print("Cancelled.")
            return
        if command:
            backup=subprocess.check_output(["sudo","mktemp","-d","/var/tmp/end4-lock-XXXXXXXX"],text=True).strip()
            subprocess.run(["sudo","cp","--",str(folder/"flake.lock"),backup+"/flake.lock"],check=True)
            print("Lock backup:",backup+"/flake.lock",flush=True)
            subprocess.run(command,check=True)
        subprocess.run(build,check=True)
        print("New generation staged. Reboot when ready.")

    def main():
        parser=argparse.ArgumentParser(description=__doc__)
        mode=parser.add_mutually_exclusive_group()
        mode.add_argument("--count",action="store_true")
        mode.add_argument("--status",action="store_true",help="machine-readable count for the desktop")
        mode.add_argument("--build-preview",action="store_true",help="build a temporary candidate and compare the entire system")
        mode.add_argument("--compare",type=Path,metavar="SYSTEM")
        mode.add_argument("--review",action="store_true",help="offer to stage an update after displaying versions")
        parser.add_argument("--refresh",action="store_true")
        parser.add_argument("--config",type=Path,default=Path(os.getenv("END4_CONFIG","/etc/nixos")))
        opt=parser.parse_args()
        if opt.compare:
            compare(opt.compare)
            return
        try:
            key,branch,rev=target(opt.config)
        except Offline as err:
            return report_offline(opt,str(err))
        pinned=branch.startswith("pinned vs ")
        if pinned and not (opt.status or opt.count):
            print("Fixed Nixpkgs revision. Comparing against "+branch.removeprefix("pinned vs ")+". Your pin will stay unchanged.")
        if opt.build_preview:
            build_preview(opt.config,key,rev)
            return
        complete=full_result(opt.config,rev) if not opt.refresh else None
        if complete is not None and (opt.count or opt.status):
            print(json.dumps(dict(count=complete["count"],full=True)) if opt.status else complete["count"])
            return
        try:
            rows=available(rev,manifest(),opt.refresh)
        except subprocess.TimeoutExpired:
            return report_offline(opt,"The Nix package comparison took too long.")
        except ValueError as err:
            if any(word in str(err).lower() for word in ["timed out","could not resolve host","couldn't resolve host","unable to download","connection refused","network is unreachable","connection reset","failed to connect"]):
                return report_offline(opt,"Could not download the package index.")
            raise
        changes={}
        for row in rows:
            if row["newer"]: changes.setdefault(row["name"],row)
        remember(opt,branch,len(changes))
        if opt.status:
            print(json.dumps(dict(count=len(changes),full=False)))
            return
        if opt.count:
            print(len(changes))
            return
        print(f"Nixpkgs {branch} at {rev[:10]}  ·  {len(changes)} packages with newer versions")
        for name,row in sorted(changes.items()):
            print(f"{name:32s}  {row['version']} → {row['newest']}")
        print(f"\nCompared {sum(bool(x['newest']) for x in rows)} of {len(rows)} installed version entries.")
        print("These version matches are estimates. Use Compare full system in Settings to include all outputs.")
        if complete is not None:
            print(f"Last full build for this configuration and revision had {complete['count']} changed output names.")
            print(f"Added {len(complete['added'])} paths and removed {len(complete['removed'])}.")
        if opt.review:
            if branch.startswith("preview vs "):
                print("Read-only comparison. Staging is disabled for Git and followed inputs.")
            elif pinned:
                print("Read-only comparison. Staging is disabled for a fixed revision.")
            else:
                stage(opt.config,key)

    if __name__=="__main__":
        try:
            main()
        except (KeyError,IndexError,TypeError,ValueError,OSError,subprocess.SubprocessError,EOFError) as err:
            print("end4-updates:",err,file=sys.stderr)
            sys.exit(1)
  '';
  updateTool = pkgs.writeShellScriptBin "end4-updates" ''
    export PATH=${lib.makeBinPath [ pkgs.curl pkgs.gitMinimal ]}:$PATH
    export END4_CONFIG=${lib.escapeShellArg updateConfig}
    export END4_CHANNEL=${lib.escapeShellArg updateChannel}
    export END4_HOST=${lib.escapeShellArg updateHost}
    export END4_HOME_PACKAGES=${lib.escapeShellArg "${configDir}/end4/home-packages.json"}
    exec ${pkgs.python3}/bin/python3 ${updateScript} "$@"
  '';
  browserPaletteSource = pkgs.writeText "end4-browser-palette.py" ''
    """Expose only the active desktop color roles to a local browser extension."""
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
    import json
    from pathlib import Path
    import re
    import sys
    
    ADDRESS = ("127.0.0.1",17483)
    ROLES = ("background","on_surface","surface_container_low","surface_container",
             "surface_container_high","primary","on_primary","primary_container",
             "on_primary_container","outline_variant")
    
    def palette(folder):
        path=folder/"colors.json"
        if path.is_symlink() or not path.is_file() or path.stat().st_size>131072:
            raise ValueError()
        raw=json.loads(path.read_bytes())
        colors={key:raw[key] for key in ROLES}
        if not all(isinstance(x,str) and re.fullmatch(r"#[a-fA-F0-9]{6}",x) for x in colors.values()):
            raise ValueError()
        # Read a single atomic snapshot. The mode preference can change before
        # the palette is generated, or differ when dark mode is forced.
        rgb=bytes.fromhex(colors["background"][1:])
        mode="dark" if max(rgb)+min(rgb)<255 else "light"
        return {"version":1,"mode":mode,"colors":colors}
    
    class Handler(BaseHTTPRequestHandler):
        timeout=3
        def log_message(self,*args):
            pass
        def do_GET(self):
            if (self.path!="/v1/palette" or self.headers.get("Host")!="127.0.0.1:17483"
                or self.headers.get("X-End4-Palette")!="1"
                or (self.headers.get("Origin","null")!="null" and not self.headers["Origin"].startswith("moz-extension://"))):
                self.send_error(403)
                return
            try:
                body=json.dumps(palette(self.server.folder),separators=(",",":")).encode()
            except (KeyError,TypeError,OSError,ValueError,RecursionError):
                self.send_error(503)
                return
            self.send_response(200)
            self.send_header("Content-Type","application/json")
            self.send_header("Cache-Control","no-store")
            self.send_header("X-Content-Type-Options","nosniff")
            self.send_header("Content-Length",str(len(body)))
            self.end_headers()
            self.wfile.write(body)
    
    if __name__=="__main__":
        if len(sys.argv)==3 and sys.argv[1]=="--mode":
            try:
                print(palette(Path(sys.argv[2]))["mode"])
            except (KeyError,TypeError,OSError,ValueError,RecursionError):
                sys.exit(1)
            sys.exit(0)
        with ThreadingHTTPServer(ADDRESS,Handler) as server:
            server.folder=Path(sys.argv[1])
            server.serve_forever()
  '';
  integrationSource = pkgs.writeText "end4-integrations.py" ''
    """Apply only the desktop integrations missing from the previous release."""
    import configparser
    import fcntl
    import json
    import os
    from pathlib import Path
    import re
    import stat
    import sys
    import tempfile
    import json5
    
    config, state, source, backup = map(Path, sys.argv[1:5])
    os.umask(0o077)
    backup.mkdir(parents=True, exist_ok=True, mode=0o700)
    state.mkdir(parents=True, exist_ok=True)
    lock = (backup / ".integrations.lock").open("a")
    fcntl.flock(lock, fcntl.LOCK_EX)
    
    def writable(p):
        return not p.is_symlink() and (not p.exists() or (p.is_file() and os.access(p, os.W_OK)))
    
    def put(p, data, save=True):
        if not writable(p):
            return
        before = p.read_bytes() if p.exists() else None
        after = data.encode("utf-8")
        if before == after:
            return
        if save:
            if p.is_relative_to(config):
                path=backup/p.relative_to(config)
            elif p.is_relative_to(Path.home()):
                path=backup/"home"/p.relative_to(Path.home())
            else:
                return
            path.parent.mkdir(parents=True,exist_ok=True)
            if before is not None and not path.exists() and not Path(str(path)+".absent").exists():
                with path.open("xb") as handle:
                    handle.write(before)
            elif before is None and not path.exists():
                Path(str(path)+".absent").touch(exist_ok=True)
        p.parent.mkdir(parents=True,exist_ok=True)
        with tempfile.NamedTemporaryFile(dir=p.parent,delete=False) as handle:
            handle.write(after)
            if before is not None:
                os.fchmod(handle.fileno(),stat.S_IMODE(p.stat().st_mode) & 0o777)
        try:
            if writable(p) and (p.read_bytes() if p.exists() else None) == before:
                os.replace(handle.name,p)
        finally:
            Path(handle.name).unlink(missing_ok=True)
    
    def update_gtk(major):
        generated = state / f"end4-gtk{major}.css"
        if not generated.is_file():
            return
        file = config / f"gtk-{major}.0" / "gtk.css"
        if not writable(file):
            return
        before = file.read_text() if file.exists() else ""
        marker = "/* end4 wallpaper */"
        line = '@import url("' + generated.as_uri() + '"); ' + marker
        stripped = "".join(x for x in before.splitlines(keepends=True) if marker not in x)
        put(file, line + "\n" + stripped)
    
    def update_fuzzel():
        p = config / "fuzzel/fuzzel.ini"
        if not writable(p) or not (state / "end4-fuzzel.ini").exists():
            return
        base = p.read_text() if p.exists() else (source / "fuzzel/fuzzel.ini").read_text().replace("Google Sans Flex","Rubik")
        line = 'include="' + str(state / "end4-fuzzel.ini") + '"'
        lines = [x for x in base.splitlines(keepends=True) if "end4-fuzzel.ini" not in x and "fuzzel_theme.ini" not in x]
        put(p, line + "\n" + "".join(lines))
    
    def dolphin():
        # Add the upstream defaults once, preserving any personal overrides.
        target = config/"dolphinrc"
        marker = backup/".dolphin-applied"
        if not writable(target) or marker.exists():
            return
        base = target.read_text() if target.exists() else ""
        defaults=configparser.RawConfigParser()
        defaults.optionxform=str
        defaults.read(source/"dolphinrc")
        for group in defaults.sections():
            values=dict(defaults[group])
            if group=="General":
                values.pop("Version",None)
            pattern = re.compile(r"(?m)^\[" + re.escape(group) + r"\][ \t]*$")
            start=pattern.search(base)
            if start is None:
                base=base.rstrip()+"\n\n["+group+"]\n"+"".join(k+"="+v+"\n" for k,v in values.items())
                continue
            rest = base[start.end():]
            end = re.search(r"(?m)^\[",rest)
            section=rest[:end.start()] if end else rest
            extra="".join("\n"+k+"="+v for k,v in values.items() if not re.search(r"(?m)^\s*"+re.escape(k)+r"\s*=",section))
            base=base[:start.end()]+extra+rest
        put(target,base)
        marker.touch()
    
    def setting(raw, key, value):
        """Edit a single JSONC value, checking the full result before writing."""
        opts = json5.loads(raw, allow_duplicate_keys=False)
        if not isinstance(opts,dict) or opts.get(key)==value:
            return raw
        want = dict(opts)
        want[key] = value
        encoded = json.dumps(value,ensure_ascii=False,indent=2)
        if key not in opts:
            start = raw.find("{")+1
            candidates = [raw[:start]+"\n  "+json.dumps(key)+": "+encoded+("," if opts else "")+"\n"+raw[start:]]
        else:
            candidates = []
            for m in re.finditer(r"""(?<![\w.])["']?"""+re.escape(key)+r"""["']?\s*:\s*""",raw):
                prev,err,end = json5.parse(raw,start=m.end(),consume_trailing=False)
                if not err and prev==opts[key]:
                    candidates.append(raw[:m.end()]+encoded+raw[end:])
        for new in candidates:
            try:
                if json5.loads(new,allow_duplicate_keys=False)==want:
                    return new
            except ValueError:
                pass
        raise ValueError("Cannot safely edit "+key)
    
    def zed(path, palettes):
        if not writable(path) or (path.exists() and path.stat().st_size>2_000_000):
            return
        raw = path.read_text() if path.exists() else "{}\n"
        if not raw.strip(): raw="{}\n"
        opts=json5.loads(raw)
        overrides=dict(opts.get("theme_overrides") or {})
        for variant,name in [("light","One Light"),("dark","One Dark")]:
            p=palettes[variant]
            roles = {
              "background":"background","text":"on_surface","text.muted":"on_surface_variant",
              "text.accent":"primary","icon":"on_surface","icon.accent":"primary",
              "border":"outline_variant","border.focused":"primary","border.selected":"primary",
              "editor.background":"surface_container_low","editor.foreground":"on_surface",
              "editor.gutter.background":"surface_container_low","editor.active_line.background":"surface_container",
              "editor.active_line_number":"primary","editor.line_number":"on_surface_variant",
              "toolbar.background":"surface_container","title_bar.background":"background",
              "status_bar.background":"surface_container","panel.background":"background",
              "tab_bar.background":"background","tab.active_background":"surface_container_low",
              "tab.inactive_background":"surface_container","surface.background":"surface_container",
              "elevated_surface.background":"surface_container_high","element.hover":"surface_container_high",
              "element.selected":"primary_container","link_text.hover":"primary",
              "terminal.background":"surface_container_low","terminal.foreground":"on_surface"}
            overrides[name]={**(overrides.get(name) or {}),**{k:p[r] for k,r in roles.items() if r in p},
                             "accents":[p[k] for k in ("primary","secondary","tertiary")]}
        raw=setting(raw,"theme",{"mode":"system","light":"One Light","dark":"One Dark"})
        put(path,setting(raw,"theme_overrides",overrides))
    
    def undo_browser_theme():
        # Only visit files recorded by our old writer. No profile discovery.
        marker=backup/".zen-extension-migration-v1"
        if marker.exists():return
        home=Path.home()
        roots=[(backup/"home/.zen",home/".zen"),(backup/"zen",config/"zen")]
        errors=False
        for old,root in roots:
            if not old.is_dir() or old.is_symlink() or root.resolve()!=root:continue
            for record in old.rglob("*"):
                if record.is_symlink() or not record.is_file():continue
                name=record.name.removesuffix(".absent")
                if name not in {"user.js","userChrome.css","end4-wallpaper.css"}:continue
                if name.endswith(".css") and record.parent.name!="chrome":continue
                target=root/record.relative_to(old).with_name(name)
                if target.resolve()!=target or not target.is_file():continue
                try:
                    if not writable(target) or target.stat().st_size>2_000_000:
                        errors=True
                        continue
                    before=target.read_bytes()
                    absent=record.name!=name
                    original=b"" if absent else record.read_bytes()
                    if name=="end4-wallpaper.css":
                        if not (before.startswith(b"/* end4 | Zen browser chrome only */") or
                                (before.startswith(b"@media (prefers-color-scheme: ") and
                                 b"--zen-main-browser-background:" in before and
                                 b"--toolbar-field-focus-border-color:" in before)):continue
                        after=original
                    else:
                        start=b"/* end4 palette begin */"
                        end=b"/* end4 palette end */"
                        if before.count(start)!=1 or before.count(end)!=1:continue
                        i=before.index(start)
                        j=before.index(end)
                        if i>=j:continue
                        body=before[i:j]
                        if (b"zen.theme.accent-color" if name=="user.js" else b"end4-wallpaper.css") not in body:continue
                        after=before[:i]+re.sub(rb"^\r?\n",b"",before[j+len(end):])
                        if after in (original+b"\n",original.replace(b"\r\n",b"\n"),original.replace(b"\r\n",b"\n")+b"\n"):
                            after=original
                    if before==after:continue
                    # Keep an exact recovery copy including any later edits.
                    saved=backup/"before-zen-extension"/record.relative_to(backup).with_name(name)
                    saved.parent.mkdir(parents=True,exist_ok=True)
                    if not saved.exists():saved.write_bytes(before)
                    if target.read_bytes()!=before:
                        errors=True
                        continue
                    if absent and not after:target.unlink()
                    else:put(target,after.decode("utf-8"),False)
                except (ValueError,OSError):
                    errors=True
        if not errors:marker.touch()
        else:print("end4: unable to restore some Zen theme files",file=sys.stderr)
    
    
    def zen_profiles():
        home=Path.home()
        roots=(home/".zen",config/"zen")
        found=set()
        for root in roots:
            if not root.is_dir() or root.resolve()!=root or not root.is_relative_to(home):continue
            for pattern in ("*/extensions/palette-sync@end4.local.xpi",
                            "Profiles/*/extensions/palette-sync@end4.local.xpi"):
                for xpi in root.glob(pattern):
                    if xpi.is_file() and xpi.resolve()==xpi:found.add(xpi.parent.parent)
            ini=root/"profiles.ini"
            if not ini.is_file() or ini.is_symlink() or ini.stat().st_size>1000000:continue
            parsed=configparser.ConfigParser(interpolation=None,strict=False)
            try:
                parsed.read(ini,encoding="utf-8-sig")
            except (configparser.Error,UnicodeError):continue
            for group in parsed.sections():
                if not group.startswith("Profile"):continue
                rel=parsed.get(group,"Path",fallback="")
                if not rel or ".." in Path(rel).parts or "\x00" in rel:continue
                profile=root/rel
                if profile==root or not profile.is_relative_to(root):continue
                if profile.is_dir() and profile.resolve()==profile:found.add(profile)
        for p in sorted(found):
            folder=p/"chrome"
            if folder.is_symlink() or (folder/"disable-palette-sync").exists():continue
            yield p

    def zen_snapshot():
        # A CSS-only fallback for the next launch. The live extension wins immediately.
        src=state/"colors.json"
        if src.is_symlink() or not src.is_file() or src.stat().st_size>131072:return
        palette=json.loads(src.read_bytes())
        base,accent,ink=[palette.get(k) for k in ("background","primary","on_surface")]
        if not all(isinstance(v,str) and re.fullmatch(r"#[0-9a-fA-F]{6}",v) for v in (base,accent,ink)):return
        rgb=bytes.fromhex(base[1:])
        mode="dark" if max(rgb)+min(rgb)<255 else "light"
        shade="0 0 0" if mode=="dark" else "255 255 255"
        marker="/* end4 Zen wallpaper snapshot */\n"
        data=(marker+'@media (forced-colors: none) and (-moz-pref("zen.widget.linux.transparency")) {\n'
              '  #main-window[windowtype="navigator:browser"]:not([lwtheme], [popup-window], [inDOMFullscreen="true"], [privatebrowsingmode]) {\n'
              f'    color-scheme: {mode} !important;\n'
              f'    --zglass-base: {base} !important;\n'
              f'    --zglass-accent: {accent} !important;\n'
              f'    --zglass-ink: {ink} !important;\n'
              f'    --zglass-clear: rgb({shade} / 40%) !important;\n'
              '    & #navigator-toolbox {\n'
              f'      color-scheme: {mode} !important;\n'
              '      & .tabbrowser-tab .tab-label { color: var(--zglass-ink) !important; }\n'
              '      & .tabbrowser-tab:is([selected],[visuallyselected]) .tab-background {\n'
              '        background: color-mix(in srgb, var(--zglass-accent) 16%, var(--zglass-base)) !important;\n'
              '        box-shadow: inset 3px 0 var(--zglass-accent) !important;\n'
              '      }\n'
              '    }\n'
              '  }\n}\n')
        for profile in zen_profiles():
            folder=profile/"chrome"
            path=folder/"end4-zen-wallpaper.css"
            if not writable(path) or not path.is_file() or path.stat().st_size>4096:continue
            if path.read_bytes().startswith(marker.encode()):put(path,data,False)

    def install_zen_colors():
        picker_css=r"""/* Keep the workspace color picker paired with the current Zen palette.
       This panel has its own color scheme and popup surface in Zen. */
    @media (forced-colors: none) {
      #main-window:root[lwtheme][theme-effective-id="palette-sync@end4.local"][windowtype="navigator:browser"]:not([privatebrowsingmode], [popup-window]) {
        &[lwt-toolbar="light"] #PanelUI-zen-gradient-generator {
          color-scheme: light !important;
        }
        &[lwt-toolbar="dark"] #PanelUI-zen-gradient-generator {
          color-scheme: dark !important;
        }
        &:is([lwt-toolbar="light"], [lwt-toolbar="dark"]) #PanelUI-zen-gradient-generator {
          --panel-background-color: var(--live-surface, Canvas) !important;
          --panel-color: var(--live-ink, CanvasText) !important;
          --zen-spaces-theme-picker-button-color: var(--panel-color) !important;
          --zen-spaces-theme-picker-background: color-mix(in srgb, var(--live-accent, AccentColor) 6%, var(--panel-background-color)) !important;
          --zen-color-contrast-10: color-mix(in srgb, var(--panel-color) 12%, transparent) !important;
          --zen-spaces-texture-handler-background: var(--panel-color) !important;
          color: var(--panel-color) !important;
          & #PanelUI-zen-gradient-generator-view {
            background-color: var(--panel-background-color) !important;
            color: var(--panel-color) !important;
          }
          & #PanelUI-zen-gradient-generator-color-click-to-add,
          & #PanelUI-zen-gradient-generator-scheme button,
          & #PanelUI-zen-gradient-generator-color-actions button,
          & :is(#PanelUI-zen-gradient-generator-color-page-left, #PanelUI-zen-gradient-generator-color-page-right) {
            color: var(--panel-color) !important;
          }
        }
      }
    }
    """
        live_css=r"""/* End4 Zen soft surface v3. Keep the tab accent at full strength.
       The panel carries Palette Sync's actual surface_container. */
    @media (forced-colors: none) {
      #main-window:root[lwtheme][theme-effective-id="palette-sync@end4.local"]:is([lwt-toolbar="dark"], [lwt-toolbar="light"])[windowtype="navigator:browser"]:not([privatebrowsingmode], [popup-window], [inDOMFullscreen="true"]) {
        --live-accent: var(--lwt-tab-line-color, var(--lwt-toolbar-field-highlight, AccentColor));
        --live-panel: var(--panel-background-color, #1a1a1a);
        --live-ink: var(--lwt-text-color, #f4f4f4);
        &[lwt-toolbar="light"] {
          --live-panel: var(--panel-background-color, #f6f6f6);
          --live-ink: var(--lwt-text-color, #222222);
          /* A workspace may retain dark colors even after a light theme arrives. */
          @supports (color: oklch(from red l c h)) {
            --live-panel: oklch(from var(--panel-background-color, #f6f6f6) max(l, 0.90) c h);
            --live-ink: oklch(from var(--lwt-text-color, #222222) min(l, 0.33) c h);
          }
        }
        --ps-text: var(--live-ink) !important;
        --zglass-ink: var(--live-ink) !important;
        --live-surface: color-mix(in srgb, var(--live-accent) 5%, var(--live-panel));
        --ps-base: var(--live-surface) !important;
        --ps-accent: var(--live-accent) !important;
        --zglass-base: var(--live-surface) !important;
        --zglass-accent: var(--live-accent) !important;
        --zglass-clear: color-mix(in srgb, var(--live-surface) 40%, transparent) !important;
        --e4-bg: var(--live-surface) !important;
        --e4-input: color-mix(in srgb, var(--live-surface) 93%, var(--e4-fg)) !important;
        & :is(#nav-bar, #zen-appcontent-navbar-wrapper) {
          background: var(--live-surface) !important;
        }
      }
    }
    """
        paired_css=r"""/* Keep browser controls on a single foreground/background pair. */
    @media (forced-colors: none) {
      #main-window:root[windowtype="navigator:browser"]:not([privatebrowsingmode], [popup-window], [inDOMFullscreen="true"]) {
        &[lwtheme][theme-effective-id="palette-sync@end4.local"] {
          /* The extension supplies both sidebar roles together. Zen can replace
             frame colors independently when the window or workspace changes. */
          --ps-base: var(--sidebar-background-color, var(--lwt-accent-color, Canvas)) !important;
          --ps-text: var(--sidebar-text-color, var(--lwt-text-color, CanvasText)) !important;
          --ps-panel: color-mix(in srgb, var(--ps-text) 7%, var(--ps-base)) !important;
          --ps-field: var(--ps-panel) !important;
          --ps-selected: color-mix(in srgb, var(--ps-accent) 19%, var(--ps-base)) !important;
          --ps-selected-text: var(--ps-text) !important;
          --zglass-base: var(--ps-base) !important;
          --zglass-ink: var(--ps-text) !important;
          --zglass-clear: color-mix(in srgb, var(--ps-base) 40%, transparent) !important;
        }
        &:is([lwtheme][theme-effective-id="palette-sync@end4.local"], :not([lwtheme])) {
          --e4-bg: var(--zglass-base, var(--ps-base, Canvas));
          --e4-fg: var(--zglass-ink, var(--ps-text, CanvasText));
          --e4-input: color-mix(in srgb, var(--e4-fg) 7%, var(--e4-bg));
          &, & :is(#navigator-toolbox, #zen-appcontent-navbar-wrapper, #nav-bar, #urlbar, #zen-essentials, .zen-essentials-container) {
            --zen-toolbar-element-bg: var(--e4-input) !important;
            --zen-toolbar-element-bg-hover: color-mix(in srgb, var(--e4-fg) 13%, var(--e4-bg)) !important;
            --zen-urlbar-background: var(--e4-input) !important;
            --toolbar-field-text-color: var(--e4-fg) !important;
            --toolbar-field-focus-color: var(--e4-fg) !important;
            --toolbar-field-focus-background-color: var(--e4-input) !important;
            --toolbar-color: var(--e4-fg) !important;
            --toolbar-text-color: var(--e4-fg) !important;
          }
          & :is(#zen-appcontent-navbar-wrapper, #nav-bar) {
            background-color: var(--e4-bg) !important;
            color: var(--e4-fg) !important;
          }
          & :is(#urlbar-background, .urlbar-background, #searchbar),
          & .tabbrowser-tab[zen-essential="true"]:not([selected], [visuallyselected], :hover) .tab-background {
            background: var(--e4-input) !important;
          }
          & :is(#urlbar-input, .urlbar-input, #urlbar, .urlbar-input-box, #searchbar, #urlbar-searchmode-switcher) {
            color: var(--e4-fg) !important;
            caret-color: var(--e4-fg) !important;
          }
          & :is(#urlbar-input, .urlbar-input, #searchbar input)::placeholder {
            color: color-mix(in srgb, var(--e4-fg) 78%, var(--e4-input)) !important;
            opacity: 1 !important;
          }
        }
      }
    }
    """
        tint_css=r"""/* End4 Zen • translucent accents let each tab keep the sidebar's local hue. */
    @media (forced-colors: none) {
      #main-window:root[windowtype="navigator:browser"]:not([privatebrowsingmode], [popup-window], [inDOMFullscreen="true"]):is([lwtheme][theme-effective-id="palette-sync@end4.local"], :not([lwtheme])) :is(#navigator-toolbox, #zen-essentials, #tabbrowser-tabs) .tabbrowser-tab:not([closing], [hidden], [drag-image]) {
        --e4-tint: var(--live-accent, var(--zglass-accent, var(--zen-primary-color, AccentColor)));
        --e4-rest: color-mix(in srgb, var(--e4-tint) 9%, transparent);
        --e4-over: color-mix(in srgb, var(--e4-tint) 17%, transparent);
        --e4-active: color-mix(in srgb, var(--e4-tint) 24%, transparent);

        /* Only the favicon signals that a website is unloaded. Keep the
           wallpaper tint, text, media indicators and close button in color. */
        &:is([pending], [discarded], [zen-unloaded]) {
          &, & > .tab-stack, & > .tab-stack > .tab-content,
          & .tab-label-container, & .tab-label, & .tab-icon-stack {
            filter: none !important;
          }
          &:not([zen-essential], :hover, [selected], [visuallyselected], [multiselected="true"]) > .tab-stack > .tab-background {
            background: transparent !important;
          }
          & .tab-icon-image {
            filter: grayscale(1) !important;
          }
        }
        &[zen-essential] { --e4-state-color: var(--e4-rest); }
        &:hover { --e4-state-color: var(--e4-over); }
        &:is([selected], [visuallyselected], [multiselected="true"]) {
          --e4-state-color: var(--e4-active);
        }
        &:is([zen-essential], :hover, [selected], [visuallyselected], [multiselected="true"]) > .tab-stack > .tab-background {
          background: var(--e4-state-color) !important;
          filter: none !important;
        }
        /* The active Essential has its own white overlay and a blurred favicon. */
        &[zen-essential]:is([selected], [visuallyselected]) > .tab-stack > .tab-background {
          --zen-essential-tab-selected-bg: transparent !important;
          --zen-essential-tab-selected-bg-hover: transparent !important;
          &::before, &::after { background: transparent !important; }
        }
      }
    }
    """
        tabs_css=r"""/* end4 Zen | keep page text behind the sidebar out of the tab list. */
    @media (forced-colors: none) and (-moz-pref("zen.widget.linux.transparency")) {
      #main-window:root[windowtype="navigator:browser"]:not([popup-window], [inDOMFullscreen="true"], [privatebrowsingmode]) #navigator-toolbox {
        --e4-paper: var(--zglass-base, Canvas);
        --e4-accent: var(--zglass-accent, AccentColor);
        --e4-ink: color-mix(in srgb, var(--zglass-ink, CanvasText) 78%, light-dark(black, white));
        --e4-wash: linear-gradient(166deg,
          color-mix(in srgb, var(--e4-accent) 15%, var(--e4-paper)),
          color-mix(in srgb, var(--e4-accent) 5%, var(--e4-paper)) 60%,
          var(--e4-paper));
        --zen-tabs-dimmed-text-color: var(--e4-ink) !important;
        --toolbox-textcolor-inactive: var(--e4-ink) !important;
        background: var(--e4-wash) Canvas !important;
        color: var(--e4-ink) !important;

        /* Zen draws a separate floating layer when a compact sidebar is open. */
        & :is(#zen-toolbar-background, .zen-toolbar-background) {
          background: var(--e4-wash) Canvas !important;
        }
        & :is(#tabs-newtab-button, .zen-current-workspace-indicator-name) {
          color: var(--e4-ink) !important;
        }
        & .tabbrowser-tab:not([closing], [hidden]) {
          & .tab-content, & .tab-label-container, & .tab-label {
            color: var(--e4-ink) !important;
            opacity: 1 !important;
          }
          & .tab-label {
            font-weight: 500 !important;
            text-shadow: none !important;
          }
          &:is([pending], [discarded], [zen-unloaded]) {
            opacity: 1 !important;
            & .tab-icon-image { opacity: 1 !important; }
          }
          &:not([selected], [visuallyselected], [multiselected], [zen-essential]):hover .tab-background {
            background: color-mix(in srgb, var(--e4-accent) 12%, var(--e4-paper)) !important;
          }
          &:is([selected], [visuallyselected]):not([zen-essential]) {
            & .tab-label { font-weight: 600 !important; }
            & .tab-background {
              background: color-mix(in srgb, var(--e4-accent) 21%, var(--e4-paper)) !important;
              box-shadow: inset 3px 0 var(--e4-accent) !important;
            }
          }
        }
      }
    }
    """
        palette_css=r"""/* Zen Palette Sync | workspace colors v1
       The extension supplies these variables live. No saved workspace is changed. */
    @media (forced-colors: none) {
      :root[lwtheme][theme-effective-id="palette-sync@end4.local"]:not([privatebrowsingmode]) {
        /* Firefox maps frame, tab_background_text and tab_line to these three roles. */
        --ps-base: var(--lwt-accent-color, Canvas);
        --ps-text: var(--lwt-text-color, CanvasText);
        --ps-accent: var(--lwt-tab-line-color, var(--lwt-toolbar-field-highlight, AccentColor));
        --ps-panel: var(--panel-background-color, var(--ps-base));
        --ps-field: var(--sidebar-background-color, color-mix(in srgb, var(--ps-panel) 65%, var(--ps-base)));
        --ps-line: var(--sidebar-border-color, color-mix(in srgb, var(--ps-text) 19%, var(--ps-base)));
        --ps-selected: var(--tab-background-color-selected, var(--ps-panel));
        --ps-selected-text: var(--tab-text-color-selected, var(--ps-text));
        --ps-hover: color-mix(in srgb, var(--ps-accent) 10%, var(--ps-panel));
        --ps-scheme: light;
        &[lwt-toolbar="dark"], &[lwtheme-brighttext]:not([lwt-toolbar]) {
          --ps-scheme: dark;
        }
        --ps-wash: linear-gradient(145deg,
          color-mix(in srgb, var(--ps-accent) 13%, var(--ps-field)) 0%,
          var(--ps-field) 44%, var(--ps-base) 100%);

        &, & :is(#browser, #zen-main-app-wrapper, #navigator-toolbox, #sidebar-box) {
          color-scheme: var(--ps-scheme) !important;
          --toolbar-color-scheme: var(--ps-scheme) !important;
          --zen-primary-color: var(--ps-accent) !important;
          --zen-branding-bg: var(--ps-base) !important;
          --zen-branding-bg-reverse: var(--ps-text) !important;
          --zen-themed-toolbar-bg-transparent: var(--ps-panel) !important;
          --zen-colors-primary: var(--ps-selected) !important;
          --zen-colors-primary-foreground: var(--ps-selected-text) !important;
          --zen-colors-secondary: var(--ps-panel) !important;
          --zen-colors-tertiary: var(--ps-field) !important;
          --zen-colors-hover-bg: var(--ps-hover) !important;
          --zen-colors-input-bg: var(--ps-field) !important;
          --zen-colors-border: var(--ps-line) !important;
          --zen-urlbar-background: var(--ps-panel) !important;
          --zen-sidebar-themed-icon-fill: var(--ps-text) !important;
          --zen-toolbar-element-bg: var(--ps-panel) !important;
          --toolbox-textcolor: var(--ps-text) !important;
          --toolbox-text-color: var(--ps-text) !important;
          --toolbar-text-color: var(--ps-text) !important;
          --toolbar-color: var(--ps-text) !important;
          --toolbar-field-color: var(--ps-text) !important;
          --toolbar-field-text-color: var(--ps-text) !important;
          --toolbar-field-focus-border-color: var(--ps-accent) !important;
          --toolbar-field-border-color-focus: var(--ps-accent) !important;
          --focus-outline-color: var(--ps-accent) !important;
          --toolbarbutton-background-color-hover: var(--ps-hover) !important;
          --toolbarbutton-background-color-active: var(--ps-selected) !important;
          --toolbarbutton-icon-fill-attention: var(--ps-accent) !important;
        }

        /* Both layers carry inline per-workspace gradients, including during transitions. */
        & :is(#zen-browser-background, #zen-toolbar-background, .zen-browser-generic-background) {
          color-scheme: var(--ps-scheme) !important;
          --zen-main-browser-background: var(--ps-wash) !important;
          --zen-main-browser-background-old: var(--ps-wash) !important;
          --zen-main-browser-background-toolbar: var(--ps-wash) !important;
          --zen-main-browser-background-toolbar-old: var(--ps-wash) !important;
          background: var(--ps-wash) !important;
          &::before, &::after {
            background: var(--ps-wash) !important;
          }
        }
        & :is(#TabsToolbar, #nav-bar, #PersonalToolbar, #zen-sidebar-top-buttons, #zen-workspaces-button) {
          color: var(--ps-text) !important;
        }
        & :is(#urlbar-background, .urlbar-background) {
          background: var(--ps-panel) !important;
          border-color: var(--ps-line) !important;
        }
        & #urlbar[focused] :is(#urlbar-background, .urlbar-background) {
          border-color: var(--ps-accent) !important;
        }
        & #urlbar-input { color: var(--ps-text) !important; }
        & .tabbrowser-tab:not([visuallyselected]):not([selected]):hover .tab-background {
          background: var(--ps-hover) !important;
        }
        & .tabbrowser-tab:is([visuallyselected], [selected]) {
          & .tab-background {
            background: var(--ps-selected) !important;
            box-shadow: inset 3px 0 var(--ps-accent) !important;
          }
          & :is(.tab-content, .tab-label) { color: var(--ps-selected-text) !important; }
        }
      }
    }
    """
        glass_css=r"""/* Zen • wallpaper sidebar and clear empty workspace, Linux
       Import from chrome/userChrome.css. Hyprland supplies the desktop blur.
       The tint is only on the vertical toolbox, never on website content. */
    @media (forced-colors: none) and (-moz-pref("zen.widget.linux.transparency")) {
      #main-window[windowtype="navigator:browser"]:not([popup-window], [inDOMFullscreen="true"], [privatebrowsingmode]) {
        /* Zen's cleared workspace uses a neutral 40% shade over the desktop. */
        --zglass-clear: light-dark(rgb(255 255 255 / 40%), rgb(0 0 0 / 40%));
        --zglass-sheen: light-dark(rgb(255 255 255 / 14%), rgb(255 255 255 / 6%));
        --zglass-base: var(--zen-branding-bg, Canvas);
        --zglass-accent: var(--zen-primary-color, AccentColor);
        --zglass-ink: var(--toolbox-textcolor, CanvasText);

        &[theme-effective-id="palette-sync@end4.local"][lwtheme] {
          --zglass-base: var(--lwt-accent-color, Canvas);
          --zglass-accent: var(--lwt-tab-line-color, var(--lwt-toolbar-field-highlight, AccentColor));
          --zglass-ink: var(--lwt-text-color, CanvasText);
        }
        &[lwt-toolbar="dark"] {
          --zglass-clear: rgb(0 0 0 / 40%);
          --zglass-sheen: rgb(255 255 255 / 6%);
        }
        &[lwt-toolbar="light"] {
          --zglass-clear: rgb(255 255 255 / 40%);
          --zglass-sheen: rgb(255 255 255 / 14%);
        }

        /* Clear the opaque workspace wash, including both animation layers. */
        &, & :is(#zen-main-app-wrapper, #zen-appcontent-wrapper, #zen-toolbar-background) {
          background: transparent !important;
        }
        & #zen-browser-background { background: var(--zglass-clear) !important; }
        & :is(#zen-browser-background, #zen-toolbar-background) {
          &::before, &::after { background: transparent !important; }
          & .zen-browser-grain { display: none !important; }
        }

        /* Follow the real sidebar even when it is resized or moved to the right. */
        & #navigator-toolbox {
          --zglass-top: color-mix(in srgb, var(--zglass-accent) 33%, var(--zglass-base));
          --zglass-bottom: color-mix(in srgb, var(--zglass-accent) 8%, var(--zglass-base));
          background: linear-gradient(166deg,
            color-mix(in srgb, var(--zglass-top) 72%, transparent),
            color-mix(in srgb, var(--zglass-bottom) 64%, transparent) 60%,
            color-mix(in srgb, var(--zglass-base) 58%, transparent)) !important;
          color: var(--zglass-ink) !important;
          --toolbox-textcolor: var(--zglass-ink) !important;
          --toolbar-color: var(--zglass-ink) !important;
        }

        /* A filled page gets a solid backing, even if the site has no background. */
        & #tabbrowser-tabpanels .browserStack {
          background-color: var(--zglass-base) !important;
        }

        /* Zen's no-tabs view alone gets the translucent inset pane. */
        &[zen-has-empty-tab="true"] #tabbrowser-tabpanels .browserSidebarContainer.deck-selected {
          background: var(--zglass-sheen) !important;
          box-shadow: inset 0 0 0 1px rgb(255 255 255 / 7%), 0 2px 9px rgb(0 0 0 / 12%) !important;
          & .browserStack, & browser[primary] {
            background: transparent !important;
          }
        }
      }
    }
    """
        prefs="""// end4 zen glass begin
    user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);
    user_pref("zen.widget.linux.transparency", true);
    user_pref("zen.theme.disable-lightweight", false);
    user_pref("zen.theme.use-system-colors", true);
    // Follow the live theme instead of remembering a manual moon or sun selection.
    user_pref("zen.view.window.scheme", 2);
    // Follow the active browser theme sent by Palette Sync for website media queries.
    user_pref("layout.css.prefers-color-scheme.content-override", 3);
    // end4 zen glass end"""
        def change(target,content):
            # Keep a recovery copy separate from the legacy theme migration.
            if target.exists():
                original=target.read_bytes()
                if original==content.encode():return
                snap=backup/"pre-zen-glass"/target.relative_to(Path.home())
                snap.parent.mkdir(parents=True,exist_ok=True)
                if not snap.exists():
                    with snap.open("xb") as f:f.write(original)
                if target.read_bytes()!=original:return
            put(target,content,False)
        def read(target):
            if not writable(target) or (target.exists() and target.stat().st_size>2000000):
                raise ValueError()
            return target.read_bytes().decode("utf-8") if target.exists() else ""
        for profile in zen_profiles():
            try:
                folder=profile/"chrome"
                sheet=folder/"userChrome.css"
                js=profile/"user.js"
                raw=read(sheet)
                settings=read(js)
                start,end="// end4 zen glass begin","// end4 zen glass end"
                if start in settings or end in settings:
                    if settings.count(start)!=1 or settings.count(end)!=1 or settings.index(start)>=settings.index(end):
                        raise ValueError()
                    before,managed,after=settings[:settings.index(start)],settings[settings.index(start):settings.index(end)],settings[settings.index(end)+len(end):]
                    block=prefs
                    # Zen stores the last user.js value in prefs.js. Undo our old override
                    # only on upgraded profiles. Drop the reset after Zen has persisted it.
                    key="widget.use-xdg-desktop-portal.settings"
                    forced=f'user_pref("{key}", 1);'
                    reset=f'user_pref("{key}", 2);'
                    if key not in before+after and (forced in managed or reset in managed):
                        stored=profile/"prefs.js"
                        pending=forced in managed
                        if stored.is_file() and not stored.is_symlink() and stored.stat().st_size<8000000:
                            pending=forced.encode() in stored.read_bytes()
                        if pending:block=block.replace(end,reset+"\n"+end)
                    updated=before+block+after
                else:
                    updated=settings+("\n" if settings and not settings.endswith("\n") else "")+prefs+"\n"
                imports=[]
                pos=re.match(r'^\ufeff?(?:@charset\s+[^;]+;[ \t\r\n]*)?',raw,flags=re.I).end()
                # Old profile backups can reintroduce the static palette after the
                # first migration. Retire just this generated three-line import.
                legacy=re.compile(
                    r'(?m)^[ \t]*/\\?\* end4 palette begin \\?\*/[ \t]*\r?\n'
                    r'[ \t]*@import[ \t]+url\("end4-wallpaper\.css"\);[ \t]*\r?\n'
                    r'[ \t]*/\\?\* end4 palette end \\?\*/[ \t]*(?:\r?\n|\Z)')
                cleaned=legacy.sub("",raw[pos:])
                if cleaned!=raw[pos:]:
                    import hashlib
                    previous=raw.encode("utf-8")
                    snap=backup/"pre-zen-live-import"/profile.relative_to(Path.home())/(hashlib.sha256(previous).hexdigest()+".css")
                    snap.parent.mkdir(parents=True,exist_ok=True)
                    if not snap.exists():
                        with snap.open("xb") as f:f.write(previous)
                    if snap.is_symlink() or snap.read_bytes()!=previous:raise ValueError()
                    raw=raw[:pos]+cleaned
                # Unlink only the generated colors-only import from the later release.
                colors=folder/"end4-zen-colors.css"
                if (colors.is_file() and not colors.is_symlink() and colors.stat().st_size<4096
                        and colors.read_bytes().startswith(b"/* end4 native Zen colors v1 */")):
                    raw=raw[:pos]+re.sub(r'(?m)^@import url\("end4-zen-colors\.css"\);\r?\n', "", raw[pos:])
                active=re.sub(r"/\*.*?\*/","",raw[pos:],flags=re.S)
                def include(name,content):
                    path=folder/name
                    if not writable(path):return False
                    if not path.exists():put(path,content,False)
                    if not path.is_file() or path.stat().st_size>2000000:return False
                    current=path.read_bytes()
                    if name=="end4-zen-tab-tints.css" and current!=content.encode():
                        # Upgrade the generated version only. Preserve user modifications.
                        import hashlib
                        if hashlib.sha256(current.replace(b"\r\n",b"\n")).hexdigest()=="77c6a83f1c90dde610babe22dd72de3c52ba54282be27ec349330683d2926ba4":
                            change(path,content)
                            current=path.read_bytes()
                    if name=="end4-zen-live-accent.css" and current!=content.encode():
                        # Migrate only the original v1 and v2 files. Keep personal edits.
                        import hashlib
                        if hashlib.sha256(current.replace(b"\r\n",b"\n")).hexdigest() in {
                                "1f9839152dc55ef89c416815ce01a262b5249a5790e5d678151965da0f816829",
                                "8fc38adac4109b6111395000dbc68a0933ee3abe0a3be0d01b3300fa8e961de9"}:
                            change(path,content)
                            current=path.read_bytes()
                    if name=="zen-sidebar.css" and current!=content.encode():
                        import hashlib
                        # Only upgrade the exact earlier neutral sidebar stylesheet.
                        if hashlib.sha256(current).hexdigest()=="8de100053acc298cff39e7c1633d70616aed3d2cb47c7a159100b42c2c662933":
                            change(path,content)
                            current=path.read_bytes()
                    if current!=content.encode() and not (name=="end4-zen-wallpaper.css" and current.startswith(content.encode())):
                        return False
                    pattern=r"""(?im)^[ \t]*@import\s+(?:url\(\s*)?["']?(?:\./)?"""+re.escape(name)+r"""["']?\s*\)?\s*;"""
                    if not re.search(pattern,active):imports.append('@import url("'+name+'");\n')
                    return True
                if "/* Zen Palette Sync | workspace colors" not in raw:
                    include("end4-zen-palette-sync.css",palette_css)
                include("end4-zen-wallpaper.css","/* end4 Zen wallpaper snapshot */\n")
                # Reuse the old standalone file if it matches. Leave custom files intact.
                if "/* Zen • wallpaper sidebar and clear empty workspace" not in raw and not include("zen-sidebar.css",glass_css) and not include("end4-zen-glass.css",glass_css):
                    raise ValueError()
                if not include("end4-zen-tab-tints.css",tint_css):
                    print("end4: preserving custom Zen tab tints",file=sys.stderr)
                if not include("end4-zen-tabs.css",tabs_css):
                    print("end4: preserving custom Zen tab stylesheet",file=sys.stderr)
                if not include("end4-zen-paired-colors.css",paired_css):
                    print("end4: preserving modified paired color stylesheet",file=sys.stderr)
                if not include("end4-zen-live-accent.css",live_css):
                    print("end4: preserving modified live accent stylesheet",file=sys.stderr)
                if not include("end4-zen-workspace-picker.css",picker_css):
                    print("end4: preserving modified workspace picker stylesheet",file=sys.stderr)
                change(sheet,raw[:pos]+"".join(imports)+raw[pos:])
                change(js,updated)
            except (OSError,ValueError):
                print("end4: could not apply Zen glass for one profile",file=sys.stderr)
        zen_snapshot()


    def desktop_apps():
        if not (state/"colors.json").is_file():return
        cur=json.loads((state/"colors.json").read_text())
        palettes={}
        for mode in ("light","dark"):
            path=state/("kde-"+mode+".json")
            if not path.is_file():return
            p=json.loads(path.read_text())
            if not isinstance(p,dict):return
            p.setdefault("background",p.get("surface"))
            if not all(re.fullmatch(r"#[0-9a-fA-F]{6}",str(p.get(k,""))) for k in
                       ("primary","secondary","tertiary","background","surface","on_surface")):return
            palettes[mode]={k:v for k,v in p.items() if re.fullmatch(r"#[0-9a-fA-F]{6}",str(v))}
        if not re.fullmatch(r"#[0-9a-fA-F]{6}",str(cur.get("primary",""))):return
        home=Path.home()
        attempt(zed,config/"zed/settings.json",palettes)
        flat=home/".var/app/dev.zed.Zed/config/zed"
        if flat.is_dir():attempt(zed,flat/"settings.json",palettes)
    
    
    def editor(folder,color):
        p=config/folder/"User/settings.json"
        if not p.is_file() or not writable(p) or p.stat().st_size > 2_000_000:
            return
        original=p.read_text()
        options=json5.loads(original)
        if not isinstance(options,dict):
            return
        raw=setting(original,"material-code.primaryColor",color)
        raw=setting(raw,"window.autoDetectColorScheme",True)
        palette=json.loads((state/"colors.json").read_text())
        roles={"focusBorder":"primary","activityBar.activeBorder":"primary","textLink.foreground":"primary",
               "editorCursor.foreground":"primary","editor.background":"surface_container_low",
               "sideBar.background":"background","activityBar.background":"surface_container",
               "statusBar.background":"surface_container","statusBar.foreground":"on_surface",
               "titleBar.activeBackground":"surface_container","titleBar.activeForeground":"on_surface"}
        custom=dict(options.get("workbench.colorCustomizations") or {})
        custom.update({k:palette[r] for k,r in roles.items() if r in palette})
        put(p,setting(raw,"workbench.colorCustomizations",custom))
    
    def kitty_default():
        p = config / "illogical-impulse/config.json"
        if not p.is_file() or not writable(p):
            return
        raw = p.read_text()
        options = json.loads(raw)
        apps = options.setdefault("apps", {})
        if apps.get("terminal") == "kitty":
            return
        snapshot = backup / "before-kitty-default.json"
        if not snapshot.exists():
            with snapshot.open("x") as handle:
                handle.write(raw)
        apps["terminal"] = "kitty"
        put(p, json.dumps(options, ensure_ascii=False, indent=2) + "\n")
    
    def migrate_panels():
        p=config/"illogical-impulse/config.json"
        marker=backup/".panel-apps-v1"
        if marker.exists() or not p.is_file() or not writable(p):
            return
        raw=p.read_bytes()
        opts=json.loads(raw)
        apps=opts.get("apps",{})
        changed=False
        for field,old,new in (
            ("bluetooth","kcmshell6 kcm_bluetooth","blueman-manager"),
            ("network","kcmshell6 kcm_networkmanagement","kitty nmtui"),
            ("networkEthernet","kcmshell6 kcm_networkmanagement","kitty nmtui"),
            ("taskManager","plasma-systemmonitor --page-name Processes","kitty btop"),
        ):
            if apps.get(field)==old:
                apps[field]=new
                changed=True
        if changed:
            snapshot=backup/"before-panel-apps-v1.json"
            if not snapshot.exists():
                with snapshot.open("xb") as f:
                    f.write(raw)
            if p.read_bytes()!=raw:
                return
            put(p,json.dumps(opts,ensure_ascii=False,indent=2)+"\n")
            if json.loads(p.read_text())!=opts:
                return
        marker.touch()
    
    def migrate():
        p=config/"illogical-impulse/config.json"
        if not p.is_file() or not writable(p) or (backup/".migrated").exists():
            return
        opts=json.loads(p.read_text())
        apps=opts.setdefault("apps",{})
        previous=apps.get("update","")
        if previous in ("", "kitty --hold nixos-rebuild dry-build", "kitty -1 --hold=yes fish -i -c 'pkexec pacman -Syu'"):
            apps["update"]="kitty --hold end4-updates"
            opts.setdefault("updates",{})["enableCheck"]=True
        if apps.get("manageUser","") in ("","kcmshell6 kcm_users"):
            apps["manageUser"]="end4-users"
        if apps.get("changePassword","") in ("","kitty -1 --hold=yes fish -i -c 'passwd'"):
            apps["changePassword"]="kitty --hold passwd"
        put(p,json.dumps(opts,ensure_ascii=False,indent=2)+"\n")
        (backup/".migrated").touch()
    
    def attempt(func,*args):
        try:
            func(*args)
        except (ValueError,TypeError,AttributeError,OSError,configparser.Error,RecursionError) as err:
            print("end4: skipped",func.__name__,type(err).__name__,file=sys.stderr)
    
    if sys.argv[5]=="init":
        attempt(undo_browser_theme)
        attempt(install_zen_colors)
        attempt(migrate_panels)
        attempt(migrate)
        attempt(kitty_default)
        attempt(dolphin)
    elif sys.argv[5]=="zen-profile":
        attempt(install_zen_colors)
    else:
        cfg=config/"illogical-impulse/config.json"
        if cfg.is_file():
            try:
                if json.loads(cfg.read_text()).get("appearance",{}).get("wallpaperTheming",{}).get("enableAppsAndShell") is False:
                    sys.exit(0)
            except (ValueError,AttributeError):
                sys.exit(0)
        for major in (3,4):
            attempt(update_gtk,major)
        attempt(update_fuzzel)
        attempt(desktop_apps)
        attempt(zen_snapshot)
        path=state/"end4-code.txt"
        if path.is_file():
            color=path.read_text().strip()
            if re.fullmatch("#[a-fA-F0-9]{6}",color):
                for name in ("Code","Code - OSS","VSCodium","Code - Insiders","Cursor","Windsurf","Antigravity"):
                    attempt(editor,name,color)
  '';
  integrationPython = pkgs.python3.withPackages (p: [ p.json5 ]);
  syncApps = pkgs.writeShellScript "end4-integrations" ''
    exec ${integrationPython}/bin/python3 ${integrationSource} ${lib.escapeShellArg configDir} \
      ${lib.escapeShellArg generated} ${upstream} \
      ${lib.escapeShellArg "${config.xdg.stateHome}/illogical-impulse/integration-backup-v1"} "$@"
  '';
  updateService = pkgs.writeText "Updates.qml" ''
    pragma Singleton
    import QtQuick
    import Quickshell
    import Quickshell.Io
    import qs.modules.common

    Singleton {
        id: root
        property bool available: false
        property bool fullComparison: false
        property alias checking: checkUpdatesProc.running
        property int count: 0
        readonly property bool enabled: Config.ready && Config.options.updates.enableCheck
        readonly property bool updateAdvised: enabled && available && count > Config.options.updates.adviseUpdateThreshold
        readonly property bool updateStronglyAdvised: enabled && available && count > Config.options.updates.stronglyAdviseUpdateThreshold
        function load() {}
        function refresh() {
            if (enabled && !checking) checkUpdatesProc.running = true
        }
        Component.onCompleted: Qt.callLater(root.refresh)
        onEnabledChanged: {
            if (enabled) Qt.callLater(root.refresh)
            else { available = false; count = 0 }
        }
        IpcHandler {
            target: "end4Updates"
            function refresh(): void { root.refresh() }
        }
        Timer {
            interval: Math.max(60, Config.options.updates.checkInterval) * 60000
            repeat: true
            running: root.enabled
            onTriggered: root.refresh()
        }
        Process {
            id: checkUpdatesProc
            command: ["end4-updates", "--status"]
            stdout: StdioCollector {
                onStreamFinished: {
                    try {
                        const state = JSON.parse(text)
                        root.available = root.enabled && Number.isInteger(state.count) && state.count >= 0
                        root.fullComparison = state.full === true
                        root.count = root.available ? state.count : 0
                    } catch (e) {
                        root.available = false
                        root.count = 0
                    }
                }
            }
            onExited: (code, status) => {
                if (code !== 0) { root.available = false; root.count = 0 }
            }
        }
    }
  '';
  mathService = pkgs.writeText "LatexRenderer.qml" ''
    pragma Singleton
    pragma ComponentBehavior: Bound
    import QtQuick
    import Quickshell
    import Quickshell.Io
    import qs.modules.common

    Singleton {
        id: root
        property var processedExpressions: ({})
        property var renderedImagePaths: ({})
        property var pending: ({})
        signal renderFinished(string hash, string imagePath)

        function requestRender(expression) {
            const size = Appearance.font.pixelSize.normal
            const color = String(Appearance.colors.colOnLayer1)
            const hash = Qt.md5(expression + "|" + color + "|" + size)
            const path = Directories.latexOutput + "/" + hash + ".svg"
            root.processedExpressions[hash] = expression
            if (root.renderedImagePaths[hash]) {
                Qt.callLater(() => root.renderFinished(hash, path))
                return [hash, false]
            }
            if (root.pending[hash] || expression.length > 8192) return [hash, false]
            root.pending[hash] = true
            // Keep model output as one literal argument. Never evaluate it as QML or shell code.
            const proc = worker.createObject(root, { token: hash, outputPath: path,
                command: ["end4-math", expression, path, String(size), color] })
            proc.running = true
            return [hash, true]
        }
        Component {
            id: worker
            Process {
                id: job
                required property string token
                required property string outputPath
                onExited: (code, status) => {
                    delete root.pending[job.token]
                    if (code === 0) {
                        root.renderedImagePaths[job.token] = job.outputPath
                        root.renderFinished(job.token, job.outputPath)
                    }
                    Qt.callLater(() => job.destroy())
                }
            }
        }
    }
  '';
  integrationPatch = pkgs.writeText "end4-nixos-integrations.patch" ''
    --- a/ii/services/LauncherSearch.qml
    +++ b/ii/services/LauncherSearch.qml
    @@ -289,5 +289,9 @@
                         cleanedCommand = cleanedCommand.slice(Config.options.search.prefix.shellCommand.length);
                     }
    -                Quickshell.execDetached(["bash", "-c", root.query.startsWith('sudo') ? `''${Config.options.apps.terminal} fish -C ${"'"}''${cleanedCommand}'` : cleanedCommand]);
    +                if (/^\s*sudo(?:\s|$)/.test(cleanedCommand)) {
    +                    Quickshell.execDetached(["kitty", "--hold", "zsh", "-ic", cleanedCommand])
    +                } else {
    +                    Quickshell.execDetached(["bash", "-c", cleanedCommand])
    +                }
                 }
             });
    --- a/ii/modules/ii/sidebarLeft/aiChat/MessageTextBlock.qml
    +++ b/ii/modules/ii/sidebarLeft/aiChat/MessageTextBlock.qml
    @@ -63,4 +63,5 @@
             if (renderedLatexHashes.includes(hash) || force) {
                 const imagePath = LatexRenderer.renderedImagePaths[hash];
    +            if (!imagePath) return;
                 const markdownImage = `![latex](''${imagePath})`;
     
    --- a/ii/modules/common/Config.qml
    +++ b/ii/modules/common/Config.qml
    @@ -152,11 +152,11 @@
                 property JsonObject apps: JsonObject {
                     property string bluetooth: "kcmshell6 kcm_bluetooth"
    -                property string changePassword: "kitty -1 --hold=yes fish -i -c 'passwd'"
    +                property string changePassword: "kitty --hold passwd"
                     property string network: "kcmshell6 kcm_networkmanagement"
    -                property string manageUser: "kcmshell6 kcm_users"
    +                property string manageUser: "end4-users"
                     property string networkEthernet: "kcmshell6 kcm_networkmanagement"
                     property string taskManager: "plasma-systemmonitor --page-name Processes"
                     property string terminal: "kitty -1" // This is only for shell actions
    -                property string update: "kitty -1 --hold=yes fish -i -c 'pkexec pacman -Syu'"
    +                property string update: "kitty --hold end4-updates"
                     property string volumeMixer: `~/.config/hypr/hyprland/scripts/launch_first_available.sh "pavucontrol-qt" "pavucontrol"`
                 }
    --- a/ii/modules/common/panels/lock/LockScreen.qml
    +++ b/ii/modules/common/panels/lock/LockScreen.qml
    @@ -29,17 +29,7 @@
         }
     
    -    Process {
    -        id: unlockKeyringProc
    -        onExited: (exitCode, exitStatus) => {
    -            KeyringStorage.fetchKeyringData();
    -        }
    -    }
    +    // NixOS handles unlock through PAM. Do not relay passwords to shell scripts.
         function unlockKeyring() {
    -        unlockKeyringProc.exec({
    -            environment: ({
    -                "UNLOCK_PASSWORD": lockContext.currentText
    -            }),
    -            command: ["bash", "-c", Quickshell.shellPath("scripts/keyring/unlock.sh")]
    -        })
    +        Qt.callLater(() => KeyringStorage.fetchKeyringData())
         }
     
    --- a/ii/modules/settings/InterfaceConfig.qml
    +++ b/ii/modules/settings/InterfaceConfig.qml
    @@ -184,5 +184,5 @@
                 ConfigSwitch {
                     buttonIcon: "key_vertical"
    -                text: Translation.tr('Also unlock keyring')
    +                text: Translation.tr('Refresh keyring after unlock')
                     checked: Config.options.lock.security.unlockKeyring
                     onCheckedChanged: {
    @@ -190,5 +190,5 @@
                     }
                     StyledToolTip {
    -                    text: Translation.tr("This is usually safe and needed for your browser and AI sidebar anyway\nMostly useful for those who use lock on startup instead of a display manager that does it (GDM, SDDM, etc.)")
    +                    text: Translation.tr("PAM handles the login keyring. Reload saved keys after unlocking the desktop.")
                     }
                 }
    --- a/ii/modules/settings/ServicesConfig.qml
    +++ b/ii/modules/settings/ServicesConfig.qml
    @@ -204,29 +204,28 @@
         }
     
    -    // There's no update indicator in ii for now so we shouldn't show this yet
    -    // ContentSection {
    -    //     icon: "deployed_code_update"
    -    //     title: Translation.tr("System updates (Arch only)")
    -
    -    //     ConfigSwitch {
    -    //         text: Translation.tr("Enable update checks")
    -    //         checked: Config.options.updates.enableCheck
    -    //         onCheckedChanged: {
    -    //             Config.options.updates.enableCheck = checked;
    -    //         }
    -    //     }
    -
    -    //     ConfigSpinBox {
    -    //         icon: "av_timer"
    -    //         text: Translation.tr("Check interval (mins)")
    -    //         value: Config.options.updates.checkInterval
    -    //         from: 60
    -    //         to: 1440
    -    //         stepSize: 60
    -    //         onValueChanged: {
    -    //             Config.options.updates.checkInterval = value;
    -    //         }
    -    //     }
    -    // }
    +    ContentSection {
    +        icon: "deployed_code_update"
    +        title: Translation.tr("NixOS updates")
    +
    +        ConfigSwitch {
    +            text: Translation.tr("Check tracked NixOS sources")
    +            checked: Config.options.updates.enableCheck
    +            onCheckedChanged: {
    +                Config.options.updates.enableCheck = checked;
    +            }
    +        }
    +
    +        ConfigSpinBox {
    +            icon: "av_timer"
    +            text: Translation.tr("Check interval (mins)")
    +            value: Config.options.updates.checkInterval
    +            from: 60
    +            to: 1440
    +            stepSize: 60
    +            onValueChanged: {
    +                Config.options.updates.checkInterval = value;
    +            }
    +        }
    +    }
     
         ContentSection {
    --- a/ii/modules/waffle/bar/UpdatesButton.qml
    +++ b/ii/modules/waffle/bar/UpdatesButton.qml
    @@ -15,5 +15,5 @@
         iconSize: 20 // Needed because the icon appears to have some padding
         iconMonochrome: true
    -    tooltipText: Translation.tr("Get the latest features and security improvements with\nthe newest feature update.\n\n%1 packages").arg(Updates.count)
    +    tooltipText: Translation.tr("Changed NixOS sources: %1").arg(Updates.count)
     
         onClicked: {
    --- a/ii/modules/ii/bar/BarContent.qml
    +++ b/ii/modules/ii/bar/BarContent.qml
    @@ -318,4 +318,23 @@
                 }
     
    +            RippleButton {
    +                id: updateSourcesButton
    +                visible: Updates.updateAdvised
    +                Layout.alignment: Qt.AlignVCenter
    +                implicitWidth: updateText.implicitWidth + 16
    +                implicitHeight: Appearance.sizes.baseBarHeight - 5
    +                buttonRadius: Appearance.rounding.full
    +                onClicked: Quickshell.execDetached(["bash", "-c", Config.options.apps.update])
    +                StyledText {
    +                    id: updateText
    +                    anchors.centerIn: parent
    +                    text: "↑ " + Updates.count
    +                    font.pixelSize: Appearance.font.pixelSize.small
    +                    color: Appearance.colors.colPrimary
    +                }
    +                StyledToolTip {
    +                    text: Translation.tr("Changed NixOS sources: %1").arg(Updates.count)
    +                }
    +            }
                 SysTray {
                     visible: root.useShortenedForm === 0
    --- a/ii/scripts/colors/switchwall.sh
    +++ b/ii/scripts/colors/switchwall.sh
    @@ -80,19 +80,8 @@
                     -a "Wallpaper switcher")
                 if [[ "$action" == "open_upscayl" ]]; then
    -                if command -v upscayl &>/dev/null; then
    -                    nohup upscayl > /dev/null 2>&1 &
    +                if command -v upscayl >/dev/null 2>&1; then
    +                    nohup upscayl >/dev/null 2>&1 &
                     else
    -                    action2=$(notify-send \
    -                        -a "Wallpaper switcher" \
    -                        -c "im.error" \
    -                        -A "install_upscayl=Install Upscayl (Arch)" \
    -                        "Install Upscayl?" \
    -                        "yay -S upscayl-bin")
    -                    if [[ "$action2" == "install_upscayl" ]]; then
    -                        kitty -1 yay -S upscayl-bin
    -                        if command -v upscayl &>/dev/null; then
    -                            nohup upscayl > /dev/null 2>&1 &
    -                        fi
    -                    fi
    +                    notify-send "Upscayl unavailable" "Install pkgs.upscayl on a supported system."
                     fi
                 fi
    @@ -109,36 +98,15 @@
     is_video() {
         local extension="''${1##*.}"
    +    extension="''${extension,,}"
         [[ "$extension" == "mp4" || "$extension" == "webm" || "$extension" == "mkv" || "$extension" == "avi" || "$extension" == "mov" ]] && return 0 || return 1
     }
     
     kill_existing_mpvpaper() {
    -    pkill -f -9 mpvpaper || true
    -}
    -
    -create_restore_script() {
    -    local video_path=$1
    -    cat > "$RESTORE_SCRIPT.tmp" << EOF
    -#!/bin/bash
    -# Generated by switchwall.sh - Don't modify it by yourself.
    -# Time: $(date)
    -
    -pkill -f -9 mpvpaper
    -
    -for monitor in \$(hyprctl monitors -j | jq -r '.[] | .name'); do
    -    mpvpaper -o "$VIDEO_OPTS" "\$monitor" "$video_path" &
    -    sleep 0.1
    -done
    -EOF
    -    mv "$RESTORE_SCRIPT.tmp" "$RESTORE_SCRIPT"
    -    chmod +x "$RESTORE_SCRIPT"
    -}
    -
    -remove_restore() {
    -    cat > "$RESTORE_SCRIPT.tmp" << EOF
    -#!/bin/bash
    -# The content of this script will be generated by switchwall.sh - Don't modify it by yourself.
    -EOF
    -    mv "$RESTORE_SCRIPT.tmp" "$RESTORE_SCRIPT"
    -}
    +    pkill -u "$UID" -x mpvpaper || true
    +}
    +
    +# The NixOS service reads the path from JSON. Never generate commands from filenames.
    +create_restore_script() { :; }
    +remove_restore() { :; }
     
     set_wallpaper_path() {
    @@ -208,17 +176,5 @@
                 if [ ''${#missing_deps[@]} -gt 0 ]; then
                     echo "Missing deps: ''${missing_deps[*]}"
    -                echo "Arch: sudo pacman -S ''${missing_deps[*]}"
    -                action=$(notify-send \
    -                    -a "Wallpaper switcher" \
    -                    -c "im.error" \
    -                    -A "install_arch=Install (Arch)" \
    -                    "Can't switch to video wallpaper" \
    -                    "Missing dependencies: ''${missing_deps[*]}")
    -                if [[ "$action" == "install_arch" ]]; then
    -                    kitty -1 sudo pacman -S "''${missing_deps[*]}"
    -                    if command -v mpvpaper &>/dev/null && command -v ffmpeg &>/dev/null; then
    -                        notify-send 'Wallpaper switcher' 'Alright, try again!' -a "Wallpaper switcher"
    -                    fi
    -                fi
    +                notify-send "Video wallpaper unavailable" "Check the mpvpaper and ffmpeg packages."
                     exit 0
                 fi
    --- a/ii/services/GoogleCloud.qml
    +++ b/ii/services/GoogleCloud.qml
    @@ -59,7 +59,5 @@
             tokenProc.runSequence([(() => { // prep token fetcher
                     tokenProc.environment.SERVICE_KEY_CONTENT = JSON.stringify(root.keyContent);
    -                tokenProc.command = [ //
    -                    "bash", "-c" //
    -                    , `''${tokenForKeyScriptPath} "$SERVICE_KEY_CONTENT"`];
    +                tokenProc.command = ["python3", Quickshell.shellPath("services/gCloud/token_from_key.py")];
                 }), //
                 [], // run token fetcher
    @@ -73,5 +71,5 @@
                     } catch(e) {
                         root.tokenError = true;
    -                    print("[GoogleCloud] Failed to parse token response: " + e + "\n" + out)
    +                    print("[GoogleCloud] Token request failed")
                     }
                     root.tokenReady = true;
    --- a/ii/services/gCloud/token_from_key.py
    +++ b/ii/services/gCloud/token_from_key.py
    @@ -1,4 +1,5 @@
     #!/usr/bin/env python3
     import calendar
    +import os
     import sys
     import json
    @@ -27,12 +28,8 @@
             }))
     
    -    except Exception as e:
    -        sys.stderr.write(f"Error: {str(e)}\n")
    +    except Exception:
    +        sys.stderr.write("Cloud authentication failed.\n")
             sys.exit(1)
     
     if __name__ == "__main__":
    -    if len(sys.argv) < 2:
    -        sys.stderr.write("Usage: python3 get_token.py '<json_string>'\n")
    -        sys.exit(1)
    -    
    -    get_token(sys.argv[1])
    +    get_token(os.environ.pop("SERVICE_KEY_CONTENT", ""))
    --- a/hypr-scripts/ai/primary-buffer-query.sh
    +++ b/hypr-scripts/ai/primary-buffer-query.sh
    @@ -11,6 +11,14 @@
     The content:"
     
    -first_loaded_model=$("$(dirname "$0")/show-loaded-ollama-models.sh" -j | jq -r '.[0].model' 2>/dev/null) || first_loaded_model=""
    -model=''${first_loaded_model:-"llama3.2"}
    +# Prefer a loaded model. Otherwise try the optional small model, then the first installed model.
    +model=$(curl -fsS --max-time 3 http://127.0.0.1:11434/api/ps 2>/dev/null | jq -r '.models[0].name // empty')
    +if [[ -z "$model" ]]; then
    +    model=$(curl -fsS --max-time 3 http://127.0.0.1:11434/api/tags 2>/dev/null |
    +        jq -r '[.models[]?.name] | (map(select(. == "llama3.2:1b"))[0] // .[0] // empty)')
    +fi
    +if [[ -z "$model" ]]; then
    +    notify-send "Text selection" "Start Ollama with a local model, or enable enableLocalAI in hyprland.nix."
    +    exit 1
    +fi
     
     # Parse command-line arguments
  '';
  capsWarning = pkgs.writeShellScript "end4-caps-warning" ''
    # Some Hyprland versions only expose the flag in text mode.
    if hyprctl devices -j 2>/dev/null | ${pkgs.jq}/bin/jq -e \
        'any(.keyboards[]?; .main == true and (.capsLock == true or .capsLock == 1))' >/dev/null ||
       hyprctl devices 2>/dev/null | ${pkgs.gnugrep}/bin/grep -B 8 'main: yes' | ${pkgs.gnugrep}/bin/grep -q 'capsLock: yes'; then
      printf '%s\n' 'Caps Lock active'
    else
      printf '\n'
    fi
  '';
  wlogoutLayout = pkgs.writeText "end4-wlogout-layout" (lib.concatMapStringsSep "\n" builtins.toJSON [
    { label = "lock"; action = "loginctl lock-session"; text = "lock"; keybind = "l"; }
    { label = "hibernate"; action = "systemctl hibernate"; text = "downloading"; keybind = "h"; }
    { label = "logout"; action = "uwsm stop"; text = "logout"; keybind = "e"; }
    { label = "shutdown"; action = "systemctl poweroff"; text = "power_settings_new"; keybind = "s"; }
    { label = "suspend"; action = "systemctl suspend"; text = "bedtime"; keybind = "u"; }
    { label = "reboot"; action = "systemctl reboot"; text = "restart_alt"; keybind = "r"; }
  ]);
  # These are prepared in the store so that existing app configs can be left alone.
  presets = pkgs.runCommand "end4-extra-presets" { } ''
    mkdir -p "$out"
    cd "$out"
    cp -R ${upstream}/{foot,Kvantum,mpv,starship.toml,konsolerc,darklyrc} .
    chmod -R u+w .
    sed -i 's|^shell=.*$|shell=/usr/bin/env zsh|' foot/foot.ini
    cp "${dots}/dots/.local/share/konsole/Profile 1.profile" profile
    chmod u+w profile
    # Keep the secondary terminal on Zsh across system upgrades.
    sed -i 's|^Command=.*$|Command=/usr/bin/env zsh|' profile
    # Keep Wayland and input method support. Preserve GPU and browser safety defaults.
    for app in chrome code thorium; do
      sed -e '/^--ignore-gpu-blocklist/d' -e '/ExtensionManifestV2Unsupported/d' \
        "${upstream}/$app-flags.conf" > "$app-flags.conf"
    done
  '';

  # Build Quickshell against the same Qt as its QML modules.
  engine = pkgs.callPackage "${qsSource}/default.nix" { gitRev = qsRev; };
  quickshell = engine.withModules (with pkgs.kdePackages; [
    qt5compat qtimageformats qtmultimedia qtpositioning qtlocation qtsensors
    qtsvg qtquicktimeline qtquick3d qtvirtualkeyboard qttools qttranslations qtwayland kimageformats
    (kirigami.unwrapped or kirigami) syntax-highlighting
  ]);

  python = pkgs.python3.withPackages (p: with p; [
    pillow materialyoucolor numpy opencv4 pygobject3 click loguru tqdm
    google-auth requests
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
  lockColors = pkgs.writeText "lock-colors.tpl" ''
    $text_color = rgba({{colors.primary.default.hex_stripped}}FF)
    $entry_background_color = rgba({{colors.surface_container.default.hex_stripped}}F5)
    $entry_border_color = rgba({{colors.primary.default.hex_stripped}}FF)
    $entry_color = rgba({{colors.on_surface.default.hex_stripped}}FF)
  '';
  matugenOptions = {
    config.version_check = false;
    templates = {
      gtk3 = template "gtk-3.0/gtk.css" "${generated}/end4-gtk3.css";
      gtk4 = template "gtk-4.0/gtk.css" "${generated}/end4-gtk4.css";
      fuzzel = template "fuzzel/fuzzel_theme.ini" "${generated}/end4-fuzzel.ini";
      code = {
        input_path = pkgs.writeText "end4-accent.tpl" "{{colors.primary.default.hex}}";
        output_path = "${generated}/end4-code.txt";
      };
      kdeDark = {
        input_path = pkgs.writeText "end4-kde-dark.tpl" (builtins.toJSON
          (lib.genAttrs [ "primary" "on_primary" "secondary" "tertiary" "error"
            "surface" "on_surface" "surface_container" "surface_container_high" "surface_container_low" "on_surface_variant" ]
            (key: "{{colors.${key}.dark.hex}}")));
        output_path = "${generated}/kde-dark.json";
      };
      # The Qt palette follows the light/dark switch, so it needs both sets of accents.
      kdeLight = {
        input_path = pkgs.writeText "end4-kde-light.tpl" (builtins.toJSON
          (lib.genAttrs [ "primary" "on_primary" "secondary" "tertiary" "error"
            "surface" "on_surface" "surface_container" "surface_container_high" "surface_container_low" "on_surface_variant" ]
            (key: "{{colors.${key}.light.hex}}")));
        output_path = "${generated}/kde-light.json";
      };
      shell = template "colors.json" "${generated}/colors.json";
      borders = template "hyprland/colors.lua" "${configDir}/hypr/hyprland/colors.lua";
      lock = {
        input_path = lockColors;
        output_path = "${configDir}/hypr/hyprlock/colors.conf";
      };
      wallpaper = template "wallpaper.txt" "${generated}/wallpaper/path.txt";
    };
  };

  matugenConfig = (pkgs.formats.toml { }).generate "end4-matugen.toml" matugenOptions;
  matugenApps = (pkgs.formats.toml { }).generate "end4-apps.toml" (matugenOptions // {
    templates = builtins.removeAttrs matugenOptions.templates [ "shell" ];
  });

  shellToneSource = pkgs.writeText "end4-shell-tone.py" ''
    """Derive one shared palette from a photo or its approved video still."""
    import colorsys
    from functools import lru_cache
    import json
    import os
    from pathlib import Path
    import subprocess
    import sys
    import tempfile
    
    from PIL import Image
    
    
    @lru_cache(maxsize=1)
    def sample_pixels(path):
        # Check individual pixels. The average of a colorful photo can be gray.
        try:
            with Image.open(path) as src:
                if src.width * src.height > 80_000_000:
                    return ()
                # Full-resolution decoding keeps fine JPEG highlights intact.
                # Nearest sampling avoids mixing neighboring complementary colors.
                small = src.resize((min(128, src.width), min(128, src.height)),
                                   Image.Resampling.NEAREST).convert("RGBA")
        except (OSError, ValueError, Image.DecompressionBombError):
            return ()
        return tuple(small.get_flattened_data() if hasattr(small, "get_flattened_data") else small.getdata())
    
    
    def image_tone(path):
        pixels = sample_pixels(path)
        if not pixels:
            return None
        count = bright = chroma = colored = 0
        for r, g, b, alpha in pixels:
            if alpha < 192:
                continue
            delta = max(r, g, b) - min(r, g, b)
            count += 1
            bright += 54*r + 183*g + 19*b
            chroma += delta
            colored += delta > 14
        if count < len(pixels) * 0.60:
            return None
        if colored > count * 0.025 or chroma > count * 6:
            return None
        return "dark" if bright < count * 256 * 128 else "light"
    
    
    def palette(mode):
        # Each tuple is (black theme, white theme), expressed as 8-bit grays.
        def shade(dark, light):
            return "#" + ("%02x" % (dark if mode == "dark" else light)) * 3
    
        c = {
            "background": shade(0, 255), "on_background": shade(255, 0),
            "surface": shade(0, 255), "on_surface": shade(249, 12),
            "surface_bright": shade(58, 255), "surface_dim": shade(0, 211),
            "surface_container_lowest": shade(0, 255),
            "surface_container_low": shade(14, 246),
            "surface_container": shade(27, 234),
            "surface_container_high": shade(41, 222),
            "surface_container_highest": shade(56, 207),
            "surface_variant": shade(55, 219), "on_surface_variant": shade(216, 48),
            "surface_tint": shade(255, 0), "outline": shade(161, 93),
            "outline_variant": shade(63, 198), "shadow": "#000000", "scrim": "#000000",
            "inverse_surface": shade(240, 24), "inverse_on_surface": shade(15, 249),
            "inverse_primary": shade(0, 255),
        }
        # The clock uses primary for its hour hand and tertiary for minutes.
        # The two calendar badges use separate container tones.
        for role, ink, container in (
                ("primary", (255, 0), (20, 241)),
                ("secondary", (224, 38), (54, 210)),
                ("tertiary", (181, 80), (79, 186))):
            c[role] = shade(*ink)
            c["on_" + role] = shade(0, 255)
            c[role + "_container"] = shade(*container)
            c["on_" + role + "_container"] = shade(255, 0)
            c[role + "_fixed"] = "#e8e8e8"
            c[role + "_fixed_dim"] = "#c6c6c6"
            c["on_" + role + "_fixed"] = "#101010"
            c["on_" + role + "_fixed_variant"] = "#383838"
        # Preserve the warning signal for destructive actions and real errors.
        c.update(dict(zip(("error", "on_error", "error_container", "on_error_container"),
                          ("#ffb4ab", "#690005", "#93000a", "#ffdad6") if mode == "dark"
                          else ("#ba1a1a", "#ffffff", "#ffdad6", "#410002"))))
        return c
    
    
    def atomic_json(path, data):
        atomic_text(path, json.dumps(data, sort_keys=True))
    
    
    def atomic_text(path, content):
        path.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as handle:
            name = Path(handle.name)
            handle.write(content)
        try:
            os.replace(name, path)
        finally:
            name.unlink(missing_ok=True)
    
    
    def choose_mode(args):
        # A selected custom accent has priority. The explicit monochrome scheme
        # also works on a colorful photo, using the user's chosen light/dark mode.
        scheme = args[args.index("--type")+1] if "--type" in args else ""
        current = args[args.index("--mode")+1] if "--mode" in args else "dark"
        tone = None
        if "image" in args:
            tone = image_tone(args[args.index("image")+1])
        elif "hex" in args:
            color = args[args.index("hex")+1].lstrip("#").lower()
            tone = {"000000": "dark", "ffffff": "light"}.get(color)
        if tone is None:
            return current if scheme == "scheme-monochrome" else None
    
        # The desktop resolver has already applied the manual or local AI choice.
        # Only detect lightness here for older callers that did not pass a mode.
        return current if "--mode" in args else tone
    
    
    def terminal_palette(mode):
        # Preserve contrast between the blue and cyan parts of the NixOS logo.
        # Standard ANSI slots also cover the default colors in Zsh prompts.
        dark = mode == "dark"
        def gray(value):
            return "#" + ("%02x" % value) * 3
        levels = ([0, 210, 238, 225, 174, 199, 246, 240,
                   158, 222, 249, 234, 192, 216, 252, 255] if dark else
                  [255, 46, 21, 63, 82, 31, 12, 17,
                   92, 35, 7, 52, 68, 24, 4, 0])
        out = {"term" + str(i): gray(v) for i, v in enumerate(levels)}
        out["end4Mono"] = out["term0"]
        # Preserve relative brightness within the xterm cube while keeping
        # saturated foreground colors readable over the translucent background.
        cube = (0, 95, 135, 175, 215, 255)
        for i in range(216):
            r, g, b = cube[i//36], cube[i//6 % 6], cube[i % 6]
            y = (54*r + 183*g + 19*b + 128) // 256
            if r != g or g != b:
                y = (151 + y*100//255) if dark else (5 + y*85//255)
            out["term" + str(i+16)] = gray(y)
        # Named prompt colors are consumed by the pinned end-4 Kitty template.
        colors = palette(mode)
        for role in ("primary", "secondary", "tertiary", "error"):
            name = role.capitalize()
            if role == "error":
                out[role] = out["term1"]
                out[role + "Container"] = gray(64 if dark else 214)
            else:
                out[role] = colors[role]
                out[role + "Container"] = colors[role + "_container"]
            out["on" + name] = out["term0"]
            out["on" + name + "Container"] = colors["on_background"]
        out["outlineVariant"] = out["term8"]
        return out
    
    
    def rgb_hex(rgb):
        return "#%02x%02x%02x" % tuple(round(255*v) for v in rgb)
    
    
    def hsl(h, s, l):
        return rgb_hex(colorsys.hls_to_rgb(h % 1, l, s))
    
    
    def luminance(c):
        rgb = [int(c[i:i+2],16)/255 for i in (1,3,5)]
        linear = [x/12.92 if x<=.04045 else ((x+.055)/1.055)**2.4 for x in rgb]
        return sum(x*w for x,w in zip(linear,(.2126,.7152,.0722))) + .05
    
    
    def readable(h, s, start, surfaces, dark, minimum=4.65):
        # Move along the sampled hue, stopping as soon as the text is readable.
        bases = [luminance(bg) for bg in surfaces]
        for i in range(101):
            tone = max(0, min(1, start + (.01 if dark else -.01)*i))
            c = hsl(h,s,tone)
            ink = luminance(c)
            if all(max(ink/bg,bg/ink)>=minimum for bg in bases):
                return c
        return c
    
    
    def distance(a,b):
        return abs((a-b+.5)%1-.5)
    
    
    # Compare colors in OKLab so distance reflects visible shade differences.
    @lru_cache(maxsize=32768)
    def lab(rgb):
        r,g,b = (LINEAR[n] for n in rgb)
        l = (.4122214708*r + .5363325363*g + .0514459929*b)**(1/3)
        m = (.2119034982*r + .6806995451*g + .1073969566*b)**(1/3)
        s = (.0883024619*r + .2817188376*g + .6299787005*b)**(1/3)
        return (.2104542553*l + .793617785*m - .0040720468*s,
                1.9779984951*l - 2.428592205*m + .4505937099*s,
                .0259040371*l + .7827717662*m - .808675766*s)
    
    
    LINEAR = tuple(x/12.92 if x<=.04045 else ((x+.055)/1.055)**2.4 for x in (i/255 for i in range(256)))
    
    
    def rgb8(c):
        return tuple(int(c[i:i+2],16) for i in (1,3,5))
    
    
    def separated(p,q):
        return ((p[0]-q[0])**2 + (p[1]-q[1])**2 + (p[2]-q[2])**2)**.5
    
    
    def samples(path):
        # Count real pixels. Adjacent light and dark regions of the same hue
        # should not be averaged into a color that appears in neither region.
        from collections import Counter
        pixels = sample_pixels(path)
        counts = Counter((r,g,b) for r,g,b,a in pixels if a>=192 and max(r,g,b)-min(r,g,b)>=7)
        cells = {}
        for rgb,n in counts.items():
            level,a,b = lab(rgb)
            cells.setdefault((round(level*14),round(a*20),round(b*20)),[]).append((rgb,n))
        candidates = []
        for members in cells.values():
            n = sum(k for _,k in members)
            if n < max(1,len(pixels)*.0015):
                continue
            center = tuple(sum(lab(rgb)[i]*k for rgb,k in members)/n for i in range(3))
            # Pick the nearest existing shade, preferring frequent exact matches.
            rgb,_ = min(members,key=lambda t:(separated(lab(t[0]),center)-.016*t[1]/n,t[0]))
            level,a,b = lab(rgb)
            chroma = (a*a+b*b)**.5
            weight = (n**.8) * (.02 + min(.19,chroma))**.72 * (.48+.52*(1-abs(2*level-1)))
            candidates.append((weight,rgb))
        ranked = []
        for score,rgb in candidates:
            # Give neighboring tones in gradual skies and shadows a shared vote.
            nearby = sum(w*max(0,1-gap/.12) for w,c in candidates
                         if (gap:=separated(lab(rgb),lab(c))) < .12)
            ranked.append((.52*score+.48*nearby,rgb))
        ranked.sort(reverse=True)
        chosen = []
        for score,rgb in ranked:
            if chosen and score < .045*chosen[0][0]:
                break
            if any(separated(lab(rgb),lab(rgb8(row[4])))<.095 for row in chosen):
                continue
            h,l,s = colorsys.rgb_to_hls(*(v/255 for v in rgb))
            chosen.append((score,h,s,l,"#%02x%02x%02x" % rgb))
            if len(chosen)>=8:
                break
        return chosen
    
    
    def mix(a,b,t):
        return "#%02x%02x%02x" % tuple(round(x+(y-x)*t) for x,y in zip(rgb8(a),rgb8(b)))
    
    
    def match_ink(source, surfaces, dark):
        # Preserve the actual RGB value whenever it is legible. Otherwise change
        # only lightness, keeping the wallpaper hue and saturation.
        threshold = (max(luminance(c) for c in surfaces)*4.65 if dark else
                     min(luminance(c) for c in surfaces)/4.65)
        def passes(c):
            return luminance(c)>=threshold if dark else luminance(c)<=threshold
        if passes(source):
            return source
        h,l,s = colorsys.rgb_to_hls(*(v/255 for v in rgb8(source)))
        bad,good = l,1. if dark else 0.
        for _ in range(11):
            mid = (bad+good)*.5
            if passes(hsl(h,s,mid)):
                good = mid
            else:
                bad = mid
        return hsl(h,s,good)
    
    
    def wallpaper_palette(swatches, mode, sources=None):
        dark = mode == "dark"
        c = palette(mode)
        seed = swatches[0][4]
        # Use the scene's actual shadows or highlights to tint panels. Avoid
        # imposing saturated accents on misty or nearly neutral wallpapers.
        substantial = [x for x in swatches if x[0]>=.13*swatches[0][0]]
        anchor = (min if dark else max)(substantial,key=lambda x:lab(rgb8(x[4]))[0])
        _,base_h,base_sat,_,_ = anchor
        tint = min(.52,base_sat*.72)
        def surface(night,day):
            return hsl(base_h,tint,night if dark else day)
    
        c.update({
            "background":surface(.080,.967), "surface":surface(.080,.967),
            "surface_dim":surface(.067,.857), "surface_bright":surface(.224,.982),
            "surface_container_lowest":surface(.055,.991),
            "surface_container_low":surface(.112,.942),
            "surface_container":surface(.138,.916),
            "surface_container_high":surface(.165,.89),
            "surface_container_highest":surface(.195,.859),
            "surface_variant":surface(.213,.852),
            "on_surface":surface(.934,.095), "on_background":surface(.934,.095),
            "on_surface_variant":surface(.822,.22),
            "outline":surface(.645,.405), "outline_variant":surface(.345,.735),
            "inverse_surface":surface(.904,.148), "inverse_on_surface":surface(.138,.947)
        })
        bg = [c["background"],c["surface_container_low"],c["surface_container"]]
        panel = mix(c["surface_container_low"],c["on_surface"],.052 if dark else .045)
        def ink_for(sample, i):
            _,hue,saturation,_,source = sample
            container = hsl(hue,saturation*.64,(.205,.20,.22)[i] if dark else (.89,.90,.88)[i])
            surfaces = bg+[container,c.get("primary_container",container)]
            ink = match_ink(source,surfaces,dark)
            if i==0:
                # The selected mode and palette labels sit on two tinted layers.
                for _ in range(5):
                    overlay = mix(panel,ink,.17 if dark else .125)
                    updated = match_ink(source,surfaces+[overlay],dark)
                    if ink==updated:
                        break
                    ink = updated
            return ink,container
    
        used = []
        for i,role in enumerate(("primary","secondary","tertiary")):
            # When a shade requires a large change, prefer a nearby real shade
            # from the same color family with stronger contrast.
            start = (0,2 if len(swatches)>2 else 1,1)[i]
            ref = swatches[start if start<len(swatches) else 0]
            def cost(sample):
                ink,_ = ink_for(sample,i)
                src = lab(rgb8(sample[4]))
                origin = lab(rgb8(ref[4]))
                gap = separated(src,lab(rgb8(ink)))
                drift = separated(src,origin)
                repeat = .6 if sample[4] in used else 0
                return (gap+.60*drift+.07*(1-sample[0]/swatches[0][0])+repeat)
            pool = [x for x in swatches if distance(x[1],ref[1])<.075 and
                    x[0]>=.12*ref[0] and x[2]>=.5*ref[2]]
            sample = min(pool,key=cost)
            used.append(sample[4])
            _,hue,sat,_,source = sample
            if i==0 and sources is not None:
                sources[mode] = source
            ink,container = ink_for(sample,i)
            if i and any(separated(lab(rgb8(ink)),lab(rgb8(c[r])))<.045
                         for r in ("primary","secondary")[:i]):
                ink = mix(ink,"#ffffff" if dark else "#000000",(.0,.2,.4)[i])
            c[role] = ink
            c["on_"+role] = readable(hue,sat*.53,.075 if dark else .97,[ink],not dark)
            c[role+"_container"] = container
            c["on_"+role+"_container"] = readable(hue,sat*.75,.93 if dark else .12,[container],dark)
            c[role+"_fixed"] = hsl(hue,sat*.68,.90)
            c[role+"_fixed_dim"] = hsl(hue,sat*.68,.81)
            c["on_"+role+"_fixed"] = hsl(hue,sat*.56,.075)
            c["on_"+role+"_fixed_variant"] = hsl(hue,sat*.56,.18)
        c["surface_tint"] = c["primary"]
        c["inverse_primary"] = match_ink(seed,[c["inverse_surface"]],not dark)
        return c
    
    
    
    def automatic(cfg, args):
        named = (cfg.get("appearance",{}).get("palette") or {}).get("type") or "auto"
        scheme = args[args.index("--type")+1] if "--type" in args else "auto"
        if named!="auto" or "image" not in args or scheme not in ("auto","scheme-neutral","scheme-tonal-spot"):
            return []
        try:
            return samples(args[args.index("image")+1])
        except (OSError, ValueError, Image.DecompressionBombError):
            return []
    
    
    def terminal_from_photo(swatches, mode, props):
        dark = mode=="dark"
        p = wallpaper_palette(swatches, mode)
        bg = p["surface_container_low"]
        hue = colorsys.rgb_to_hls(*(v/255 for v in rgb8(p["primary"])))[0]
        def number(name,default,limit):
            raw = props.get(name)
            return max(0.,min(limit,float(raw))) if isinstance(raw,(int,float)) else default
        harmony = number("harmony",.6,1)
        limit = number("harmonizeThreshold",100,180)/360
        boost = .08*number("termFgBoost",.35,1)
        out = {"term0":bg, "term7":p["on_surface"], "term8":p["outline"],
               "term15":p["on_background"], "outlineVariant":p["outline"]}
        # Keep status colors recognizable. Fastfetch and Zsh use the blue/cyan slots.
        for i,base in enumerate((.005,.342,.126,.621,.816,.507),1):
            delta = max(-limit,min(limit,(hue-base+.5)%1-.5))
            angle = base + delta*harmony*.48
            if i in (4,6):
                out["term"+str(i)] = p["primary" if i==4 else "tertiary"]
                angle = colorsys.rgb_to_hls(*(v/255 for v in rgb8(out["term"+str(i)])))[0]
            else:
                out["term"+str(i)] = readable(angle,.67,.68+boost if dark else .36-boost,[bg],dark)
            out["term"+str(i+8)] = readable(angle,.79,.78+boost if dark else .28-boost,[bg],dark)
        for role in ("primary","secondary","tertiary","error"):
            title = role.capitalize()
            out[role] = p[role]
            out["on"+title] = p["on_"+role]
            out[role+"Container"] = p[role+"_container"]
            out["on"+title+"Container"] = p["on_"+role+"_container"]
        return out
    
    
    def terminal(settings, _folder, _override, *args):
        cfg = json.loads(Path(settings).read_text())
        aliases = {"--scheme": "--type", "--path": "image", "--color": "hex"}
        mapped = [aliases.get(a, a) for a in args]
        mono = choose_mode(mapped)
        props = cfg.get("appearance", {}).get("wallpaperTheming", {}).get("terminalGenerationProps") or {}
        current = mapped[mapped.index("--mode")+1] if "--mode" in mapped else "dark"
        mode = "dark" if props.get("forceDarkMode") is True else (mono or current)
        if mono:
            values = terminal_palette(mode)
        else:
            swatches = automatic(cfg, mapped)
            if not swatches:
                return 0
            values = terminal_from_photo(swatches,mode,props)
        for name, color in values.items():
            print("$" + name + ": " + color + ";")
        return 0
    
    
    def write_shared(state, settings, variants, mode, path):
        """Fill pinned desktop templates directly from the shell's two palettes."""
        import re
        root = Path(os.environ["END4_TEMPLATE_ROOT"])
        config = Path(settings).parent.parent
        current = variants[mode]
        token = re.compile(r"{{colors\.(\w+)\.(light|dark|default)\.(hex|hex_stripped|red|green|blue)}}")
        def replace(m):
            name,variant,channel = m.groups()
            value = variants[mode if variant=="default" else variant][name]
            if channel=="hex":
                return value
            if channel=="hex_stripped":
                return value[1:]
            return str(rgb8(value)[("red","green","blue").index(channel)])
        files = {}
        for src,dst in [
                ("gtk-3.0/gtk.css",state/"end4-gtk3.css"),
                ("gtk-4.0/gtk.css",state/"end4-gtk4.css"),
                ("fuzzel/fuzzel_theme.ini",state/"end4-fuzzel.ini"),
                ("hyprland/colors.lua",config/"hypr/hyprland/colors.lua")]:
            template = (root/src).read_text()
            if src.endswith(".lua"):
                template = template.replace("surface.dark.", "surface.default.").replace(
                    "outline_variant.default.hex_stripped}}77","primary.default.hex_stripped}}CC")
            if src.startswith("fuzzel/"):
                template = template.replace("border={{colors.surface_variant.", "border={{colors.primary.")
            files[dst] = token.sub(replace,template)
            if "{{" in files[dst]:
                raise ValueError("Unresolved color in " + src)
        lock = {"text_color": ("primary","FF"),"entry_background_color": ("surface_container","F5"),
                "entry_border_color": ("primary","FF"),"entry_color": ("on_surface","FF")}
        files[config/"hypr/hyprlock/colors.conf"] = "".join(
            "$"+f"{name} = rgba({current[role][1:]}{alpha})\n" for name,(role,alpha) in lock.items())
        files[state/"end4-code.txt"] = current["primary"]+"\n"
        if path:
            files[state/"wallpaper/path.txt"] = path+"\n"
        for dst,data in files.items():
            if not dst.is_symlink():
                atomic_text(dst,data)
        for name,colors in variants.items():
            atomic_json(state/("kde-"+name+".json"),colors)
        atomic_json(state/"colors.json", current)
        return 0
    
    
    def main():
        if sys.argv[1:2] == ["--terminal"]:
            return terminal(*sys.argv[2:])
        matugen, normal, apps_only, settings, folder, override, *args = sys.argv[1:]
        state = Path(folder)
        state.mkdir(parents=True, exist_ok=True)
        mono = choose_mode(args)
        swatches = [] if mono else automatic(json.loads(Path(settings).read_text()),args)
        if not mono and not swatches:
            # Explicit Matugen schemes and custom accents retain their own templates.
            os.execv(matugen, [matugen, "-c", normal, *args])
        mode = mono or (args[args.index("--mode")+1] if "--mode" in args else "dark")
        variants = {k: palette(k) if mono else wallpaper_palette(swatches,k) for k in ("dark","light")}
        path = args[args.index("image")+1] if "image" in args else ""
        return write_shared(state,settings,variants,mode,path)
    
    
    if __name__ == "__main__":
        raise SystemExit(main())
  '';
  renderShellPalette = pkgs.writeShellScript "end4-render-shell-palette" ''
    export END4_TEMPLATE_ROOT=${upstream}/matugen/templates
    exec ${python}/bin/python3 ${shellToneSource} \
      ${pkgs.matugen}/bin/matugen ${matugenConfig} ${matugenApps} \
      ${lib.escapeShellArg settingsFile} ${lib.escapeShellArg generated} "$@"
  '';

  qtPalette = pkgs.writeText "end4-qt-palette.py" ''
    import configparser
    import json
    import os
    from pathlib import Path
    import re
    import sys
    import tempfile
    
    config_home, data_home, state = map(Path, sys.argv[1:4])
    mode, accent_source, base_scheme = sys.argv[4:]
    light = mode == "light"
    variant = "Light" if light else "Dark"
    icon_theme = "breeze-plus" if light else "breeze-plus-dark"
    scheme = configparser.ConfigParser(interpolation=None, strict=False)
    scheme.optionxform = str
    
    def merge_ini(path, updates, refresh=False):
        # Only replace the keys we own. Keep comments, custom settings and sections.
        if path.is_symlink():
            print(f"end4: leaving declaratively linked settings at {path}", file=sys.stderr)
            return False
        original = path.read_text() if path.exists() else ""
        pending = {group: dict(values) for group, values in updates.items()}
        lines, group = [], None
    
        def finish_group():
            for key, value in pending.get(group, {}).items():
                lines.append(f"{key}={value}\n")
            pending.pop(group, None)
    
        for line in original.splitlines(keepends=True):
            stripped = line.strip()
            if stripped.startswith("[") and stripped.endswith("]"):
                finish_group()
                group = stripped[1:-1]
            key, sep, _ = line.partition("=")
            key = key.strip()
            if sep and key in pending.get(group, {}):
                value = pending[group].pop(key)
                line = f"{key}={value}\n"
            lines.append(line if line.endswith("\n") else line + "\n")
        finish_group()
        for name, values in pending.items():
            lines.append(f"\n[{name}]\n")
            lines.extend(f"{key}={value}\n" for key, value in values.items())
        content = "".join(lines).lstrip("\n") if not original else "".join(lines)
        if content == original:
            if refresh:
                path.touch()
            return False
        path.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as stream:
            stream.write(content)
        try:
            os.replace(stream.name, path)
        finally:
            Path(stream.name).unlink(missing_ok=True)
        return True
    
    
    def hex_rgb(value):
        return ",".join(str(int(value[i:i + 2], 16)) for i in (1, 3, 5))
    
    
    def hexcolor(group, key):
        rgb = scheme[group][key].split(",")
        return "#" + "".join(f"{int(c):02x}" for c in rgb[:3])
    
    
    def read_json(path):
        try:
            data = json.loads(path.read_text())
            return data if isinstance(data, dict) else {}
        except (OSError, ValueError):
            return {}
    
    def color(value):
        return isinstance(value, str) and re.fullmatch(r"#[0-9a-fA-F]{6}", value)
    
    def apply_palette(base, name):
        # The desktop has already chosen both variants. Keep their exact RGB values.
        roles = read_json(state / ("kde-" + name.lower() + ".json"))
        if not color(roles.get("primary")):
            return
        for group in ("Window","View","Button","Tooltip","Selection","Header"):
            if not base.has_section("Colors:"+group):
                base.add_section("Colors:"+group)
        if not base.has_section("WM"): base.add_section("WM")
        for key,role in {"activeBackground":"surface","activeForeground":"on_surface",
                         "inactiveBackground":"surface_container","inactiveForeground":"on_surface_variant"}.items():
            if color(roles.get(role)): base["WM"][key]=hex_rgb(roles[role])
        for section in base.sections():
            if not section.startswith("Colors:"):
                continue
            surface = {"Colors:Window": "surface", "Colors:Button": "surface_container_high",
                       "Colors:View": "surface_container_low", "Colors:Selection": "primary"}.get(section, "surface_container")
            keys = {"BackgroundNormal": surface, "BackgroundAlternate": "surface_container",
                    "ForegroundNormal": "on_primary" if section == "Colors:Selection" else "on_surface",
                    "ForegroundInactive": "on_surface_variant", "ForegroundLink": "primary",
                    "ForegroundVisited": "tertiary", "ForegroundNegative": "error",
                    "DecorationFocus": "primary", "DecorationHover": "secondary"}
            if section == "Colors:Selection":
                for key in ("ForegroundInactive","ForegroundLink","ForegroundVisited"):
                    keys[key]="on_primary"
                keys["BackgroundAlternate"]="primary"
            for key, role in keys.items():
                if color(roles.get(role)):
                    base[section][key] = hex_rgb(roles[role])
    
    for kind in ("Light", "Dark"):
        base = configparser.ConfigParser(interpolation=None, strict=False)
        base.optionxform = str
        template = Path(base_scheme).with_name("Breeze" + kind + ".colors")
        if not template.is_file() and kind != variant:
            continue
        with open(template if template.is_file() else base_scheme) as handle:
            base.read_file(handle)
        if accent_source != "fixed":
            apply_palette(base, kind)
        title = "MaterialYou" + kind
        sections = {s: dict(base[s]) for s in base.sections()
                    if s.startswith(("Colors:", "ColorEffects:")) or s in ("WM", "KDE")}
        merge_ini(data_home / "color-schemes" / (title + ".colors"),
                  {**sections, "General": {"Name": title, "ColorScheme": title}})
        if kind == variant:
            scheme, identifier, groups = base, title, sections
    
    selection = {"ColorScheme": identifier}
    merge_ini(config_home / "kdeglobals", {**groups, "General": {**selection, "TerminalApplication": "kitty", "TerminalService": "kitty.desktop"}, "UiSettings": selection,
              "KDE": {**groups.get("KDE", {}), "widgetStyle": "Darkly"}, "Icons": {"Theme": icon_theme}})
    merge_ini(config_home / "dolphinrc", {"UiSettings": selection})
    
    def write_konsole():
        ansi = {}
        scss = state / "material_colors.scss"
        if scss.is_file() and accent_source != "fixed":
            ansi = dict(re.findall(r"^\$term(\d+):\s*(#[0-9a-fA-F]{6});", scss.read_text(), re.M))
        palette = {"General": {"Description": "MaterialYou", "Opacity": "1", "Blur": "false"}}
        bg = hexcolor("Colors:View", "BackgroundNormal")
        fg = hexcolor("Colors:View", "ForegroundNormal")
        defaults = ["#25252a", "#ed8796", "#a6da95", "#eed49f", "#8aadf4", "#f5bde6", "#8bd5ca", "#eceff4"]
        for n, suffix in enumerate(["", "Intense", "Faint"]):
            for role, default in [("Background", bg), ("Foreground", fg)]:
                value = default
                palette[role + suffix] = {"Color": hex_rgb(value if color(value) else default)}
            for i in range(8):
                value = ansi.get(str(i + 8*(n == 1)), defaults[i])
                palette["Color" + str(i) + suffix] = {"Color": hex_rgb(value)}
        merge_ini(data_home / "konsole/MaterialYou.colorscheme", palette)
    
    if os.environ.get("END4_KONSOLE", "1") == "1":
        write_konsole()
    
    window, view, button, selected, tip = ["Colors:" + x for x in ("Window", "View", "Button", "Selection", "Tooltip")]
    bg, fg, alt = "BackgroundNormal", "ForegroundNormal", "BackgroundAlternate"
    # Qt's public QPalette roles in enum order, including NoRole (17).
    roles = [(window,fg),(button,bg),(button,"ForegroundInactive"),(window,"ForegroundInactive"),
             (view,bg),(button,alt),(view,fg),(view,fg),(button,fg),(view,bg),(window,bg),(view,bg),
             (selected,bg),(selected,fg),(view,"ForegroundLink"),(view,"ForegroundVisited"),
             (view,alt),(window,fg),(tip,bg),(tip,fg),(view,"ForegroundInactive"),(selected,bg)]
    def palette(group, count):
        result = []
        for index, (section, key) in enumerate(roles[:count]):
            if group == "disabled" and index in (0, 6, 8, 20):
                key = "ForegroundInactive"
            result.append("#ff" + hexcolor(section,key)[1:])
        return ", ".join(result)
    
    for name, count in (("qt5ct",21), ("qt6ct",22)):
        path = state / (name + "-palette.conf")
        changed = merge_ini(path, {"ColorScheme": {g + "_colors": palette(g, count) for g in ("active","inactive","disabled")}})
        merge_ini(config_home / name / (name + ".conf"), {"Appearance": {
            "style": "Darkly" if name == "qt6ct" else "Breeze", "icon_theme": icon_theme, "custom_palette": "true", "color_scheme_path": str(path)
        }}, refresh=changed)
  '';
  # Use the same completed palette as the browser, including after booting
  # an older generation whose saved mode differs from the cached colors.
  finalMode = pkgs.writeShellScript "end4-final-mode" ''
    set -eu
    fallback="''${1:-dark}"
    if ${pkgs.jq}/bin/jq -e '.appearance.wallpaperTheming.enableAppsAndShell == false' ${lib.escapeShellArg settingsFile} >/dev/null 2>&1; then
      echo "$fallback"
      exit 0
    fi
    ${pkgs.python3}/bin/python3 -I -B ${browserPaletteSource} --mode ${lib.escapeShellArg generated} || echo "$fallback"
  '';

  applyDesktopMode = pkgs.writeShellScript "end4-desktop-mode" ''
    set -eu
    if ${pkgs.jq}/bin/jq -e '.appearance.wallpaperTheming.enableAppsAndShell == false' ${lib.escapeShellArg settingsFile} >/dev/null 2>&1; then exit 0; fi
    mode="''${1:-}"
    if [[ -z "$mode" ]]; then mode=$(${finalMode} unknown); fi
    case "$mode" in
      light) theme=adw-gtk3 ;;
      dark) theme=adw-gtk3-dark ;;
      *) exit 0 ;;
    esac
    # The user bus might not yet exist during an offline Home Manager activation.
    if [[ -z "''${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
      [[ -S "''${XDG_RUNTIME_DIR:-/nonexistent}/bus" ]] || exit 0
      export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
    fi
    for dir in ${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/* ${pkgs.gsettings-desktop-schemas}/share; do
      if [[ -d "$dir/glib-2.0/schemas" ]]; then export XDG_DATA_DIRS="$dir:''${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"; fi
    done
    export GIO_EXTRA_MODULES="${lib.getLib pkgs.dconf}/lib/gio/modules''${GIO_EXTRA_MODULES:+:$GIO_EXTRA_MODULES}"
    settings=${lib.getBin pkgs.glib}/bin/gsettings
    schema=org.gnome.desktop.interface
    # The GTK portal publishes this desktop preference. Avoid redundant writes.
    if [[ "$("$settings" get "$schema" color-scheme)" != "'prefer-$mode'" ]]; then
      "$settings" set "$schema" color-scheme "prefer-$mode"
    fi
    if [[ "$("$settings" get "$schema" gtk-theme)" != "'$theme'" ]]; then
      "$settings" set "$schema" gtk-theme "$theme"
    fi
    [[ "$("$settings" get "$schema" color-scheme)" == "'prefer-$mode'" ]] || {
      echo "end4: desktop color preference was not saved" >&2
      exit 1
    }
  '';


  # Usage: end4-apply-qt-palette [light|dark]. Without an argument it follows the saved mode.
  applyQtPalette = pkgs.writeShellScript "end4-apply-qt-palette" ''
    set -eu
    mode="''${1:-}"
    [[ -n "$mode" ]] || mode=$(${themeMode}/bin/end4-theme-mode)
    mode=$(${finalMode} "$mode")
    ${applyDesktopMode} "$mode" || echo "end4: desktop color sync failed" >&2
    case "$mode" in
      light) base=BreezeLight ;;
      *) mode=dark; base=BreezeDark ;;
    esac
    accents=wallpaper
    if ${pkgs.jq}/bin/jq -e '.appearance.wallpaperTheming.enableQtApps == false' ${lib.escapeShellArg settingsFile} >/dev/null; then accents=fixed; fi
    export END4_KONSOLE=${if installSecondaryPresets then "1" else "0"}
    export END4_SCHEME="''${2:-}"
    if [[ -z "$END4_SCHEME" ]]; then
      requested=$(${pkgs.jq}/bin/jq -r '.appearance.palette.type // "auto"' ${lib.escapeShellArg settingsFile} 2>/dev/null) || requested=auto
      END4_SCHEME=$(${resolvePalette}/bin/end4-palette-type "$requested" ${lib.escapeShellArg lockImage})
    fi
    ${kdePython}/bin/python3 ${qtPalette} ${lib.escapeShellArg configDir} \
      ${lib.escapeShellArg config.xdg.dataHome} ${lib.escapeShellArg generated} "$mode" "$accents" \
      ${pkgs.kdePackages.breeze}/share/color-schemes/"$base".colors
    ${syncApps} palette || echo "end4: could not sync some application colors" >&2
    ${pkgs.glib}/bin/gdbus emit --session --object-path /KGlobalSettings \
      --signal org.kde.KGlobalSettings.notifyChange 0 0 >/dev/null 2>&1 || true
  '';

  desktopModeSource = pkgs.writeText "end4-wallpaper-mode.py" ''
    """Resolve the desktop mode once, before any theme templates run."""
    import hashlib
    import json
    import os
    from pathlib import Path
    import runpy
    import sys
    import tempfile
    
    MODES = ("light", "dark")
    
    
    def read(path, default, json_data=False):
        try:
            data = path.read_text().strip()
            return json.loads(data) if json_data else data
        except (OSError, ValueError):
            return default
    
    
    def write(path, value):
        if read(path, None) == value:
            return
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as stream:
            tmp = Path(stream.name)
            stream.write(value + "\n")
        try:
            os.replace(tmp, path)
        finally:
            tmp.unlink(missing_ok=True)
    
    
    def decide(fields, bar_bottom=False, vertical=False):
        import numpy as np
        brightness, edges, subject = fields.astype(np.float32) / 255.
        h, w = brightness.shape
        x, y = np.meshgrid((np.arange(w)+.5)/w, (np.arange(h)+.5)/h)
        bar = (x < .09) if vertical else ((y > .90) if bar_bottom else (y < .10))
        sides = (x < .21) | (x > .79)
        # Bright characters on dark scenery and silhouettes against sky should
        # not determine the whole desktop theme. Favor the unobstructed backdrop.
        weight = (1.0 - .84 * subject) * (1.0 - .38 * edges)
        weight *= 1.0 + 1.45 * bar + .60 * sides
        # Balance overall tone with the share of visibly bright or dark regions.
        # The soft cutoff limits the influence of small highlights and shadows.
        light_area = np.clip((brightness - .37) / .32, 0, 1)
        tone = .62 * brightness + .38 * light_area
        score = .85 * np.average(tone, weights=weight) + .15 * tone.mean()
        return "light" if score >= .525 else "dark"
    
    
    def analyze(path, layout, model, bar):
        # Share the cached U2-Net background maps with the lyrics widget.
        # If the model is unavailable the layout helper returns texture maps.
        try:
            maps = runpy.run_path(str(layout))["maps"]
            fields, _ = maps(path, model, True)
            return decide(fields, bar.get("bottom") is True, bar.get("vertical") is True)
        except Exception as exc:
            print("Desktop mode: using brightness fallback", type(exc).__name__, file=sys.stderr)
            from PIL import Image, ImageStat
            with Image.open(path) as src:
                if src.width*src.height > 90_000_000:
                    raise ValueError("Wallpaper too large")
                src.draft("RGB", (192, 192))
                src.thumbnail((192, 192))
                return "light" if ImageStat.Stat(src.convert("L")).mean[0] >= 134 else "dark"
    
    
    def main(cfg, state, layout, model, *args):
        target = state / "appearance-mode"
        saved = read(target, "dark")
        if saved not in MODES:
            saved = "dark"
        if not args:
            return saved
        inherited, name, still, request, action = args
        settings = read(cfg, {}, True)
        bg = settings.get("background") or {}
        auto = bg.get("aiThemeMode", True) is not False
        profile = bg.get("perWallpaper", True) is not False
        name = name or bg.get("wallpaperPath") or ""
        key = hashlib.sha256(os.fsencode(name)).hexdigest()
        # The earlier release already recorded explicit overrides for gray images.
        # Its other profile modes may simply be inherited from the last wallpaper.
        pref = state / "neutral-overrides" / (key + ".json")
        fallback = inherited if inherited in MODES else saved
        if request in MODES:
            mode = request
            if name and profile:
                write(pref, json.dumps(mode))
        elif action == "1" and request not in ("auto", "refresh"):
            # Recoloring a custom accent should not discard a temporary choice.
            mode = saved
        else:
            manual = read(pref, None, True) if profile and name else None
            if request == "auto":
                manual = None
                if name and profile:
                    pref.unlink(missing_ok=True)
            if manual in MODES:
                mode = manual
            elif (auto or request == "auto") and still and Path(still).is_file():
                try:
                    mode = analyze(Path(still), layout, model, settings.get("bar") or {})
                except Exception as exc:
                    print("Desktop mode: keeping the previous mode", type(exc).__name__, file=sys.stderr)
                    mode = saved
            else:
                mode = fallback
        write(target, mode)
        return mode
    
    
    if __name__ == "__main__":
        os.umask(0o077)
        print(main(*(Path(a) for a in sys.argv[1:5]), *sys.argv[5:]))
  '';

  themeMode = pkgs.writeShellApplication {
    name = "end4-theme-mode";
    text = ''
      export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=2
      exec ${filterPython}/bin/python3 ${desktopModeSource} \
        ${lib.escapeShellArg settingsFile} ${lib.escapeShellArg generated} \
        ${placementCode} ${sceneModel} "$@"
    '';
  };

  # The filter runs locally and only downloads the fixed model at build time.
  safeWallpaper = pkgs.runCommandLocal "end4-default-background.png" { } ''
    ${pkgs.imagemagick}/bin/magick -size 1600x1000 gradient:'#193346-#649ab0' png:"$out"
  '';
  wallpaperModel = pkgs.runCommandLocal "nudenet-320n.onnx" {
    src = pkgs.fetchurl {
      url = "https://files.pythonhosted.org/packages/1c/ee/1aa02d44ba958cc77e16ff1e41a0aac5e721037db7bf62b9c9d124917f87/nudenet-3.4.2-py3-none-any.whl";
      hash = "sha256-WTfb2E5djl3gOPCP/qWhu1CghHV3a/K0eVkUzg6vAzE=";
    };
  } ''
    ${pkgs.unzip}/bin/unzip -p "$src" nudenet/320n.onnx > "$out"
  '';
  filterPython = pkgs.python3.withPackages (p: [ p.numpy p.pillow p.onnxruntime ]);
  filterSource = pkgs.writeText "end4-wallpaper-filter.py" ''
    """Local wallpaper content screening. Unknown results stay out of the picker."""
    import json, math, hashlib, subprocess
    import os
    from pathlib import Path
    import sqlite3
    import sys
    import tempfile

    model, config, storage, fallback = map(Path, sys.argv[1:5])
    action, *args = sys.argv[5:]
    os.umask(0o077)
    extensions = {".jpg", ".jpeg", ".png", ".webp", ".avif", ".bmp"}
    sensitive = [2, 3, 4, 6, 14]
    session = None
    database = None


    def settings():
        try:
            return json.loads(config.read_text())
        except FileNotFoundError:
            return {}


    def enabled():
        if os.environ.get("END4_STRICT_WALLPAPER") == "1":
            return True
        try:
            return settings().get("background", {}).get("hideExplicitWallpapers") is not False
        except (OSError, ValueError, AttributeError):
            return True


    def exposed(prediction):
        return bool(prediction[0, [4 + i for i in sensitive], :].max() >= 0.28)


    def classify(path):
        global session
        import warnings
        import numpy as np
        from PIL import Image, ImageOps

        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            with Image.open(path) as image:
                if image.format not in {"JPEG", "PNG", "WEBP", "AVIF", "BMP"} or getattr(image, "n_frames", 1) != 1:
                    return False
                rgb = ImageOps.exif_transpose(image).convert("RGB")
                ratio = 320 / max(rgb.size)
                resized = rgb.resize(tuple(max(1, round(x * ratio)) for x in rgb.size), Image.Resampling.BILINEAR)
                padded = Image.new("RGB", (320, 320))
                padded.paste(resized)
        if session is None:
            import onnxruntime as ort
            options = ort.SessionOptions()
            options.intra_op_num_threads = 2
            options.inter_op_num_threads = 1
            session = ort.InferenceSession(str(model), sess_options=options, providers=["CPUExecutionProvider"])
        tensor = np.asarray(padded, dtype=np.float32).transpose(2, 0, 1)[None] / 255.0
        return not exposed(session.run(None, {session.get_inputs()[0].name: tensor})[0])


    def connect():
        global database
        if database is None:
            storage.mkdir(mode=0o700, parents=True, exist_ok=True)
            database = sqlite3.connect(storage / "nudenet-320n-v1.sqlite", timeout=5, isolation_level=None)
            database.execute("CREATE TABLE IF NOT EXISTS images (path TEXT PRIMARY KEY, stamp TEXT, allowed INTEGER)")
        return database


    def stamp(path):
        stat = path.stat()
        return str((stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns, stat.st_ctime_ns))


    movies = {".mp4", ".webm", ".mov", ".mkv", ".avi"}
    local_media = ["-protocol_whitelist", "file", "-format_whitelist", "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi"]

    def contrast(frame):
        from PIL import Image, ImageStat
        with Image.open(frame) as im:
            im.draft("RGB",(192,108))
            thumb=im.convert("RGB").resize((96,54),Image.Resampling.BILINEAR)
            return max(ImageStat.Stat(thumb).stddev)

    def poster(path, strict):
        """Only local video streams. Screen sampled frames before exposing a preview."""
        if not path.is_absolute() or path.suffix.lower() not in movies or not path.is_file():
            return None
        try:
            before = stamp(path)
            identity = os.fsencode(path) + before.encode() + (b"/strict3" if strict else b"/local3")
            directory = storage/"video"
            directory.mkdir(parents=True, mode=0o700, exist_ok=True)
            target = directory/(hashlib.sha256(identity).hexdigest()+".jpg")
            if not target.is_symlink() and target.is_file() and target.stat().st_size > 0:
                try:
                    contrast(target)
                    return target
                except (OSError,ValueError):
                    pass
            info = subprocess.run(["ffprobe","-v","error",*local_media,"-select_streams","V:0",
                "-show_entries","stream=width,height,duration:format=duration","-of","json",str(path)],
                capture_output=True,check=True,timeout=8)
            data=json.loads(info.stdout)
            stream=data["streams"][0]
            duration=float(stream.get("duration",data.get("format",{}).get("duration",0)))
            if not math.isfinite(duration) or duration<=0 or min(stream["width"],stream["height"])<1:
                return None
            # Include a near-end sample. Seeking bounds work for long movies.
            fractions=[.16,0,.08,.24,.32,.4,.48,.56,.64,.72,.8,.9,.97] if strict else [.16,.48,.8,.32,.64,.97]
            with tempfile.TemporaryDirectory(dir=directory) as work:
                cover=Path(work)/"cover.jpg"
                times=set()
                best=-1
                for fraction in fractions:
                    pos=round(max(0,min(duration*fraction,duration-.16)),3)
                    if pos in times:
                        continue
                    times.add(pos)
                    # If the intro is blank, try another full-size frame. Continue
                    # checking all remaining samples when screening is enabled.
                    frame=Path(work)/"sample.jpg"
                    width=1920 if best<15 else 480
                    subprocess.run(["ffmpeg","-nostdin","-v","error","-y",*local_media,
                        "-ss",str(pos),"-threads","2","-i",str(path),"-map","0:V:0","-an","-sn",
                        "-frames:v","1","-vf",f"scale=w='min({width},iw)':h=-2","-q:v","3","-threads","1",str(frame)],
                        check=True,timeout=12,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
                    if not frame.is_file() or frame.stat().st_size<1 or (strict and not classify(frame)):
                        return None
                    if best<15:
                        value=contrast(frame)
                        if value>best:
                            best=value
                            os.replace(frame,cover)
                        if not strict and best>=15:
                            break
                if before!=stamp(path):
                    return None
                os.replace(cover,target)
            return target
        except Exception as exc:
            print("Video wallpaper unavailable:",type(exc).__name__, file=sys.stderr)
            return None


    def accepted(path):
        if path.suffix.lower() in movies:
            return poster(path,True) is not None
        try:
            if path.resolve(strict=True) == fallback.resolve(strict=True):
                return True
            if path.suffix.lower() not in extensions or not path.is_file():
                return False
            key, before = str(path.resolve(strict=True)), stamp(path)
            db = connect()
            cached = db.execute("SELECT allowed FROM images WHERE path=? AND stamp=?", (key, before)).fetchone()
            if cached is not None:
                return bool(cached[0])
            answer = classify(path)
            if before != stamp(path):
                return False
            db.execute("INSERT OR REPLACE INTO images VALUES (?,?,?)", (key, before, answer))
            return answer
        except Exception as error:
            print(f"Wallpaper check unavailable ({type(error).__name__})", file=sys.stderr)
            return False


    def sanitize():
        data = settings()
        background = data.setdefault("background", {})
        image = background.get("wallpaperPath")
        if image and Path(image).suffix.lower() in movies:
            prepared = poster(Path(image), enabled())
            if not prepared:
                background["wallpaperPath"] = str(fallback)
                background["thumbnailPath"] = str(fallback)
            elif background.get("thumbnailPath") != str(prepared):
                background["thumbnailPath"] = str(prepared)
            else:
                return
        elif not enabled():
            return
        elif not image or not accepted(Path(image)):
            background["wallpaperPath"] = str(fallback)
            background["thumbnailPath"] = str(fallback)
        elif background.get("thumbnailPath") and not accepted(Path(background["thumbnailPath"])):
            background["thumbnailPath"] = image
        else:
            return
        if config.is_symlink():
            raise ValueError("Wallpaper settings are managed by a separate module")
        config.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile("w", dir=config.parent, delete=False) as stream:
            json.dump(data, stream, indent=2)
        os.replace(stream.name, config)


    def lock_still(target):
        """Publish a private, complete PNG before the lock is requested."""
        from PIL import Image, ImageOps
        target.parent.mkdir(mode=0o700,parents=True,exist_ok=True)
        def publish(source):
            with Image.open(source) as original:
                original.draft("RGB",(3840,2160))
                image=ImageOps.exif_transpose(original).convert("RGB")
                image.thumbnail((4096,4096),Image.Resampling.LANCZOS)
                image.info.clear()
                with tempfile.TemporaryDirectory(dir=target.parent) as work:
                    staged=Path(work)/"lock.png"
                    image.save(staged,"PNG",compress_level=1)
                    os.replace(staged,target)
        try:
            selected=Path(settings()["background"]["wallpaperPath"])
            if not selected.is_absolute() or not selected.is_file():
                raise ValueError("wallpaper unavailable")
            before=stamp(selected)
            strict=enabled()
            if selected.suffix.lower() in movies:
                still=poster(selected,strict)
            else:
                still=selected if (not strict or accepted(selected)) else None
            if not still or stamp(selected)!=before:
                raise ValueError("wallpaper unavailable")
            publish(still)
        except Exception as exc:
            print("Using the safe lock background:",type(exc).__name__,file=sys.stderr)
            publish(fallback)

    if action == "lock-still":
        lock_still(Path(args[0]))
    elif action == "poster":
        cover=poster(Path(args[0]),enabled())
        if not cover:
            sys.exit(1)
        print(cover)
    elif action == "enabled":
        sys.exit(0 if enabled() else 1)
    elif action in ("check", "inspect"):
        sys.exit(0 if (action == "check" and not enabled()) or accepted(Path(args[0])) else 1)
    elif action in ("list", "list-all"):
        directory = Path(args[0])
        directories, files = [], []
        allowed = extensions | {".svg"} | movies
        strict = action=="list" or enabled()
        try:
            for item in directory.iterdir():
                if item.name.startswith("."):
                    continue
                try:
                    is_dir = item.is_dir()
                    if not is_dir and (item.suffix.lower() not in allowed or not item.is_file()):
                        continue
                    timestamp = item.stat().st_mtime_ns
                except OSError:
                    continue
                entry = {"filePath": str(item.absolute()), "fileName": item.name, "fileIsDir": is_dir}
                (directories if is_dir else files).append((-timestamp, item.name.casefold(), entry))
        except OSError:
            print("[]", flush=True)
            sys.exit(1)
        directories = [row[2] for row in sorted(directories, key=lambda row: row[:2])]
        print(json.dumps(directories), flush=True)
        entries = list(directories)
        clips = []
        for _, _, entry in sorted(files, key=lambda row: row[:2]):
            path = Path(entry["filePath"])
            if path.suffix.lower() in movies:
                clips.append(entry)
            elif not strict or accepted(path):
                entries.append(entry)
        if clips and files:
            print(json.dumps(entries), flush=True)
        for i,entry in enumerate(clips):
            cover = poster(Path(entry["filePath"]),strict)
            if cover:
                entry["posterPath"] = str(cover)
                entries.append(entry)
                if i < 3 or i % 5 == 0:
                    print(json.dumps(entries), flush=True)
        print(json.dumps(entries), flush=True)
    elif action == "sanitize":
        sanitize()
    else:
        sys.exit(2)
  '';
  wallpaperFilter = pkgs.writeShellScriptBin "end4-wallpaper-filter" ''
    export PATH=${lib.makeBinPath [ pkgs.ffmpeg ]}:$PATH
    exec ${filterPython}/bin/python3 ${filterSource} ${wallpaperModel} ${lib.escapeShellArg settingsFile} \
      ${lib.escapeShellArg "${config.xdg.cacheHome}/end4-wallpapers"} ${safeWallpaper} "$@"
  '';

  randomSource = pkgs.writeText "end4-random-wallpaper.py" ''
    """Select and apply a screened local or online wallpaper."""
    import hashlib
    import json
    import os
    from pathlib import Path
    import random
    import subprocess
    import sys
    import tempfile
    from urllib.error import HTTPError, URLError
    from urllib.parse import urlencode, urlsplit
    from urllib.request import HTTPRedirectHandler, Request, build_opener

    FILTER, SWITCH, XDG_DIR, NOTIFY, CONFIG = sys.argv[1:6]
    MODE, *args = sys.argv[6:]
    SUFFIXES = {".png", ".jpg", ".jpeg", ".bmp", ".avif", ".webp"}
    AGENT = "end4-nixos-wallpapers/1.0"
    rng = random.SystemRandom()


    def notify(message):
        subprocess.run([NOTIFY, "-a", "Wallpapers", "Random wallpaper", str(message)], check=False)


    def permitted(url, domains):
        parsed = urlsplit(url)
        name = parsed.hostname or ""
        return (parsed.scheme == "https" and parsed.username is None and parsed.password is None
                and parsed.port in (443, None) and any(name == d or name.endswith("." + d) for d in domains))


    def fetch(url, domains, limit, target=None):
        class Redirects(HTTPRedirectHandler):
            def redirect_request(self, req, fp, code, msg, headers, location):
                if not permitted(location, domains):
                    raise ValueError("Unexpected download host")
                return super().redirect_request(req, fp, code, msg, headers, location)

        if not permitted(url, domains):
            raise ValueError("Unexpected download host")
        with build_opener(Redirects()).open(Request(url, headers={"User-Agent": AGENT}), timeout=12) as response:
            size = 0
            parts = []
            while block := response.read(128 * 1024):
                size += len(block)
                if size > limit:
                    raise ValueError("Download exceeded the size limit")
                if target is None:
                    parts.append(block)
                else:
                    target.write(block)
            return b"".join(parts) if target is None else None


    def remote_candidates(source):
        if source == "wallhaven":
            domains = ("wallhaven.cc",)
            url = "https://wallhaven.cc/api/v1/search?" + urlencode({
                "purity": "100", "categories": "111", "sorting": "random"})
            data = json.loads(fetch(url, domains, 2 << 20))
            urls = [r.get("path") for r in data["data"] if isinstance(r, dict) and r.get("purity") == "sfw"]
        elif source == "konachan":
            domains = ("konachan.net", "konachan.com")
            url = "https://konachan.net/post.json?" + urlencode({
                "tags": "rating:safe", "limit": 12, "page": rng.randint(1, 100)})
            data = json.loads(fetch(url, domains, 2 << 20))
            urls = [r.get("file_url") for r in data if isinstance(r, dict) and r.get("rating") in ("s", "safe")]
        else:
            raise ValueError("Unknown wallpaper source")
        urls = [u for u in urls if isinstance(u, str) and permitted(u, domains)]
        rng.shuffle(urls)
        return urls[:6], domains


    def screened(path):
        return subprocess.run([FILTER, "inspect", str(path)], capture_output=True).returncode == 0


    def apply(path):
        if MODE=="rotate" and session_locked():
            return
        mode_args = ["--mode", args[2]] if MODE == "folder" and len(args)>2 and args[2] in ("dark","light") else []
        subprocess.run([SWITCH, "--image", str(path), *mode_args], check=True,
                       env={**os.environ, "END4_STRICT_WALLPAPER": "1"})


    def pictures():
        result = subprocess.run([XDG_DIR, "PICTURES"], capture_output=True, text=True)
        value = result.stdout.strip()
        base = Path(value) if result.returncode == 0 and value else Path.home() / "Pictures"
        return (base if base != Path.home() else base / "Pictures") / "Wallpapers"


    def current():
        try:
            return Path(json.loads(Path(CONFIG).read_text())["background"]["wallpaperPath"]).resolve()
        except (OSError, ValueError, KeyError, TypeError):
            return None


    def local(directory, query):
        previous = current()
        terms = query.casefold().split()
        allowed = SUFFIXES | ({".mp4",".mkv",".webm",".avi",".mov"} if MODE=="folder" else set())
        files = [p for p in directory.iterdir() if p.is_file() and not p.name.startswith(".")
                 and not p.name.casefold().startswith("osu-") and p.suffix.lower() in allowed and all(t in p.name.casefold() for t in terms)]
        rng.shuffle(files)
        for path in files:
            if path.resolve() != previous and screened(path):
                apply(path)
                return True
        if MODE in ("rotate","shuffle"):
            return
        if previous is not None and any(p.resolve() == previous for p in files) and screened(previous):
            notify("The current wallpaper is the only matching picture that passed the filter.")
            return
        raise ValueError("No pictures in this folder passed the wallpaper filter.")


    def download(source, urls, domains, directory=None):
        directory = directory or pictures()
        directory.mkdir(parents=True, exist_ok=True)
        # Staged files never enter the gallery. Only an approved still image is published.
        previous = current()
        with tempfile.TemporaryDirectory(dir=directory, prefix=".end4-download-") as staging:
            for url in urls:
                suffix = Path(urlsplit(url).path).suffix.lower()
                if suffix not in SUFFIXES:
                    continue
                image = Path(staging) / ("candidate" + suffix)
                try:
                    with image.open("wb") as stream:
                        fetch(url, domains, 64 << 20, stream)
                except HTTPError as err:
                    if err.code in (401, 403, 429):
                        raise
                    continue
                except (OSError, ValueError):
                    continue
                malware_check(image)
                if not screened(image):
                    continue
                with image.open("rb") as stream:
                    digest = hashlib.file_digest(stream, "sha256").hexdigest()[:20]
                dest = directory / (source + "-" + digest + suffix)
                if previous == dest.resolve():
                    continue
                # A pre-existing file is user data. Reuse it only when its bytes match.
                try:
                    os.link(image, dest)
                except FileExistsError:
                    if dest.is_symlink() or not dest.is_file():
                        continue
                    with dest.open("rb") as stream:
                        if hashlib.file_digest(stream, "sha256").hexdigest()[:20] != digest:
                            continue
                apply(dest)
                return
        raise ValueError("No new picture passed the filter. Try another source or your local folder.")


    def rotation_dir():
        return Path(os.environ.get("XDG_CACHE_HOME") or Path.home()/".cache")/"end4-wallhaven-rotation"

    SCENES=("aurora","rain","snow","lanterns")
    MOVIES={".mp4",".webm",".mkv",".mov",".avi"}

    def malware_check(path):
        if subprocess.run(["end4-media-check",str(path)],timeout=190).returncode:
            raise ValueError("ClamAV did not clear the file. Check the signature updates. Nothing was imported.")

    def gallery():
        return Path(os.environ.get("END4_SCENES") or Path.home()/".local/share/end4/scenes")

    def video_directory():
        raw=subprocess.run([XDG_DIR,"VIDEOS"],capture_output=True,text=True,timeout=5).stdout.strip()
        root=Path(raw)
        if not root.is_absolute() or root==Path.home():
            root=Path.home()/"Videos"
        return root/"Wallpapers"

    def choose_one(paths):
        previous=current()
        choices=[p for p in paths if p.is_file() and p.resolve()!=previous]
        rng.shuffle(choices)
        for path in choices:
            if screened(path):
                apply(path)
                return True
        return False

    def builtins_scene(name=None):
        if name and name not in SCENES:
            raise ValueError("Unknown scene.")
        return choose_one([gallery()/(n+".png") for n in SCENES if not name or name==n])

    def saved_clips():
        base=video_directory()
        return base.is_dir() and choose_one([p for p in base.iterdir() if not p.is_symlink() and
            not p.name.startswith(".") and p.suffix.lower() in MOVIES])

    def steam_paths():
        home=Path.home()
        roots=[home/".local/share/Steam",home/".steam/steam",home/".steam/root",
               home/".var/app/com.valvesoftware.Steam/.local/share/Steam"]
        seen=set()
        for path in [r/"steamapps/workshop/content/431960" for r in roots]+[
                Path(os.getenv("XDG_DATA_HOME") or home/".local/share")/"end4/workshop"]:
            if not path.is_dir() or path.resolve() in seen:
                continue
            seen.add(path.resolve())
            yield path

    def workshop(wanted=""):
        """Import only a copied, scanned media file. Never load project code or a package."""
        import re,stat
        choices=[]
        if wanted and not re.fullmatch("[0-9]{1,20}",wanted):
            raise ValueError("Use a numeric Workshop item ID or leave it empty for shuffle.")
        for base in steam_paths():
            for d in base.iterdir():
                if not re.fullmatch("[0-9]{1,20}",d.name) or (wanted and d.name!=wanted):
                    continue
                if d.is_symlink() or not d.is_dir():
                    continue
                files=[p for p in d.iterdir() if not p.is_symlink() and p.is_file()]
                media=[p for p in files if p.suffix.lower() in {".mp4",".webm"}]
                if not media and any(p.name.lower()=="scene.pkg" for p in files):
                    media=[p for p in files if p.name.lower() in {"preview.png","preview.jpg","preview.jpeg"}]
                for p in media:
                    if 0<p.stat().st_size<=100*1024*1024:
                        choices.append(p)
        if not choices:
            raise ValueError("No compatible installed Workshop files. Built-in scenes work without Steam.")
        rng.shuffle(choices)
        root=Path(os.environ.get("XDG_DATA_HOME") or Path.home()/".local/share")/"end4/workshop-media"
        root.mkdir(parents=True,exist_ok=True,mode=0o700)
        previous=current()
        for source in choices:
            suffix=source.suffix.lower()
            with tempfile.TemporaryDirectory(dir=root,prefix=".incoming-") as scratch:
                file=Path(scratch)/("media"+suffix)
                with os.fdopen(os.open(source,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK),"rb") as f, file.open("xb") as out:
                    if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):
                        continue
                    while chunk:=f.read(128*1024):
                        if out.tell()+len(chunk)>100*1024*1024:
                            raise ValueError("Workshop media is larger than 100 MiB.")
                        out.write(chunk)
                with file.open("rb") as f:
                    digest=hashlib.file_digest(f,"sha256").hexdigest()
                dest=root/("steam-"+source.parent.name+"-"+digest[:20]+suffix)
                if dest.resolve()==previous:
                    continue
                malware_check(file)
                if not screened(file):
                    raise ValueError("The selected Workshop media did not pass the content filter.")
                try:
                    os.link(file,dest)
                except FileExistsError:
                    if dest.is_symlink() or not dest.is_file():
                        raise ValueError("Unsafe destination.")
                    with dest.open("rb") as f:
                        if hashlib.file_digest(f,"sha256").hexdigest()!=digest:
                            raise ValueError("An existing file is different. Nothing was overwritten.")
                apply(dest)
                return True
        return False

    def try_rotation(prefs):
        source=prefs.get("rotationSource","mix")
        # Explicitly allow online video downloads. Short clips are cached separately.
        def online():
            if not prefs.get("onlineRotation",False):
                return False
            provider=prefs.get("animeCollection","anime")
            phrase=str(prefs.get("animeSearch","")).strip()[:100]
            result=subprocess.run(["end4-video-source","shuffle",provider,phrase],
                                  text=True,capture_output=True,timeout=420)
            answer=json.loads(result.stdout)
            if not answer.get("ok"):
                raise ValueError(answer.get("error","Could not fetch a video."))
            path=Path(answer["path"])
            if path.resolve()==current():
                return False
            apply(path)
            return True
        if source=="mix":
            pool=["stills","live"]
            folder=video_directory()
            if folder.is_dir() and any(p.suffix.lower() in MOVIES for p in folder.iterdir()):
                pool.append("videos")
            if prefs.get("onlineRotation",False):
                pool.append("online")
            rng.shuffle(pool)
        elif source=="videos" and prefs.get("onlineRotation",False):
            pool=["online","videos"]
            rng.shuffle(pool)
        else:
            pool=[source]
        for kind in pool:
            try:
                if kind=="stills":
                    if try_stills(prefs):
                        return
                elif kind=="live" and builtins_scene():
                    return
                elif kind=="videos" and saved_clips():
                    return
                elif kind=="online" and online():
                    return
                elif kind=="workshop" and workshop():
                    return
            except (OSError, ValueError, subprocess.SubprocessError) as error:
                if len(pool)==1:
                    raise
                print("Wallpaper source skipped:",error,file=sys.stderr)
        if MODE=="shuffle":
            raise ValueError("No new compatible wallpapers in these sources. Try Live scenes.")



    def rotate():
        import fcntl
        cache=rotation_dir()
        cache.mkdir(mode=0o700,parents=True,exist_ok=True)
        with (cache/"rotation.lock").open("a") as lock:
            try:
                fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
            except BlockingIOError:
                return
            if session_locked():
                return
            try:
                prefs=json.loads(Path(CONFIG).read_text()).get("background",{})
            except (OSError,ValueError):
                return
            if MODE=="rotate" and prefs.get("holdVideo",False) and Path(prefs.get("wallpaperPath") or "").suffix.lower() in MOVIES:
                return
            if MODE=="rotate" and not prefs.get("rotationEnabled",True):
                return
            try_rotation(prefs)

    def try_stills(prefs):
        cache=rotation_dir()
        if prefs.get("rotationWallhaven",True):
            try:
                download("wallhaven",*remote_candidates("wallhaven"),directory=cache)
                # Keep only the most recent generated cache entries. Never
                # remove or rename anything from the user's Pictures folder.
                import re
                owned=[p for p in cache.iterdir() if not p.is_symlink() and p.is_file() and
                       re.fullmatch(r"wallhaven-[0-9a-f]{20}\.(jpg|jpeg|png|webp|avif|bmp)",p.name)]
                for entry in sorted(owned,key=lambda p:p.stat().st_mtime,reverse=True)[6:]:
                    if entry.resolve()!=current():
                        entry.unlink(missing_ok=True)
                return True
            except (OSError,ValueError,TypeError,KeyError,subprocess.SubprocessError) as err:
                print("Wallhaven rotation skipped:",err,file=sys.stderr)
        if pictures().is_dir():
            return local(pictures(),"")

    def session_locked():
        session=os.environ.get("XDG_SESSION_ID")
        if session:
            try:
                state=subprocess.run(["loginctl","show-session",session,"--property=LockedHint","--value"],
                                     capture_output=True,text=True,timeout=2)
                if state.stdout.strip()=="yes":
                    return True
            except (OSError,subprocess.TimeoutExpired):
                pass
        return False

    def main():
        try:
            if MODE in ("rotate","shuffle"):
                rotate()
            elif MODE=="scene":
                if not builtins_scene(args[0] if args else None):
                    notify("This scene is already selected or unavailable.")
            elif MODE=="videos":
                if not saved_clips():
                    notify("Add another video to Videos/Wallpapers first.")
            elif MODE=="remote-video":
                try:
                    saved=json.loads(Path(CONFIG).read_text()).get("background",{})
                except (ValueError,OSError):
                    saved={}
                provider=args[0] if args else saved.get("animeCollection","anime")
                term=args[1] if len(args)>1 else saved.get("animeSearch","")
                command=["end4-video-source","shuffle",provider,term[:100]]
                proc=subprocess.run(command,text=True,capture_output=True,timeout=590)
                reply=json.loads(proc.stdout)
                if not reply.get("ok"):
                    raise ValueError(reply.get("error") or "The video was not available.")
                if not session_locked():
                    apply(Path(reply["path"]))
                    if reply.get("fallback"):
                        notify("MotionBGS was unavailable. Switched to a matching offline clip.")
            elif MODE=="workshop":
                if not workshop(args[0] if args else ""):
                    notify("This is the only available Workshop wallpaper.")
            elif MODE == "folder":
                path = Path(args[0]) if args and args[0] else pictures()
                local(path, args[1] if len(args) > 1 else "")
            else:
                urls, domains = remote_candidates(MODE)
                download(MODE, urls, domains)
        except (HTTPError, OSError, ValueError, KeyError, TypeError, URLError, subprocess.SubprocessError) as error:
            message = f"Wallpapers returned HTTP {error.code}." if isinstance(error, HTTPError) else str(error)
            if MODE=="rotate":
                print(message,file=sys.stderr)
            else:
                notify(message)
            return 1
        return 0


    if __name__ == "__main__":
        sys.exit(main())
  '';

  randomWallpaper = pkgs.writeShellScriptBin "end4-random-wallpaper" ''
    export PATH=${lib.makeBinPath [ pkgs.systemd videoSource mediaCheck ]}:$PATH
    export END4_SCENES=${lib.escapeShellArg sceneRoot}
    export SSL_CERT_FILE="${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
    exec ${pkgs.python3}/bin/python3 ${randomSource} \
      ${wallpaperFilter}/bin/end4-wallpaper-filter \
      ${lib.escapeShellArg "${configDir}/quickshell/ii/scripts/colors/switchwall.sh"} \
      ${pkgs.xdg-user-dirs}/bin/xdg-user-dir ${pkgs.libnotify}/bin/notify-send \
      ${lib.escapeShellArg settingsFile} "$@"
  '';
  easyEffectsIcons = "${pkgs.easyeffects}/share/icons/hicolor/scalable/apps";

  kittyPublisherSource = pkgs.writeText "end4-publish-kitty.py" ''
    """Generate Kitty and Zsh colors from one validated palette."""
    import os
    from pathlib import Path
    import re
    import subprocess
    import sys
    import tempfile

    colors, template, output = map(Path,sys.argv[1:4])
    palette = dict(re.findall(r"^\$([A-Za-z_0-9]+):\s*(#[0-9A-Fa-f]{6});\s*$",colors.read_text(),re.M))
    try:
        content = re.sub(r"#\$([A-Za-z_0-9]+) #",lambda m:palette[m[1]],template.read_text())
    except KeyError as exc:
        sys.exit(f"Incomplete terminal palette. Missing {exc}.")
    entries=dict(re.findall(r"^(\w+)\s+(#[0-9a-fA-F]{6})\s*$",content,re.M))
    if "end4Mono" in palette:
        # Complete the template without duplicating its reserved prompt slots.
        try:
            extra = {"color"+str(i): palette["term"+str(i)] for i in range(16, 232)}
            for i in range(232, 256):
                if "color"+str(i) not in entries:
                    extra["color"+str(i)] = "#" + ("%02x" % (8+10*(i-232))) * 3
            for key, slot in {
                "cursor_text_color": 0, "url_color": 6,
                "active_tab_background": 7, "active_tab_foreground": 0,
                "inactive_tab_background": 0, "inactive_tab_foreground": 5,
                "active_border_color": 7, "inactive_border_color": 8,
            }.items():
                extra[key] = palette["term"+str(slot)]
        except KeyError as exc:
            sys.exit(f"Incomplete monochrome terminal palette. Missing {exc}.")
        entries.update(extra)
        content += "\n" + "".join(f"{k} {v}\n" for k,v in extra.items())
        if not all("color"+str(i) in entries for i in range(256)):
            sys.exit("Incomplete monochrome terminal colors.")
    required=[f"color{i}" for i in range(16)]+["foreground","background","cursor","color255","color253","color251","color249"]
    if not all(k in entries for k in required) or "#$" in content:
        sys.exit("Keeping the previous terminal colors because the new theme is incomplete.")
    # OSC 4 supplies indexed colors to Zsh, Starship and the other terminals.
    # Never send opacity, title or clipboard escapes or write to unrelated PTYs.
    sequences=[]
    for name,value in entries.items():
        if re.fullmatch("color[0-9]{1,3}",name):
            sequences.append(f"\x1b]4;{int(name[5:])};{value}\x1b\\")
    for number,name in [(10,"foreground"),(11,"background"),(12,"cursor"),(17,"selection_background"),(19,"selection_foreground")]:
        if name in entries:
            sequences.append(f"\x1b]{number};{entries[name]}\x1b\\")
    def publish(dst,body):
        if dst.is_file() and dst.read_text()==body:
            return False
        dst.parent.mkdir(parents=True,exist_ok=True)
        with tempfile.NamedTemporaryFile("w",dir=dst.parent,delete=False) as stream:
            stream.write(body)
        try:
            os.replace(stream.name,dst)
        finally:
            Path(stream.name).unlink(missing_ok=True)
        return True

    changed=publish(output,content)
    changed=publish(output.with_name("sequences.txt"),"".join(sequences)) or changed
    # Nix can name the executable .kitty-wrapped. Target only this user's
    # Kitty processes that installed or blocked the reload signal.
    import signal
    def refresh(proc=Path("/proc")):
        mask=1 << (signal.SIGUSR1-1)
        for process in proc.iterdir():
            if not process.name.isdigit():
                continue
            try:
                if process.stat().st_uid!=os.getuid():
                    continue
                if process.joinpath("comm").read_text().strip() not in ("kitty",".kitty-wrapped","kitty-wrapped"):
                    continue
                pid=int(process.name)
                fd=os.pidfd_open(pid) if hasattr(os,"pidfd_open") else None
                try:
                    info=dict(line.split(":",1) for line in (process/"status").read_text().splitlines() if ":" in line)
                    if int(info["Uid"].split()[0])!=os.getuid() or info["Name"].strip() not in ("kitty",".kitty-wrapped","kitty-wrapped"):
                        continue
                    if not ((int(info["SigCgt"],16)|int(info["SigBlk"],16)) & mask):
                        continue
                    if fd is None:
                        os.kill(pid,signal.SIGUSR1)
                    else:
                        signal.pidfd_send_signal(fd,signal.SIGUSR1)
                finally:
                    if fd is not None:
                        os.close(fd)
            except (OSError,ValueError,KeyError,IndexError):
                continue
    # A newly opened window can have started before the last successful write.
    refresh()
  '';

  kittyPublisher = pkgs.writeShellScriptBin "end4-publish-kitty" ''
    exec ${pkgs.python3}/bin/python3 ${kittyPublisherSource} "$1" \
      ${upstream}/quickshell/ii/scripts/colors/terminal/kitty-theme.conf \
      ${lib.escapeShellArg "${generated}/terminal/kitty-theme.conf"}
  '';

  generateColors = pkgs.writeShellApplication {
    name = "end4-generate-colors";
    runtimeInputs = with pkgs; [ coreutils jq gnused kittyPublisher ];
    text = ''
      state=${lib.escapeShellArg generated}
      cfg=${lib.escapeShellArg settingsFile}
      scripts=${lib.escapeShellArg "${configDir}/quickshell/ii/scripts/colors"}
      mkdir -p -- "$state"
      tmp=$(mktemp -- "$state/.material-XXXXXXXX")
      trap 'rm -f -- "$tmp"' EXIT
      if jq -e '.appearance.wallpaperTheming.enableTerminal == false' "$cfg" >/dev/null; then exit 0; fi
      # Use the same wallpaper, manual override and neutral detection as the shell.
      ${python}/bin/python3 ${shellToneSource} --terminal "$cfg" "$state" "''${END4_EXPLICIT_MODE:-}" "$@" > "$tmp"
      if [[ -s "$tmp" ]]; then
        mv -fT -- "$tmp" "$state/material_colors.scss"
        "$scripts/applycolor.sh"
        exit 0
      fi
      options=.appearance.wallpaperTheming.terminalGenerationProps
      harmony=$(jq -r "$options.harmony // 0.6" "$cfg")
      threshold=$(jq -r "$options.harmonizeThreshold // 100" "$cfg")
      boost=$(jq -r "$options.termFgBoost // 0.35" "$cfg")
      if ${python}/bin/python3 "$scripts/generate_colors_material.py" "$@" \
          --termscheme "$scripts/terminal/scheme-base.json" --blend_bg_fg --cache "$state/color.txt" \
          --harmony "$harmony" --harmonize_threshold "$threshold" --term_fg_boost "$boost" > "$tmp"; then
        mv -fT -- "$tmp" "$state/material_colors.scss"
        if "$scripts/applycolor.sh"; then exit 0; fi
      fi
      # Preserve live wallpaper colors even if a Material library changes its output keys.
      ${python}/bin/python3 ${fallbackPalette} "$@" > "$tmp"
      mv -fT -- "$tmp" "$state/material_colors.scss"
      "$scripts/applycolor.sh"
    '';
  };

  # Keep a private still in persistent state for both lockers. Deleting a
  # video preview from the cache must never break the lock background.
  syncLockImage = pkgs.writeShellScriptBin "end4-lock-wallpaper" ''
    exec ${wallpaperFilter}/bin/end4-wallpaper-filter lock-still ${lib.escapeShellArg lockImage}
  '';
  # Both lockers read the monitor of the current playback device.
  lockBandCount = 40;
  lockSpectrumConfig = pkgs.writeText "end4-lock-cava.conf" ''
    [general]
    bars = ${toString lockBandCount}
    framerate = 25
    sleep_timer = 2

    [input]
    method = pulse
    source = auto

    [output]
    method = raw
    raw_target = /dev/stdout
    channels = mono
    mono_option = average
    data_format = ascii
    ascii_max_range = 100
    bar_delimiter = 59
    frame_delimiter = 10
  '';

  # Hyprlock draws text labels. Each Braille cell holds two four-dot bands.
  nativeSpectrumWriter = pkgs.writeText "end4-hyprlock-spectrum.py" ''
    import os
    from pathlib import Path
    from select import select
    import subprocess
    import sys

    locker_pid, directory = sys.argv[1:]
    directory = Path(directory)
    frame = directory / "frame"
    pending = directory / "next"
    left = (0x40, 0x44, 0x46, 0x47)
    right = (0x80, 0xa0, 0xb0, 0xb8)

    def publish(line):
        try:
            bands = [min(3, max(0, (int(n) + 9) // 30)) for n in line.rstrip(b";").split(b";")]
        except ValueError:
            return
        if len(bands) != ${toString lockBandCount}:
            return
        cells = (chr(0x2800 | left[a] | right[b]) for a, b in zip(bands[::2], bands[1::2]))
        pending.write_text("".join(cells) + "\n", encoding="utf-8")
        pending.replace(frame)

    def capture(owner):
        with subprocess.Popen(["${pkgs.cava}/bin/cava", "-p", "${lockSpectrumConfig}"],
                              stdout=subprocess.PIPE) as cava:
            try:
                buffered = previous = b""
                while True:
                    ready, _, _ = select([owner, cava.stdout], [], [])
                    if owner in ready:
                        return
                    chunk = os.read(cava.stdout.fileno(), 8192)
                    if not chunk:
                        return
                    complete, newline, buffered = (buffered + chunk).rpartition(b"\n")
                    if newline:
                        line = complete.rsplit(b"\n", 1)[-1]
                        if line != previous:
                            publish(line)
                            previous = line
            finally:
                cava.terminate()
                try:
                    cava.wait(timeout=1)
                except subprocess.TimeoutExpired:
                    cava.kill()

    try:
        # The pidfd becomes readable at unlock, even if CAVA is asleep.
        owner = os.pidfd_open(int(locker_pid))
        try:
            while not select([owner], [], [], 0)[0]:
                capture(owner)
                frame.unlink(missing_ok=True)
                if select([owner], [], [], 3)[0]:
                    break
        finally:
            os.close(owner)
    finally:
        pending.unlink(missing_ok=True)
        frame.unlink(missing_ok=True)
        directory.rmdir()
  '';
  nativeSpectrumLabel = pkgs.writeShellScript "end4-hyprlock-spectrum-label" ''
    # The label uses exec, so PPID is the locker. All its monitors share one sampler.
    dir="$XDG_RUNTIME_DIR/end4-lock-spectrum-$PPID"
    if [[ ! -d "$dir" ]] && ${pkgs.coreutils}/bin/mkdir -m 700 -- "$dir" 2>/dev/null; then
      ${pkgs.python3}/bin/python3 ${nativeSpectrumWriter} "$PPID" "$dir" </dev/null >/dev/null 2>&1 &
    fi
    if [[ -r "$dir/frame" ]] && IFS= read -r dots < "$dir/frame"; then
      printf '%s\n' "$dots"
    else
      printf '%s\n' '${lib.concatStrings (lib.replicate (builtins.div lockBandCount 2) "⣀")}'
    fi
  '';

  # The shell and hypridle can request the native lock at the same time.
  nativeLock = pkgs.writeShellScript "end4-hyprlock" ''
    if ${pkgs.procps}/bin/pgrep -u "$UID" -x hyprlock >/dev/null; then
      exit 0
    fi
    exec ${pkgs.util-linux}/bin/flock -n -E 0 --close "$XDG_RUNTIME_DIR/end4-hyprlock.lock" \
      hyprlock --config ${lib.escapeShellArg "${configDir}/${lockConfig}"}
  '';
  startLock = pkgs.writeShellScript "end4-lock" ''
    # Use the prepared frame immediately. Never delay locking for FFmpeg.
    ipc=(${pkgs.coreutils}/bin/timeout 1 ${qs}/bin/qs -c ii ipc call lock)
    if "''${ipc[@]}" activate >/dev/null; then
      for _ in {1..12}; do
        status=$("''${ipc[@]}" status) || break
        case "$status" in secure) exit 0 ;; idle) break ;; esac
        ${pkgs.coreutils}/bin/sleep 0.10
      done
    fi
    exec ${nativeLock}
  '';
  # Make every installed recognition language available to both snipping paths.
  ocr = pkgs.tesseract.override { enableLanguages = null; };
  regionTool = pkgs.writeShellScriptBin "end4-region" ''
    set -euo pipefail
    umask 077
    export PATH=${lib.makeBinPath (with pkgs; [
      coreutils grim slurp wl-clipboard libnotify translate-shell recognizeText xdg-utils
    ])}:$PATH
    area=$(slurp) || exit 0
    [[ -n "$area" ]] || exit 0
    tmp=$(mktemp --suffix=.png -- "''${XDG_RUNTIME_DIR:?}/end4-region-XXXXXXXX")
    trap 'rm -f -- "$tmp"' EXIT
    grim -t png -g "$area" "$tmp"
    case "''${1:-ocr}" in
      lens)
        bash ${lib.escapeShellArg "${configDir}/quickshell/ii/scripts/images/lens-search.sh"} "$tmp"
        ;;
      ocr|translate)
        text=$(end4-ocr "$tmp") || {
          notify-send "OCR" "Text recognition failed"
          exit 1
        }
        if [[ -z "$text" ]]; then
          notify-send "OCR" "No text found in this area"
          exit 0
        fi
        if [[ "''${1:-ocr}" == translate ]]; then
          text=$(printf '%s\n' "$text" | timeout 30 trans -brief :ar) || {
            notify-send "Translation" "Translation failed. Check your connection."
            exit 1
          }
          [[ -n "$text" ]] || exit 1
          notify-send -- "Arabic translation" "$text" || true
        fi
        printf '%s' "$text" | wl-copy
        ;;
      *) exit 2 ;;
    esac
  '';

  # Only stop this desktop's recorder. Never kill unrelated wf-recorder sessions.
  recorder = pkgs.writeShellScriptBin "end4-record" ''
    set -euo pipefail
    umask 077
    export PATH=${lib.makeBinPath (with pkgs; [
      coreutils systemd jq libnotify slurp xdg-user-dirs (lib.getBin pulseaudio)
    ])}:$PATH
    unit=end4-recording.service
    active() { systemctl --user is-active --quiet "$unit"; }
    stop_capture() {
      if active; then
        systemctl --user stop "$unit"
        notify-send "Recorder" "Recording stopped" || true
      fi
    }
    case "''${1:-}" in
      --status) active; exit $? ;;
      --stop) stop_capture; exit 0 ;;
    esac
    if active; then stop_capture; exit 0; fi
    region= sound=0 full=0
    while (( $# )); do
      case "$1" in
        --sound) sound=1 ;;
        --fullscreen) full=1 ;;
        --region) shift; region=''${1:?Missing geometry} ;;
        *) exit 2 ;;
      esac
      shift
    done
    args=(--pixel-format yuv420p -t)
    if (( full )); then
      monitor=$(hyprctl monitors -j | jq -er '.[] | select(.focused) | .name')
      args+=(-o "$monitor")
    else
      if [[ -z "$region" ]]; then region=$(slurp) || exit 0; fi
      [[ "$region" =~ ^-?[0-9]+,-?[0-9]+\ [1-9][0-9]*x[1-9][0-9]*$ ]] || exit 2
      args+=(--geometry "$region")
    fi
    if (( sound )); then
      sink=$(pactl get-default-sink) || exit 1
      source=$(pactl --format=json list sinks | jq -er --arg sink "$sink" \
        '.[] | select(.name == $sink) | .monitor_source // empty') || {
          notify-send "Recorder" "The playback monitor is unavailable"
          exit 1
        }
      args+=("--audio=$source")
    fi
    dir=$(jq -r '.screenRecord.savePath // empty' ${lib.escapeShellArg settingsFile} 2>/dev/null) || dir=
    if [[ "$dir" != /* ]]; then dir=$(xdg-user-dir VIDEOS) || dir=; fi
    if [[ "$dir" != /* || "$dir" == "$HOME" ]]; then dir="$HOME/Videos"; fi
    mkdir -p -- "$dir"
    file="$dir/recording-$(date +%Y-%m-%d_%H-%M-%S-%N).mp4"
    # Give the selector time to close. UWSM supplies the session environment.
    sleep 0.2
    if systemd-run --user --quiet --collect --unit="$unit" --service-type=exec \
         --property=KillSignal=SIGINT --property=UMask=0077 --property=PartOf=graphical-session.target \
         --setenv="WAYLAND_DISPLAY=''${WAYLAND_DISPLAY:?}" \
         ${pkgs.wf-recorder}/bin/wf-recorder "''${args[@]}" -f "$file"; then
      sleep 0.3
      if active; then
        notify-send "Recording" "$file" || true
        exit 0
      fi
    fi
    notify-send "Recorder" "Cannot start capture. Check the end4-recording user service." || true
    exit 1
  '';

  openBrowser = pkgs.writeShellScriptBin "end4-open-browser" ''
    desktop=$(${pkgs.xdg-utils}/bin/xdg-mime query default x-scheme-handler/https)
    if [[ -n "$desktop" ]] && ${lib.getExe' pkgs.gtk3 "gtk-launch"} "$desktop"; then exit 0; fi
    exec ${lib.getExe pkgs.firefox}
  '';

  screenshot = pkgs.writeShellApplication {
    name = "end4-screenshot";
    runtimeInputs = with pkgs; [ coreutils grim slurp wl-clipboard xdg-user-dirs libnotify jq ];
    text = ''
      umask 077
      note() { notify-send -a Screenshot "$@" || true; }
      args=(-t png)
      case "''${1:-region}" in
        region)
          selection_log=$(mktemp)
          trap 'rm -f -- "$selection_log"' EXIT
          if geometry=$(slurp 2>"$selection_log"); then
            [[ -n "$geometry" ]] || exit 0
            args+=(-g "$geometry")
          else
            status=$?
            detail=$(<"$selection_log")
            case "''${detail,,}" in
              ""|*"selection cancelled"*|*"selection canceled"*) if (( status == 1 )); then exit 0; fi ;;
            esac
            note "Region selection failed" "''${detail:-Check that Hyprland is running.}"
            exit "$status"
          fi
          rm -f -- "$selection_log"
          trap - EXIT
          ;;
        active|copy-active)
          output=$(hyprctl monitors -j | jq -er '.[] | select(.focused) | .name')
          args+=(-o "$output")
          if [[ "$1" == copy-active ]]; then
            grim "''${args[@]}" - | wl-copy --type image/png
            exit 0
          fi
          ;;
        full) ;;
        *) exit 2 ;;
      esac
      dir=$(jq -r '.screenSnip.savePath // empty' ${lib.escapeShellArg settingsFile} 2>/dev/null) || dir=
      if [[ "$dir" != /* ]]; then
        pictures=$(xdg-user-dir PICTURES) || pictures=
        if [[ "$pictures" == "$HOME" && ! -f ${lib.escapeShellArg "${configDir}/user-dirs.dirs"} ]]; then
          pictures="$HOME/Pictures"
        fi
        dir="''${pictures:-$HOME/Pictures}/Screenshots"
      fi
      mkdir -p -- "$dir" || { note "Cannot save screenshot" "$dir"; exit 1; }
      tmp=$(mktemp -- "$dir/.capture-XXXXXXXX") || { note "Cannot save screenshot" "$dir"; exit 1; }
      trap 'rm -f -- "$tmp"' EXIT
      if ! grim "''${args[@]}" "$tmp" || [[ ! -s "$tmp" ]]; then
        note "Screen capture failed" "Check the screencopy permission for grim in Hyprland."
        exit 1
      fi
      dest="$dir/Screenshot-$(date +%Y-%m-%d_%H-%M-%S)-''${tmp##*capture-}.png"
      mv -T -- "$tmp" "$dest"
      if wl-copy --type image/png < "$dest"; then
        note "Screenshot saved and copied" "$dest"
      else
        note "Screenshot saved (clipboard unavailable)" "$dest"
      fi
    '';
  };

  recognizeMusic = pkgs.writeShellApplication {
    name = "end4-recognize-music";
    runtimeInputs = with pkgs; [ coreutils pulseaudio jq songrec ];
    text = ''
      source_type=monitor interval=4 duration=16
      while getopts 'i:t:s:' opt; do
        case "$opt" in
          i) interval=$OPTARG ;;
          t) duration=$OPTARG ;;
          s) source_type=$OPTARG ;;
          *) exit 2 ;;
        esac
      done
      [[ "$interval" =~ ^[1-9][0-9]*$ && "$duration" =~ ^[1-9][0-9]*$ ]] || exit 2
      case "$source_type" in
        monitor)
          sink=$(pactl get-default-sink) || exit 66
          device=$(pactl --format=json list sinks | jq -er --arg sink "$sink" \
            '.[] | select(.name == $sink) | .monitor_source // empty') || exit 66
          ;;
        input) device=$(pactl get-default-source) || exit 66 ;;
        *) exit 2 ;;
      esac
      [[ -n "$device" ]] || exit 66
      # One recognition yields one complete JSON document, including multi-line replies.
      exec timeout --kill-after=2s "''${duration}s" songrec recognize \
        --audio-device "$device" --request-interval "$interval" --json
    '';
  };

  # This patch targets the pinned end-4 tree. Quoted QML template expressions
  # use a literal dollar so Nix cannot consume the preceding apostrophe.
  shellPatch = pkgs.writeText "end4-desktop.patch" ''
    --- a/modules/common/Appearance.qml
    +++ b/modules/common/Appearance.qml
    @@ -183,5 +183,5 @@
             property color colOnSurfaceVariant: m3colors.m3onSurfaceVariant
             // Misc
    -        property color colTooltip: m3colors.m3inverseSurface
    +        property color colTooltip: ColorUtils.transparentize(m3colors.m3inverseSurface, root.backgroundTransparency)
             property color colOnTooltip: m3colors.m3inverseOnSurface
             property color colScrim: ColorUtils.transparentize(m3colors.m3scrim, 0.5)
    --- a/modules/common/Config.qml
    +++ b/modules/common/Config.qml
    @@ -211,4 +211,5 @@
                         }
                     }
    +                property bool hideExplicitWallpapers: true
                     property string wallpaperPath: ""
                     property string thumbnailPath: ""
    --- a/modules/common/Directories.qml
    +++ b/modules/common/Directories.qml
    @@ -41,5 +41,5 @@
         property string generatedWallpaperCategoryPath: FileUtils.trimFileProtocol(`''${Directories.state}/user/generated/wallpaper/category.txt`)
         property string cliphistDecode: FileUtils.trimFileProtocol(`/tmp/quickshell/media/cliphist`)
    -    property string screenshotTemp: "/tmp/quickshell/media/screenshot"
    +    property string screenshotTemp: Quickshell.env("XDG_RUNTIME_DIR") + "/end4-screenshots"
         property string wallpaperSwitchScriptPath: FileUtils.trimFileProtocol(`''${Directories.scriptPath}/colors/switchwall.sh`)
         property string defaultAiPrompts: Quickshell.shellPath("defaults/ai/prompts")
    --- a/modules/common/models/quickToggles/EasyEffectsToggle.qml
    +++ b/modules/common/models/quickToggles/EasyEffectsToggle.qml
    @@ -23,5 +23,5 @@
     
         altAction: () => {
    -        Quickshell.execDetached(["bash", "-c", "flatpak run com.github.wwmm.easyeffects || easyeffects"])
    +        Quickshell.execDetached(["bash", "-c", "easyeffects || exec flatpak run com.github.wwmm.easyeffects"])
             GlobalStates.sidebarRightOpen = false
         }
    --- a/modules/common/models/quickToggles/GameModeToggle.qml
    +++ b/modules/common/models/quickToggles/GameModeToggle.qml
    @@ -19,5 +19,5 @@
                     "general:gaps_in": 0,
                     "general:gaps_out": 0,
    -                "general:border_size": 1,
    +                "general:border_size": 0,
                     "decoration:rounding": 0,
                     "general:allow_tearing": 1
    --- a/modules/common/models/quickToggles/ScreenSnipToggle.qml
    +++ b/modules/common/models/quickToggles/ScreenSnipToggle.qml
    @@ -22,5 +22,5 @@
             repeat: false
             onTriggered: {
    -            Quickshell.execDetached(["qs", "-p", Quickshell.shellPath(""), "ipc", "call", "region", "screenshot"]);
    +            Quickshell.execDetached(["qs", "-c", "ii", "ipc", "call", "region", "screenshot"]);
             }
         }
    --- a/modules/common/panels/lock/LockContext.qml
    +++ b/modules/common/panels/lock/LockContext.qml
    @@ -98,4 +98,5 @@
         PamContext {
             id: pam
    +        config: "hyprlock" // NixOS provides this PAM policy for the lock screen.
     
             // pam_unix will ask for a response for the password prompt
    --- a/modules/common/panels/lock/LockScreen.qml
    +++ b/modules/common/panels/lock/LockScreen.qml
    @@ -17,5 +17,5 @@
         property Component sessionLockSurface: WlSessionLockSurface {
             id: sessionLockSurface
    -        color: "transparent"
    +        color: "#151820"
             Loader {
                 active: GlobalStates.screenLocked
    @@ -107,4 +107,7 @@
                 root.lock();
             }
    +        function status(): string {
    +            return lock.secure ? "secure" : GlobalStates.screenLocked ? "pending" : "idle";
    +        }
             function focus(): void {
                 lockContext.shouldReFocus();
    --- a/modules/common/utils/ScreenshotAction.qml
    +++ b/modules/common/utils/ScreenshotAction.qml
    @@ -30,9 +30,9 @@
             const rx = Math.round(x);
             const ry = Math.round(y);
    -        const rw = Math.round(width);
    -        const rh = Math.round(height);
    -        const cropBase = `magick ''${StringUtils.shellSingleQuoteEscape(screenshotPath)} `
    +        const rw = Math.max(1, Math.round(x + width) - rx);
    +        const rh = Math.max(1, Math.round(y + height) - ry);
    +        const cropBase = `magick ${"'"}''${StringUtils.shellSingleQuoteEscape(screenshotPath)}' `
                 + `-crop ''${rw}x''${rh}+''${rx}+''${ry} +repage`
    -        const cropToStdout = `''${cropBase} -`
    +        const cropToStdout = `''${cropBase} png:-`
             const cropInPlace = `''${cropBase} ${"'"}''${StringUtils.shellSingleQuoteEscape(screenshotPath)}'`
             const cleanup = `rm ${"'"}''${StringUtils.shellSingleQuoteEscape(screenshotPath)}'`
    @@ -46,13 +46,13 @@
                     if (saveDir === "") {
                         // not saving the screenshot, just copy to clipboard
    -                    return ["bash", "-c", `''${cropToStdout} | wl-copy && ''${cleanup}`]
    +                    return ["bash", "-o", "pipefail", "-c", `''${cropToStdout} | wl-copy --type image/png && ''${cleanup}`]
                         break;
                     }
                     return [
    -                    "bash", "-c",
    -                    `mkdir -p ${"'"}''${StringUtils.shellSingleQuoteEscape(saveDir)}' && \
    +                    "bash", "-o", "pipefail", "-c",
    +                    `umask 077; mkdir -p ${"'"}''${StringUtils.shellSingleQuoteEscape(saveDir)}' && \
                         saveFileName="screenshot-$(date '+%Y-%m-%d_%H.%M.%S').png" && \
    -                    savePath="''${saveDir}/$saveFileName" && \
    -                    ''${cropToStdout} | tee >(wl-copy) > "$savePath" && \
    +                    savePath=${"'"}''${StringUtils.shellSingleQuoteEscape(saveDir)}'/"$saveFileName" && \
    +                    ''${cropToStdout} > "$savePath" && wl-copy --type image/png < "$savePath" && \
                         ''${cleanup}`
                     ]
    --- a/modules/common/utils/TempScreenshotProcess.qml
    +++ b/modules/common/utils/TempScreenshotProcess.qml
    @@ -10,5 +10,8 @@
         property string screenshotDir: Directories.screenshotTemp
         required property ShellScreen screen
    +    property real captureScale: 0
         property string screenshotPath: `''${screenshotDir}/image-''${screen.name}`
    -    command: ["bash", "-c", `mkdir -p ${"'"}''${StringUtils.shellSingleQuoteEscape(screenshotDir)}' && grim -o ${"'"}''${StringUtils.shellSingleQuoteEscape(screen.name)}' ${"'"}''${StringUtils.shellSingleQuoteEscape(screenshotPath)}'`]
    +    command: ["bash", "-c", 'umask 077; dir="$1"; shift; mkdir -p -- "$dir" && exec grim "$@"',
    +              "end4-grim", screenshotDir, "-t", "png", "-o", screen.name]
    +             .concat(captureScale > 0 ? ["-s", String(captureScale)] : [], [screenshotPath])
     }
    --- a/modules/common/widgets/ContentPage.qml
    +++ b/modules/common/widgets/ContentPage.qml
    @@ -11,4 +11,13 @@
     
         default property alias contentData: contentColumn.data
    +
    +    function revealSection(heading) {
    +        for (const section of contentColumn.children) {
    +            if (section.title !== heading) continue
    +            const top = section.mapToItem(contentItem, 0, 0).y - 12
    +            contentY = Math.max(originY, Math.min(top, originY + contentHeight - height))
    +            return
    +        }
    +    }
     
         clip: true
    --- /dev/null
    +++ b/modules/common/widgets/End4SearchPopup.qml
    @@ -0,0 +1,74 @@
    +import QtQuick
    +import QtQuick.Controls
    +import QtQuick.Layouts
    +import qs.modules.common
    +import qs.modules.common.widgets
    +import qs.services
    +
    +Popup {
    +    id: root
    +    parent: Overlay.overlay
    +    anchors.centerIn: parent
    +    modal: true
    +    focus: true
    +    padding: 12
    +    width: Math.min(560, Math.max(1, (parent?.width ?? 592) - 32))
    +    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    +
    +    required property string prompt
    +    required property Item trigger
    +    property alias query: field.text
    +    default property alias results: resultColumn.data
    +    signal submitted()
    +    signal moveSelection(int delta)
    +
    +    function showSearch() {
    +        if (!opened) open()
    +        else { field.forceActiveFocus(); field.selectAll() }
    +    }
    +    onOpened: { field.forceActiveFocus(); field.selectAll() }
    +    onClosed: {
    +        field.clear()
    +        if (trigger && trigger.visible) trigger.forceActiveFocus()
    +    }
    +
    +    background: Rectangle {
    +        radius: Appearance.rounding.normal
    +        color: Appearance.colors.colLayer0
    +        border.color: Appearance.colors.colLayer0Border
    +        Rectangle {
    +            anchors.fill: parent
    +            anchors.margins: 1
    +            radius: parent.radius
    +            color: Appearance.colors.colLayer1
    +        }
    +    }
    +    contentItem: ColumnLayout {
    +        spacing: 6
    +        RowLayout {
    +            Layout.fillWidth: true
    +            MaterialTextField {
    +                id: field
    +                Layout.fillWidth: true
    +                placeholderText: root.prompt
    +                Accessible.name: root.prompt
    +                maximumLength: 160
    +                onAccepted: root.submitted()
    +                Keys.onEscapePressed: root.close()
    +                Keys.onUpPressed: root.moveSelection(-1)
    +                Keys.onDownPressed: root.moveSelection(1)
    +            }
    +            RippleButtonWithIcon {
    +                materialIcon: "close"
    +                mainText: ""
    +                Accessible.name: Translation.tr("Close")
    +                onClicked: root.close()
    +            }
    +        }
    +        ColumnLayout {
    +            id: resultColumn
    +            Layout.fillWidth: true
    +            spacing: 4
    +        }
    +    }
    +}
    --- a/modules/common/widgets/NotificationItem.qml
    +++ b/modules/common/widgets/NotificationItem.qml
    @@ -215,12 +215,5 @@
                         implicitHeight: actionsFlickable.implicitHeight
     
    -                    layer.enabled: true
    -                    layer.effect: OpacityMask {
    -                        maskSource: Rectangle {
    -                            width: actionsFlickable.width
    -                            height: actionsFlickable.height
    -                            radius: Appearance.rounding.small
    -                        }
    -                    }
    +                    clip: true // A plain clip keeps the text sharp at fractional scales; a layer would resample it
     
                         ScrollEdgeFade {
    --- a/modules/common/widgets/WindowDialog.qml
    +++ b/modules/common/widgets/WindowDialog.qml
    @@ -47,5 +47,5 @@
             anchors.horizontalCenter: parent.horizontalCenter
             radius: Appearance.rounding.large
    -        color: Appearance.m3colors.m3surfaceContainerHigh // Use opaque version of layer3
    +        color: ColorUtils.transparentize(Appearance.m3colors.m3surfaceContainerHigh, Appearance.backgroundTransparency)
             
             property real targetY: root.height / 2 - root.backgroundHeight / 2
    --- a/modules/ii/bar/HyprlandXkbIndicator.qml
    +++ b/modules/ii/bar/HyprlandXkbIndicator.qml
    @@ -8,17 +8,16 @@
         property bool vertical: false
         property color color: Appearance.colors.colOnSurfaceVariant
    -    active: HyprlandXkb.layoutCodes.length > 1
    +    active: true
         visible: active
     
    -    function abbreviateLayoutCode(fullCode) {
    -    return fullCode.split(':').map(layout => {
    -            const baseLayout = layout.split('-')[0];
    -            return baseLayout.slice(0, 4);
    -        }).join('\n');
    +    function abbreviateLayoutCode(code) {
    +        if (code === "us") return "EN";
    +        if (code === "ara") return "AR";
    +        return code ? code.split("-")[0].slice(0, 4).toUpperCase() : "…";
         }
     
         sourceComponent: Item {
    -        implicitWidth: root.vertical ? null : layoutCodeText.implicitWidth
    -        implicitHeight: root.vertical ? layoutCodeText.implicitHeight : null
    +        implicitWidth: layoutCodeText.implicitWidth
    +        implicitHeight: layoutCodeText.implicitHeight
     
             StyledText {
    @@ -26,5 +25,5 @@
                 anchors.centerIn: parent
                 horizontalAlignment: Text.AlignHCenter
    -            text: abbreviateLayoutCode(HyprlandXkb.currentLayoutCode)
    +            text: root.abbreviateLayoutCode(HyprlandXkb.currentLayoutCode)
                 font.pixelSize: text.includes("\n") ? Appearance.font.pixelSize.smallie : Appearance.font.pixelSize.small
                 color: root.color
    --- a/modules/ii/bar/SysTrayItem.qml
    +++ b/modules/ii/bar/SysTrayItem.qml
    @@ -72,5 +72,17 @@
             id: trayIcon
             visible: !Config.options.tray.monochromeIcons
    -        source: root.item.icon
    +        source: {
    +            const url = root.item.icon.toString()
    +            const iconDir = Quickshell.env("END4_EASYEFFECTS_ICON_DIR")
    +            const id = "com.github.wwmm.easyeffects"
    +            if (iconDir && url.includes(id + "-off-symbolic"))
    +                return iconDir + "/" + id + "-off-symbolic.svg"
    +            if (iconDir && url.includes(id + "-symbolic"))
    +                return iconDir + "/" + id + "-symbolic.svg"
    +            const app = ((root.item.id ?? "") + " " + (root.item.title ?? "")).toLowerCase().replace(/[^a-z]/g, "")
    +            if (iconDir && (app.includes("easyeffects") || url.includes(id)))
    +                return iconDir + "/" + id + ".svg"
    +            return root.item.icon
    +        }
             anchors.centerIn: parent
             width: parent.width
    --- a/modules/ii/dock/DockApps.qml
    +++ b/modules/ii/dock/DockApps.qml
    @@ -133,5 +133,5 @@
                     }
                     clip: true
    -                color: Appearance.m3colors.m3surfaceContainer
    +                color: Appearance.colors.colBackgroundSurfaceContainer
                     radius: Appearance.rounding.normal
                     anchors.bottom: parent.bottom
    --- a/modules/ii/lock/Lock.qml
    +++ b/modules/ii/lock/Lock.qml
    @@ -1,76 +1,127 @@
     pragma ComponentBehavior: Bound
     import qs
    -import qs.services
    -import qs.modules.common
    -import qs.modules.common.functions
    -import qs.modules.common.panels.lock
     import QtQuick
     import Quickshell
    -import Quickshell.Hyprland
    +import Quickshell.Io
    +import qs.modules.common
    +import qs.services
    +import qs.modules.common.panels.lock
    +import qs.modules.ii.background.widgets.clock as Clock
     
     LockScreen {
         id: root
    +    // One reader for the whole lock, including when a second monitor is attached.
    +    Loader {
    +        id: spectrumReader
    +        active: GlobalStates.screenLocked
    +        sourceComponent: Process {
    +            id: analyzer
    +            property var levels: []
    +            running: true
    +            command: ["${pkgs.cava}/bin/cava", "-p", "${lockSpectrumConfig}"]
    +            stdout: SplitParser {
    +                onRead: data => {
    +                    const bands = data.trim().replace(/;$/, "").split(";").map(Number)
    +                    if (bands.length === ${toString lockBandCount} && bands.every(n => Number.isFinite(n) && n >= 0 && n <= 100))
    +                        analyzer.levels = bands
    +                }
    +            }
    +            onExited: { levels = []; retryTimer.start() }
    +            property Timer retryTimer: Timer {
    +                interval: 3000
    +                onTriggered: analyzer.running = true
    +            }
    +        }
    +    }
    +
    +    lockSurface: Item {
    +        id: lockStage
    +        // Each surface animates its own contents over a fully opaque base.
    +        // No timer, animation or image load gates lock acquisition or release.
    +        clip: true
    +        property real arrival: 0
    +        readonly property real travel: Math.min(52, height * 0.065)
    +        property real focusAmount: GlobalStates.screenLockContainsCharacters ? 1 : 0
    +        NumberAnimation on arrival {
    +            from: 0
    +            to: 1
    +            duration: Appearance.animationCurves.expressiveDefaultSpatialDuration
    +            easing.type: Easing.BezierSpline
    +            easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
    +        }
    +        Behavior on focusAmount {
    +            NumberAnimation {
    +                duration: Appearance.animationCurves.expressiveFastSpatialDuration
    +                easing.type: Easing.BezierSpline
    +                easing.bezierCurve: Appearance.animationCurves.emphasizedDecel
    +            }
    +        }
    +        Rectangle { anchors.fill: parent; color: "#151820" }
    +        Image {
    +            anchors.fill: parent
    +            id: lockBackdrop
    +            property real reveal: 0
    +            // Decode asynchronously. A late image gets its own full transition.
    +            opacity: reveal
    +            scale: 1 + 0.065 * (1 - reveal)
    +            NumberAnimation on reveal {
    +                running: lockBackdrop.status === Image.Ready
    +                from: 0
    +                to: 1
    +                duration: Appearance.animationCurves.expressiveSlowSpatialDuration
    +                easing.type: Easing.BezierSpline
    +                easing.bezierCurve: Appearance.animationCurves.emphasizedDecel
    +            }
    +            source: "file://" + Quickshell.env("END4_LOCK_WALLPAPER").split("/").map(encodeURIComponent).join("/")
    +            fillMode: Image.PreserveAspectCrop
    +            asynchronous: true
    +            cache: false
    +        }
    +        Rectangle { anchors.fill: parent; color: "#62080c14" }
     
    -    // Monitor name -> workspace id to restore on unlock (set when locking)
    -    property var savedWorkspaces: ({})
    -
    -    Timer {
    -        id: restoreTimer
    -        interval: 150
    -        repeat: false
    -        onTriggered: {
    -            var batch = ""
    -            for (var j = 0; j < Quickshell.screens.length; ++j) {
    -                var monName = Quickshell.screens[j].name
    -                var wsId = root.savedWorkspaces[monName]
    -                if (wsId !== undefined) {
    -                    batch += `hyprctl dispatch 'hl.dsp.focus({monitor="''${monName}"})'; hyprctl dispatch 'hl.dsp.focus({workspace=''${wsId}})';`
    -                }
    -            }
    -            if (batch.length > 0) {
    -                Quickshell.execDetached(["bash", "-c", batch])
    -            }
    +        Loader {
    +            id: lockClock
    +            opacity: Math.max(0, Math.min(1, lockStage.arrival))
    +            scale: 0.90 + 0.10 * lockStage.arrival - 0.04 * lockStage.focusAmount
    +            anchors.verticalCenterOffset: Math.round((lockStage.arrival - 1) * lockStage.travel - 14 * lockStage.focusAmount - minuteLift)
    +            // A single small beat when the minute changes, with no idle loop.
    +            readonly property int clockMinute: DateTime.clock.minutes
    +            property real minuteLift: 0
    +            onClockMinuteChanged: {
    +                if (active && lockStage.arrival >= 1 && !GlobalStates.screenLockContainsCharacters)
    +                    tickMotion.restart()
    +            }
    +            SequentialAnimation {
    +                id: tickMotion
    +                NumberAnimation {
    +                    target: lockClock
    +                    property: "minuteLift"
    +                    to: 5
    +                    duration: 135
    +                    easing.type: Easing.OutQuad
    +                }
    +                NumberAnimation {
    +                    target: lockClock
    +                    property: "minuteLift"
    +                    to: 0
    +                    duration: Appearance.animationCurves.expressiveFastSpatialDuration
    +                    easing.type: Easing.BezierSpline
    +                    easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
    +                }
    +            }
    +            anchors.centerIn: parent
    +            active: Config.options.background.widgets.clock.styleLocked !== "none"
    +            sourceComponent: Config.options.background.widgets.clock.styleLocked === "cookie" ? analog : digital
    +            Component { id: analog; Clock.CookieClock { width: implicitSize; height: implicitSize } }
    +            Component { id: digital; Clock.DigitalClock { colText: "#f5f4f9" } }
             }
    -    }
    -
    -    lockSurface: LockSurface {
    -        context: root.context
    -    }
    -
    -    // Single batch for lock and unlock so we don't race multiple hyprctl calls
    -    Connections {
    -        target: GlobalStates
    -        function onScreenLockedChanged() {
    -            if (GlobalStates.screenLocked) {
    -                // Lock: save workspace per monitor and move all to temp workspace in one batch
    -                var next = {}
    -                var batch = "keyword animation workspaces,1,7,menu_decel,slidevert; "
    -                for (var i = 0; i < Quickshell.screens.length; ++i) {
    -                    var mon = Quickshell.screens[i].name
    -                    var mData = HyprlandData.monitors.find(m => m.name === mon)
    -                    if (mData?.activeWorkspace == undefined) {
    -                        return;
    -                    }
    -                    var ws = (mData?.activeWorkspace?.id ?? 1)
    -                    next[mon] = ws
    -                    batch += `hyprctl dispatch 'hl.dsp.focus({monitor="''${mon}"})'; hyprctl dispatch 'hl.dsp.focus({workspace=''${2147483647 - ws}})';`
    -                }
    -                root.savedWorkspaces = next
    -                Quickshell.execDetached(["bash", "-c", batch])
    -            } else {
    -                restoreTimer.start()
    -            }
    -        }
    -    }
    -
    -    // Push everything down (visual only; workspace switch is in Connections above)
    -    Variants {
    -        model: Quickshell.screens
    -        delegate: Scope {
    -            required property ShellScreen modelData
    -            property bool shouldPush: GlobalStates.screenLocked
    -            property string targetMonitorName: modelData.name
    -            property int verticalMovementDistance: modelData.height
    -            property int horizontalSqueeze: modelData.width * 0.2
    +        LockSurface {
    +            anchors.fill: parent
    +            context: root.context
    +            // Keep the password field focused while its controls and CAVA rise together.
    +            transform: Translate {
    +                y: Math.round((1 - lockStage.arrival) * lockStage.travel)
    +            }
    +            spectrumLevels: spectrumReader.item?.levels ?? []
             }
         }
    --- a/modules/ii/lock/LockSurface.qml
    +++ b/modules/ii/lock/LockSurface.qml
    @@ -15,6 +15,7 @@
     MouseArea {
         id: root
         required property LockContext context
    +    property var spectrumLevels: []
         property bool active: false
         property bool showInputField: active || context.currentText.length > 0
         readonly property bool requirePasswordToPower: Config.options.lock.security.requirePasswordToPower
    @@ -97,5 +98,30 @@
         // }
     
    +    Item {
    +        id: spectrum
    +        anchors.horizontalCenter: mainIsland.horizontalCenter
    +        anchors.bottom: mainIsland.top
    +        anchors.bottomMargin: 12
    +        width: Math.min(239, root.width * 0.8)
    +        height: 26
    +        readonly property real pitch: (width + 1) / ${toString lockBandCount}
    +
    +        Repeater {
    +            model: ${toString lockBandCount}
    +            delegate: Rectangle {
    +                required property int index
    +                anchors.bottom: spectrum.bottom
    +                x: index * spectrum.pitch
    +                width: Math.max(1, spectrum.pitch - 1)
    +                height: width + (spectrum.height - width) * (root.spectrumLevels[index] ?? 0) / 100
    +                radius: width / 2
    +                antialiasing: true
    +                color: "#bfffffff"
    +                Behavior on height { NumberAnimation { duration: 55; easing.type: Easing.OutQuad } }
    +            }
    +        }
    +    }
    +
         // Main toolbar: password box
         Toolbar {
             id: mainIsland
    --- a/modules/ii/mediaControls/PlayerControl.qml
    +++ b/modules/ii/mediaControls/PlayerControl.qml
    @@ -102,5 +102,5 @@
             anchors.fill: parent
             anchors.margins: Appearance.sizes.elevationMargin
    -        color: ColorUtils.applyAlpha(blendedColors.colLayer0, 1)
    +        color: ColorUtils.applyAlpha(blendedColors.colLayer0, 1 - Appearance.backgroundTransparency)
             radius: root.radius
     
    @@ -116,4 +116,5 @@
             StyledImage {
                 id: blurredArt
    +            opacity: 1 - Appearance.backgroundTransparency
                 anchors.fill: parent
                 source: root.displayedArtFilePath
    --- a/modules/ii/overlay/OverlayBackground.qml
    +++ b/modules/ii/overlay/OverlayBackground.qml
    @@ -5,4 +5,4 @@
         id: contentItem
         anchors.fill: parent
    -    color: Appearance.m3colors.m3surfaceContainer
    +    color: Appearance.colors.colBackgroundSurfaceContainer
     }
    --- a/modules/ii/overlay/StyledOverlayWidget.qml
    +++ b/modules/ii/overlay/StyledOverlayWidget.qml
    @@ -200,5 +200,5 @@
                 margins: root.resizeMargin
             }
    -        color: ColorUtils.transparentize(Appearance.colors.colLayer1Base, (root.fancyBorders && GlobalStates.overlayOpen) ? 0 : 1)
    +        color: ColorUtils.transparentize(Appearance.colors.colLayer1Base, (root.fancyBorders && GlobalStates.overlayOpen) ? Appearance.backgroundTransparency : 1)
             radius: root.radius
             border.color: ColorUtils.transparentize(Appearance.colors.colOutlineVariant, GlobalStates.overlayOpen ? 0 : 1)
    @@ -227,5 +227,5 @@
                     implicitWidth: titleBarRow.implicitWidth + root.padding * 2
                     implicitHeight: titleBarRow.implicitHeight + root.padding * 2
    -                color: root.fancyBorders ? "transparent" : Appearance.colors.colLayer1Base
    +                color: root.fancyBorders ? "transparent" : ColorUtils.transparentize(Appearance.colors.colLayer1Base, Appearance.backgroundTransparency)
                     // border.color: Appearance.colors.colOutlineVariant
                     // border.width: 1
    --- a/modules/ii/regionSelector/RegionSelection.qml
    +++ b/modules/ii/regionSelector/RegionSelection.qml
    @@ -65,9 +65,9 @@
         // Screen & interaction vars
         readonly property HyprlandMonitor hyprlandMonitor: Hyprland.monitorFor(screen)
    -    readonly property real monitorScale: hyprlandMonitor.scale
    +    readonly property real monitorScale: hyprlandMonitor?.scale ?? 1
         readonly property real monitorOffsetX: hyprlandMonitor.x
         readonly property real monitorOffsetY: hyprlandMonitor.y
         property int activeWorkspaceId: hyprlandMonitor.activeWorkspace?.id ?? 0
    -    property string screenshotPath: `''${root.screenshotDir}/image-''${screen.name}`
    +    property string screenshotPath: `''${root.screenshotDir}/image-''${screen.name}.png`
         property real dragStartX: 0
         property real dragStartY: 0
    @@ -190,7 +190,15 @@
             running: true
             screen: root.screen
    +        captureScale: root.monitorScale
             screenshotDir: root.screenshotDir
             screenshotPath: root.screenshotPath
             onExited: (exitCode, exitStatus) => {
    +            if (exitCode !== 0) {
    +                if (GlobalStates.regionSelectorOpen) {
    +                    Quickshell.execDetached(["notify-send", "-a", "Screenshot", "Screen capture failed", "Check the screencopy permission for grim in Hyprland."]);
    +                    root.dismiss();
    +                }
    +                return;
    +            }
                 if (root.enableContentRegions) imageDetectionProcess.running = true;
                 root.preparationDone = !checkRecordingProc.running;
    @@ -219,4 +227,7 @@
         }
     
    +    // The screenshot is captured at monitorScale, so the detector reads and reports image pixels,
    +    // while windows, layers and the mouse are in logical pixels. Without the conversion below the
    +    // detected boxes sit about 10% away from the objects they should outline at scale 1.1.
         Process {
             id: imageDetectionProcess
    @@ -224,11 +235,22 @@
                 + `--hyprctl ` 
                 + `--image ${"'"}''${StringUtils.shellSingleQuoteEscape(root.screenshotPath)}' ` 
    -            + `--max-width ''${Math.round(root.screen.width * root.falsePositivePreventionRatio)} ` 
    -            + `--max-height ''${Math.round(root.screen.height * root.falsePositivePreventionRatio)} `]
    +            + `--max-width ''${Math.round(root.screen.width * root.monitorScale * root.falsePositivePreventionRatio)} ` 
    +            + `--max-height ''${Math.round(root.screen.height * root.monitorScale * root.falsePositivePreventionRatio)} `]
             stdout: StdioCollector {
                 id: imageDimensionCollector
                 onStreamFinished: {
    +                let detected = [];
    +                try {
    +                    detected = JSON.parse(imageDimensionCollector.text);
    +                } catch (error) {
    +                    console.warn("[Region selector] Could not read the detected regions:", error);
    +                    return;
    +                }
    +                const scale = root.monitorScale > 0 ? root.monitorScale : 1;
                     imageRegions = RegionFunctions.filterImageRegions(
    -                    JSON.parse(imageDimensionCollector.text),
    +                    detected.map(region => ({
    +                        at: [region.at[0] / scale, region.at[1] / scale],
    +                        size: [region.size[0] / scale, region.size[1] / scale]
    +                    })),
                         root.windowRegions
                     );
    --- a/modules/ii/sessionScreen/SessionScreen.qml
    +++ b/modules/ii/sessionScreen/SessionScreen.qml
    @@ -46,5 +46,6 @@
                 WlrLayershell.layer: WlrLayer.Overlay
                 WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    -            color: ColorUtils.transparentize(Appearance.m3colors.m3background, Appearance.m3colors.darkmode ? 0.05 : 0.12)
    +            color: Config.options.appearance.transparency.enable ? Appearance.colors.colLayer0
    +                : ColorUtils.transparentize(Appearance.m3colors.m3background, Appearance.m3colors.darkmode ? 0.05 : 0.12)
     
                 anchors {
    --- a/modules/ii/sidebarLeft/AiChat.qml
    +++ b/modules/ii/sidebarLeft/AiChat.qml
    @@ -286,12 +286,5 @@
                 Layout.fillWidth: true
                 Layout.fillHeight: true
    -            layer.enabled: true
    -            layer.effect: OpacityMask {
    -                maskSource: Rectangle {
    -                    width: swipeView.width
    -                    height: swipeView.height
    -                    radius: Appearance.rounding.small
    -                }
    -            }
    +            clip: true // A plain clip keeps the text sharp at fractional scales; a layer would resample it
     
                 StyledRectangularShadow {
    --- a/modules/ii/sidebarLeft/Anime.qml
    +++ b/modules/ii/sidebarLeft/Anime.qml
    @@ -153,13 +153,5 @@
                 Layout.fillWidth: true
                 Layout.fillHeight: true
    -
    -            layer.enabled: true
    -            layer.effect: OpacityMask {
    -                maskSource: Rectangle {
    -                    width: swipeView.width
    -                    height: swipeView.height
    -                    radius: Appearance.rounding.small
    -                }
    -            }
    +            clip: true // A plain clip keeps the text sharp at fractional scales; a layer would resample it
     
                 ScrollEdgeFade {
    --- a/modules/ii/sidebarLeft/SidebarLeftContent.qml
    +++ b/modules/ii/sidebarLeft/SidebarLeftContent.qml
    @@ -74,13 +74,7 @@
                     currentIndex: tabBar.currentIndex
     
    +                // No layer + OpacityMask here: it renders the pages into a texture that is then
    +                // resampled, which softens all text at fractional scales such as 1.1.
                     clip: true
    -                layer.enabled: true
    -                layer.effect: OpacityMask {
    -                    maskSource: Rectangle {
    -                        width: swipeView.width
    -                        height: swipeView.height
    -                        radius: Appearance.rounding.small
    -                    }
    -                }
     
                     contentChildren: [
    --- a/modules/ii/sidebarRight/SidebarRightContent.qml
    +++ b/modules/ii/sidebarRight/SidebarRightContent.qml
    @@ -59,8 +59,22 @@
             radius: Appearance.rounding.screenRounding - Appearance.sizes.hyprlandGapsOut + 1
     
    +        Flickable {
    +            id: viewport
    +            anchors.fill: parent
    +            anchors.margins: root.sidebarPadding
    +            clip: true
    +            contentWidth: width
    +            contentHeight: Math.max(height, sidebarColumn.implicitHeight)
    +            flickableDirection: Flickable.VerticalFlick
    +            boundsBehavior: Flickable.StopAtBounds
    +            ScrollBar.vertical: ScrollBar {}
    +        }
    +
             ColumnLayout {
    -            anchors.fill: parent
    -            anchors.margins: sidebarPadding
    -            spacing: sidebarPadding
    +            id: sidebarColumn
    +            parent: viewport.contentItem
    +            width: viewport.width
    +            height: viewport.contentHeight
    +            spacing: root.sidebarPadding
     
                 SystemButtonRow {
    @@ -98,4 +112,7 @@
     
                 CenterWidgetGroup {
    +                Layout.minimumHeight: 180
    +                Layout.preferredHeight: 180
    +                clip: true
                     Layout.alignment: Qt.AlignHCenter
                     Layout.fillHeight: true
    @@ -183,4 +200,5 @@
         component LoaderedQuickPanelImplementation: Loader {
             id: quickPanelImplLoader
    +        Layout.minimumHeight: item?.implicitHeight ?? 0
             required property string styleName
             Layout.alignment: item?.Layout.alignment ?? Qt.AlignHCenter
    --- a/modules/ii/sidebarRight/notifications/NotificationList.qml
    +++ b/modules/ii/sidebarRight/notifications/NotificationList.qml
    @@ -18,13 +18,5 @@
             anchors.bottomMargin: 5
     
    -        clip: true
    -        layer.enabled: true
    -        layer.effect: OpacityMask {
    -            maskSource: Rectangle {
    -                width: listview.width
    -                height: listview.height
    -                radius: Appearance.rounding.normal
    -            }
    -        }
    +        clip: true // A plain clip keeps the text sharp at fractional scales; a layer would resample it
     
             popup: false
    @@ -33,4 +25,6 @@
         // Placeholder when list is empty
         PagePlaceholder {
    +        anchors.fill: listview
    +        clip: true
             shown: Notifications.list.length === 0
             icon: "notifications_active"
    --- a/modules/ii/sidebarRight/volumeMixer/VolumeMixerEntry.qml
    +++ b/modules/ii/sidebarRight/volumeMixer/VolumeMixerEntry.qml
    @@ -42,4 +42,8 @@
                     visible: false
                     source: {
    +                    const props = root.node?.properties ?? {}
    +                    const identities = [props["application.id"], props["application.name"], props["application.icon-name"], props["node.name"]]
    +                    if (identities.some(value => /easyeffects|easy effects|^ee_(sink|source)/i.test(value ?? "")))
    +                        return Quickshell.env("END4_EASYEFFECTS_ICON")
                         let icon;
                         icon = AppSearch.guessIcon(root.node?.properties["application.icon-name"] ?? "");
    --- a/modules/ii/wallpaperSelector/WallpaperDirectoryItem.qml
    +++ b/modules/ii/wallpaperSelector/WallpaperDirectoryItem.qml
    @@ -59,5 +59,17 @@
                         anchors.fill: parent
                         active: root.useThumbnail
    -                    sourceComponent: ThumbnailImage {
    +                    sourceComponent: Config.options.background.hideExplicitWallpapers ? scannedPreview : cachedPreview
    +                    // Decode the approved image itself. A cached thumbnail can belong to an older file at the same path.
    +                    property Component scannedPreview: Image {
    +                        source: "file://" + root.fileModelData.filePath.split("/").map(encodeURIComponent).join("/")
    +                        sourceSize.width: Math.max(1, Math.round(thumbnailImageLoader.width))
    +                        sourceSize.height: Math.max(1, Math.round(thumbnailImageLoader.height))
    +                        asynchronous: true
    +                        autoTransform: true
    +                        cache: false
    +                        fillMode: Image.PreserveAspectCrop
    +                        clip: true
    +                    }
    +                    property Component cachedPreview: ThumbnailImage {
                             id: thumbnailImage
                             generateThumbnail: false
    --- a/modules/ii/wallpaperSelector/WallpaperSelector.qml
    +++ b/modules/ii/wallpaperSelector/WallpaperSelector.qml
    @@ -64,5 +64,5 @@
     
         function toggleWallpaperSelector() {
    -        if (Config.options.wallpaperSelector.useSystemFileDialog) {
    +        if (Config.options.wallpaperSelector.useSystemFileDialog && !Config.options.background.hideExplicitWallpapers) {
                 Wallpapers.openFallbackPicker(Appearance.m3colors.darkmode);
                 return;
    --- a/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    +++ b/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    @@ -44,5 +44,4 @@
             if (filePath && filePath.length > 0) {
                 Wallpapers.select(filePath, root.useDarkMode);
    -            filterField.text = "";
             }
         }
    @@ -87,23 +86,9 @@
                 grid.activateCurrent();
                 event.accepted = true;
    -        } else if (event.key === Qt.Key_Backspace) {
    -            if (filterField.text.length > 0) {
    -                filterField.text = filterField.text.substring(0, filterField.text.length - 1);
    -            }
    -            filterField.forceActiveFocus();
    -            event.accepted = true;
             } else if (event.modifiers & Qt.ControlModifier && event.key === Qt.Key_L) {
                 addressBar.focusBreadcrumb();
                 event.accepted = true;
    -        } else if (event.key === Qt.Key_Slash) {
    -            filterField.forceActiveFocus();
    -            event.accepted = true;
             } else {
    -            if (event.text.length > 0) {
    -                filterField.text += event.text;
    -                filterField.cursorPosition = filterField.text.length;
    -                filterField.forceActiveFocus();
    -            }
    -            event.accepted = true;
    +            event.accepted = false;
             }
         }
    @@ -282,11 +267,17 @@
                         }
     
    +                    StyledText {
    +                        anchors.centerIn: parent
    +                        visible: Wallpapers.visibleEntries.length === 0
    +                        text: Wallpapers.scanning ? Translation.tr("Checking wallpapers…") : Translation.tr("No wallpapers to show")
    +                    }
    +
                         GridView {
                             id: grid
    -                        visible: Wallpapers.folderModel.count > 0
    +                        visible: Wallpapers.visibleEntries.length > 0
     
                             readonly property int columns: root.columns
                             readonly property int rows: Math.max(1, Math.ceil(count / columns))
    -                        property int currentIndex: 0
    +                        currentIndex: 0
     
                             anchors.fill: parent
    @@ -305,14 +296,15 @@
     
                             function moveSelection(delta) {
    -                            currentIndex = Math.max(0, Math.min(grid.model.count - 1, currentIndex + delta));
    +                            currentIndex = Math.max(0, Math.min(grid.count - 1, currentIndex + delta));
                                 positionViewAtIndex(currentIndex, GridView.Contain);
                             }
     
                             function activateCurrent() {
    -                            const filePath = grid.model.get(currentIndex, "filePath");
    +                            const filePath = grid.model[currentIndex]?.filePath;
    +                            if (!filePath) return;
                                 root.selectWallpaperPath(filePath);
                             }
     
    -                        model: Wallpapers.folderModel
    +                        model: Wallpapers.visibleEntries
                             onModelChanged: currentIndex = 0
                             delegate: WallpaperDirectoryItem {
    @@ -355,4 +347,5 @@
     
                                 IconToolbarButton {
    +                                visible: !Config.options.background.hideExplicitWallpapers
                                     implicitWidth: height
                                     onClicked: {
    @@ -384,44 +377,11 @@
                                 IconToolbarButton {
                                     implicitWidth: height
    -                                onClicked: root.useDarkMode = !root.useDarkMode
    +                                onClicked: MaterialThemeLoader.toggleLightDark()
                                     text: root.useDarkMode ? "dark_mode" : "light_mode"
                                     StyledToolTip {
    -                                    text: Translation.tr("Click to toggle light/dark mode\n(applied when wallpaper is chosen)")
    -                                }
    -                            }
    -
    -                            ToolbarTextField {
    -                                id: filterField
    -                                placeholderText: focus ? Translation.tr("Search wallpapers") : Translation.tr("Hit \"/\" to search")
    -
    -                                // Style
    -                                clip: true
    -                                font.pixelSize: Appearance.font.pixelSize.small
    -
    -                                // Search
    -                                onTextChanged: {
    -                                    Wallpapers.searchQuery = text;
    -                                }
    -
    -                                Keys.onPressed: event => {
    -                                    if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_V) { // Intercept Ctrl+V to handle "paste to go to" in pickers
    -                                        root.handleFilePasting(event);
    -                                        return;
    -                                    } else if (text.length !== 0) {
    -                                        // No filtering, just navigate grid
    -                                        if (event.key === Qt.Key_Down) {
    -                                            grid.moveSelection(grid.columns);
    -                                            event.accepted = true;
    -                                            return;
    -                                        }
    -                                        if (event.key === Qt.Key_Up) {
    -                                            grid.moveSelection(-grid.columns);
    -                                            event.accepted = true;
    -                                            return;
    -                                        }
    -                                    }
    -                                    event.accepted = false;
    -                                }
    -                            }
    +                                    text: Translation.tr("Toggle desktop light/dark mode")
    +                                }
    +                            }
    +
                             }
     
    @@ -443,5 +403,6 @@
             function onWallpaperSelectorOpenChanged() {
                 if (GlobalStates.wallpaperSelectorOpen && monitorIsFocused) {
    -                filterField.forceActiveFocus();
    +                Wallpapers.scheduleScan();
    +                root.forceActiveFocus();
                 }
             }
    --- a/modules/settings/GeneralConfig.qml
    +++ b/modules/settings/GeneralConfig.qml
    @@ -23,5 +23,5 @@
             ConfigSwitch {
                 buttonIcon: "hearing"
    -            text: Translation.tr("Earbang protection")
    +            text: Translation.tr("Hearing protection")
                 checked: Config.options.audio.protection.enable
                 onCheckedChanged: {
    --- a/scripts/colors/generate_colors_material.py
    +++ b/scripts/colors/generate_colors_material.py
    @@ -68,5 +68,5 @@
             image.seek(1)
     
    -    if image.mode in ["L", "P"]:
    +    if image.mode not in ("RGB", "RGBA"):
             image = image.convert('RGB')
         wsize, hsize = image.size
    @@ -138,5 +138,5 @@
         term_source_colors = json.loads(json_termscheme)['dark' if darkmode else 'light']
     
    -    primary_color_argb = hex_to_argb(material_colors['primary_paletteKeyColor'])
    +    primary_color_argb = hex_to_argb((material_colors.get('primaryPaletteKeyColor') or material_colors.get('primary_paletteKeyColor') or material_colors['primary']))
         for color, val in term_source_colors.items():
             if(args.scheme == 'monochrome') :
    --- a/scripts/colors/random/random_konachan_wall.sh
    +++ b/scripts/colors/random/random_konachan_wall.sh
    @@ -1,43 +1,2 @@
     #!/usr/bin/env bash
    -
    -get_pictures_dir() {
    -    if command -v xdg-user-dir &> /dev/null; then
    -        xdg-user-dir PICTURES
    -        return
    -    fi
    -
    -    local config_file="''${XDG_CONFIG_HOME:-$HOME/.config}/user-dirs.dirs"
    -    if [ -f "$config_file" ]; then
    -        local pictures_path
    -        pictures_path=$(source "$config_file" >/dev/null 2>&1; echo "$XDG_PICTURES_DIR")
    -        echo "''${pictures_path/#\$HOME/$HOME}"
    -        return
    -    fi
    -
    -    echo "$HOME/Pictures"
    -}
    -
    -QUICKSHELL_CONFIG_NAME="ii"
    -XDG_CONFIG_HOME="''${XDG_CONFIG_HOME:-$HOME/.config}"
    -XDG_CACHE_HOME="''${XDG_CACHE_HOME:-$HOME/.cache}"
    -XDG_STATE_HOME="''${XDG_STATE_HOME:-$HOME/.local/state}"
    -PICTURES_DIR=$(get_pictures_dir)
    -CONFIG_DIR="$XDG_CONFIG_HOME/quickshell/$QUICKSHELL_CONFIG_NAME"
    -CACHE_DIR="$XDG_CACHE_HOME/quickshell"
    -STATE_DIR="$XDG_STATE_HOME/quickshell"
    -SCRIPT_DIR="$(cd "$(dirname "''${BASH_SOURCE[0]}")" && pwd)"
    -
    -mkdir -p "$PICTURES_DIR/Wallpapers"
    -page=$((1 + RANDOM % 1000));
    -illogicalImpulseConfigPath="$HOME/.config/illogical-impulse/config.json"
    -userAgent=$(jq -r '.networking.userAgent // empty' "$illogicalImpulseConfigPath" 2>/dev/null)
    -response=$(curl -A "$userAgent" "https://konachan.net/post.json?tags=rating%3Asafe&limit=1&page=$page")
    -link=$(echo "$response" | jq '.[0].file_url' -r);
    -ext=$(echo "$link" | awk -F. '{print $NF}')
    -downloadPath="$PICTURES_DIR/Wallpapers/random_wallpaper.$ext"
    -currentWallpaperPath=$(jq -r '.background.wallpaperPath' "$illogicalImpulseConfigPath")
    -if [ "$downloadPath" == "$currentWallpaperPath" ]; then
    -    downloadPath="$PICTURES_DIR/Wallpapers/random_wallpaper-1.$ext"
    -fi
    -curl -A "$userAgent" "$link" -o "$downloadPath"
    -"$SCRIPT_DIR/../switchwall.sh" --image "$downloadPath"
    +exec end4-random-wallpaper konachan
    --- a/scripts/colors/switchwall.sh
    +++ b/scripts/colors/switchwall.sh
    @@ -280,34 +280,12 @@
         fi
         [[ -n "$type_flag" ]] && matugen_args+=(--type "$type_flag") && generate_colors_material_args+=(--scheme "$type_flag")
    -    generate_colors_material_args+=(--termscheme "$terminalscheme" --blend_bg_fg)
    -    generate_colors_material_args+=(--cache "$STATE_DIR/user/generated/color.txt")
     
         pre_process "$mode_flag"
     
    -    # Check if app and shell theming is enabled in config
    -    if [ -f "$SHELL_CONFIG_FILE" ]; then
    -        enable_apps_shell=$(jq -r '.appearance.wallpaperTheming.enableAppsAndShell' "$SHELL_CONFIG_FILE")
    -        if [ "$enable_apps_shell" == "false" ]; then
    -            echo "App and shell theming disabled, skipping matugen and color generation"
    -            return
    -        fi
    -    fi
    -
    -    # Set harmony and related properties
    -    if [ -f "$SHELL_CONFIG_FILE" ]; then
    -        harmony=$(jq -r '.appearance.wallpaperTheming.terminalGenerationProps.harmony' "$SHELL_CONFIG_FILE")
    -        harmonize_threshold=$(jq -r '.appearance.wallpaperTheming.terminalGenerationProps.harmonizeThreshold' "$SHELL_CONFIG_FILE")
    -        term_fg_boost=$(jq -r '.appearance.wallpaperTheming.terminalGenerationProps.termFgBoost' "$SHELL_CONFIG_FILE")
    -        [[ "$harmony" != "null" && -n "$harmony" ]] && generate_colors_material_args+=(--harmony "$harmony")
    -        [[ "$harmonize_threshold" != "null" && -n "$harmonize_threshold" ]] && generate_colors_material_args+=(--harmonize_threshold "$harmonize_threshold")
    -        [[ "$term_fg_boost" != "null" && -n "$term_fg_boost" ]] && generate_colors_material_args+=(--term_fg_boost "$term_fg_boost")
    -    fi
    -
    -    matugen "''${matugen_args[@]}"
    -    source "$(eval echo $ILLOGICAL_IMPULSE_VIRTUAL_ENV)/bin/activate"
    -    python3 "$SCRIPT_DIR/generate_colors_material.py" "''${generate_colors_material_args[@]}" \
    -        > "$STATE_DIR"/user/generated/material_colors.scss
    -    deactivate
    -    "$SCRIPT_DIR"/applycolor.sh
    +    # Kitty can follow the wallpaper independently of the shell palette.
    +    if ! jq -e '.appearance.wallpaperTheming.enableAppsAndShell == false' "$SHELL_CONFIG_FILE" >/dev/null 2>&1; then
    +        matugen "''${matugen_args[@]}"
    +    fi
    +    end4-generate-colors "''${generate_colors_material_args[@]}" || return 1
     
         # Pass screen width, height, and wallpaper path to post_process
    @@ -411,8 +389,16 @@
         # Only prompt for wallpaper if not using --color and not using --noswitch and no imgpath set
         if [[ -z "$imgpath" && -z "$color_flag" && -z "$noswitch_flag" ]]; then
    +        if end4-wallpaper-filter enabled; then
    +            qs -c ii ipc call wallpapers openPicker
    +            return
    +        fi
             cd "$(xdg-user-dir PICTURES)/Wallpapers/showcase" 2>/dev/null || cd "$(xdg-user-dir PICTURES)/Wallpapers" 2>/dev/null || cd "$(xdg-user-dir PICTURES)" || return 1
             imgpath="$(kdialog --getopenfilename . --title 'Choose wallpaper')"
         fi
     
    +    if [[ -n "$imgpath" ]] && ! end4-wallpaper-filter check "$imgpath"; then
    +        notify-send "Wallpaper" "This image was hidden by your wallpaper filter."
    +        return 1
    +    fi
         if [[ -n "$imgpath" && -z "$noswitch_flag" ]]; then
             set_accent_color ""
    @@ -462,7 +448,7 @@
     
             # If the variant exists, use it
    -        if [[ -f "$new_imgpath" ]]; then
    +        if [[ -f "$new_imgpath" ]] && end4-wallpaper-filter check "$new_imgpath"; then
                 imgpath="$new_imgpath"
    -        elif [[ -f "$new_stripped_imgpath" ]]; then
    +        elif [[ -f "$new_stripped_imgpath" ]] && end4-wallpaper-filter check "$new_stripped_imgpath"; then
                 imgpath="$new_stripped_imgpath"
             fi
    --- a/services/HyprlandXkb.qml
    +++ b/services/HyprlandXkb.qml
    @@ -18,5 +18,5 @@
         property string currentLayoutCode: ""
         // For the service
    -    property var baseLayoutFilePath: "/usr/share/X11/xkb/rules/base.lst"
    +    property string baseLayoutFilePath: Quickshell.env("END4_XKB_RULES")
         property bool needsLayoutRefresh: false
     
    @@ -24,5 +24,9 @@
         onCurrentLayoutNameChanged: root.updateLayoutCode()
         function updateLayoutCode() {
    -        if (cachedLayoutCodes.hasOwnProperty(currentLayoutName)) {
    +        if (/^(English|us)(?:$|[ (])/i.test(currentLayoutName)) {
    +            root.currentLayoutCode = "us";
    +        } else if (/^(Arabic|ara)(?:$|[ (])/i.test(currentLayoutName)) {
    +            root.currentLayoutCode = "ara";
    +        } else if (cachedLayoutCodes.hasOwnProperty(currentLayoutName)) {
                 root.currentLayoutCode = cachedLayoutCodes[currentLayoutName];
             } else {
    @@ -82,8 +86,11 @@
                 id: devicesCollector
                 onStreamFinished: {
    -                const parsedOutput = JSON.parse(devicesCollector.text);
    -                const hyprlandKeyboard = parsedOutput["keyboards"].find(kb => kb.main === true);
    -                root.layoutCodes = hyprlandKeyboard["layout"].split(",");
    -                root.currentLayoutName = hyprlandKeyboard["active_keymap"];
    +                let devices;
    +                try { devices = JSON.parse(devicesCollector.text); } catch (_) { return; }
    +                const keyboards = devices.keyboards ?? [];
    +                const keyboard = keyboards.find(kb => kb.main) ?? keyboards[0];
    +                if (!keyboard) return;
    +                root.layoutCodes = (keyboard.layout ?? "").split(",").filter(Boolean);
    +                root.currentLayoutName = keyboard.active_keymap ?? "";
                     // console.log("[HyprlandXkb] Fetched | Layouts (multiple: " + (root.layoutCodes.length > 1) + "): "
                     //     + root.layoutCodes.join(", ") + " | Active: " + root.currentLayoutName);
    @@ -103,5 +110,5 @@
     
                     // If there's only one layout, the updated layout is always the same
    -                if (root.layoutCodes.length <= 1) return;
    +                if (root.layoutCodes.length <= 1) fetchLayoutsProc.running = true;
     
                     // Update when layout might have changed
    @@ -111,7 +118,7 @@
                     // Update layout for on-screen keyboard (osk)
                     Config.options.osk.layout = root.currentLayoutName.split(" (")[0];
    -            } else if (event.name == "configreloaded") {
    +            } else if (["configreloaded", "deviceadded", "deviceremoved"].includes(event.name)) {
                     // Mark layout code list to be updated when config is reloaded
    -                root.needsLayoutRefresh = true;
    +                fetchLayoutsProc.running = true;
                 }
             }
    --- a/services/MaterialThemeLoader.qml
    +++ b/services/MaterialThemeLoader.qml
    @@ -21,5 +21,7 @@
     
         function applyColors(fileContent) {
    -        const json = JSON.parse(fileContent)
    +        if (!fileContent || !fileContent.trim()) return
    +        let json
    +        try { json = JSON.parse(fileContent) } catch (error) { return }
             for (const key in json) {
                 if (json.hasOwnProperty(key)) {
    --- a/services/SongRec.qml
    +++ b/services/SongRec.qml
    @@ -18,5 +18,5 @@
     
         function toggleRunning(running) {
    -        if (recognizeMusicProc.running && !running === true) root.manuallyStopped = true;
    +        root.manuallyStopped = recognizeMusicProc.running && running !== true;
             if (running != undefined) {
                 recognizeMusicProc.running = running
    @@ -65,15 +65,14 @@
             stdout: StdioCollector {
                 onStreamFinished: {
    -                if (root.manuallyStopped) {
    -                    root.manuallyStopped = false
    -                    return
    -                }
    -                handleRecognition(this.text)
    +                if (!root.manuallyStopped && this.text.trim())
    +                    root.handleRecognition(this.text)
                 }
             }
             onExited: (exitCode, exitStatus) => {
    -            if (exitCode === 1) {
    -                Quickshell.execDetached(["notify-send", Translation.tr("Couldn't recognize music"), Translation.tr("Make sure you have songrec installed"), "-a", "Shell"])
    -            }
    +            if (root.manuallyStopped || exitCode === 0) return
    +            const reason = exitCode === 66 ? "Selected audio source unavailable. Check Sound settings." :
    +                exitCode === 124 ? "No match before the timeout. Check the selected source or try another part of the song." :
    +                "Recognition failed. Check the audio source and internet connection."
    +            Quickshell.execDetached(["notify-send", "-a", "Shell", Translation.tr("Couldn't recognize music"), reason])
             }
         }
    --- a/services/Wallpapers.qml
    +++ b/services/Wallpapers.qml
    @@ -1,2 +1,3 @@
    +import qs
     import qs.modules.common
     import qs.modules.common.models
    @@ -19,12 +20,19 @@
         property string generateThumbnailsMagickScriptPath: `''${FileUtils.trimFileProtocol(Directories.scriptPath)}/thumbnails/generate-thumbnails-magick.sh`
         property alias directory: folderModel.folder
    -    readonly property string effectiveDirectory: FileUtils.trimFileProtocol(folderModel.folder.toString())
    -    property url defaultFolder: Qt.resolvedUrl(`''${Directories.pictures}/Wallpapers`)
    +    readonly property string effectiveDirectory: localPath(folderModel.folder)
    +    function localPath(value) {
    +        const path = value.toString()
    +        return path.startsWith("file://") ? decodeURIComponent(path.slice(7)) : path
    +    }
    +    function folderUrl(value) {
    +        const path = root.localPath(value)
    +        return path.startsWith("/") ? "file://" + path.split("/").map(encodeURIComponent).join("/") : Qt.resolvedUrl(path)
    +    }
    +    property url defaultFolder: root.folderUrl(`''${Directories.pictures}/Wallpapers`)
         property alias folderModel: folderModel // Expose for direct binding when needed
    -    property string searchQuery: ""
         readonly property list<string> extensions: [ // TODO: add videos
             "jpg", "jpeg", "png", "webp", "avif", "bmp", "svg"
         ]
    -    property list<string> wallpapers: [] // List of absolute file paths (without file://)
    +    readonly property list<string> wallpapers: root.visibleEntries.filter(entry => !entry.fileIsDir).map(entry => entry.filePath)
         readonly property bool thumbnailGenerationRunning: thumbgenProc.running
         property real thumbnailGenerationProgress: 0
    @@ -34,7 +42,94 @@
         signal thumbnailGeneratedFile(filePath: string)
     
    +    readonly property bool filterEnabled: Config.options.background.hideExplicitWallpapers
    +    property var visibleEntries: []
    +    property bool scanning: false
    +    property int generation: 0
    +    property var activeScan: null
    +    property string approvedCurrentImage: ""
    +
    +    function scheduleScan() {
    +        ++root.generation
    +        root.visibleEntries = []
    +        if (root.activeScan) {
    +            if (root.activeScan.running) root.activeScan.running = false
    +            root.activeScan = null
    +        }
    +        root.scanning = root.effectiveDirectory.length > 0
    +        scanDelay.restart()
    +    }
    +    Timer {
    +        id: scanDelay
    +        interval: 110
    +        onTriggered: {
    +            if (!root.scanning) return
    +            const task = scanFactory.createObject(root, { ticket: root.generation, folder: root.effectiveDirectory, strict: root.filterEnabled })
    +            root.activeScan = task
    +            task.running = true
    +        }
    +    }
    +    Component {
    +        id: scanFactory
    +        Process {
    +            id: scan
    +            required property int ticket
    +            required property string folder
    +            required property bool strict
    +            command: ["end4-wallpaper-filter", strict ? "list" : "list-all", folder]
    +            stdout: SplitParser {
    +                onRead: line => {
    +                    if (root.generation !== scan.ticket || root.effectiveDirectory !== scan.folder || root.filterEnabled !== scan.strict) return
    +                    try { root.visibleEntries = JSON.parse(line) } catch (err) { root.visibleEntries = [] }
    +                }
    +            }
    +            onExited: {
    +                if (root.activeScan === scan) { root.activeScan = null; root.scanning = false }
    +                Qt.callLater(() => scan.destroy())
    +            }
    +        }
    +    }
    +    // Also check the active wallpaper when the filter is enabled mid-session.
    +    readonly property string currentImage: Config.options.background.wallpaperPath
    +    function checkCurrent() {
    +        root.approvedCurrentImage = ""
    +        if (Config.ready && root.filterEnabled && root.currentImage)
    +            currentDelay.restart()
    +    }
    +    Connections {
    +        target: Config
    +        function onReadyChanged() { root.checkCurrent() }
    +    }
    +    onCurrentImageChanged: checkCurrent()
    +    onFilterEnabledChanged: { scheduleScan(); checkCurrent() }
    +    onEffectiveDirectoryChanged: scheduleScan()
    +    Component.onCompleted: scheduleScan()
    +    Timer {
    +        id: currentDelay
    +        interval: 120
    +        onTriggered: {
    +            const job = checkFactory.createObject(root, { imagePath: root.currentImage })
    +            job.running = true
    +        }
    +    }
    +    Component {
    +        id: checkFactory
    +        Process {
    +            id: check
    +            required property string imagePath
    +            command: ["end4-wallpaper-filter", "inspect", imagePath]
    +            onExited: (code, status) => {
    +                if (root.filterEnabled && root.currentImage === imagePath) {
    +                    if (code === 0) root.approvedCurrentImage = imagePath
    +                    else root.apply(Quickshell.env("END4_SAFE_WALLPAPER"))
    +                }
    +                Qt.callLater(() => check.destroy())
    +            }
    +        }
    +    }
    +
         function load () {} // For forcing initialization
         
         function openFallbackPicker(darkMode = Appearance.m3colors.darkmode) {
    +        if (root.filterEnabled) { GlobalStates.wallpaperSelectorOpen = true; return }
             Quickshell.execDetached([Directories.wallpaperSwitchScriptPath, "--mode", darkMode ? "dark" : "light"]);
         }
    @@ -53,5 +148,5 @@
                 selectProc.filePath = filePath
                 selectProc.darkMode = darkMode
    -            selectProc.exec(["test", "-d", FileUtils.trimFileProtocol(filePath)])
    +            selectProc.exec(["test", "-d", root.localPath(filePath)])
             }
             onExited: (exitCode, exitStatus) => {
    @@ -69,9 +164,5 @@
     
         function randomFromCurrentFolder(darkMode = Appearance.m3colors.darkmode) {
    -        if (folderModel.count === 0) return;
    -        const randomIndex = Math.floor(Math.random() * folderModel.count);
    -        const filePath = folderModel.get(randomIndex, "filePath");
    -        print("Randomly selected wallpaper:", filePath);
    -        root.select(filePath, darkMode);
    +        Quickshell.execDetached(["end4-random-wallpaper", "folder", root.effectiveDirectory])
         }
     
    @@ -80,18 +171,17 @@
             property string nicePath: ""
             function setDirectoryIfValid(path) {
    -            validateDirProc.nicePath = FileUtils.trimFileProtocol(path).replace(/\/+$/, "")
    +            validateDirProc.nicePath = root.localPath(path).replace(/\/+$/, "")
                 if (/^\/*$/.test(validateDirProc.nicePath)) validateDirProc.nicePath = "/";
                 validateDirProc.exec([
    -                "bash", "-c",
    -                `if [ -d "''${validateDirProc.nicePath}" ]; then echo dir; elif [ -f "''${validateDirProc.nicePath}" ]; then echo file; else echo invalid; fi`
    +                "bash", "-c", 'if [ -d "$1" ]; then echo dir; elif [ -f "$1" ]; then echo file; else echo invalid; fi', "end4-directory", validateDirProc.nicePath
                 ])
             }
             stdout: StdioCollector {
                 onStreamFinished: {
    -                    root.directory = Qt.resolvedUrl(validateDirProc.nicePath)
                     const result = text.trim()
                     if (result === "dir") {
    +                    root.directory = root.folderUrl(validateDirProc.nicePath)
                     } else if (result === "file") {
    -                    root.directory = Qt.resolvedUrl(FileUtils.parentDirectory(validateDirProc.nicePath))
    +                    root.directory = root.folderUrl(FileUtils.parentDirectory(validateDirProc.nicePath))
                     } else {
                         // Ignore
    @@ -118,5 +208,5 @@
             folder: Qt.resolvedUrl(root.defaultFolder)
             caseSensitive: false
    -        nameFilters: root.extensions.map(ext => `*''${searchQuery.split(" ").filter(s => s.length > 0).map(s => `*''${s}*`)}*.''${ext}`)
    +        nameFilters: root.extensions.map(ext => "*." + ext)
             showDirs: true
             showDotAndDotDot: false
    @@ -124,15 +214,15 @@
             sortField: FolderListModel.Time
             sortReversed: false
    -        onCountChanged: {
    -            root.wallpapers = []
    -            for (let i = 0; i < folderModel.count; i++) {
    -                const path = folderModel.get(i, "filePath") || FileUtils.trimFileProtocol(folderModel.get(i, "fileURL"))
    -                if (path && path.length) root.wallpapers.push(path)
    -            }
    -        }
    +        onCountChanged: root.scheduleScan()
    +        onStatusChanged: root.scheduleScan()
    +        onDataChanged: root.scheduleScan()
    +        onModelReset: root.scheduleScan()
    +        onRowsInserted: root.scheduleScan()
    +        onRowsRemoved: root.scheduleScan()
         }
     
         // Thumbnail generation
         function generateThumbnail(size: string) {
    +        if (root.filterEnabled) return
             if (!["normal", "large", "x-large", "xx-large"].includes(size)) throw new Error("Invalid thumbnail size");
             thumbgenProc.directory = root.directory
    @@ -140,5 +230,6 @@
             thumbgenProc.command = [
                 "bash", "-c",
    -            `''${thumbgenScriptPath} --size ''${size} --machine_progress -d ''${FileUtils.trimFileProtocol(root.directory)} || ''${generateThumbnailsMagickScriptPath} --size ''${size} -d ''${FileUtils.trimFileProtocol(root.directory)}`,
    +            '"$1" --size "$2" --machine_progress -d "$3" || "$4" --size "$2" -d "$3"',
    +            "end4-thumbnails", thumbgenScriptPath, size, root.effectiveDirectory, generateThumbnailsMagickScriptPath,
             ]
             // console.log("[Wallpapers] Updating thumbnails with command ", thumbgenProc.command.join(" "))
    @@ -173,4 +264,5 @@
         IpcHandler {
             target: "wallpapers"
    +        function openPicker(): void { GlobalStates.wallpaperSelectorOpen = true }
     
             function apply(path: string): void {
    --- a/settings.qml
    +++ b/settings.qml
    @@ -13,4 +13,5 @@
     import Quickshell
     import qs.services
    +import "modules/settings/SettingsIndex.js" as SettingsIndex
     import qs.modules.common
     import qs.modules.common.widgets
    @@ -67,4 +68,85 @@
         ]
         property int currentPage: 0
    +    property string pendingSection: ""
    +    readonly property bool searching: settingsSearch.query.trim().length > 0
    +    readonly property var searchHits: {
    +        const words = settingsSearch.query.toLocaleLowerCase().trim().split(/\s+/).filter(Boolean)
    +        if (!words.length) return []
    +        const hits = []
    +        for (let page = 0; page < root.pages.length; page++) {
    +            const descriptor = root.pages[page]
    +            const key = descriptor.component.split("/").pop()
    +            for (const entry of SettingsIndex.sections[key] || []) {
    +                const heading = Translation.tr(entry[0])
    +                const labels = entry[1].map(label => Translation.tr(label))
    +                const terms = [descriptor.name, heading, entry[0], ...labels, ...entry[1]].join(" ").toLocaleLowerCase()
    +                if (words.every(word => terms.includes(word)))
    +                    hits.push({ page, heading, caption: descriptor.name + "   ›   " + heading })
    +            }
    +        }
    +        return hits
    +    }
    +
    +    function revealPending() {
    +        if (!pendingSection || !pageLoader.item || !pageLoader.source.toString().endsWith(pages[currentPage].component)) return
    +        const item = pageLoader.item
    +        const heading = pendingSection
    +        pendingSection = ""
    +        Qt.callLater(() => { if (pageLoader.item === item) item.revealSection(heading) })
    +    }
    +
    +    function openSearchHit(hit) {
    +        if (!hit) return
    +        settingsSearch.close()
    +        pendingSection = hit.heading
    +        if (currentPage === hit.page) revealPending()
    +        else currentPage = hit.page
    +    }
    +
    +    function showSettingsSearch(origin) {
    +        if (!settingsSearch.visible) settingsSearch.trigger = origin || settingsSearchButton
    +        settingsSearch.showSearch()
    +    }
    +
    +    Shortcut {
    +        sequence: "Ctrl+F"
    +        onActivated: root.showSettingsSearch(root.activeFocusItem)
    +    }
    +
    +    End4SearchPopup {
    +        id: settingsSearch
    +        trigger: null
    +        prompt: Translation.tr("Search settings")
    +        onSubmitted: root.openSearchHit(root.searchHits[Math.max(0, resultsList.currentIndex)])
    +        onMoveSelection: delta => {
    +            if (resultsList.count)
    +                resultsList.currentIndex = Math.max(0, Math.min(resultsList.count - 1, resultsList.currentIndex + delta))
    +        }
    +        ListView {
    +            id: resultsList
    +            Layout.fillWidth: true
    +            Layout.preferredHeight: Math.min(count * 40, 320, Math.max(40, root.height - 130))
    +            visible: count > 0
    +            clip: true
    +            model: root.searchHits
    +            onModelChanged: currentIndex = count ? 0 : -1
    +            delegate: RippleButtonWithIcon {
    +                required property var modelData
    +                required property int index
    +                width: ListView.view.width
    +                height: 40
    +                materialIcon: root.pages[modelData.page].icon
    +                mainText: modelData.caption
    +                toggled: ListView.isCurrentItem
    +                onClicked: root.openSearchHit(modelData)
    +            }
    +        }
    +        StyledText {
    +            Layout.alignment: Qt.AlignHCenter
    +            visible: root.searching && resultsList.count === 0
    +            text: Translation.tr("No matching settings")
    +            color: Appearance.colors.colOnLayer0
    +        }
    +    }
     
         visible: true
    @@ -81,5 +163,5 @@
         width: 1100
         height: 750
    -    color: Appearance.m3colors.m3background
    +    color: Config.options.appearance.transparency.enable ? Appearance.colors.colLayer0 : Appearance.m3colors.m3background
     
         ColumnLayout {
    @@ -174,4 +256,36 @@
                         NavigationRailExpandButton {
                             focus: root.visible
    +                    }
    +
    +                    RippleButton {
    +                        id: settingsSearchButton
    +                        Layout.alignment: Qt.AlignLeft
    +                        Layout.leftMargin: 8
    +                        padding: 0
    +                        implicitHeight: 40
    +                        implicitWidth: navRail.expanded ? searchLabel.implicitWidth + 52 : implicitHeight
    +                        buttonRadius: Appearance.rounding.full
    +                        Accessible.name: Translation.tr("Search settings")
    +                        onClicked: root.showSettingsSearch(settingsSearchButton)
    +                        contentItem: Row {
    +                            spacing: 4
    +                            MaterialSymbol {
    +                                width: 40
    +                                height: parent.height
    +                                horizontalAlignment: Text.AlignHCenter
    +                                verticalAlignment: Text.AlignVCenter
    +                                text: "search"
    +                                iconSize: 22
    +                                color: Appearance.colors.colOnLayer0
    +                            }
    +                            StyledText {
    +                                id: searchLabel
    +                                anchors.verticalCenter: parent.verticalCenter
    +                                visible: navRail.expanded
    +                                text: Translation.tr("Search")
    +                                color: Appearance.colors.colOnLayer0
    +                            }
    +                        }
    +                        StyledToolTip { text: Translation.tr("Search settings") + " (Ctrl+F)" }
                         }
     
    @@ -231,9 +345,10 @@
                     Layout.fillWidth: true
                     Layout.fillHeight: true
    -                color: Appearance.m3colors.m3surfaceContainerLow
    +                color: Config.options.appearance.transparency.enable ? Appearance.colors.colLayer1 : Appearance.m3colors.m3surfaceContainerLow
                     radius: Appearance.rounding.windowRounding - root.contentPadding
     
                     Loader {
                         id: pageLoader
    +                    onLoaded: root.revealPending()
                         anchors.fill: parent
                         opacity: 1.0
  '';

  # Restore upstream Hyprland defaults and integrate the extra shell actions.
  # The build must fail if either pinned patch no longer applies.
  featuresPatch = pkgs.writeText "end4-functions.patch" ''
    --- a/hypr/general.lua
    +++ b/hypr/general.lua
    @@ -1,14 +1,16 @@
    +hl.config({ debug = { disable_scale_checks = true } })
     -- MONITOR CONFIG
     hl.monitor({
         output = "",
         mode = "preferred",
         position = "auto",
    -    scale = 1
    +    scale = 1.1
     })
     
     hl.gesture({
         fingers = 3,
         direction = "swipe",
    +    mods = "SUPER",
         action = "move"
     })
     hl.gesture({
    @@ -16,6 +18,7 @@
         direction = "pinch",
         action = "fullscreen"
     })
    +hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })
     hl.gesture({
         fingers = 4,
         direction = "horizontal",
    @@ -51,7 +54,8 @@
             gaps_out = 5,
             gaps_workspaces = 50,
     
    -        border_size = 1,
    +        border_size = 0,
    +        layout = "dwindle",
     
             col = {
                 active_border = "rgba(0DB7D455)",
    @@ -76,15 +80,16 @@
     
             blur = {
                 enabled = true,
    -            xray = true,
    +            xray = false,
    +            ignore_opacity = false,
                 special = false,
                 new_optimizations = true,
    -            size = 10,
    +            size = 7,
                 passes = 3,
                 brightness = 1,
    -            noise = 0.05,
    -            contrast = 0.89,
    -            vibrancy = 0.5,
    +            noise = 0.015,
    +            contrast = 1.0,
    +            vibrancy = 0.15,
                 vibrancy_darkness = 0.5,
                 popups = false,
                 popups_ignorealpha = 0.6,
    @@ -254,7 +259,8 @@
     
     hl.config({
         input = {
    -        kb_layout = "us",
    +        kb_layout = "us,ara",
    +        kb_options = "grp:win_space_toggle",
             numlock_by_default = true,
             repeat_delay = 250,
             repeat_rate = 35,
    --- a/hypr/keybinds.lua
    +++ b/hypr/keybinds.lua
    @@ -4,12 +4,11 @@
         require("custom.variables")
     end
     
    -local qsScripts = "$HOME/.config/quickshell/$qsConfig/scripts"
    -local hyprScripts = "$HOME/.config/hypr/hyprland/scripts"
    -local qsIpcCall = "qs -c $qsConfig ipc call"
    -local qsIsAlive = qsIpcCall .. " TEST_ALIVE"
    -
    -local searchToggle = hl.dsp.exec_cmd(qsIpcCall .. " search toggle || pkill fuzzel || fuzzel")
    +local hyprScripts = "''${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland/scripts"
    +local qsIpcCall = "qs -c ii ipc call"
    +local qsIsAlive = "systemctl --user is-active --quiet end4-shell.service"
    +
    +local searchToggle = hl.dsp.exec_cmd(qsIpcCall .. " search toggle || pkill -u \"$(id -u)\" -x fuzzel || fuzzel")
     hl.bind("SUPER + SUPER_L", searchToggle,
         { release = true, description = "Shell: Toggle search" })
     hl.bind("SUPER + SUPER_R", searchToggle, { release = true })
    @@ -20,11 +19,16 @@
         { ignore_mods = true, transparent = true, release = true })
     hl.bind("SUPER_R", hl.dsp.global("quickshell:workspaceNumber"),
         { ignore_mods = true, transparent = true, release = true })
    -hl.bind("SUPER + Tab", hl.dsp.global("quickshell:overviewWorkspacesToggle"), { description = "Shell: Toggle overview" })
    -hl.bind("SUPER + V", hl.dsp.global("quickshell:overviewClipboardToggle"))
    -hl.bind("SUPER + Period", hl.dsp.global("quickshell:overviewEmojiToggle"))
    +
    +-- Keep workspace cycling on Tab and give the overview its own shortcut.
    +hl.bind("SUPER + Tab", hl.dsp.focus({workspace="e+1"}), { description="Workspace: Next open workspace" })
    +hl.bind("SUPER + SHIFT + Tab", hl.dsp.focus({workspace="e-1"}), { description="Workspace: Previous open workspace" })
    +hl.bind("SUPER + grave", hl.dsp.global("quickshell:overviewWorkspacesToggle"), { description="Shell: Workspace overview" })
    +hl.bind("SUPER + R", searchToggle, { description="Shell: Search apps" })
    +hl.bind("SUPER + V", hl.dsp.global("quickshell:overviewClipboardToggle"), { description="Shell: Clipboard history" })
    +hl.bind("SUPER + Period", hl.dsp.global("quickshell:overviewEmojiToggle"), { description="Shell: Emoji picker" })
     hl.bind("SUPER + A", hl.dsp.global("quickshell:sidebarLeftToggle"), { description = "Shell: Toggle left sidebar" })
    -hl.bind("SUPER + ALT + A", hl.dsp.global("quickshell:sidebarLeftToggleDetach"))
    +hl.bind("SUPER + ALT + A", hl.dsp.global("quickshell:sidebarLeftToggleDetach"), { description="Shell: Detach left sidebar" })
     hl.bind("SUPER + B", hl.dsp.global("quickshell:sidebarLeftToggle"))
     hl.bind("SUPER + O", hl.dsp.global("quickshell:sidebarLeftToggle"))
     hl.bind("SUPER + N", hl.dsp.global("quickshell:sidebarRightToggle"), { description = "Shell: Toggle right sidebar" })
    @@ -34,16 +38,16 @@
     hl.bind("SUPER + G", hl.dsp.global("quickshell:overlayToggle"), { description = "Shell: Toggle widget overlay" })
     hl.bind("CTRL + ALT + Delete", hl.dsp.global("quickshell:sessionToggle"), { description = "Shell: Toggle session menu" })
     hl.bind("SUPER + J", hl.dsp.global("quickshell:barToggle"), { description = "Shell: Toggle bar" })
    -hl.bind("CTRL + ALT + Delete", hl.dsp.exec_cmd(qsIsAlive .. " || pkill wlogout || wlogout -p layer-shell"))
    -hl.bind("SHIFT + SUPER + ALT + Slash", hl.dsp.exec_cmd("qs -p $HOME/.config/quickshell/$qsConfig/welcome.qml"))
    +hl.bind("CTRL + ALT + Delete", hl.dsp.exec_cmd(qsIsAlive .. " || pkill -u $(id -u) -x wlogout || wlogout -p layer-shell"))
    +hl.bind("SHIFT + SUPER + ALT + Slash", hl.dsp.exec_cmd("qs -p \"''${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/ii/welcome.qml\""))
     
     hl.bind("XF86MonBrightnessUp", hl.dsp.exec_cmd(qsIpcCall .. " brightness increment || brightnessctl s 5%+"),
         { locked = true, repeating = true })
     hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd(qsIpcCall .. " brightness decrement || brightnessctl s 5%-"),
         { locked = true, repeating = true })
    -hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 2%+ -l 1.5"),
    +hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+ -l 1"),
         { locked = true, repeating = true })
    -hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 2%-"),
    +hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"),
         { locked = true, repeating = true })
     
     hl.bind("CTRL + SUPER + T", hl.dsp.global("quickshell:wallpaperSelectorToggle"),
    @@ -52,54 +56,36 @@
         { description = "Shell: Random wallpaper" })
     hl.bind("CTRL + SUPER + SHIFT + D", hl.dsp.global("quickshell:toggleLightDark"),
         { description = "Shell: Toggle light/dark mode" })
    -hl.bind("CTRL + SUPER + T", hl.dsp.exec_cmd(qsIsAlive .. " || " .. qsScripts .. "/colors/switchwall.sh"))
    -hl.bind("CTRL + SUPER + R", hl.dsp.exec_cmd("killall ydotool qs quickshell; qs -c $qsConfig &"),
    -    { description = "Shell: Restart widgets" })
    +hl.bind("CTRL + SUPER + T", hl.dsp.exec_cmd(qsIsAlive .. " || systemctl --user start end4-shell.service"))
    +
    +hl.bind("CTRL + SUPER + R", hl.dsp.exec_cmd("systemctl --user restart end4-shell.service"), { description="Session: Restart shell" })
    +hl.bind("SUPER + SHIFT + R", hl.dsp.exec_cmd("hyprctl reload config-only"), { description="Session: Reload Hyprland" })
     hl.bind("CTRL + SUPER + P", hl.dsp.global("quickshell:panelFamilyCycle"), { description = "Shell: Cycle panel family" })
     
     --##! Utilities
     --# Screenshot, Record, OCR, Color picker, Clipboard history
     hl.bind("SUPER + V", hl.dsp.exec_cmd(
    -        qsIsAlive .. " || pkill fuzzel || cliphist list | fuzzel --match-mode fzf --dmenu | cliphist decode | wl-copy"),
    +        qsIsAlive .. " || pkill -u \"$(id -u)\" -x fuzzel || cliphist list | fuzzel --match-mode fzf --dmenu | cliphist decode | wl-copy"),
         { description = "Utilities: Clipboard history >> clipboard" })
     hl.bind("SUPER + Period", hl.dsp.exec_cmd(
    -        qsIsAlive .. " || pkill fuzzel || " .. hyprScripts .. "/fuzzel-emoji.sh copy"),
    +        qsIsAlive .. " || pkill -u \"$(id -u)\" -x fuzzel || " .. hyprScripts .. "/fuzzel-emoji.sh copy"),
         { description = "Utilities: Emoji >> clipboard" })
    -hl.bind("SUPER + SHIFT + S", hl.dsp.global("quickshell:regionScreenshot"), { description = "Utilities: Screen snip" })
    -hl.bind("SUPER + SHIFT + S",
    -    hl.dsp.exec_cmd(qsIsAlive .. " || pidof slurp || hyprshot --freeze --clipboard-only --mode region --silent"))
    -hl.bind("SUPER + SHIFT + A", hl.dsp.global("quickshell:regionSearch"), { description = "Utilities: Google Lens" })
    -hl.bind("SUPER + SHIFT + A", hl.dsp.exec_cmd(qsIsAlive .. " || pidof slurp || " .. hyprScripts .. "/snip_to_search.sh"))
    ---# OCR
    -hl.bind("SUPER + SHIFT + X", hl.dsp.global("quickshell:regionOcr"),
    -    { description = "Utilities: Character recognition >> clipboard" })
    -hl.bind("SUPER + SHIFT + T", hl.dsp.global("quickshell:screenTranslate"),
    -    { description = "Utilities: Translate screen content" })
    -hl.bind("SUPER + SHIFT + X", hl.dsp.exec_cmd(
    -    qsIsAlive ..
    -    " || pidof slurp || grim -g \"$(slurp $SLURP_ARGS)\" \"/tmp/ocr_image.png\" && tesseract \"/tmp/ocr_image.png\" stdout -l $(tesseract --list-langs | awk 'NR>1{print $1}' | tr '\\\\n' '+' | sed 's/\\\\+$/\\\\n/') | wl-copy && rm \"/tmp/ocr_image.png\""
    -))
    ---# Color picker
    -hl.bind("SUPER + SHIFT + C", hl.dsp.exec_cmd("hyprpicker -a"),
    -    { description = "Utilities: Pick color #RRGGBB >> clipboard" })
    ---# Recording stuff
    -hl.bind("SUPER + SHIFT + R", hl.dsp.global("quickshell:regionRecord"),
    -    { locked = true, description = "Utilities: Record region (no sound)" })
    -hl.bind("SUPER + SHIFT + R", hl.dsp.exec_cmd(qsIsAlive .. " || " .. qsScripts .. "/videos/record.sh"), { locked = true })
    -hl.bind("SUPER + ALT + R", hl.dsp.global("quickshell:regionRecord"), { locked = true })
    -hl.bind("SUPER + ALT + R", hl.dsp.exec_cmd(qsIsAlive .. " || " .. qsScripts .. "/videos/record.sh"), { locked = true })
    -hl.bind("CTRL + ALT + R", hl.dsp.exec_cmd(qsScripts .. "/videos/record.sh --fullscreen"), { locked = true })
    -hl.bind("SUPER + SHIFT + ALT + R", hl.dsp.exec_cmd(qsScripts .. "/videos/record.sh --fullscreen --sound"),
    -    { locked = true, description = "Utilities: Record screen (with sound)" })
    ---# Fullscreen screenshot
    -local grimhyprctl = "grim -o \"$(hyprctl activeworkspace -j | jq -r '.monitor')\""
    -hl.bind("Print", hl.dsp.exec_cmd(grimhyprctl .. " - | wl-copy"),
    -    { locked = true, description = "Utilities: Screenshot >> clipboard" })
    -hl.bind("CTRL + Print", hl.dsp.exec_cmd(
    -    "mkdir -p $(xdg-user-dir PICTURES)/Screenshots && " ..
    -    grimhyprctl .. " $(xdg-user-dir PICTURES)/Screenshots/Screenshot_\"$(date '+%Y-%m-%d_%H.%M.%S')\".png"
    -), { locked = true, non_consuming = true, description = "Utilities: Screenshot >> clipboard & file" })
    -hl.bind("CTRL + Print", hl.dsp.exec_cmd(grimhyprctl .. " - | wl-copy"), { locked = true, non_consuming = true })
    +
    +-- Only a deliberate image search or translation calls an online provider.
    +hl.bind("SUPER + SHIFT + S", hl.dsp.exec_cmd(qsIpcCall .. " region screenshot || end4-screenshot region"), { description="Capture: Screen snip" })
    +hl.bind("SUPER + ALT + S", hl.dsp.exec_cmd("end4-screenshot region"), { description="Capture: Save and copy region" })
    +hl.bind("SUPER + SHIFT + A", hl.dsp.exec_cmd(qsIpcCall .. " region search || end4-region lens"), { description="Capture: Search region with Google Lens" })
    +hl.bind("SUPER + SHIFT + X", hl.dsp.exec_cmd(qsIpcCall .. " region ocr || end4-region ocr"), { description="Capture: OCR to clipboard" })
    +hl.bind("SUPER + SHIFT + T", hl.dsp.global("quickshell:screenTranslate"), { description="Capture: Google Cloud screen translation" })
    +hl.bind("CTRL + SUPER + SHIFT + T", hl.dsp.exec_cmd("end4-region translate"), { description="Capture: Translate selected text to Arabic" })
    +hl.bind("SUPER + SHIFT + C", hl.dsp.exec_cmd("hyprpicker -a"), { description="Utilities: Copy a color" })
    +hl.bind("SUPER + ALT + R", hl.dsp.exec_cmd("if end4-record --status; then end4-record --stop; else qs -c ii ipc call region record || end4-record; fi"), { description="Capture: Toggle region recording" })
    +hl.bind("CTRL + SUPER + ALT + R", hl.dsp.exec_cmd("if end4-record --status; then end4-record --stop; else qs -c ii ipc call region recordWithSound || end4-record --sound; fi"), { description="Capture: Toggle region recording with audio" })
    +hl.bind("CTRL + ALT + R", hl.dsp.exec_cmd("end4-record --fullscreen"), { description="Capture: Toggle monitor recording" })
    +hl.bind("SUPER + SHIFT + ALT + R", hl.dsp.exec_cmd("end4-record --fullscreen --sound"), { description="Capture: Toggle monitor recording with audio" })
    +hl.bind("Print", hl.dsp.exec_cmd("end4-screenshot full"), { description="Capture: Save and copy all screens" })
    +hl.bind("CTRL + Print", hl.dsp.exec_cmd("end4-screenshot active"), { description="Capture: Save and copy active monitor" })
    +hl.bind("ALT + Print", hl.dsp.exec_cmd("end4-screenshot copy-active"), { description="Capture: Copy active monitor" })
     --# AI
     hl.bind("SUPER + SHIFT + ALT + mouse:273", hl.dsp.exec_cmd(hyprScripts .. "/ai/primary-buffer-query.sh"),
         { description = "Utilities: Generate AI summary for selected text" })
    @@ -125,8 +111,7 @@
     hl.bind("SUPER + code:86", function() zoomfunction(0.3) end, { repeating = true })
     
     --##! Media
    -local mediaNextCommand =
    -"playerctl next || playerctl position `bc <<< \"100 * $(playerctl metadata mpris:length) / 1000000 / 100\"`"
    +local mediaNextCommand = "playerctl next || playerctl position $(playerctl metadata mpris:length | awk '{print $1 / 1000000}')"
     hl.bind("SUPER + SHIFT + N", hl.dsp.exec_cmd(mediaNextCommand), { locked = true, description = "Media: Next track" })
     hl.bind("XF86AudioNext", hl.dsp.exec_cmd(mediaNextCommand), { locked = true })
     hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"), { locked = true })
    @@ -138,12 +123,12 @@
         { locked = true, description = "Media: Play/pause media" })
     hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
     hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
    -hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_SINK@ toggle"), { locked = true })
    -hl.bind("SUPER + SHIFT + M", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_SINK@ toggle"),
    +hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), { locked = true })
    +hl.bind("SUPER + SHIFT + M", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"),
         { locked = true, description = "Media: Toggle mute" })
    -hl.bind("ALT + XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_SOURCE@ toggle"), { locked = true })
    -hl.bind("XF86AudioMicMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_SOURCE@ toggle"), { locked = true })
    -hl.bind("SUPER + ALT + M", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_SOURCE@ toggle"),
    +hl.bind("ALT + XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"), { locked = true })
    +hl.bind("XF86AudioMicMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"), { locked = true })
    +hl.bind("SUPER + ALT + M", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"),
         { locked = true, description = "Media: Toggle mic" })
     
     --#!
    @@ -238,10 +223,11 @@
         hl.bind(keycombos[i], hl.dsp.window.move({ workspace = prefix[i] .. "1" })) -- # [hidden]
     end
     
    -hl.bind("SUPER + ALT + S",
    -    hl.dsp.window.move({ workspace = "special:special", follow = false }), { description = "Window: Send to scratchpad" })
    -hl.bind("CTRL + SUPER + S", hl.dsp.workspace.toggle_special("special"))
    -
    +
    +hl.bind("CTRL + SUPER + S", hl.dsp.window.move({workspace="special:magic", follow=false}), { description="Window: Send to scratchpad" })
    +for i = 1, 10 do
    +    hl.bind("SUPER + SHIFT + " .. (i % 10), hl.dsp.window.move({ workspace = i }), { description = "Window: Move to workspace " .. i })
    +end
     --##! Workspace
     --# Switching
     --#/# bind = SUPER, Hash,, -- Focus workspace -- (1, 2, 3,...)
    @@ -293,8 +279,8 @@
         hl.bind(keycombos[i], hl.dsp.focus({ workspace = prefix[i] .. "1" }))
     end
     --## Special
    -hl.bind("SUPER + S", hl.dsp.workspace.toggle_special("special"), { description = "Workspace: Toggle scratchpad" })
    -hl.bind("SUPER + mouse:275", hl.dsp.workspace.toggle_special("special"))
    +hl.bind("SUPER + S", hl.dsp.workspace.toggle_special("magic"), { description = "Workspace: Toggle scratchpad" })
    +hl.bind("SUPER + mouse:275", hl.dsp.workspace.toggle_special("magic"))
     for i = 1, 4 do
         local key = { "BracketLeft", "BracketRight", "Up", "Down" }
         local prefix = { "-1", "+1", "r-5", "r+5" }
    @@ -321,12 +307,10 @@
     --#!
     --# Testing
     hl.bind("SUPER + ALT + F11",
    -    hl.dsp.exec_cmd(
    -        "bash -c 'RANDOM_IMAGE=$(find ~/Pictures -type f | shuf -n 1); ACTION=$(notify-send \"Test notification with body image\" \"This notification should contain your user account <b>image</b> and <a href=\\\"https://discord.com/app\\\">Discord</a> <b>icon</b>. Oh and here is a random image in your Pictures folder: <img src=\\\"$RANDOM_IMAGE\\\" alt=\\\"Testing image\\\"/>\" -a \"Hyprland\" -p -h \"string:image-path:/var/lib/AccountsService/icons/$USER\" -t 6000 -i \"discord\" -A \"openImage=Profile image\" -A \"action2=Open the random image\" -A \"action3=Useless button\"); [[ $ACTION == *openImage ]] && xdg-open \"/var/lib/AccountsService/icons/$USER\"; [[ $ACTION == *action2 ]] && xdg-open \"$RANDOM_IMAGE\"'")
    +    hl.dsp.exec_cmd("notify-send -a 'Hyprland' -i dialog-information 'Test notification' 'Notification delivery is working.'")
     ) -- # [hidden]
     hl.bind("SUPER + ALT + F12",
    -    hl.dsp.exec_cmd(
    -        "bash -c 'RANDOM_IMAGE=$(find ~/Pictures -type f | shuf -n 1); ACTION=$(notify-send \"Test notification\" \"This notification should contain a random image in your <b>Pictures</b> folder and <a href=\\\"https://discord.com/app\\\">Discord</a> <b>icon</b>.\n<i>Flick right to dismiss!</i>\" -a \"Discord (fake)\" -p -h \"string:image-path:$RANDOM_IMAGE\" -t 6000 -i \"discord\" -A \"openImage=Profile image\" -A \"action2=Useless button\"); [[ $ACTION == *openImage ]] && xdg-open \"/var/lib/AccountsService/icons/$USER\"'")
    +    hl.dsp.exec_cmd("notify-send -a 'Hyprland' -i dialog-information 'Test notification' 'Notification delivery is working.'")
     )                                                                                                        -- # [hidden]
     hl.bind("SUPER + ALT + Equal",
         hl.dsp.exec_cmd("notify-send 'Urgent notification' 'Ah hell no' -u critical -a 'Hyprland keybind'")) -- # [hidden]
    @@ -337,7 +321,7 @@
         { locked = true, description = "Session: Sleep" }) -- Sleep
     -- hl.bind("switch:on:Lid Switch", hl.dsp.exec_cmd("systemctl suspend || loginctl suspend"), {locked = true} ) -- # [hidden] Suspend when laptop lid is closed, uncomment if for whatever reason it's not the default behavior
     
    -hl.bind("CTRL + SHIFT + ALT + SUPER + Delete", hl.dsp.exec_cmd("systemctl poweroff || loginctl poweroff"),
    +hl.bind("CTRL + SHIFT + ALT + SUPER + Delete", hl.dsp.exec_cmd("kdialog --yesno 'Power off this computer?' && systemctl poweroff"),
         { description = "Session: Shut down" }) -- # [hidden] Power off
     
     
    --- a/hypr/rules.lua
    +++ b/hypr/rules.lua
    @@ -3,8 +3,7 @@
     -- Disable blur for xwayland context menus
     hl.window_rule({match = {class = "^()$", title = "^()$" },                   no_blur = true })
     
    --- Disable blur for every window
    -hl.window_rule({match = {class = ".*" }, no_blur = true })
    +-- Let translucent app surfaces blur. Opaque apps keep their own background.
     
     -- Floating
     hl.window_rule({match = {title = "^(Open File)(.*)$" },                      center = true})
    @@ -85,10 +84,10 @@
     hl.window_rule({match = {float = 0 }, no_shadow = true})
     
     -- ######## Workspace rules ########
    -hl.workspace_rule({ workspace = "special:special", gaps_out = 30 })
    +hl.workspace_rule({ workspace = "special:magic", gaps_out = 30 })
     
     -- ######## Layer rules ########
    -hl.layer_rule({ match = { namespace = ".*" }, xray = true})
    +hl.layer_rule({ match = { namespace = ".*" }, xray = false})
     hl.layer_rule({ match = { namespace = "walker" }, no_anim = true})
     hl.layer_rule({ match = { namespace = "selection" }, no_anim = true})
     hl.layer_rule({ match = { namespace = "overview" }, no_anim = true})
    @@ -135,7 +134,7 @@
     -- Quickshell: illogical-impulse
     hl.layer_rule({ match = { namespace = "quickshell:.*" }, blur_popups = true})
     hl.layer_rule({ match = { namespace = "quickshell:.*" }, blur = true})
    -hl.layer_rule({ match = { namespace = "quickshell:.*" }, ignore_alpha = 0.79})
    +hl.layer_rule({ match = { namespace = "quickshell:.*" }, ignore_alpha = 0.15})
     hl.layer_rule({ match = { namespace = "quickshell:background" }, blur = false})
     hl.layer_rule({ match = { namespace = "quickshell:bar" }, animation = "slide"})
     hl.layer_rule({ match = { namespace = "quickshell:actionCenter" }, no_anim = true})
    @@ -172,3 +171,6 @@
     
     -- Launchers need to be FAST
     hl.layer_rule({ match = { namespace = "gtk4-layer-shell" }, no_anim = true})
    +
    +-- Extra launchers used by this NixOS profile.
    +hl.layer_rule({ match = { namespace = "(waybar|launcher|fuzzel)" }, blur = true, blur_popups = true, ignore_alpha = 0.15 })
    --- a/hypr/variables.lua
    +++ b/hypr/variables.lua
    @@ -6,14 +6,14 @@
     
     -- Apps
     -- PULL REQUESTS ADDING MORE WILL NOT BE ACCEPTED, CONFIG FOR YOURSELF
    -terminal = "~/.config/hypr/hyprland/scripts/launch_first_available.sh 'foot' 'kitty -1' 'alacritty' 'wezterm' 'konsole' 'kgx' 'uxterm' 'xterm'"
    -fileManager = "~/.config/hypr/hyprland/scripts/launch_first_available.sh 'dolphin' 'nautilus' 'nemo' 'thunar' 'kitty -1 fish -c yazi'"
    -browser = "~/.config/hypr/hyprland/scripts/launch_first_available.sh 'google-chrome-stable' 'zen-browser' 'firefox' 'brave' 'chromium' 'microsoft-edge-stable' 'opera' 'librewolf'"
    -codeEditor = "~/.config/hypr/hyprland/scripts/launch_first_available.sh 'windsurf' 'antigravity' 'code' 'codium' 'cursor' 'zed' 'zedit' 'zeditor' 'kate' 'gnome-text-editor' 'emacs' 'command -v nvim && kitty -1 nvim' 'command -v micro && kitty -1 micro'"
    +terminal = "uwsm app -- kitty --start-as=normal"
    +fileManager = "uwsm app -- dolphin"
    +browser = "uwsm app -- end4-open-browser"
    +codeEditor = "~/.config/hypr/hyprland/scripts/launch_first_available.sh 'zeditor' 'zed' 'windsurf' 'antigravity' 'code' 'codium' 'cursor' 'zedit' 'kate' 'gnome-text-editor' 'emacs' 'command -v nvim && kitty -1 nvim' 'kitty nano'"
     officeSoftware = "~/.config/hypr/hyprland/scripts/launch_first_available.sh 'wps' 'onlyoffice-desktopeditors' 'libreoffice'"
    -textEditor = "~/.config/hypr/hyprland/scripts/launch_first_available.sh 'kate' 'gnome-text-editor' 'emacs'"
    -volumeMixer = "~/.config/hypr/hyprland/scripts/launch_first_available.sh 'pavucontrol-qt' 'pavucontrol'"
    -settingsApp = "XDG_CURRENT_DESKTOP=gnome ~/.config/hypr/hyprland/scripts/launch_first_available.sh 'qs -p ~/.config/quickshell/$qsConfig/settings.qml' 'systemsettings' 'gnome-control-center' 'better-control'"
    -taskManager = "~/.config/hypr/hyprland/scripts/launch_first_available.sh 'gnome-system-monitor' 'plasma-systemmonitor --page-name Processes' 'command -v btop && kitty -1 fish -c btop'"
    +textEditor = "~/.config/hypr/hyprland/scripts/launch_first_available.sh 'kate' 'gnome-text-editor' 'emacs' 'kitty nano'"
    +volumeMixer = "uwsm app -- pavucontrol-qt"
    +settingsApp = "qs -p \"''${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/ii/settings.qml\""
    +taskManager = "uwsm app -- kitty btop"
     
     workspaceGroupSize = 10
    --- a/ii/modules/common/utils/ScreenshotAction.qml
    +++ b/ii/modules/common/utils/ScreenshotAction.qml
    @@ -76,7 +76,7 @@
                     return ["bash", "-c", `''${cropInPlace} && xdg-open "''${root.imageSearchEngineBaseUrl}$(''${uploadAndGetUrl(screenshotPath)})" && ''${cleanup}`]
                     break;
                 case ScreenshotAction.Action.CharRecognition:
    -                return ["bash", "-c", `''${cropInPlace} && tesseract ${"'"}''${StringUtils.shellSingleQuoteEscape(screenshotPath)}' stdout -l $(tesseract --list-langs | awk 'NR>1{print $1}' | tr '\\n' '+' | sed 's/\\+$/\\n/') | wl-copy && ''${cleanup}`]
    +                return ["bash", "-o", "pipefail", "-c", 'trap \'rm -f -- "$1"\' EXIT; magick "$1" -crop "$2" +repage png:- | tesseract stdin stdout -l eng+ara | wl-copy || notify-send "OCR" "Could not read the region"', "end4-ocr", screenshotPath, rw + "x" + rh + "+" + rx + "+" + ry]
                     break;
                 case ScreenshotAction.Action.Record:
                     return ["bash", "-c", `''${Directories.recordScriptPath} --region ${"'"}''${slurpRegion}'`]
    --- a/ii/modules/ii/regionSelector/RegionSelection.qml
    +++ b/ii/modules/ii/regionSelector/RegionSelection.qml
    @@ -209,17 +209,17 @@
         Process {
             id: checkRecordingProc
             running: isRecording
    -        command: ["pidof", "wf-recorder"]
    +        command: ["end4-record", "--status"]
             onExited: (exitCode, exitStatus) => {
    +            root.recordingShouldStop = (exitCode === 0);
                 root.preparationDone = !screenshotProc.running
    -            root.recordingShouldStop = (exitCode === 0);
             }
         }
         property bool preparationDone: false
         onPreparationDoneChanged: {
             if (!preparationDone) return;
             if (root.isRecording && root.recordingShouldStop) {
    -            Quickshell.execDetached([Directories.recordScriptPath]);
    +            Quickshell.execDetached(["end4-record", "--stop"]);
                 root.dismiss();
                 return;
             }
    @@ -285,6 +285,7 @@
             if (root.regionWidth <= 0 || root.regionHeight <= 0) {
                 console.warn("[Region Selector] Invalid region size, skipping snip.");
                 root.dismiss();
    +            return;
             }
     
             // Clamp region to screen bounds
    @@ -301,6 +302,19 @@
             const screenshotDir = Config.options.screenSnip.savePath !== "" ? //
                 Config.options.screenSnip.savePath : "";
             var screenshotAction = root.getScreenshotAction();
    +        // wf-recorder takes global logical coordinates. ImageMagick takes
    +        // monitor-local pixels. Using one geometry for both offsets the recording.
    +        if (root.isRecording) {
    +            const x = Math.round(root.monitorOffsetX + root.regionX)
    +            const y = Math.round(root.monitorOffsetY + root.regionY)
    +            const w = Math.max(1, Math.round(root.regionWidth))
    +            const h = Math.max(1, Math.round(root.regionHeight))
    +            const args = ["end4-record", "--region", String(x) + "," + y + " " + w + "x" + h]
    +            if (root.action === RegionSelection.SnipAction.RecordWithSound) args.push("--sound")
    +            Quickshell.execDetached(args)
    +            root.dismiss()
    +            return
    +        }
             const command = ScreenshotAction.getCommand(
                 root.regionX * root.monitorScale, //
                 root.regionY * root.monitorScale, //
    @@ -311,12 +325,7 @@
                 screenshotDir
             )
             Quickshell.execDetached(command);
    -        if (root.action == RegionSelection.SnipAction.Record || root.action == RegionSelection.SnipAction.RecordWithSound) {
    -            root.phase = RegionSelection.Phase.Post
    -            root.selectionMode = RegionSelection.SelectionMode.RectCorners
    -        } else {
    -            root.dismiss();
    -        }
    +        root.dismiss();
         }
     
         // Only clickable in Selection phase
    --- a/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    +++ b/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    @@ -16,6 +16,16 @@
         property real previewCellAspectRatio: 4 / 3
         property bool useDarkMode: Appearance.m3colors.darkmode
     
    +    readonly property var filteredEntries: {
    +        const query = (filterField?.text ?? "").trim().toLocaleLowerCase()
    +        if (!query.length) return Wallpapers.visibleEntries
    +        const words = query.split(/\s+/)
    +        return Wallpapers.visibleEntries.filter(entry => {
    +            const name = entry.fileName.toLocaleLowerCase()
    +            return words.every(term => name.includes(term))
    +        })
    +    }
    +
         function updateThumbnails() {
             const totalImageMargin = (Appearance.sizes.wallpaperSelectorItemMargins + Appearance.sizes.wallpaperSelectorItemPadding) * 2;
             const thumbnailSizeName = Images.thumbnailSizeNameForDimensions(grid.cellWidth - totalImageMargin, grid.cellHeight - totalImageMargin);
    @@ -25,6 +35,7 @@
         Connections {
             target: Wallpapers
             function onDirectoryChanged() {
    +            if (filterField) filterField.clear();
                 root.updateThumbnails();
             }
         }
    @@ -56,7 +67,15 @@
         }
     
         Keys.onPressed: event => {
    -        if (event.key === Qt.Key_Escape) {
    +        if (event.key === Qt.Key_Slash || ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_F)) {
    +            filterField.forceActiveFocus()
    +            filterField.selectAll()
    +            event.accepted = true
    +        } else if (event.key === Qt.Key_Escape && filterField.text.length) {
    +            filterField.clear()
    +            root.forceActiveFocus()
    +            event.accepted = true
    +        } else if (event.key === Qt.Key_Escape) {
                 GlobalStates.wallpaperSelectorOpen = false;
                 event.accepted = true;
             } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_V) { // Intercept Ctrl+V to handle "paste to go to" in pickers
    @@ -88,6 +107,11 @@
             } else if (event.modifiers & Qt.ControlModifier && event.key === Qt.Key_L) {
                 addressBar.focusBreadcrumb();
                 event.accepted = true;
    +        } else if (!filterField.activeFocus && event.text.length && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) && event.text.charCodeAt(0) >= 32) {
    +            filterField.forceActiveFocus()
    +            filterField.text += event.text
    +            filterField.cursorPosition = filterField.length
    +            event.accepted = true
             } else {
                 event.accepted = false;
             }
    @@ -231,6 +255,30 @@
                     Layout.fillWidth: true
                     Layout.fillHeight: true
     
    +                ToolbarTextField {
    +                    id: filterField
    +                    Layout.fillWidth: true
    +                    Layout.leftMargin: 6
    +                    Layout.rightMargin: 6
    +                    placeholderText: Translation.tr("Search wallpapers") + "   /"
    +                    font.pixelSize: Appearance.font.pixelSize.small
    +                    clip: true
    +                    Keys.onPressed: event => {
    +                        if (event.key === Qt.Key_Escape) {
    +                            filterField.clear()
    +                            root.forceActiveFocus()
    +                        } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
    +                            grid.moveSelection(event.key === Qt.Key_Down ? grid.columns : -grid.columns)
    +                        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
    +                            grid.activateCurrent()
    +                        } else {
    +                            event.accepted = false
    +                            return
    +                        }
    +                        event.accepted = true
    +                    }
    +                }
    +
                     AddressBar {
                         id: addressBar
                         Layout.margins: 4
    @@ -268,13 +316,13 @@
     
                         StyledText {
                             anchors.centerIn: parent
    -                        visible: Wallpapers.visibleEntries.length === 0
    +                        visible: root.filteredEntries.length === 0
                             text: Wallpapers.scanning ? Translation.tr("Checking wallpapers…") : Translation.tr("No wallpapers to show")
                         }
     
                         GridView {
                             id: grid
    -                        visible: Wallpapers.visibleEntries.length > 0
    +                        visible: root.filteredEntries.length > 0
     
                             readonly property int columns: root.columns
                             readonly property int rows: Math.max(1, Math.ceil(count / columns))
    @@ -305,7 +353,7 @@
                                 root.selectWallpaperPath(filePath);
                             }
     
    -                        model: Wallpapers.visibleEntries
    +                        model: root.filteredEntries
                             onModelChanged: currentIndex = 0
                             delegate: WallpaperDirectoryItem {
                                 required property var modelData
    @@ -366,7 +414,7 @@
                                 IconToolbarButton {
                                     implicitWidth: height
                                     onClicked: {
    -                                    Wallpapers.randomFromCurrentFolder();
    +                                    Wallpapers.randomFromCurrentFolder(Appearance.m3colors.darkmode, filterField.text);
                                     }
                                     text: "ifl"
                                     StyledToolTip {
    @@ -401,7 +449,7 @@
         Connections {
             target: GlobalStates
             function onWallpaperSelectorOpenChanged() {
    -            if (GlobalStates.wallpaperSelectorOpen && monitorIsFocused) {
    +            if (GlobalStates.wallpaperSelectorOpen) {
                     Wallpapers.scheduleScan();
                     root.forceActiveFocus();
                 }
    --- a/ii/services/Wallpapers.qml
    +++ b/ii/services/Wallpapers.qml
    @@ -162,8 +162,8 @@
             selectProc.select(filePath, darkMode);
         }
     
    -    function randomFromCurrentFolder(darkMode = Appearance.m3colors.darkmode) {
    -        Quickshell.execDetached(["end4-random-wallpaper", "folder", root.effectiveDirectory])
    +    function randomFromCurrentFolder(darkMode = Appearance.m3colors.darkmode, query = "") {
    +        Quickshell.execDetached(["end4-random-wallpaper", "folder", root.effectiveDirectory, query])
         }
     
         Process {
  '';

  settingsSearchIndex = pkgs.writeText "end4-settings-index.py" ''
    """Index the section headings and searchable labels in the installed settings pages."""
    import json
    import re
    import sys
    from pathlib import Path

    directory = Path(sys.argv[1])
    sections = {}
    string = r'"((?:\\.|[^"\\])*)"'
    text_property = re.compile(r'(?:^|\s)(?:text|title|mainText|buttonText|placeholderText|label):\s*Translation\.tr\(' + string + r'\)', re.M)
    heading = re.compile(r'^        title:\s*Translation\.tr\(' + string + r'\)', re.M)

    def unquote(text):
        return json.loads('"' + text + '"')

    for path in sorted(directory.glob("*.qml")):
        entries = []
        for block in re.split(r'^    ContentSection\s*\{', path.read_text(), flags=re.M)[1:]:
            first = heading.search(block)
            if first is None:
                continue
            name = unquote(first[1])
            labels = []
            for match in text_property.finditer(block):
                label = unquote(match[1])
                if label != name and len(label) <= 80 and label not in labels:
                    labels.append(label)
            entries.append([name, labels])
        if entries:
            sections[path.name] = entries
    (directory / "SettingsIndex.js").write_text(".pragma library\nvar sections = " + json.dumps(sections, ensure_ascii=False) + ";\n")
  '';

  # Local desktop controls are generated by Nix and are on the session PATH.
  pickerSrc = pkgs.writeText "end4-standalone-picker.py" ''
    """Open the shell picker or a local, filtered KDialog if IPC is unavailable."""
    from pathlib import Path
    import fcntl
    import json
    import os
    import subprocess
    import sys

    def call(*cmd, timeout=None):
        p = subprocess.run(cmd, text=True, stdout=subprocess.PIPE, timeout=timeout)
        if p.returncode:
            return None
        return p.stdout.removesuffix("\n")

    def warn(message):
        subprocess.run(["notify-send", "Wallpaper picker", message], check=False)

    def standalone(start):
        here = start
        if subprocess.run(["end4-wallpaper-filter", "enabled"]).returncode == 1:
            return call("kdialog", "--title", "Choose wallpaper", "--getopenfilename", str(here),
                        "*.png *.jpg *.jpeg *.webp *.avif *.bmp *.svg *.mp4 *.mkv *.mov *.avi *.webm|Wallpapers")
        # A native open dialog could preview an image before screening it.
        while True:
            output = call("end4-wallpaper-filter", "list", str(here))
            if not output:
                warn("This folder could not be screened.")
                return None
            entries = json.loads(output.splitlines()[-1])
            args = ["kdialog", "--title", "Screened wallpapers", "--menu", str(here)]
            args += ["up", "↑ Parent folder"]
            for i, item in enumerate(entries):
                label = item["fileName"].replace("\n"," ").replace("\r"," ")
                args.extend([str(i), ("Folder  " if item["fileIsDir"] else "Video  " if item.get("posterPath") else "Image  ") + label])
            choice = call(*args)
            if choice == "up":
                here = here.parent
            elif choice and choice.isdigit() and int(choice) < len(entries):
                entry = entries[int(choice)]
                path = Path(entry["filePath"])
                if not entry["fileIsDir"]:
                    return str(path)
                here = path.resolve()
            else:
                return None

    def main():
        try:
            if call("qs","-c","ii","ipc","call","wallpaperSelector","toggle",timeout=2) is not None:
                return
        except (FileNotFoundError, subprocess.TimeoutExpired):
            pass
        pictures = Path(call("xdg-user-dir","PICTURES") or Path.home()/"Pictures")
        start = next((folder for folder in (pictures/"Wallpapers",pictures,Path.home()) if folder.is_dir()),Path.home())
        selection = standalone(start)
        if not selection:
            return
        path = Path(selection)
        if not path.is_absolute() or not path.is_file() or path.suffix.lower() not in {
                ".png",".jpg",".jpeg",".webp",".avif",".bmp",".svg",".mp4",".mkv",".mov",".avi",".webm"}:
            warn("Choose a supported local image or video.")
            return
        if subprocess.run(["end4-wallpaper-filter","check",str(path)]).returncode:
            warn("That file did not pass the wallpaper filter.")
            return
        if subprocess.run(["bash",os.environ["END4_SWITCHWALL"],"--image",str(path)]).returncode:
            warn("The selected wallpaper could not be applied.")
            return
        if subprocess.run(["systemctl","--user","start","end4-shell.service"]).returncode:
            warn("Wallpaper saved. Quickshell could not start to display it.")

    if __name__ == "__main__":
        with (Path(os.environ["XDG_RUNTIME_DIR"])/"end4-wallpaper-picker.lock").open("a") as lock:
            try:
                fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
            except BlockingIOError:
                sys.exit(0)
            try:
                main()
            except (OSError, ValueError, subprocess.SubprocessError) as exc:
                warn("The standalone picker could not finish. " + str(exc))
                sys.exit(1)
  '';
  wallpaperPicker = pkgs.writeShellScriptBin "end4-wallpaper-picker" ''
    export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.kdePackages.kdialog pkgs.xdg-user-dirs pkgs.libnotify pkgs.bash pkgs.systemd wallpaperFilter ]}:$PATH
    export END4_SWITCHWALL=${lib.escapeShellArg "${configDir}/quickshell/ii/scripts/colors/switchwall.sh"}
    exec ${pkgs.python3}/bin/python3 ${pickerSrc}
  '';
  diagnosticSrc = pkgs.writeText "end4-test-notification.py" ''
    """Send an interactive diagnostic using locally screened media."""
    from pathlib import Path
    import html
    import os
    import random
    import subprocess
    import sys

    def approved_image():
        p = subprocess.run(["xdg-user-dir","PICTURES"],text=True,capture_output=True)
        pictures = Path(p.stdout.strip() or Path.home()/"Pictures")
        for folder in (pictures/"Wallpapers",pictures):
            if not folder.is_dir() or folder == Path.home():
                continue
            try:
                images = [x for x in folder.iterdir() if not x.name.startswith(".") and
                          x.suffix.lower() in (".jpg",".jpeg",".png",".webp",".avif",".bmp") and x.is_file()]
            except OSError:
                continue
            for item in random.sample(images,min(8,len(images))):
                if not subprocess.run(["end4-wallpaper-filter","inspect",str(item)]).returncode:
                    return item.resolve()
        return Path(os.environ["END4_SAMPLE"])

    def main():
        photo = approved_image()
        avatar = next((f for f in [Path("/var/lib/AccountsService/icons") / os.environ.get("USER","unknown"),
                        Path.home()/".face",Path.home()/".face.icon"] if f.is_file() and os.access(f,os.R_OK)),
                      Path(os.environ["END4_BADGE"]))
        inline = sys.argv[1] == "inline"
        body = "<b>Notification test</b>\n"
        if inline:
            body += 'Profile image with an inline photo\n<img src="' + html.escape(photo.as_uri(),quote=True) + '" alt="Wallpaper"/>'
        else:
            body += "Wallpaper preview with action buttons"
        hero = avatar if inline else photo
        cmd = ["notify-send","-a","end-4","-t","9000","-i",str(avatar),
               "-h","string:image-path:"+str(hero),"-A","picture=Open picture",
               "-A","profile=Open profile image","-A","ignore=Dismiss",
               "Inline image test" if inline else "Wallpaper preview test",body]
        try:
            answer = subprocess.run(cmd, text=True, capture_output=True, timeout=15)
        except subprocess.TimeoutExpired:
            return
        choice = answer.stdout.strip()
        if answer.returncode == 0 and choice in ("picture","profile"):
            subprocess.run(["xdg-open",str(photo if choice=="picture" else avatar)],check=False)

    if __name__=="__main__":
        main()
  '';
  diagnostic = pkgs.writeShellScriptBin "end4-test-notification" ''
    export PATH=${lib.makeBinPath [ pkgs.libnotify pkgs.xdg-user-dirs pkgs.xdg-utils wallpaperFilter ]}:$PATH
    export END4_SAMPLE=${safeWallpaper}
    export END4_BADGE="${dots}/dots/.local/share/icons/illogical-impulse.svg"
    exec ${pkgs.python3}/bin/python3 ${diagnosticSrc} "$@"
  '';
  transitionSrc = pkgs.writeText "end4-lock-workspaces.py" ''
    """Manage only temporary workspace transitions. Authentication stays with WlSessionLock."""
    import fcntl
    import hashlib
    import json
    import os
    from pathlib import Path
    import re
    import subprocess
    import sys
    import tempfile

    def lookup(key):
        return json.loads(subprocess.check_output(["hyprctl",key,"-j"],text=True,timeout=3))

    def valid_monitor(name):
        return isinstance(name,str) and re.fullmatch(r"[A-Za-z0-9_.:+-]{1,128}",name)

    def plan(monitors, workspaces):
        reserved = {w["id"] for w in workspaces}
        reserved.update(m["activeWorkspace"]["id"] for m in monitors)
        temporary = 2147483646
        result = []
        for m in monitors:
            current = m["activeWorkspace"]
            name = m["name"]
            if not valid_monitor(name) or not isinstance(current.get("id"),int):
                continue
            while temporary in reserved:
                temporary -= 1
            result.append(dict(monitor=name,previous=current["id"],name=current.get("name",""),
                               temporary=temporary,focused=bool(m.get("focused"))))
            reserved.add(temporary)
        return sorted(result,key=lambda row: row["focused"])

    def literal(value):
        # Hyprland Lua string literal. Only decimal byte escapes for arbitrary names.
        return '"' + "".join("\\%03d" % b for b in str(value).encode("utf-8")) + '"'

    def send(rows, restoring=False):
        commands=[]
        for row in rows:
            if not valid_monitor(row.get("monitor")):
                continue
            target = row["previous"] if restoring else row["temporary"]
            if type(target) is not int:
                continue
            if target <= 0:
                if not restoring or not row.get("name"):
                    continue
                target=literal("name:"+row["name"])
            else:
                target=str(target)
            commands.extend(["hl.dispatch(hl.dsp.focus({monitor="+literal(row["monitor"])+"}))",
                             "hl.dispatch(hl.dsp.focus({workspace="+target+"}))"])
        if not commands:
            return
        # One compositor request, with a vertical transition only for the lock path.
        snippet = ('local anim=pcall(hl.animation,{leaf="workspaces",enabled=true,speed=7,bezier="menu_decel",style="slidevert"});'
                   'local ok,why=pcall(function() ' + ";".join(commands) + ' end);'
                   'if anim then pcall(hl.animation,{leaf="workspaces",enabled=true,speed=7,bezier="menu_decel",style="slide"}) end;'
                   'if not ok then error(why) end')
        result=subprocess.check_output(["hyprctl","eval",snippet],text=True,timeout=5).strip()
        if result.lower()!="ok":
            raise RuntimeError(result)

    def main(action, state):
        if action == "restore":
            if not state.exists():
                return
            saved=json.loads(state.read_text())
            active={m["name"]:m["activeWorkspace"]["id"] for m in lookup("monitors")}
            # A monitor may have disconnected or been reassigned while locked.
            restore=[row for row in saved if active.get(row["monitor"])==row["temporary"]]
            send(restore,True)
            state.unlink(missing_ok=True)
        elif action=="park":
            monitors=lookup("monitors")
            if state.exists():
                saved=json.loads(state.read_text())
                active={m["name"]:m["activeWorkspace"]["id"] for m in monitors}
                if any(active.get(row["monitor"])==row["temporary"] for row in saved):
                    return
            rows=plan(monitors,lookup("workspaces"))
            if not rows:
                return
            with tempfile.NamedTemporaryFile(dir=state.parent,mode="w",delete=False) as out:
                json.dump(rows,out)
            os.replace(out.name,state)
            send(rows)

    if __name__=="__main__":
        session=hashlib.sha256(os.environ["HYPRLAND_INSTANCE_SIGNATURE"].encode()).hexdigest()[:20]
        state=Path(os.environ["XDG_RUNTIME_DIR"])/("end4-workspaces-"+session+".json")
        with state.with_suffix(".lock").open("a") as lock:
            fcntl.flock(lock,fcntl.LOCK_EX)
            main(sys.argv[1],state)
  '';
  transitionTool = pkgs.writeShellScriptBin "end4-lock-workspaces" ''
    exec ${pkgs.python3}/bin/python3 ${transitionSrc} "$@"
  '';
  resolvePalette = pkgs.writeShellScriptBin "end4-palette-type" ''
    export END4_PY=${python}/bin/python3
    export END4_SELECTOR=${upstream}/quickshell/ii/scripts/colors/scheme_for_image.py
    set -eu
    case "''${1:-auto}" in
      scheme-content|scheme-expressive|scheme-fidelity|scheme-fruit-salad|scheme-monochrome|scheme-neutral|scheme-rainbow|scheme-tonal-spot|scheme-vibrant)
        printf '%s\n' "$1"; exit 0 ;;
    esac
    kind=""
    if [[ -n "''${2:-}" && -r "$2" ]]; then
      kind=$("$END4_PY" "$END4_SELECTOR" "$2" 2>/dev/null) || kind=""
    fi
    case "$kind" in
      scheme-content|scheme-expressive|scheme-fidelity|scheme-fruit-salad|scheme-monochrome|scheme-neutral|scheme-rainbow|scheme-tonal-spot|scheme-vibrant)
        printf '%s\n' "$kind" ;;
      *) printf '%s\n' scheme-tonal-spot ;;
    esac
  '';
  parityPatch = pkgs.writeText "end4-session-features.patch" ''
    --- a/hypr/keybinds.lua
    +++ b/hypr/keybinds.lua
    @@ -51,5 +51,5 @@
         { locked = true, repeating = true })
     
    -hl.bind("CTRL + SUPER + T", hl.dsp.global("quickshell:wallpaperSelectorToggle"),
    +hl.bind("CTRL + SUPER + T", hl.dsp.exec_cmd("end4-wallpaper-picker"),
         { description = "Shell: Change wallpaper" })
     hl.bind("CTRL + SUPER + ALT + T", hl.dsp.global("quickshell:wallpaperSelectorRandom"),
    @@ -57,5 +57,4 @@
     hl.bind("CTRL + SUPER + SHIFT + D", hl.dsp.global("quickshell:toggleLightDark"),
         { description = "Shell: Toggle light/dark mode" })
    -hl.bind("CTRL + SUPER + T", hl.dsp.exec_cmd(qsIsAlive .. " || systemctl --user start end4-shell.service"))
     
     hl.bind("CTRL + SUPER + R", hl.dsp.exec_cmd("systemctl --user restart end4-shell.service"), { description="Session: Restart shell" })
    @@ -308,8 +307,8 @@
     --# Testing
     hl.bind("SUPER + ALT + F11",
    -    hl.dsp.exec_cmd("notify-send -a 'Hyprland' -i dialog-information 'Test notification' 'Notification delivery is working.'")
    +    hl.dsp.exec_cmd("end4-test-notification inline")
     ) -- # [hidden]
     hl.bind("SUPER + ALT + F12",
    -    hl.dsp.exec_cmd("notify-send -a 'Hyprland' -i dialog-information 'Test notification' 'Notification delivery is working.'")
    +    hl.dsp.exec_cmd("end4-test-notification preview")
     )                                                                                                        -- # [hidden]
     hl.bind("SUPER + ALT + Equal",
    --- a/ii/modules/common/panels/lock/LockScreen.qml
    +++ b/ii/modules/common/panels/lock/LockScreen.qml
    @@ -12,4 +12,5 @@
     Scope {
         id: root
    +    readonly property bool end4SessionSecure: end4LockHandle.secure
     
         required property Component lockSurface
    @@ -78,5 +79,5 @@
     
         WlSessionLock {
    -        id: lock
    +        id: end4LockHandle
             locked: GlobalStates.screenLocked
             surface: root.sessionLockSurface
    @@ -98,5 +99,5 @@
             }
             function status(): string {
    -            return lock.secure ? "secure" : GlobalStates.screenLocked ? "pending" : "idle";
    +            return end4LockHandle.secure ? "secure" : GlobalStates.screenLocked ? "pending" : "idle";
             }
             function focus(): void {
    --- a/ii/modules/ii/lock/Lock.qml
    +++ b/ii/modules/ii/lock/Lock.qml
    @@ -10,4 +10,46 @@
     LockScreen {
         id: root
    +    // Move workspaces only after the compositor has secured the session.
    +    property string pendingTransition: ""
    +    function dispatchTransition() {
    +        if (workspaceTransition.running || pendingTransition === "") return
    +        const action = pendingTransition
    +        pendingTransition = ""
    +        workspaceTransition.command = ["end4-lock-workspaces", action]
    +        workspaceTransition.running = true
    +    }
    +    Process {
    +        id: workspaceTransition
    +        onExited: (code, status) => Qt.callLater(root.dispatchTransition)
    +    }
    +    Timer {
    +        id: restoreWorkspaces
    +        interval: 150
    +        repeat: false
    +        onTriggered: {
    +            if (GlobalStates.screenLocked) return
    +            root.pendingTransition = "restore"
    +            root.dispatchTransition()
    +        }
    +    }
    +    onEnd4SessionSecureChanged: {
    +        if (root.end4SessionSecure) {
    +            restoreWorkspaces.stop()
    +            root.pendingTransition = "park"
    +            root.dispatchTransition()
    +        } else {
    +            restoreWorkspaces.restart()
    +        }
    +    }
    +    Connections {
    +        target: GlobalStates
    +        function onScreenLockedChanged() {
    +            if (!GlobalStates.screenLocked) restoreWorkspaces.restart()
    +            else restoreWorkspaces.stop()
    +        }
    +    }
    +    Component.onCompleted: {
    +        if (!GlobalStates.screenLocked) restoreWorkspaces.restart()
    +    }
         // One reader for the whole lock, including when a second monitor is attached.
         Loader {
    --- a/ii/modules/ii/bar/BarContent.qml
    +++ b/ii/modules/ii/bar/BarContent.qml
    @@ -320,5 +320,5 @@
                 RippleButton {
                     id: updateSourcesButton
    -                visible: Updates.updateAdvised
    +                visible: Updates.updateAdvised || Updates.updateStronglyAdvised
                     Layout.alignment: Qt.AlignVCenter
                     implicitWidth: updateText.implicitWidth + 16
    @@ -331,8 +331,8 @@
                         text: "↑ " + Updates.count
                         font.pixelSize: Appearance.font.pixelSize.small
    -                    color: Appearance.colors.colPrimary
    +                    color: Updates.updateStronglyAdvised ? Appearance.colors.colError : Appearance.colors.colPrimary
                     }
                     StyledToolTip {
    -                    text: Translation.tr("%1 package updates").arg(Updates.count)
    +                    text: Updates.fullComparison ? Translation.tr("%1 changed system outputs").arg(Updates.count) : Translation.tr("%1 estimated package updates").arg(Updates.count)
                     }
                 }
    --- a/ii/modules/waffle/bar/UpdatesButton.qml
    +++ b/ii/modules/waffle/bar/UpdatesButton.qml
    @@ -15,5 +15,5 @@
         iconSize: 20 // Needed because the icon appears to have some padding
         iconMonochrome: true
    -    tooltipText: Translation.tr("%1 package updates").arg(Updates.count)
    +    tooltipText: Updates.fullComparison ? Translation.tr("%1 changed system outputs").arg(Updates.count) : Translation.tr("%1 estimated package updates").arg(Updates.count)
     
         onClicked: {
    --- a/ii/modules/settings/ServicesConfig.qml
    +++ b/ii/modules/settings/ServicesConfig.qml
    @@ -1,2 +1,3 @@
    +import Quickshell
     import QtQuick
     import QtQuick.Layouts
    @@ -227,4 +228,41 @@
                 }
             }
    +        ConfigSpinBox {
    +            icon: "notifications"
    +            text: Translation.tr("Show updates above")
    +            value: Config.options.updates.adviseUpdateThreshold
    +            from: 0
    +            to: 100000
    +            stepSize: 1
    +            onValueChanged: {
    +                Config.options.updates.adviseUpdateThreshold = value
    +                if (Config.options.updates.stronglyAdviseUpdateThreshold < value)
    +                    Config.options.updates.stronglyAdviseUpdateThreshold = value
    +            }
    +        }
    +        ConfigSpinBox {
    +            icon: "warning"
    +            text: Translation.tr("Strong warning above")
    +            value: Config.options.updates.stronglyAdviseUpdateThreshold
    +            from: Config.options.updates.adviseUpdateThreshold
    +            to: 100000
    +            stepSize: 1
    +            onValueChanged: Config.options.updates.stronglyAdviseUpdateThreshold = value
    +        }
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.Wrap
    +            text: Translation.tr("Automatic checks estimate updates from installed versions. A full comparison builds a temporary candidate and counts all changed outputs, including dependencies. It asks before building.")
    +        }
    +        RippleButtonWithIcon {
    +            mainText: Translation.tr("Review package updates")
    +            materialIcon: "package_2"
    +            onClicked: Quickshell.execDetached(["kitty", "--hold", "end4-updates", "--review"])
    +        }
    +        RippleButtonWithIcon {
    +            mainText: Translation.tr("Compare full system")
    +            materialIcon: "difference"
    +            onClicked: Quickshell.execDetached(["kitty", "--hold", "end4-updates", "--build-preview"])
    +        }
         }
     
    --- a/ii/scripts/colors/switchwall.sh
    +++ b/ii/scripts/colors/switchwall.sh
    @@ -270,11 +270,4 @@
         }
     
    -    detect_scheme_type_from_image() {
    -        local img="$1"
    -        source "$(eval echo $ILLOGICAL_IMPULSE_VIRTUAL_ENV)/bin/activate"
    -        "$SCRIPT_DIR"/scheme_for_image.py "$img" 2>/dev/null | tr -d '\n'
    -        deactivate
    -    }
    -
         while [[ $# -gt 0 ]]; do
             case "$1" in
    @@ -330,5 +323,5 @@
     
         # Validate type_flag (allow 'auto' as well)
    -    allowed_types=(scheme-content scheme-expressive scheme-fidelity scheme-fruit-salad scheme-monochrome scheme-neutral scheme-rainbow scheme-tonal-spot auto)
    +    allowed_types=(scheme-content scheme-expressive scheme-fidelity scheme-fruit-salad scheme-monochrome scheme-neutral scheme-rainbow scheme-tonal-spot scheme-vibrant auto)
         valid_type=0
         for t in "''${allowed_types[@]}"; do
    @@ -361,28 +354,4 @@
             color_flag=""
             color=""
    -    fi
    -
    -    # If type_flag is 'auto', detect scheme type from image (after imgpath is set)
    -    if [[ "$type_flag" == "auto" ]]; then
    -        if [[ -n "$imgpath" && -f "$imgpath" ]]; then
    -            detected_type="$(detect_scheme_type_from_image "$imgpath")"
    -            # Only use detected_type if it's valid
    -            valid_detected=0
    -            for t in "''${allowed_types[@]}"; do
    -                if [[ "$detected_type" == "$t" && "$detected_type" != "auto" ]]; then
    -                    valid_detected=1
    -                    break
    -                fi
    -            done
    -            if [[ $valid_detected -eq 1 ]]; then
    -                type_flag="$detected_type"
    -            else
    -                echo "[switchwall] Warning: Could not auto-detect a valid scheme, defaulting to 'scheme-tonal-spot'" >&2
    -                type_flag="scheme-tonal-spot"
    -            fi
    -        else
    -            echo "[switchwall] Warning: No image to auto-detect scheme from, defaulting to 'scheme-tonal-spot'" >&2
    -            type_flag="scheme-tonal-spot"
    -        fi
         fi
     
    @@ -411,4 +380,5 @@
         fi
     
    +    type_flag=$(end4-palette-type "$type_flag" "$imgpath") || return 1
         switch "$imgpath" "$mode_flag" "$type_flag" "$color_flag" "$color"
     }
  '';

  # Invoked by the backups even if systemd still considers the shell active.
  shellProbe = pkgs.writeShellScriptBin "end4-shell-responding" ''
    reply=$(${pkgs.coreutils}/bin/timeout 1.5s ${qs}/bin/qs -c ii ipc call lock status 2>/dev/null) || exit 1
    case "$reply" in
      *idle|*secure|*pending) exit 0 ;;
      *) exit 1 ;;
    esac
  '';
  scratch = pkgs.writeShellScriptBin "end4-scratch" ''
    export PATH=${lib.makeBinPath [ pkgs.kitty pkgs.coreutils pkgs.util-linux pkgs.jq pkgs.libnotify ]}:$PATH
    set -eu
    exec 9>"''${XDG_RUNTIME_DIR:?}/end4-kitty-scratch.lock"
    flock -n 9 || exit 0
    hidden() {
      ! hyprctl -j monitors | jq -e 'any(.[]; .specialWorkspace.name == "special:magic")' >/dev/null
    }
    occupied() {
      hyprctl -j clients | jq -e 'any(.[]; .workspace.name == "special:magic" and (.class == "end4-scratch" or .initialClass == "end4-scratch"))' >/dev/null
    }
    toggle() {
      hyprctl dispatch 'hl.dsp.workspace.toggle_special("magic")' >/dev/null
    }
    if occupied; then
      toggle
      exit 0
    fi
    # The workspace rule places the first window before the special workspace opens.
    kitty --class end4-scratch --title "Scratch terminal" 9>&- &
    for step in {1..65}; do
      if occupied; then
        if hidden; then toggle; fi
        exit 0
      fi
      sleep 0.06
    done
    notify-send "Scratch terminal" "Kitty did not appear in the scratchpad." || true
  '';
  frozenSnip = pkgs.writeShellScriptBin "end4-frozen-snip" ''
    set -eu
    exec 9>"''${XDG_RUNTIME_DIR:?}/end4-frozen-snip.lock"
    ${pkgs.util-linux}/bin/flock -n 9 || exit 0
    if ${pkgs.procps}/bin/pgrep -u "$UID" -x slurp >/dev/null; then exit 0; fi
    exec ${pkgs.hyprshot}/bin/hyprshot --freeze --clipboard-only --mode region --silent
  '';
  ocrSource = pkgs.writeText "end4-ocr.py" ''
    """Use the installed Tesseract packs. Both snipping paths share this selection."""
    import json,os,re,subprocess,sys
    from pathlib import Path
    cfg=Path(os.environ["END4_CONFIG_JSON"])
    try:
        selected=json.loads(cfg.read_text()).get("screenSnip",{}).get("ocrLanguages","all")
    except (OSError,ValueError,AttributeError):
        selected="all"
    rows=subprocess.check_output(["tesseract","--list-langs"],text=True).splitlines()
    known=sorted({s.strip() for s in rows if re.fullmatch(r"[A-Za-z0-9_/-]+",s.strip()) and s.strip() not in {"osd","equ"}})
    order=[v for v in ("eng","ara") if v in known]
    order.extend(v for v in known if v not in order)
    if isinstance(selected,str) and selected.strip().lower() not in ("","all","auto","*"):
        requested=list(dict.fromkeys(re.split(r"[,+\s]+",selected.strip())))
        accepted=[x for x in requested if x in known]
        if accepted:
            order=accepted
    if not order:
        sys.exit("No Tesseract recognition languages are installed.")
    os.environ.setdefault("OMP_THREAD_LIMIT","2")
    os.execvp("tesseract",["tesseract",sys.argv[1] if len(sys.argv)>1 else "stdin","stdout","-l","+".join(order)])
  '';
  recognizeText = pkgs.writeShellScriptBin "end4-ocr" ''
    export PATH=${ocr}/bin:$PATH
    export END4_CONFIG_JSON=${lib.escapeShellArg settingsFile}
    exec ${pkgs.python3}/bin/python3 ${ocrSource} "$@"
  '';
  fallbackPalette = pkgs.writeText "end4-kitty-fallback.py" ''
    """Fallback when the installed Material color API cannot supply a complete palette."""
    import argparse,colorsys
    from PIL import Image,ImageColor,ImageOps
    parser=argparse.ArgumentParser()
    parser.add_argument("--mode",default="dark")
    parser.add_argument("--path")
    parser.add_argument("--color")
    args,_=parser.parse_known_args()
    if args.color:
        seed=ImageColor.getrgb("#"+args.color.lstrip("#"))[:3]
    else:
        with Image.open(args.path) as raw:
            image=ImageOps.exif_transpose(raw).convert("RGB")
            image.thumbnail((100,100))
            groups=image.quantize(12).convert("RGB").getcolors(256)
            seed=max(groups,key=lambda item:item[0]**0.6*(0.13+(max(item[1])-min(item[1]))/255))[1]
    h,light,sat=colorsys.rgb_to_hls(*(x/255 for x in seed))
    dark=args.mode=="dark"
    def color(offset,l,s):
        rgb=colorsys.hls_to_rgb((h+offset/360)%1,l,s)
        return "#%02x%02x%02x"%tuple(round(x*255) for x in rgb)
    chroma=min(.82,max(.16,sat))
    bg=color(0,.115 if dark else .955,.12+chroma*.14)
    fg=color(0,.91 if dark else .14,.24)
    values={"term0":bg,"term7":fg,"term8":color(0,.57 if dark else .44,.18),"term15":color(0,.98 if dark else .05,.22)}
    for i,angle in enumerate([0,125,48,215,300,178],1):
        offset=angle+((h*360-angle+180)%360-180)*.19-h*360
        values["term"+str(i)]=color(offset,.72 if dark else .32,.64)
        values["term"+str(i+8)]=color(offset,.80 if dark else .24,.76)
    for role,angle in [("primary",0),("secondary",32),("tertiary",78),("error",5-h*360)]:
        title=role.capitalize()
        c=chroma if role!="error" else .78
        values[role]=color(angle,.80 if dark else .32,c)
        values["on"+title]=bg
        values[role+"Container"]=color(angle,.26 if dark else .84,c*.62)
        values["on"+title+"Container"]=fg
    values["outlineVariant"]=color(0,.49,.20)
    for name,value in values.items():
        print(f"''${name}: {value};")
  '';
  # Login requests a connection once. Only the tile can disconnect it.
  warpControl = pkgs.writeShellApplication {
    name = "end4-warp";
    runtimeInputs = with pkgs; [ coreutils kitty libnotify util-linux ];
    text = ''
      export LC_ALL=C
      shopt -s nocasematch
      cli=/run/current-system/sw/bin/warp-cli
      notice() {
        printf '%s\n' "$1" >&2
        timeout 5s notify-send -a "Quick Settings" "Cloudflare WARP" "$1" || true
      }
      needs_setup() {
        case "$1" in
          *"terms of service"*|*"accept-tos"*) echo terms ;;
          *"missing registration"*|*"registration missing"*|*"registration is missing"*|*"registration new"*|*"not registered"*) echo setup ;;
          *) return 1 ;;
        esac
      }
      # WARP also reports Connected for DNS-only and local proxy profiles.
      # Only device traffic modes should light the VPN tile and status icon.
      connected_mode() {
        local details line
        local pattern='^[[:space:]]*(\([^)]*\)[[:space:]]*)?(Service[[:space:]]+)?Mode:[[:space:]]*([^[:space:]]+)'
        if ! details=$(timeout 5s "$cli" --no-ansi settings </dev/null 2>/dev/null); then
          echo unverified
          return
        fi
        while IFS= read -r line; do
          if [[ "$line" =~ $pattern ]]; then
            case "''${BASH_REMATCH[3]}" in
              WarpWithDnsOverHttps|WarpWithDnsOverTls|Warp|TunnelOnly|warp+doh|warp+dot|tunnel_only) echo connected ;;
              DnsOverHttps|DnsOverTls|doh|dot|WarpProxy|proxy|PostureOnly) echo other ;;
              *) echo unverified ;;
            esac
            return
          fi
        done <<< "$details"
        echo unverified
      }
      status() {
        local reply line rc=0
        reply=$(timeout 5s "$cli" --no-ansi status </dev/null 2>&1) || rc=$?
        if needs_setup "$reply"; then return; fi
        if (( rc != 0 )) || [[ "$reply" == *"connect to"*"daemon"* ]]; then echo unavailable; return; fi
        while IFS= read -r line; do
          if [[ "$line" =~ ^[[:space:]]*(Status[[:space:]]+update:[[:space:]]*)?([[:alpha:]]+)([[:space:]]|$) ]]; then
            case "''${BASH_REMATCH[2]}" in
              connected) connected_mode; return ;;
              disconnected|paused|disabled) echo disconnected; return ;;
              connecting|reconnecting|disconnecting|registering) echo pending; return ;;
              unable|failed) echo failed; return ;;
            esac
          fi
        done <<< "$reply"
        echo unavailable
      }
      setup_window() {
        exec kitty --title "Cloudflare WARP" "$0" setup 9>&-
      }
      problem() {
        notice "$1"
        if [[ -t 0 && "$operation" == setup ]]; then
          read -r -p "Press Enter to close." || true
        fi
        exit 1
      }

      operation="''${1:-status}"
      case "$operation" in
        status) status; exit 0 ;;
        login|toggle|setup) ;;
        *) exit 2 ;;
      esac
      manualOff="$XDG_RUNTIME_DIR/end4-warp.manual-off"
      exec 9>"$XDG_RUNTIME_DIR/end4-warp.lock"
      flock -n 9 || exit 0
      current=$(status)
      if [[ "$operation" == login ]]; then
        # The system daemon can still be starting when UWSM starts the session.
        for delay in 1 2 3 5 8; do
          [[ "$current" == unavailable || "$current" == pending ]] || break
          sleep "$delay"
          current=$(status)
        done
      fi
      if [[ "$operation" == setup && "$current" == terms ]]; then
        # Let the official client display its terms and read the user's answer.
        "$cli" status || true
        current=$(status)
        [[ "$current" != terms ]] || exit 0
      fi
      if [[ "$operation" == setup && ( "$current" == disconnected || "$current" == failed ) ]]; then
        if ! details=$(timeout 8s "$cli" --no-ansi registration show </dev/null 2>&1) && needs_setup "$details" >/dev/null; then
          current=setup
        fi
      fi
      case "$current" in
        connected)
          [[ "$operation" == toggle ]] || exit 0
          if ! timeout 15s "$cli" --no-ansi disconnect </dev/null; then
            problem "Could not disconnect. Check warp-cli status in Kitty."
          fi
          touch -- "$manualOff"
          exit 0 ;;
        pending)
          if [[ "$operation" == toggle ]]; then notice "WARP is changing state. Please wait."; fi
          exit 0 ;;
        terms|setup)
          if [[ "$operation" != setup ]]; then setup_window; fi
          read -r -p "Register this device with Cloudflare WARP and connect? [y/N] " answer
          [[ "$answer" == y || "$answer" == yes ]] || exit 0
          # Do not replace an existing account, even if status is out of date.
          if ! details=$(timeout 8s "$cli" --no-ansi registration show </dev/null 2>&1); then
            needs_setup "$details" >/dev/null || problem "Could not verify the current registration. Try again later."
            "$cli" registration new || problem "Registration failed. Check your connection and try the WARP tile again."
          fi ;;
        disconnected|failed|other|unverified) ;;
        *) problem "Cannot reach WARP. Check systemctl status cloudflare-warp.service." ;;
      esac

      # Always select the WARP VPN with encrypted DNS before requesting a
      # connection. A saved DNS-only profile must not be treated as a VPN.
      if ! response=$(timeout 15s "$cli" --no-ansi mode warp+doh </dev/null 2>&1); then
        if [[ "$operation" != setup ]] && needs_setup "$response" >/dev/null; then
          setup_window
        fi
        problem "Could not enable WARP VPN mode. Check warp-cli settings in Kitty."
      fi
      rm -f -- "$manualOff"
      if ! response=$(timeout 15s "$cli" --no-ansi connect </dev/null 2>&1); then
        if [[ "$operation" != setup ]] && needs_setup "$response" >/dev/null; then
          setup_window
        fi
        problem "WARP could not start a connection. Check warp-cli status in Kitty."
      fi
      # A successful connect command only acknowledges the request. The panel
      # independently reads the actual tunnel state. Never retry a manual off.
      flock -u 9
      for delay in 1 2 3 5; do
        sleep "$delay"
        [[ ! -e "$manualOff" ]] || exit 0
        current=$(status)
        [[ "$current" != connected ]] || exit 0
      done
      if [[ "$current" != pending && ! -e "$manualOff" ]]; then
        if [[ "$current" == other || "$current" == unverified ]]; then
          problem "WARP traffic mode is unconfirmed. Check warp-cli settings in Kitty."
        fi
        problem "WARP has not connected. Check warp-cli status in Kitty."
      fi
    '';
  };


  # A single read-only probe feeds every monitor and both Quick Settings styles.
  warpStatus = pkgs.writeText "WarpStatus.qml" ''
    pragma Singleton
    import QtQuick
    import Quickshell
    import Quickshell.Io
    import qs

    Singleton {
        id: root
        property string connection: "unknown"
        readonly property bool connected: connection === "connected"
        readonly property bool watching: !GlobalStates.screenLocked
        readonly property bool panelOpen: GlobalStates.sidebarRightOpen || GlobalStates.sidebarLeftOpen

        function refresh() {
            if (watching && !probe.running) probe.running = true
        }
        function toggle() {
            if (!watching || cooldown.running) return
            Quickshell.execDetached(["end4-warp", "toggle"])
            cooldown.restart()
            followUp.restart()
        }
        onWatchingChanged: {
            if (watching) Qt.callLater(root.refresh)
            else connection = "unknown"
        }
        onPanelOpenChanged: if (panelOpen) Qt.callLater(root.refresh)
        Component.onCompleted: Qt.callLater(root.refresh)
        Timer {
            id: cooldown
            interval: 800
            onTriggered: root.refresh()
        }
        Timer { id: followUp; interval: 6000 }
        Timer {
            running: root.watching
            repeat: true
            interval: (root.connection === "pending" || followUp.running) ? 1200 : (root.panelOpen ? 3000 : 8000)
            onTriggered: root.refresh()
        }
        Process {
            id: probe
            command: ["end4-warp", "status"]
            stdout: SplitParser {
                onRead: data => {
                    if (root.watching) root.connection = data.trim()
                }
            }
            onExited: (code, status) => {
                if (code !== 0 && root.watching) root.connection = "unavailable"
            }
        }
    }
  '';

  warpIndicator = pkgs.writeText "WarpIndicator.qml" ''
    import QtQuick
    import qs.services
    import qs.modules.common
    import qs.modules.common.widgets

    MaterialSymbol {
        id: root
        visible: WarpStatus.connected
        text: "cloud_lock"
        fill: 1
        iconSize: Appearance.font.pixelSize.larger
        readonly property bool hovered: pointer.hovered
        Accessible.name: Translation.tr("Cloudflare WARP VPN connected")
        HoverHandler { id: pointer }
        StyledToolTip {
            extraVisibleCondition: root.visible && root.hovered
            text: Translation.tr("Cloudflare WARP (1.1.1.1)") + "\n" + Translation.tr("VPN connected")
        }
    }
  '';

  warpModel = pkgs.writeText "CloudflareWarpToggle.qml" ''
    import QtQuick
    import qs.services
    import qs.modules.common

    QuickToggleModel {
        name: Translation.tr("Cloudflare WARP")
        icon: "cloud_lock"
        tooltipText: Translation.tr("Cloudflare WARP (1.1.1.1)")
        toggled: WarpStatus.connected
        mainAction: () => WarpStatus.toggle()
        statusText: {
            switch (WarpStatus.connection) {
            case "connected": return Translation.tr("VPN connected")
            case "disconnected": return Translation.tr("Disconnected")
            case "other": return Translation.tr("VPN off")
            case "unverified": return Translation.tr("VPN mode unknown")
            case "pending": return Translation.tr("Updating…")
            case "setup": case "terms": return Translation.tr("Set up WARP")
            case "failed": return Translation.tr("Retry connection")
            case "unavailable": return Translation.tr("Unavailable")
            default: return Translation.tr("Checking…")
            }
        }
    }
  '';

  desktopModePatch = pkgs.writeText "end4-wallpaper-mode.patch" ''
    --- a/ii/modules/common/Config.qml
    +++ b/ii/modules/common/Config.qml
    @@ -228,4 +228,5 @@
                     property real lyricsX: 0.045
                     property real lyricsY: 0.85
    +                property bool aiThemeMode: true
                     property bool perWallpaper: true
                     property string transitionStyle: "circle"
    --- a/ii/modules/settings/BackgroundConfig.qml
    +++ b/ii/modules/settings/BackgroundConfig.qml
    @@ -619,4 +619,88 @@
     
         ContentSection {
    +        id: autoModeSection
    +        title: Translation.tr("Wallpaper theme")
    +        icon: "contrast"
    +        property string feedback: ""
    +        property string action: "refresh"
    +        function applyMode(request) {
    +            if (themeJob.running) return
    +            action = request
    +            feedback = ""
    +            applyModeDelay.restart()
    +        }
    +        Timer {
    +            id: applyModeDelay
    +            interval: Math.max(200,Config.readWriteDelay * 3)
    +            onTriggered: {
    +                if (autoModeSection.action === "colors") {
    +                    themeJob.command = [Directories.wallpaperSwitchScriptPath, "--noswitch", "--type", "auto", "--color", "clear"]
    +                } else {
    +                    if (!Config.options.background.aiThemeMode) return
    +                    themeJob.command = [Directories.wallpaperSwitchScriptPath, "--noswitch", "--mode", autoModeSection.action]
    +                }
    +                themeJob.running = true
    +            }
    +        }
    +        Process {
    +            id: themeJob
    +            onExited: (code, status) => {
    +                autoModeSection.feedback = code === 0 ? Translation.tr("Theme updated.") : Translation.tr("Could not update the theme. Try selecting the wallpaper again.")
    +                clearModeFeedback.restart()
    +            }
    +        }
    +        Timer {
    +            id: clearModeFeedback
    +            interval: 3000
    +            onTriggered: autoModeSection.feedback = ""
    +        }
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.WordWrap
    +            text: Translation.tr("Automatic colors come from the photo or video frame. Restore them here to clear a custom accent or scheme.")
    +        }
    +        RippleButtonWithIcon {
    +            materialIcon: "palette"
    +            mainText: Translation.tr("Use wallpaper colors")
    +            enabled: !applyModeDelay.running && !themeJob.running
    +            onClicked: {
    +                Config.options.appearance.palette.type = "auto"
    +                Config.options.appearance.palette.accentColor = ""
    +                autoModeSection.applyMode("colors")
    +            }
    +        }
    +        ConfigSwitch {
    +            id: localModeToggle
    +            buttonIcon: "auto_awesome"
    +            text: Translation.tr("Choose light or dark with local AI")
    +            checked: Config.options.background.aiThemeMode
    +            onCheckedChanged: {
    +                if (checked === Config.options.background.aiThemeMode) return
    +                Config.options.background.aiThemeMode = checked
    +                if (checked && Config.ready) autoModeSection.applyMode("refresh")
    +            }
    +        }
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.WordWrap
    +            text: Config.options.background.aiThemeMode
    +                ? Translation.tr("Uses the background around the main subject. Videos use a still frame. Manual choices take priority when wallpaper profiles are on.")
    +                : Translation.tr("Keep your current light or dark mode, or restore it from a saved wallpaper profile.")
    +        }
    +        RippleButtonWithIcon {
    +            materialIcon: "auto_awesome"
    +            mainText: Translation.tr("Use AI for this wallpaper")
    +            enabled: Config.options.background.aiThemeMode && !applyModeDelay.running && !themeJob.running
    +            onClicked: autoModeSection.applyMode("auto")
    +        }
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.WordWrap
    +            visible: themeJob.running || autoModeSection.feedback.length > 0
    +            text: themeJob.running ? Translation.tr("Checking wallpaper…") : autoModeSection.feedback
    +        }
    +    }
    +
    +    ContentSection {
             id: wallpaperProfiles
             title: Translation.tr("Wallpaper transitions and profiles")
    --- a/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    +++ b/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    @@ -516,4 +516,6 @@
             function onWallpaperSelectorOpenChanged() {
                 if (GlobalStates.wallpaperSelectorOpen) {
    +                root.overrideMode = false
    +                root.useDarkMode = Qt.binding(() => Appearance.m3colors.darkmode)
                     Wallpapers.scheduleScan();
                     root.forceActiveFocus();
    --- a/ii/modules/ii/sidebarRight/pomodoro/PomodoroTimer.qml
    +++ b/ii/modules/ii/sidebarRight/pomodoro/PomodoroTimer.qml
    @@ -10,4 +10,29 @@
     Item {
         id: root
    +
    +    // Keep the palette hue even on pale wallpapers. Only adjust its
    +    // lightness when the original accent would fade into the sidebar.
    +    function luminance(c) {
    +        const lin = v => v <= .04045 ? v/12.92 : Math.pow((v+.055)/1.055,2.4)
    +        return .2126*lin(c.r) + .7152*lin(c.g) + .0722*lin(c.b)
    +    }
    +    function timerAccent(primary, surface, dark, mono) {
    +        if (mono) return dark ? "#e4e4e4" : "#383838"
    +        const hue = primary.hslHue
    +        const sat = hue < 0 ? 0 : Math.max(.42,primary.hslSaturation)
    +        const base = luminance(surface) + .05
    +        let tone = primary.hslLightness
    +        for (let i=0;i<26;i++) {
    +            const ink = Qt.hsla(Math.max(0,hue),sat,tone,1)
    +            const ratio = (luminance(ink)+.05)/base
    +            if (Math.max(ratio,1/ratio) >= 4.5) return ink
    +            tone = Math.max(0,Math.min(1,tone+(dark ? .04 : -.04)))
    +        }
    +        return primary
    +    }
    +    readonly property color timerInk: timerAccent(Appearance.colors.colPrimary,
    +        Appearance.colors.colLayer1Base, Appearance.m3colors.darkmode, Appearance.monochromeShell)
    +    readonly property color trackHue: Appearance.monochromeShell ? timerInk : Appearance.colors.colTertiary
    +    readonly property color timerTrack: Qt.rgba(trackHue.r,trackHue.g,trackHue.b,.26)
     
         implicitHeight: contentColumn.implicitHeight
    @@ -23,4 +48,6 @@
                 Layout.alignment: Qt.AlignHCenter
                 lineWidth: 8
    +            colPrimary: root.timerInk
    +            colSecondary: root.timerTrack
                 value: {
                     return TimerService.pomodoroSecondsLeft / TimerService.pomodoroLapDuration;
    @@ -41,5 +68,5 @@
                         }
                         font.pixelSize: 40
    -                    color: Appearance.m3colors.m3onSurface
    +                    color: root.timerInk
                     }
                     StyledText {
    @@ -47,5 +74,5 @@
                         text: TimerService.pomodoroLongBreak ? Translation.tr("Long break") : TimerService.pomodoroBreak ? Translation.tr("Break") : Translation.tr("Focus")
                         font.pixelSize: Appearance.font.pixelSize.normal
    -                    color: Appearance.colors.colSubtext
    +                    color: root.timerInk
                     }
                 }
    @@ -53,5 +80,5 @@
                 Rectangle {
                     radius: Appearance.rounding.full
    -                color: Appearance.colors.colLayer2
    +                color: root.timerInk
                     
                     anchors {
    @@ -65,5 +92,5 @@
                         id: cycleText
                         anchors.centerIn: parent
    -                    color: Appearance.colors.colOnLayer2
    +                    color: Appearance.colors.colLayer1Base
                         text: TimerService.pomodoroCycle + 1
                     }
  '';

  shellTonePatch = pkgs.writeText "end4-monochrome-widgets.patch" ''
    --- a/ii/modules/common/Appearance.qml
    +++ b/ii/modules/common/Appearance.qml
    @@ -36,6 +36,9 @@
         }
         property real autoContentTransparency: 0.9
    -    property real backgroundTransparency: Config?.options.appearance.transparency.enable ? Config?.options.appearance.transparency.automatic ? autoBackgroundTransparency : Config?.options.appearance.transparency.backgroundTransparency : 0
    -    property real contentTransparency: Config?.options.appearance.transparency.automatic ? autoContentTransparency : Config?.options.appearance.transparency.contentTransparency
    +    // Preserve exact neutral endpoints even when tinting and glass are enabled.
    +    readonly property bool monochromeShell: (Qt.colorEqual(m3colors.m3background, "#000000") && Qt.colorEqual(m3colors.m3primary, "#ffffff"))
    +        || (Qt.colorEqual(m3colors.m3background, "#ffffff") && Qt.colorEqual(m3colors.m3primary, "#000000"))
    +    property real backgroundTransparency: monochromeShell ? 0 : Config?.options.appearance.transparency.enable ? Config?.options.appearance.transparency.automatic ? autoBackgroundTransparency : Config?.options.appearance.transparency.backgroundTransparency : 0
    +    property real contentTransparency: monochromeShell ? 0 : Config?.options.appearance.transparency.automatic ? autoContentTransparency : Config?.options.appearance.transparency.contentTransparency
 
         m3colors: QtObject {
    @@ -116,5 +119,5 @@
             property color colSubtext: m3colors.m3outline
             // Layer 0
    -        property color colLayer0Base: ColorUtils.mix(m3colors.m3background, m3colors.m3primary, Config.options.appearance.extraBackgroundTint ? 0.99 : 1)
    +        property color colLayer0Base: root.monochromeShell ? m3colors.m3background : ColorUtils.mix(m3colors.m3background, m3colors.m3primary, Config.options.appearance.extraBackgroundTint ? 0.99 : 1)
             property color colLayer0: ColorUtils.transparentize(colLayer0Base, root.backgroundTransparency)
             property color colOnLayer0: m3colors.m3onBackground
    --- a/ii/modules/ii/background/widgets/clock/CookieClock.qml
    +++ b/ii/modules/ii/background/widgets/clock/CookieClock.qml
    @@ -22,6 +22,6 @@
         property color colShadow: Appearance.colors.colShadow
         property color colBackground: Appearance.colors.colPrimaryContainer
    -    property color colOnBackground: ColorUtils.mix(Appearance.colors.colSecondary, Appearance.colors.colPrimaryContainer, 0.15)
    -    property color colBackgroundInfo: ColorUtils.mix(Appearance.colors.colPrimary, Appearance.colors.colPrimaryContainer, 0.55)
    +    property color colOnBackground: Appearance.monochromeShell ? (Appearance.m3colors.darkmode ? "#272727" : "#dedede") : ColorUtils.mix(Appearance.colors.colSecondary, Appearance.colors.colPrimaryContainer, 0.15)
    +    property color colBackgroundInfo: Appearance.monochromeShell ? (Appearance.m3colors.darkmode ? "#aaaaaa" : "#4c4c4c") : ColorUtils.mix(Appearance.colors.colPrimary, Appearance.colors.colPrimaryContainer, 0.55)
         property color colHourHand: Appearance.colors.colPrimary
         property color colMinuteHand: Appearance.colors.colTertiary
    @@ -127,5 +127,5 @@
                 implicitSize: 135 * (1.75 - 0.75 * hourMarksLoader.opacity)
                 color: root.colOnBackground
    -            colOnBackground: ColorUtils.mix(root.colBackgroundInfo, root.colOnBackground, 0.5)
    +            colOnBackground: Appearance.monochromeShell ? (Appearance.m3colors.darkmode ? "#828282" : "#666666") : ColorUtils.mix(root.colBackgroundInfo, root.colOnBackground, 0.5)
             }
         }
    --- a/ii/scripts/colors/switchwall.sh
    +++ b/ii/scripts/colors/switchwall.sh
    @@ -253,4 +253,6 @@
         done
 
    +    # Keep an explicit light/dark choice separate from the inherited app mode.
    +    local explicit_mode="$mode_flag"
         # If accentColor is set in config, use it
         config_color="$(get_accent_color_from_config)"
  '';

  warpBarPatch = pkgs.writeText "end4-warp-vpn-bars.patch" ''
    --- a/ii/modules/ii/bar/BarContent.qml
    +++ b/ii/modules/ii/bar/BarContent.qml
    @@ -302,4 +302,8 @@
                                 id: notificationUnreadCount
                             }
    +                    }
    +                    WarpIndicator {
    +                        Layout.rightMargin: indicatorsRowLayout.realSpacing
    +                        color: rightSidebarButton.colText
                         }
                         MaterialSymbol {
    --- a/ii/modules/ii/verticalBar/VerticalBarContent.qml
    +++ b/ii/modules/ii/verticalBar/VerticalBarContent.qml
    @@ -273,4 +273,8 @@
                             }
                         }
    +                    WarpIndicator {
    +                        Layout.bottomMargin: indicatorsColumnLayout.realSpacing
    +                        color: rightSidebarButton.colText
    +                    }
                         MaterialSymbol {
                             text: Network.materialSymbol
    --- a/ii/modules/waffle/bar/SystemButton.qml
    +++ b/ii/modules/waffle/bar/SystemButton.qml
    @@ -28,4 +28,9 @@
                 spacing: 4
 
    +            WarpIndicator {
    +                anchors.verticalCenter: parent.verticalCenter
    +                color: Looks.colors.fg
    +                iconSize: 19
    +            }
                 IconHoverArea {
                     id: internetHoverArea
  '';

  warpClassic = pkgs.writeText "CloudflareWarp.qml" ''
    import QtQuick
    import qs.modules.common.widgets
    import qs.modules.common.models.quickToggles

    QuickToggleButton {
        property CloudflareWarpToggle warp: CloudflareWarpToggle {}
        buttonIcon: warp.icon
        toggled: warp.toggled
        onClicked: warp.mainAction()
        StyledToolTip { text: warp.tooltipText }
    }
  '';

  sharedWidgetColors = pkgs.writeText "end4-shared-colors.patch" ''
    --- a/ii/modules/ii/sidebarRight/pomodoro/PomodoroTimer.qml
    +++ b/ii/modules/ii/sidebarRight/pomodoro/PomodoroTimer.qml
    @@ -11,26 +11,5 @@
         id: root
     
    -    // Keep the palette hue even on pale wallpapers. Only adjust its
    -    // lightness when the original accent would fade into the sidebar.
    -    function luminance(c) {
    -        const lin = v => v <= .04045 ? v/12.92 : Math.pow((v+.055)/1.055,2.4)
    -        return .2126*lin(c.r) + .7152*lin(c.g) + .0722*lin(c.b)
    -    }
    -    function timerAccent(primary, surface, dark, mono) {
    -        if (mono) return dark ? "#e4e4e4" : "#383838"
    -        const hue = primary.hslHue
    -        const sat = hue < 0 ? 0 : Math.max(.42,primary.hslSaturation)
    -        const base = luminance(surface) + .05
    -        let tone = primary.hslLightness
    -        for (let i=0;i<26;i++) {
    -            const ink = Qt.hsla(Math.max(0,hue),sat,tone,1)
    -            const ratio = (luminance(ink)+.05)/base
    -            if (Math.max(ratio,1/ratio) >= 4.5) return ink
    -            tone = Math.max(0,Math.min(1,tone+(dark ? .04 : -.04)))
    -        }
    -        return primary
    -    }
    -    readonly property color timerInk: timerAccent(Appearance.colors.colPrimary,
    -        Appearance.colors.colLayer1Base, Appearance.m3colors.darkmode, Appearance.monochromeShell)
    +    readonly property color timerInk: Appearance.colors.colPrimary
         readonly property color trackHue: Appearance.monochromeShell ? timerInk : Appearance.colors.colTertiary
         readonly property color timerTrack: Qt.rgba(trackHue.r,trackHue.g,trackHue.b,.26)
    --- a/ii/modules/ii/background/widgets/AbstractBackgroundWidget.qml
    +++ b/ii/modules/ii/background/widgets/AbstractBackgroundWidget.qml
    @@ -44,9 +44,27 @@
         property color dominantColor: Appearance.colors.colPrimary
         property bool dominantColorIsDark: dominantColor.hslLightness < 0.5
    -    property color colText: {
    -        const onNormalBackground = (GlobalStates.screenLocked && Config.options.lock.blur.enable)
    -        const adaptiveColor = ColorUtils.colorWithLightness(Appearance.colors.colPrimary, (dominantColorIsDark ? 0.8 : 0.12))
    -        return onNormalBackground ? Appearance.colors.colOnLayer0 : adaptiveColor;
    +    // Keep the actual wallpaper accent while it is readable over this part of the image.
    +    function clockInk(primary, backdrop) {
    +        function lum(c) {
    +            const lin = v => v <= .04045 ? v/12.92 : Math.pow((v+.055)/1.055,2.4)
    +            return .2126*lin(c.r)+.7152*lin(c.g)+.0722*lin(c.b)+.05
    +        }
    +        const base=lum(backdrop)
    +        const ratio=lum(primary)/base
    +        if (Math.max(ratio,1/ratio)>=4.5) return primary
    +        const up=base < Math.sqrt(.0525)
    +        let lo=0, hi=1
    +        const adjust=t=>Qt.hsla(Math.max(0,primary.hslHue),primary.hslSaturation,
    +            primary.hslLightness*(1-t)+(up?t:0),1)
    +        for (let i=0;i<11;i++) {
    +            const t=(lo+hi)/2
    +            const value=lum(adjust(t))/base
    +            if (Math.max(value,1/value)>=4.5) hi=t
    +            else lo=t
    +        }
    +        return adjust(hi)
         }
    +    property color colText: clockInk(Appearance.colors.colPrimary,
    +        GlobalStates.screenLocked && Config.options.lock.blur.enable ? Appearance.m3colors.m3background : dominantColor)
     
         property bool wallpaperIsVideo: Config.options.background.wallpaperPath.endsWith(".mp4") || Config.options.background.wallpaperPath.endsWith(".webm") || Config.options.background.wallpaperPath.endsWith(".mkv") || Config.options.background.wallpaperPath.endsWith(".avi") || Config.options.background.wallpaperPath.endsWith(".mov")
    --- a/ii/modules/ii/background/widgets/clock/CookieClock.qml
    +++ b/ii/modules/ii/background/widgets/clock/CookieClock.qml
    @@ -23,5 +23,5 @@
         property color colBackground: Appearance.colors.colPrimaryContainer
         property color colOnBackground: Appearance.monochromeShell ? (Appearance.m3colors.darkmode ? "#272727" : "#dedede") : ColorUtils.mix(Appearance.colors.colSecondary, Appearance.colors.colPrimaryContainer, 0.15)
    -    property color colBackgroundInfo: Appearance.monochromeShell ? (Appearance.m3colors.darkmode ? "#aaaaaa" : "#4c4c4c") : ColorUtils.mix(Appearance.colors.colPrimary, Appearance.colors.colPrimaryContainer, 0.55)
    +    property color colBackgroundInfo: Appearance.monochromeShell ? (Appearance.m3colors.darkmode ? "#aaaaaa" : "#4c4c4c") : Appearance.colors.colSecondary
         property color colHourHand: Appearance.colors.colPrimary
         property color colMinuteHand: Appearance.colors.colTertiary
    --- a/ii/modules/ii/lock/Lock.qml
    +++ b/ii/modules/ii/lock/Lock.qml
    @@ -99,5 +99,5 @@
                 }
             }
    -        Rectangle { anchors.fill: parent; color: "#151820" }
    +        Rectangle { anchors.fill: parent; color: Appearance.m3colors.m3background }
             Image {
                 anchors.fill: parent
    @@ -120,5 +120,5 @@
                 cache: false
             }
    -        Rectangle { anchors.fill: parent; color: "#62080c14" }
    +        Rectangle { anchors.fill: parent; color: Appearance.m3colors.m3background; opacity: .30 }
     
             Loader {
    @@ -156,5 +156,20 @@
                 sourceComponent: Config.options.background.widgets.clock.styleLocked === "cookie" ? analog : digital
                 Component { id: analog; Clock.CookieClock { width: implicitSize; height: implicitSize } }
    -            Component { id: digital; Clock.DigitalClock { colText: "#f5f4f9" } }
    +            Component { id: digital; Item {
    +                implicitWidth: digits.implicitWidth
    +                implicitHeight: digits.implicitHeight
    +                Rectangle {
    +                    anchors.fill: parent
    +                    anchors.margins: -20
    +                    radius: 32
    +                    color: Appearance.m3colors.m3background
    +                    opacity: .94
    +                }
    +                Clock.DigitalClock {
    +                    id: digits
    +                    anchors.centerIn: parent
    +                    colText: Appearance.colors.colPrimary
    +                }
    +            } }
             }
             LockSurface {
    --- a/ii/modules/common/panels/lock/LockScreen.qml
    +++ b/ii/modules/common/panels/lock/LockScreen.qml
    @@ -18,5 +18,5 @@
         property Component sessionLockSurface: WlSessionLockSurface {
             id: sessionLockSurface
    -        color: "#151820"
    +        color: Appearance.m3colors.m3background
             Loader {
                 active: GlobalStates.screenLocked
    --- a/ii/modules/ii/lock/LockSurface.qml
    +++ b/ii/modules/ii/lock/LockSurface.qml
    @@ -117,5 +117,7 @@
                     radius: width / 2
                     antialiasing: true
    -                color: "#bfffffff"
    +                color: Appearance.colors.colPrimary
    +                border.color: Appearance.m3colors.m3background
    +                border.width: width >= 4 ? 0.65 : 0
                     Behavior on height { NumberAnimation { duration: 55; easing.type: Easing.OutQuad } }
                 }
    --- a/ii/modules/settings/QuickConfig.qml
    +++ b/ii/modules/settings/QuickConfig.qml
    @@ -319,5 +319,5 @@
                                     showTip: actionText.truncated || (picker && !shortcut.visible)
                                     onClicked: {
    -                                    if (picker) Quickshell.execDetached([Directories.wallpaperSwitchScriptPath])
    +                                    if (picker) Quickshell.execDetached(["qs", "-c", "ii", "ipc", "call", "wallpapers", "openPicker"])
                                         else randomWallProc.choose(modelData.source)
                                     }
  '';
  wallpaperControlsPatch = pkgs.writeText "end4-wallpaper-controls.patch" ''
    --- a/ii/modules/settings/QuickConfig.qml
    +++ b/ii/modules/settings/QuickConfig.qml
    @@ -1,4 +1,6 @@
     import QtQuick
     import QtQuick.Layouts
    +import QtQuick.Controls as QQC
    +import QtQuick.Shapes
     import Qt5Compat.GraphicalEffects
     import Quickshell
    @@ -22,35 +24,91 @@
         }
     
    -    component SmallLightDarkPreferenceButton: RippleButton {
    -        id: smallLightDarkPreferenceButton
    +    // These line icons keep a fixed footprint at fractional display scales.
    +    component WallGlyph: Item {
    +        id: glyph
    +        required property string pathData
    +        required property color ink
    +        property int size: 18
    +        implicitWidth: size
    +        implicitHeight: size
    +        Shape {
    +            width: 24
    +            height: 24
    +            anchors.centerIn: parent
    +            scale: glyph.size / 24
    +            preferredRendererType: Shape.CurveRenderer
    +            ShapePath {
    +                fillColor: "transparent"
    +                strokeColor: glyph.ink
    +                strokeWidth: 1.85
    +                joinStyle: ShapePath.RoundJoin
    +                capStyle: ShapePath.RoundCap
    +                PathSvg { path: glyph.pathData }
    +            }
    +        }
    +    }
    +
    +    component WallButton: QQC.AbstractButton {
    +        id: button
    +        hoverEnabled: true
    +        focusPolicy: Qt.StrongFocus
    +        activeFocusOnTab: true
    +        padding: 0
    +        Accessible.name: text
    +        HoverHandler { cursorShape: Qt.PointingHandCursor }
    +        background: Rectangle {
    +            radius: Math.min(12, height / 2)
    +            color: Qt.rgba(button.ink.r, button.ink.g, button.ink.b, button.down ? .12 : button.hovered ? .065 : 0)
    +            border.width: button.visualFocus ? 2 : 0
    +            border.color: Appearance.colors.colPrimary
    +            Behavior on color { ColorAnimation { duration: 110 } }
    +        }
    +        readonly property color ink: Appearance.m3colors.m3onSurface
    +        opacity: enabled ? 1 : .55
    +        QQC.ToolTip.visible: hovered && showTip
    +        QQC.ToolTip.delay: 550
    +        QQC.ToolTip.text: button.tipText
    +        property string tipText: text
    +        property bool showTip: false
    +    }
    +
    +    component ModeChoice: WallButton {
    +        id: choice
             required property bool dark
    -        property color colText: toggled ? Appearance.colors.colOnPrimary : Appearance.colors.colOnLayer2
    -        padding: 5
    -        Layout.fillWidth: true
    -        toggled: Appearance.m3colors.darkmode === dark
    -        colBackground: Appearance.colors.colLayer2
    -        onClicked: {
    -            Quickshell.execDetached(["bash", "-c", `''${Directories.wallpaperSwitchScriptPath} --mode ''${dark ? "dark" : "light"} --noswitch`]);
    -        }
    +        readonly property bool selected: Appearance.m3colors.darkmode === dark
    +        readonly property color labelColor: selected ? Appearance.colors.colPrimary : Appearance.m3colors.m3onSurfaceVariant
    +        text: dark ? Translation.tr("Dark") : Translation.tr("Light")
    +        Accessible.role: Accessible.RadioButton
    +        Accessible.checked: selected
    +        Accessible.checkable: true
    +        showTip: caption.truncated
    +        onClicked: Quickshell.execDetached([Directories.wallpaperSwitchScriptPath, "--mode", dark ? "dark" : "light", "--noswitch"])
             contentItem: Item {
    -            anchors.centerIn: parent
    -            ColumnLayout {
    +            Row {
                     anchors.centerIn: parent
    -                spacing: 0
    -                MaterialSymbol {
    -                    Layout.alignment: Qt.AlignHCenter
    -                    iconSize: 30
    -                    text: dark ? "dark_mode" : "light_mode"
    -                    color: smallLightDarkPreferenceButton.colText
    +                spacing: 8
    +                WallGlyph {
    +                    anchors.verticalCenter: parent.verticalCenter
    +                    size: 18
    +                    ink: choice.labelColor
    +                    pathData: choice.dark
    +                        ? "M 20.8 14.5 A 9 9 0 0 1 9.5 3.2 A 9.1 9.1 0 1 0 20.8 14.5 Z"
    +                        : "M 16.5 12 A 4.5 4.5 0 1 1 7.5 12 A 4.5 4.5 0 1 1 16.5 12 Z M 12 1.5 V 4 M 12 20 V 22.5 M 1.5 12 H 4 M 20 12 H 22.5 M 4.6 4.6 L 6.4 6.4 M 17.6 17.6 L 19.4 19.4 M 4.6 19.4 L 6.4 17.6 M 17.6 6.4 L 19.4 4.6"
                     }
                     StyledText {
    -                    Layout.alignment: Qt.AlignHCenter
    -                    text: dark ? Translation.tr("Dark") : Translation.tr("Light")
    -                    font.pixelSize: Appearance.font.pixelSize.smaller
    -                    color: smallLightDarkPreferenceButton.colText
    -                }
    -            }
    -        }
    -    }
    +                    id: caption
    +                    anchors.verticalCenter: parent.verticalCenter
    +                    width: Math.min(implicitWidth, Math.max(0, choice.width-42))
    +                    text: choice.text
    +                    elide: Text.ElideRight
    +                    font.pixelSize: Appearance.font.pixelSize.small
    +                    font.weight: choice.selected ? Font.DemiBold : Font.Medium
    +                    color: choice.labelColor
    +                    Behavior on color { ColorAnimation { duration: 150 } }
    +                }
    +            }
    +        }
    +    }
    +
     
         ContentSection {
    @@ -178,11 +236,30 @@
             }
     
    -        RowLayout {
    +        GridLayout {
    +            id: wallpaperDeck
                 Layout.fillWidth: true
    +            Layout.topMargin: 9
    +            Layout.bottomMargin: 10
    +            columns: width >= 565 ? 2 : 1
    +            columnSpacing: 14
    +            rowSpacing: 12
    +            readonly property color accent: Appearance.colors.colPrimary
    +            readonly property color label: Appearance.m3colors.m3onSurface
    +            readonly property int rowHeight: Math.max(39, Appearance.font.pixelSize.small + 23)
    +            readonly property int modeHeight: Math.max(46, Appearance.font.pixelSize.small + 30)
    +            readonly property int deckHeight: 4 * rowHeight + 8 + 10 + modeHeight
    +            readonly property color panel: Qt.rgba(label.r, label.g, label.b, Appearance.m3colors.darkmode ? .052 : .045)
    +            readonly property color highlight: Qt.rgba(accent.r, accent.g, accent.b, Appearance.m3colors.darkmode ? .17 : .125)
     
                 Item {
    -                implicitWidth: 340
    -                implicitHeight: 200
    -
    +                Layout.fillWidth: true
    +                Layout.preferredWidth: 340
    +                Layout.minimumWidth: 0
    +                Layout.preferredHeight: wallpaperDeck.columns === 2 ? wallpaperDeck.deckHeight : Math.min(210, Math.round(wallpaperDeck.width * .5))
    +                Rectangle {
    +                    anchors.fill: parent
    +                    radius: 18
    +                    color: wallpaperDeck.panel
    +                }
                     StyledImage {
                         id: wallpaperPreview
    @@ -198,7 +275,7 @@
                         layer.effect: OpacityMask {
                             maskSource: Rectangle {
    -                            width: 360
    -                            height: 200
    -                            radius: Appearance.rounding.normal
    +                            width: wallpaperPreview.width
    +                            height: wallpaperPreview.height
    +                            radius: 18
                             }
                         }
    @@ -207,52 +284,82 @@
     
                 ColumnLayout {
    -                Repeater {
    -                    model: [
    -                        { source: "wallhaven", label: Translation.tr("Random from Wallhaven") },
    -                        { source: "remote-video", label: Translation.tr("Random anime video") },
    -                        { source: "konachan", label: Translation.tr("Random from Konachan") }
    -                    ]
    -                    delegate: RippleButtonWithIcon {
    -                        required property var modelData
    -                        Layout.fillWidth: true
    -                        enabled: !randomWallProc.running
    -                        buttonRadius: Appearance.rounding.small
    -                        materialIcon: "shuffle"
    -                        mainText: randomWallProc.running && randomWallProc.sourceName === modelData.source
    -                            ? Translation.tr("Checking wallpaper…") : modelData.label
    -                        onClicked: randomWallProc.choose(modelData.source)
    -                    }
    -                }
    -                RippleButtonWithIcon {
    +                Layout.fillWidth: true
    +                Layout.preferredWidth: 316
    +                Layout.minimumWidth: wallpaperDeck.columns === 2 ? 270 : 0
    +                spacing: 10
    +                Rectangle {
                         Layout.fillWidth: true
    -                    materialIcon: "wallpaper"
    -                    StyledToolTip {
    -                        text: Translation.tr("Pick wallpaper image on your system")
    -                    }
    -                    onClicked: {
    -                        Quickshell.execDetached(`''${Directories.wallpaperSwitchScriptPath}`);
    -                    }
    -                    mainContentComponent: Component {
    -                        RowLayout {
    -                            spacing: 10
    -                            StyledText {
    -                                font.pixelSize: Appearance.font.pixelSize.small
    -                                text: Translation.tr("Choose file")
    -                                color: Appearance.colors.colOnSecondaryContainer
    -                            }
    -                            RowLayout {
    -                                spacing: 3
    -                                KeyboardKey {
    -                                    key: "Ctrl"
    +                    implicitHeight: 4 * wallpaperDeck.rowHeight + 8
    +                    radius: 18
    +                    color: wallpaperDeck.panel
    +                    Column {
    +                        anchors.fill: parent
    +                        anchors.margins: 4
    +                        Repeater {
    +                            model: [
    +                                { source: "wallhaven", label: Translation.tr("Random from Wallhaven"),
    +                                  path: "M 5 3.5 H 19 Q 21 3.5 21 5.5 V 18.5 Q 21 20.5 19 20.5 H 5 Q 3 20.5 3 18.5 V 5.5 Q 3 3.5 5 3.5 Z M 3 17 L 8 12 L 12 16 L 16 11 L 21 16 M 14 8 A 1 1 0 1 0 12 8 A 1 1 0 1 0 14 8" },
    +                                { source: "remote-video", label: Translation.tr("Random anime video"),
    +                                  path: "M 5 4 H 19 Q 22 4 22 7 V 17 Q 22 20 19 20 H 5 Q 2 20 2 17 V 7 Q 2 4 5 4 Z M 10 8.5 L 15.5 12 L 10 15.5 Z" },
    +                                { source: "konachan", label: Translation.tr("Random from Konachan"),
    +                                  path: "M 12 2 L 22 7 L 12 12 L 2 7 Z M 2 12 L 12 17 L 22 12 M 2 17 L 12 22 L 22 17" },
    +                                { source: "file", label: Translation.tr("Choose file"),
    +                                  path: "M 2 7 Q 2 5 4 5 H 9 L 11.5 7.5 H 20 Q 22 7.5 22 9.5 V 17 Q 22 19 20 19 H 4 Q 2 19 2 17 Z M 2 10.5 H 22" }
    +                            ]
    +                            delegate: WallButton {
    +                                id: wallAction
    +                                required property var modelData
    +                                readonly property bool picker: modelData.source === "file"
    +                                readonly property bool working: randomWallProc.running && randomWallProc.sourceName === modelData.source
    +                                width: parent.width
    +                                height: wallpaperDeck.rowHeight
    +                                text: working ? Translation.tr("Checking wallpaper…") : modelData.label
    +                                enabled: picker || !randomWallProc.running || working
    +                                tipText: picker ? text + "  ·  Ctrl + Super + T" : text
    +                                showTip: actionText.truncated || (picker && !shortcut.visible)
    +                                onClicked: {
    +                                    if (picker) Quickshell.execDetached([Directories.wallpaperSwitchScriptPath])
    +                                    else randomWallProc.choose(modelData.source)
                                     }
    -                                KeyboardKey {
    -                                    key: Config.options.cheatsheet.superKey ?? "󰖳"
    -                                }
    -                                StyledText {
    -                                    Layout.alignment: Qt.AlignVCenter
    -                                    text: "+"
    -                                }
    -                                KeyboardKey {
    -                                    key: "T"
    +                                contentItem: RowLayout {
    +                                    spacing: 10
    +                                    WallGlyph {
    +                                        Layout.leftMargin: 10
    +                                        pathData: wallAction.modelData.path
    +                                        ink: wallpaperDeck.accent
    +                                    }
    +                                    StyledText {
    +                                        id: actionText
    +                                        Layout.fillWidth: true
    +                                        Layout.minimumWidth: 0
    +                                        elide: Text.ElideRight
    +                                        text: wallAction.text
    +                                        font.pixelSize: Appearance.font.pixelSize.small
    +                                        color: wallpaperDeck.label
    +                                    }
    +                                    WallGlyph {
    +                                        visible: !wallAction.picker
    +                                        Layout.rightMargin: 12
    +                                        size: 16
    +                                        opacity: wallAction.hovered ? .95 : .6
    +                                        ink: Appearance.m3colors.m3onSurfaceVariant
    +                                        pathData: "M 3 6 H 5 Q 7 6 9 9 L 15 16 Q 16 18 18 18 H 21 M 18 15 L 21 18 L 18 21 M 3 18 H 5 Q 7 18 10 14 M 14 9 Q 16 6 18 6 H 21 M 18 3 L 21 6 L 18 9"
    +                                    }
    +                                    Rectangle {
    +                                        id: shortcut
    +                                        Layout.rightMargin: 8
    +                                        visible: wallAction.picker && wallAction.width >= 68 + actionText.implicitWidth + implicitWidth
    +                                        implicitWidth: shortcutText.implicitWidth + 14
    +                                        implicitHeight: shortcutText.implicitHeight + 6
    +                                        color: wallpaperDeck.panel
    +                                        radius: 7
    +                                        StyledText {
    +                                            id: shortcutText
    +                                            anchors.centerIn: parent
    +                                            text: "Ctrl + Super + T"
    +                                            font.pixelSize: Appearance.font.pixelSize.smaller
    +                                            color: Appearance.m3colors.m3onSurfaceVariant
    +                                        }
    +                                    }
                                     }
                                 }
    @@ -260,29 +367,52 @@
                         }
                     }
    -                RowLayout {
    -                    Layout.alignment: Qt.AlignHCenter
    +
    +                Rectangle {
    +                    id: modeStrip
                         Layout.fillWidth: true
    -                    Layout.fillHeight: true
    -                    uniformCellSizes: true
    -
    -                    SmallLightDarkPreferenceButton {
    -                        Layout.fillHeight: true
    +                    implicitHeight: wallpaperDeck.modeHeight
    +                    radius: height / 2
    +                    color: wallpaperDeck.panel
    +                    Rectangle {
    +                        id: selectionPill
    +                        x: Appearance.m3colors.darkmode ? darkChoice.x : lightChoice.x
    +                        y: 4
    +                        width: lightChoice.width
    +                        height: parent.height - 8
    +                        radius: height / 2
    +                        color: wallpaperDeck.highlight
    +                        Behavior on x { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    +                        Behavior on color { ColorAnimation { duration: 160 } }
    +                    }
    +                    ModeChoice {
    +                        id: lightChoice
                             dark: false
    -                    }
    -                    SmallLightDarkPreferenceButton {
    -                        Layout.fillHeight: true
    +                        x: 4
    +                        y: 4
    +                        height: parent.height - 8
    +                        width: Math.floor((parent.width - 8) / 2)
    +                    }
    +                    ModeChoice {
    +                        id: darkChoice
                             dark: true
    -                    }
    -                }
    -            }
    -        }
    -
    -        ConfigSelectionArray {
    -            currentValue: Config.options.appearance.palette.type
    -            onSelected: newValue => {
    -                Config.options.appearance.palette.type = newValue;
    -                Quickshell.execDetached(["bash", "-c", `''${Directories.wallpaperSwitchScriptPath} --noswitch`]);
    -            }
    -            options: [
    +                        x: parent.width - width - 4
    +                        y: 4
    +                        height: lightChoice.height
    +                        width: lightChoice.width
    +                    }
    +                }
    +            }
    +        }
    +
    +
    +        Flow {
    +            id: paletteChoices
    +            Layout.fillWidth: true
    +            Layout.bottomMargin: 8
    +            spacing: 6
    +            // Keep the rows balanced as the settings window changes size.
    +            readonly property int capacity: Math.max(1, Math.floor((width + spacing) / (Appearance.font.pixelSize.smallie * 9.45 + spacing)))
    +            readonly property int columns: capacity >= 5 ? 5 : Math.min(3, capacity)
    +            property var options: [
                     {
                         "value": "auto",
    @@ -322,5 +452,69 @@
                     }
                 ]
    -        }
    +            Repeater {
    +                model: paletteChoices.options
    +                delegate: WallButton {
    +                    id: chip
    +                    required property var modelData
    +                    required property int index
    +                    readonly property int rowStart: Math.floor(index / paletteChoices.columns) * paletteChoices.columns
    +                    readonly property int rowCount: Math.min(paletteChoices.columns, paletteChoices.options.length - rowStart)
    +                    readonly property real cell: (paletteChoices.width + paletteChoices.spacing) / rowCount
    +                    readonly property bool chosen: Config.options.appearance.palette.type === modelData.value
    +                    Accessible.role: Accessible.RadioButton
    +                    Accessible.checked: chosen
    +                    Accessible.checkable: true
    +                    text: modelData.displayName
    +                    width: Math.max(0, Math.round((index - rowStart + 1) * cell) - Math.round((index - rowStart) * cell) - paletteChoices.spacing)
    +                    implicitHeight: Math.max(32, chipText.implicitHeight + 12)
    +                    showTip: chipText.truncated
    +                    background: Rectangle {
    +                        color: chip.chosen ? wallpaperDeck.highlight : wallpaperDeck.panel
    +                        radius: height / 2
    +                        border.color: wallpaperDeck.accent
    +                        border.width: chip.visualFocus ? 2 : 0
    +                        Rectangle {
    +                            anchors.fill: parent
    +                            radius: parent.radius
    +                            color: wallpaperDeck.label
    +                            opacity: chip.down ? .10 : chip.hovered ? .055 : 0
    +                            Behavior on opacity { NumberAnimation { duration: 110 } }
    +                        }
    +                    }
    +                    contentItem: Item {
    +                        Row {
    +                            anchors.centerIn: parent
    +                            spacing: 5
    +                            WallGlyph {
    +                                anchors.verticalCenter: parent.verticalCenter
    +                                visible: chip.chosen
    +                                ink: wallpaperDeck.accent
    +                                size: 14
    +                                pathData: "M 4 12 L 9 17 L 20 6"
    +                            }
    +                            StyledText {
    +                                id: chipText
    +                                anchors.verticalCenter: parent.verticalCenter
    +                                width: Math.min(implicitWidth, Math.max(0,chip.width-(chip.chosen ? 39 : 20)))
    +                                elide: Text.ElideRight
    +                                font.pixelSize: Appearance.font.pixelSize.smallie
    +                                color: chip.chosen ? wallpaperDeck.accent : Appearance.m3colors.m3onSurfaceVariant
    +                                text: chip.text
    +                            }
    +                        }
    +                    }
    +                    onClicked: {
    +                        Config.options.appearance.palette.type = modelData.value
    +                        paletteRefresh.restart()
    +                    }
    +                }
    +            }
    +        }
    +        Timer {
    +            id: paletteRefresh
    +            interval: Math.max(140, Config.readWriteDelay * 3)
    +            onTriggered: Quickshell.execDetached([Directories.wallpaperSwitchScriptPath, "--noswitch", "--type", Config.options.appearance.palette.type])
    +        }
    +
     
             ConfigSwitch {
  '';

  quickSettings = pkgs.writeText "QuickConfig.qml" ''
    import QtQuick
    import QtQuick.Layouts
    import Qt5Compat.GraphicalEffects
    import Quickshell
    import Quickshell.Io
    import qs.services
    import qs.modules.common
    import qs.modules.common.widgets
    import qs.modules.common.functions

    ContentPage {
        forceWidth: true
        Process {
            id: randomWallProc
            property string sourceName: ""
            command: ["end4-random-wallpaper", sourceName]
            function choose(source) {
                if (running) return
                sourceName = source
                running = true
            }
        }

        component SmallLightDarkPreferenceButton: RippleButton {
            id: smallLightDarkPreferenceButton
            required property bool dark
            property color colText: toggled ? Appearance.colors.colOnPrimary : Appearance.colors.colOnLayer2
            padding: 5
            Layout.fillWidth: true
            toggled: Appearance.m3colors.darkmode === dark
            colBackground: Appearance.colors.colLayer2
            onClicked: {
                Quickshell.execDetached(["bash", "-c", `''${Directories.wallpaperSwitchScriptPath} --mode ''${dark ? "dark" : "light"} --noswitch`]);
            }
            contentItem: Item {
                anchors.centerIn: parent
                ColumnLayout {
                    anchors.centerIn: parent
                    spacing: 0
                    MaterialSymbol {
                        Layout.alignment: Qt.AlignHCenter
                        iconSize: 30
                        text: dark ? "dark_mode" : "light_mode"
                        color: smallLightDarkPreferenceButton.colText
                    }
                    StyledText {
                        Layout.alignment: Qt.AlignHCenter
                        text: dark ? Translation.tr("Dark") : Translation.tr("Light")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: smallLightDarkPreferenceButton.colText
                    }
                }
            }
        }

        ContentSection {
            id: desktopControls
            Layout.fillWidth: true
            title: Translation.tr("Desktop controls")
            icon: "tune"
            property string pendingAction: ""

            ConfigSwitch {
                buttonIcon: "hide_image"
                text: Translation.tr("Hide explicit wallpapers")
                checked: Config.options.background.hideExplicitWallpapers
                onCheckedChanged: Config.options.background.hideExplicitWallpapers = checked
                StyledToolTip { text: Translation.tr("Check pictures on this device before showing a thumbnail or using them as wallpaper.") }
            }
            RowLayout {
                RippleButtonWithIcon {
                    mainText: Translation.tr("Reset desktop settings")
                    materialIcon: "settings_backup_restore"
                    onClicked: desktopControls.pendingAction = "reset"
                }
                RippleButtonWithIcon {
                    mainText: Translation.tr("Undo last reset")
                    materialIcon: "undo"
                    onClicked: desktopControls.pendingAction = "undo"
                }
            }
            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                visible: desktopControls.pendingAction !== ""
                text: desktopControls.pendingAction === "reset"
                    ? Translation.tr("Restore the desktop defaults, including your wallpaper, shell preferences, and appearance? Your current settings will be saved.")
                    : Translation.tr("Restore the desktop settings saved just before your last reset?")
            }
            RowLayout {
                visible: desktopControls.pendingAction !== ""
                RippleButtonWithIcon {
                    mainText: Translation.tr("Confirm")
                    materialIcon: "check"
                    onClicked: {
                        const unit = "end4-" + desktopControls.pendingAction + "-settings.service"
                        Quickshell.execDetached(["systemctl", "--user", "start", "--no-block", unit])
                        desktopControls.pendingAction = ""
                        Qt.quit()
                    }
                }
                RippleButtonWithIcon {
                    mainText: Translation.tr("Cancel")
                    materialIcon: "close"
                    onClicked: desktopControls.pendingAction = ""
                }
            }
        }

        // Wallpaper selection
        ContentSection {
            icon: "format_paint"
            title: Translation.tr("Wallpaper & Colors")
            Layout.fillWidth: true

            ConfigSwitch {
                text: Translation.tr("Rotate wallpapers automatically")
                checked: Config.options.background.rotationEnabled
                onCheckedChanged: Config.options.background.rotationEnabled = checked
            }
            ConfigSpinBox {
                icon: "timer"
                text: Translation.tr("Minutes between wallpapers")
                enabled: Config.options.background.rotationEnabled
                value: Config.options.background.rotationMinutes
                from: 5
                to: 1440
                stepSize: 5
                onValueChanged: Config.options.background.rotationMinutes = value
            }
            ConfigSwitch {
                text: Translation.tr("Use screened Wallhaven images for rotation")
                enabled: Config.options.background.rotationEnabled
                checked: Config.options.background.rotationWallhaven
                onCheckedChanged: Config.options.background.rotationWallhaven = checked
            }
            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: Translation.tr("When downloads are off or Wallhaven is unavailable, rotation uses screened images from Pictures/Wallpapers.")
            }

            RowLayout {
                Layout.fillWidth: true

                Item {
                    implicitWidth: 340
                    implicitHeight: 200

                    StyledImage {
                        id: wallpaperPreview
                        anchors.fill: parent
                        fillMode: Image.PreserveAspectCrop
                        source: Config.options.background.hideExplicitWallpapers ? Wallpapers.approvedCurrentImage : Config.options.background.wallpaperPath
                        cache: false
                        layer.enabled: true
                        layer.effect: OpacityMask {
                            maskSource: Rectangle {
                                width: 360
                                height: 200
                                radius: Appearance.rounding.normal
                            }
                        }
                    }
                }

                ColumnLayout {
                    Repeater {
                        model: [
                            { source: "wallhaven", label: Translation.tr("Random from Wallhaven") },
                            { source: "konachan", label: Translation.tr("Random from Konachan") }
                        ]
                        delegate: RippleButtonWithIcon {
                            required property var modelData
                            Layout.fillWidth: true
                            enabled: !randomWallProc.running
                            buttonRadius: Appearance.rounding.small
                            materialIcon: "shuffle"
                            mainText: randomWallProc.running && randomWallProc.sourceName === modelData.source
                                ? Translation.tr("Checking wallpaper…") : modelData.label
                            onClicked: randomWallProc.choose(modelData.source)
                        }
                    }
                    RippleButtonWithIcon {
                        Layout.fillWidth: true
                        materialIcon: "wallpaper"
                        StyledToolTip {
                            text: Translation.tr("Pick wallpaper image on your system")
                        }
                        onClicked: {
                            Quickshell.execDetached(`''${Directories.wallpaperSwitchScriptPath}`);
                        }
                        mainContentComponent: Component {
                            RowLayout {
                                spacing: 10
                                StyledText {
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    text: Translation.tr("Choose file")
                                    color: Appearance.colors.colOnSecondaryContainer
                                }
                                RowLayout {
                                    spacing: 3
                                    KeyboardKey {
                                        key: "Ctrl"
                                    }
                                    KeyboardKey {
                                        key: Config.options.cheatsheet.superKey ?? "󰖳"
                                    }
                                    StyledText {
                                        Layout.alignment: Qt.AlignVCenter
                                        text: "+"
                                    }
                                    KeyboardKey {
                                        key: "T"
                                    }
                                }
                            }
                        }
                    }
                    RowLayout {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        uniformCellSizes: true

                        SmallLightDarkPreferenceButton {
                            Layout.fillHeight: true
                            dark: false
                        }
                        SmallLightDarkPreferenceButton {
                            Layout.fillHeight: true
                            dark: true
                        }
                    }
                }
            }

            ConfigSelectionArray {
                currentValue: Config.options.appearance.palette.type
                onSelected: newValue => {
                    Config.options.appearance.palette.type = newValue;
                    Quickshell.execDetached(["bash", "-c", `''${Directories.wallpaperSwitchScriptPath} --noswitch`]);
                }
                options: [
                    {
                        "value": "auto",
                        "displayName": Translation.tr("Auto")
                    },
                    {
                        "value": "scheme-content",
                        "displayName": Translation.tr("Content")
                    },
                    {
                        "value": "scheme-expressive",
                        "displayName": Translation.tr("Expressive")
                    },
                    {
                        "value": "scheme-fidelity",
                        "displayName": Translation.tr("Fidelity")
                    },
                    {
                        "value": "scheme-fruit-salad",
                        "displayName": Translation.tr("Fruit Salad")
                    },
                    {
                        "value": "scheme-monochrome",
                        "displayName": Translation.tr("Monochrome")
                    },
                    {
                        "value": "scheme-neutral",
                        "displayName": Translation.tr("Neutral")
                    },
                    {
                        "value": "scheme-rainbow",
                        "displayName": Translation.tr("Rainbow")
                    },
                    {
                        "value": "scheme-tonal-spot",
                        "displayName": Translation.tr("Tonal Spot")
                    }
                ]
            }

            ConfigSwitch {
                buttonIcon: "ev_shadow"
                text: Translation.tr("Transparency")
                checked: Config.options.appearance.transparency.enable
                onCheckedChanged: {
                    Config.options.appearance.transparency.enable = checked;
                }
            }
        }

        ContentSection {
            icon: "screenshot_monitor"
            title: Translation.tr("Bar & screen")

            ConfigRow {
                ContentSubsection {
                    title: Translation.tr("Bar position")
                    ConfigSelectionArray {
                        currentValue: (Config.options.bar.bottom ? 1 : 0) | (Config.options.bar.vertical ? 2 : 0)
                        onSelected: newValue => {
                            Config.options.bar.bottom = (newValue & 1) !== 0;
                            Config.options.bar.vertical = (newValue & 2) !== 0;
                        }
                        options: [
                            {
                                displayName: Translation.tr("Top"),
                                icon: "arrow_upward",
                                value: 0 // bottom: false, vertical: false
                            },
                            {
                                displayName: Translation.tr("Left"),
                                icon: "arrow_back",
                                value: 2 // bottom: false, vertical: true
                            },
                            {
                                displayName: Translation.tr("Bottom"),
                                icon: "arrow_downward",
                                value: 1 // bottom: true, vertical: false
                            },
                            {
                                displayName: Translation.tr("Right"),
                                icon: "arrow_forward",
                                value: 3 // bottom: true, vertical: true
                            }
                        ]
                    }
                }
                ContentSubsection {
                    title: Translation.tr("Bar style")

                    ConfigSelectionArray {
                        currentValue: Config.options.bar.cornerStyle
                        onSelected: newValue => {
                            Config.options.bar.cornerStyle = newValue; // Update local copy
                        }
                        options: [
                            {
                                displayName: Translation.tr("Hug"),
                                icon: "line_curve",
                                value: 0
                            },
                            {
                                displayName: Translation.tr("Float"),
                                icon: "page_header",
                                value: 1
                            },
                            {
                                displayName: Translation.tr("Rect"),
                                icon: "toolbar",
                                value: 2
                            }
                        ]
                    }
                }
            }

            ConfigRow {
                ContentSubsection {
                    title: Translation.tr("Screen round corner")

                    ConfigSelectionArray {
                        currentValue: Config.options.appearance.fakeScreenRounding
                        onSelected: newValue => {
                            Config.options.appearance.fakeScreenRounding = newValue;
                        }
                        options: [
                            {
                                displayName: Translation.tr("No"),
                                icon: "close",
                                value: 0
                            },
                            {
                                displayName: Translation.tr("Yes"),
                                icon: "check",
                                value: 1
                            },
                            {
                                displayName: Translation.tr("When not fullscreen"),
                                icon: "fullscreen_exit",
                                value: 2
                            }
                        ]
                    }
                }

            }
        }

        NoticeBox {
            Layout.fillWidth: true
            text: Translation.tr('Not all options are available in this app. You should also check the config file by hitting the "Config file" button on the topleft corner or opening %1 manually.').arg(Directories.shellConfigPath)

            Item {
                Layout.fillWidth: true
            }
            RippleButtonWithIcon {
                id: copyPathButton
                property bool justCopied: false
                Layout.fillWidth: false
                buttonRadius: Appearance.rounding.small
                materialIcon: justCopied ? "check" : "content_copy"
                mainText: justCopied ? Translation.tr("Path copied") : Translation.tr("Copy path")
                onClicked: {
                    copyPathButton.justCopied = true
                    Quickshell.clipboardText = FileUtils.trimFileProtocol(`''${Directories.config}/illogical-impulse/config.json`);
                    revertTextTimer.restart();
                }
                colBackground: ColorUtils.transparentize(Appearance.colors.colPrimaryContainer)
                colBackgroundHover: Appearance.colors.colPrimaryContainerHover
                colRipple: Appearance.colors.colPrimaryContainerActive

                Timer {
                    id: revertTextTimer
                    interval: 1500
                    onTriggered: {
                        copyPathButton.justCopied = false
                    }
                }
            }
        }
    }
  '';
  applyTerminal = pkgs.writeText "end4-apply-terminal.sh" ''
    #!/usr/bin/env bash
    set -eu
    cfg="''${XDG_CONFIG_HOME:-$HOME/.config}/illogical-impulse/config.json"
    state="''${XDG_STATE_HOME:-$HOME/.local/state}/quickshell/user/generated"
    if [[ -s "$cfg" ]] && jq -e '.appearance.wallpaperTheming.enableTerminal == false' "$cfg" >/dev/null; then exit 0; fi
    exec end4-publish-kitty "$state/material_colors.scss"
  '';
  desktopPatch = pkgs.writeText "end4-desktop-controls.patch" ''
    --- a/hypr/keybinds.lua
    +++ b/hypr/keybinds.lua
    @@ -7,5 +7,5 @@
     local hyprScripts = "''${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland/scripts"
     local qsIpcCall = "qs -c ii ipc call"
    -local qsIsAlive = "systemctl --user is-active --quiet end4-shell.service"
    +local qsIsAlive = "end4-shell-responding"
     
     local searchToggle = hl.dsp.exec_cmd(qsIpcCall .. " search toggle || pkill -u \"$(id -u)\" -x fuzzel || fuzzel")
    @@ -72,5 +72,5 @@
     
     -- Only a deliberate image search or translation calls an online provider.
    -hl.bind("SUPER + SHIFT + S", hl.dsp.exec_cmd(qsIpcCall .. " region screenshot || end4-screenshot region"), { description="Capture: Screen snip" })
    +hl.bind("SUPER + SHIFT + S", hl.dsp.exec_cmd(qsIpcCall .. " region screenshot || end4-frozen-snip"), { description="Capture: Screen snip" })
     hl.bind("SUPER + ALT + S", hl.dsp.exec_cmd("end4-screenshot region"), { description="Capture: Save and copy region" })
     hl.bind("SUPER + SHIFT + A", hl.dsp.exec_cmd(qsIpcCall .. " region search || end4-region lens"), { description="Capture: Search region with Google Lens" })
    @@ -79,11 +79,11 @@
     hl.bind("CTRL + SUPER + SHIFT + T", hl.dsp.exec_cmd("end4-region translate"), { description="Capture: Translate selected text to Arabic" })
     hl.bind("SUPER + SHIFT + C", hl.dsp.exec_cmd("hyprpicker -a"), { description="Utilities: Copy a color" })
    -hl.bind("SUPER + ALT + R", hl.dsp.exec_cmd("if end4-record --status; then end4-record --stop; else qs -c ii ipc call region record || end4-record; fi"), { description="Capture: Toggle region recording" })
    -hl.bind("CTRL + SUPER + ALT + R", hl.dsp.exec_cmd("if end4-record --status; then end4-record --stop; else qs -c ii ipc call region recordWithSound || end4-record --sound; fi"), { description="Capture: Toggle region recording with audio" })
    -hl.bind("CTRL + ALT + R", hl.dsp.exec_cmd("end4-record --fullscreen"), { description="Capture: Toggle monitor recording" })
    -hl.bind("SUPER + SHIFT + ALT + R", hl.dsp.exec_cmd("end4-record --fullscreen --sound"), { description="Capture: Toggle monitor recording with audio" })
    -hl.bind("Print", hl.dsp.exec_cmd("end4-screenshot full"), { description="Capture: Save and copy all screens" })
    -hl.bind("CTRL + Print", hl.dsp.exec_cmd("end4-screenshot active"), { description="Capture: Save and copy active monitor" })
    -hl.bind("ALT + Print", hl.dsp.exec_cmd("end4-screenshot copy-active"), { description="Capture: Copy active monitor" })
    +hl.bind("SUPER + ALT + R", hl.dsp.exec_cmd("if end4-record --status; then end4-record --stop; else qs -c ii ipc call region record || end4-record; fi"), { locked = true, description="Capture: Toggle region recording" })
    +hl.bind("CTRL + SUPER + ALT + R", hl.dsp.exec_cmd("if end4-record --status; then end4-record --stop; else qs -c ii ipc call region recordWithSound || end4-record --sound; fi"), { locked = true, description="Capture: Toggle region recording with audio" })
    +hl.bind("CTRL + ALT + R", hl.dsp.exec_cmd("end4-record --fullscreen"), { locked = true, description="Capture: Toggle monitor recording" })
    +hl.bind("SUPER + SHIFT + ALT + R", hl.dsp.exec_cmd("end4-record --fullscreen --sound"), { locked = true, description="Capture: Toggle monitor recording with audio" })
    +hl.bind("Print", hl.dsp.exec_cmd("end4-screenshot full"), { locked = true, description="Capture: Save and copy all screens" })
    +hl.bind("CTRL + Print", hl.dsp.exec_cmd("end4-screenshot active"), { locked = true, description="Capture: Save and copy active monitor" })
    +hl.bind("ALT + Print", hl.dsp.exec_cmd("end4-screenshot copy-active"), { locked = true, description="Capture: Copy active monitor" })
     --# AI
     hl.bind("SUPER + SHIFT + ALT + mouse:273", hl.dsp.exec_cmd(hyprScripts .. "/ai/primary-buffer-query.sh"),
    @@ -279,5 +279,5 @@
     end
     --## Special
    -hl.bind("SUPER + S", hl.dsp.workspace.toggle_special("magic"), { description = "Workspace: Toggle scratchpad" })
    +hl.bind("SUPER + S", hl.dsp.exec_cmd("end4-scratch"), { description = "Workspace: Toggle Kitty scratchpad" })
     hl.bind("SUPER + mouse:275", hl.dsp.workspace.toggle_special("magic"))
     for i = 1, 4 do
    --- a/hypr/rules.lua
    +++ b/hypr/rules.lua
    @@ -86,4 +86,8 @@
     -- ######## Workspace rules ########
     hl.workspace_rule({ workspace = "special:magic", gaps_out = 30 })
    +hl.window_rule({ match = { class = "^end4-scratch$" }, workspace = "special:magic silent" })
    +hl.window_rule({ match = { class = "^end4-scratch$" }, float = true })
    +hl.window_rule({ match = { class = "^end4-scratch$" }, size = {"(monitor_w*0.70)", "(monitor_h*0.60)"} })
    +hl.window_rule({ match = { class = "^end4-scratch$" }, center = true })
     
     -- ######## Layer rules ########
    --- a/ii/shell.qml
    +++ b/ii/shell.qml
    @@ -33,4 +33,19 @@
         }
     
    +
    +    // The main desktop owns this timer, so an open settings window cannot duplicate it.
    +    Process {
    +        id: end4Rotation
    +        command: ["end4-random-wallpaper", "rotate"]
    +    }
    +    Timer {
    +        interval: Math.max(5, Math.min(1440, Config.options.background.rotationMinutes)) * 60000
    +        repeat: true
    +        running: Config.ready && Config.options.background.rotationEnabled
    +        onTriggered: {
    +            if (!GlobalStates.screenLocked && !GlobalStates.wallpaperSelectorOpen && !end4Rotation.running)
    +                end4Rotation.running = true
    +        }
    +    }
     
         // Panel families
    --- a/ii/modules/common/Config.qml
    +++ b/ii/modules/common/Config.qml
    @@ -212,4 +212,7 @@
                     }
                     property bool hideExplicitWallpapers: true
    +                property bool rotationEnabled: true
    +                property bool rotationWallhaven: true
    +                property int rotationMinutes: 30
                     property string wallpaperPath: ""
                     property string thumbnailPath: ""
    @@ -554,4 +557,5 @@
     
                 property JsonObject screenSnip: JsonObject {
    +                property string ocrLanguages: "all"
                     property string savePath: "" // only copy to clipboard when empty
                 }
    --- a/ii/modules/common/utils/ScreenshotAction.qml
    +++ b/ii/modules/common/utils/ScreenshotAction.qml
    @@ -77,5 +77,5 @@
                     break;
                 case ScreenshotAction.Action.CharRecognition:
    -                return ["bash", "-o", "pipefail", "-c", 'trap \'rm -f -- "$1"\' EXIT; magick "$1" -crop "$2" +repage png:- | tesseract stdin stdout -l eng+ara | wl-copy || notify-send "OCR" "Could not read the region"', "end4-ocr", screenshotPath, rw + "x" + rh + "+" + rx + "+" + ry]
    +                return ["bash", "-o", "pipefail", "-c", 'trap \'rm -f -- "$1"\' EXIT; magick "$1" -crop "$2" +repage png:- | end4-ocr | wl-copy || notify-send "OCR" "Could not read the region"', "end4-ocr", screenshotPath, rw + "x" + rh + "+" + rx + "+" + ry]
                     break;
                 case ScreenshotAction.Action.Record:
    --- a/ii/modules/settings/ServicesConfig.qml
    +++ b/ii/modules/settings/ServicesConfig.qml
    @@ -109,4 +109,21 @@
                     Config.options.screenSnip.savePath = text;
                 }
    +        }
    +    }
    +
    +    ContentSection {
    +        icon: "document_scanner"
    +        title: Translation.tr("Text recognition")
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.Wrap
    +            text: Translation.tr("Use all for every installed language or choose a faster combination such as eng+ara, fra or deu+spa.")
    +        }
    +        MaterialTextArea {
    +            Layout.fillWidth: true
    +            placeholderText: Translation.tr("OCR languages")
    +            text: Config.options.screenSnip.ocrLanguages
    +            wrapMode: TextEdit.Wrap
    +            onTextChanged: Config.options.screenSnip.ocrLanguages = text
             }
         }
    --- a/ii/scripts/colors/switchwall.sh
    +++ b/ii/scripts/colors/switchwall.sh
    @@ -239,9 +239,10 @@
         pre_process "$mode_flag"
     
    -    # Kitty can follow the wallpaper independently of the shell palette.
    +    # Publish the new terminal palette even if the desktop generator later fails.
    +    END4_EXPLICIT_MODE="$explicit_mode" end4-generate-colors "''${generate_colors_material_args[@]}" || notify-send "Kitty" "Could not generate terminal colors"
    +
         if ! jq -e '.appearance.wallpaperTheming.enableAppsAndShell == false' "$SHELL_CONFIG_FILE" >/dev/null 2>&1; then
             matugen "''${matugen_args[@]}"
         fi
    -    end4-generate-colors "''${generate_colors_material_args[@]}" || return 1
     
         # Pass screen width, height, and wallpaper path to post_process
  '';

  reviewPatch = pkgs.writeText "end4-reviewed.patch" ''
    --- a/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    +++ b/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    @@ -13,5 +13,5 @@
     MouseArea {
         id: root
    -    property int columns: 4
    +    readonly property int columns: Math.max(1, Math.min(4, Math.floor(gridDisplayRegion.width / 202)))
         property real previewCellAspectRatio: 4 / 3
         property bool useDarkMode: Appearance.m3colors.darkmode
    @@ -27,8 +27,7 @@
         }
     
    -    function updateThumbnails() {
    -        const totalImageMargin = (Appearance.sizes.wallpaperSelectorItemMargins + Appearance.sizes.wallpaperSelectorItemPadding) * 2;
    -        const thumbnailSizeName = Images.thumbnailSizeNameForDimensions(grid.cellWidth - totalImageMargin, grid.cellHeight - totalImageMargin);
    -        Wallpapers.generateThumbnail(thumbnailSizeName);
    +    function chooseRandom() {
    +        if (!Wallpapers.effectiveDirectory || Wallpapers.scanning) return
    +        Wallpapers.randomFromCurrentFolder(root.useDarkMode, filterField.text)
         }
     
    @@ -37,5 +36,4 @@
             function onDirectoryChanged() {
                 if (filterField) filterField.clear();
    -            root.updateThumbnails();
             }
         }
    @@ -118,6 +116,6 @@
         }
     
    -    implicitHeight: mainLayout.implicitHeight
    -    implicitWidth: mainLayout.implicitWidth
    +    implicitHeight: Appearance.sizes.wallpaperSelectorHeight
    +    implicitWidth: Appearance.sizes.wallpaperSelectorWidth
     
         StyledRectangularShadow {
    @@ -136,19 +134,17 @@
             radius: Appearance.rounding.screenRounding - Appearance.sizes.hyprlandGapsOut + 1
     
    -        property int calculatedRows: Math.ceil(grid.count / grid.columns)
    -
    -        implicitWidth: gridColumnLayout.implicitWidth
    -        implicitHeight: gridColumnLayout.implicitHeight
    -
             RowLayout {
                 id: mainLayout
                 anchors.fill: parent
    -            spacing: -4
    +            spacing: 0
     
                 Rectangle {
                     Layout.fillHeight: true
                     Layout.margins: 4
    -                implicitWidth: quickDirColumnLayout.implicitWidth
    -                implicitHeight: quickDirColumnLayout.implicitHeight
    +                visible: root.width >= 610
    +                Layout.preferredWidth: 156
    +                Layout.minimumWidth: 146
    +                Layout.maximumWidth: 172
    +                Layout.minimumHeight: 0
                     color: Appearance.colors.colLayer1
                     radius: wallpaperGridBackground.radius - Layout.margins
    @@ -171,4 +167,5 @@
                             Layout.fillHeight: true
                             Layout.margins: 4
    +                        Layout.fillWidth: true
                             implicitWidth: 140
                             clip: true
    @@ -255,8 +252,18 @@
                     Layout.fillWidth: true
                     Layout.fillHeight: true
    +                Layout.minimumWidth: 0
    +                Layout.minimumHeight: 0
    +                Layout.margins: 5
    +                spacing: 5
     
                     ToolbarTextField {
                         id: filterField
    +                    // ToolbarTextField normally fills a single horizontal toolbar.
                         Layout.fillWidth: true
    +                    Layout.fillHeight: false
    +                    Layout.minimumWidth: 0
    +                    Layout.minimumHeight: 38
    +                    Layout.preferredHeight: 42
    +                    Layout.maximumHeight: 46
                         Layout.leftMargin: 6
                         Layout.rightMargin: 6
    @@ -285,4 +292,8 @@
                         Layout.fillWidth: true
                         Layout.fillHeight: false
    +                    Layout.minimumWidth: 0
    +                    Layout.minimumHeight: 46
    +                    Layout.preferredHeight: 50
    +                    Layout.maximumHeight: 56
                         directory: Wallpapers.effectiveDirectory
                         onNavigateToDirectory: path => {
    @@ -294,4 +305,8 @@
                     Item {
                         id: gridDisplayRegion
    +                    Layout.preferredHeight: 480
    +                    Layout.minimumHeight: 95
    +                    Layout.minimumWidth: 0
    +                    clip: true
                         Layout.fillWidth: true
                         Layout.fillHeight: true
    @@ -299,7 +314,8 @@
                         StyledIndeterminateProgressBar {
                             id: indeterminateProgressBar
    -                        visible: Wallpapers.thumbnailGenerationRunning && value == 0
    +                        z: 3
    +                        visible: Wallpapers.scanning || (Wallpapers.thumbnailGenerationRunning && value == 0)
                             anchors {
    -                            bottom: parent.top
    +                            top: parent.top
                                 left: parent.left
                                 right: parent.right
    @@ -316,7 +332,15 @@
     
                         StyledText {
    -                        anchors.centerIn: parent
    +                        id: emptyMessage
    +                        anchors.centerIn: grid
    +                        width: Math.max(1, grid.width - 20)
    +                        horizontalAlignment: Text.AlignHCenter
    +                        wrapMode: Text.Wrap
                             visible: root.filteredEntries.length === 0
    -                        text: Wallpapers.scanning ? Translation.tr("Checking wallpapers…") : Translation.tr("No wallpapers to show")
    +                        text: Wallpapers.scanning ? Translation.tr("Checking wallpapers…")
    +                            : Wallpapers.scanFailed ? Translation.tr("Cannot read this folder. Choose another folder.")
    +                            : filterField.text.trim().length ? Translation.tr("No matches. Clear the search to see all pictures.")
    +                            : Wallpapers.filterEnabled ? Translation.tr("No screened pictures here. Try the Wallpapers folder.")
    +                            : Translation.tr("No wallpapers to show")
                         }
     
    @@ -329,19 +353,21 @@
                             currentIndex: 0
     
    -                        anchors.fill: parent
    -                        cellWidth: width / root.columns
    -                        cellHeight: cellWidth / root.previewCellAspectRatio
    +                        anchors.top: parent.top
    +                        anchors.left: parent.left
    +                        anchors.right: parent.right
    +                        anchors.bottom: extraOptions.top
    +                        anchors.bottomMargin: 6
    +                        cellWidth: Math.max(1, Math.floor(width / root.columns))
    +                        cellHeight: Math.max(96, Math.min(225, Math.floor(cellWidth / root.previewCellAspectRatio), Math.max(96, height)))
                             interactive: true
                             clip: true
                             keyNavigationWraps: true
                             boundsBehavior: Flickable.StopAtBounds
    -                        bottomMargin: extraOptions.implicitHeight
    +                        bottomMargin: 0
                             ScrollBar.vertical: StyledScrollBar {}
     
    -                        Component.onCompleted: {
    -                            root.updateThumbnails();
    -                        }
     
                             function moveSelection(delta) {
    +                            if (grid.count < 1) return
                                 currentIndex = Math.max(0, Math.min(grid.count - 1, currentIndex + delta));
                                 positionViewAtIndex(currentIndex, GridView.Contain);
    @@ -355,5 +381,9 @@
     
                             model: root.filteredEntries
    -                        onModelChanged: currentIndex = 0
    +                        onModelChanged: {
    +                            currentIndex = count > 0 ? 0 : -1
    +                            positionViewAtBeginning()
    +                        }
    +                        onCountChanged: if (count > 0 && currentIndex < 0) currentIndex = 0
                             delegate: WallpaperDirectoryItem {
                                 required property var modelData
    @@ -374,12 +404,4 @@
                             }
     
    -                        layer.enabled: true
    -                        layer.effect: OpacityMask {
    -                            maskSource: Rectangle {
    -                                width: gridDisplayRegion.width
    -                                height: gridDisplayRegion.height
    -                                radius: wallpaperGridBackground.radius
    -                            }
    -                        }
                         }
     
    @@ -415,6 +437,7 @@
                                     implicitWidth: height
                                     onClicked: {
    -                                    Wallpapers.randomFromCurrentFolder(Appearance.m3colors.darkmode, filterField.text);
    -                                }
    +                                    root.chooseRandom();
    +                                }
    +                                enabled: !Wallpapers.scanning && !Wallpapers.randomBusy && root.filteredEntries.some(entry => !entry.fileIsDir)
                                     text: "ifl"
                                     StyledToolTip {
    @@ -425,8 +448,8 @@
                                 IconToolbarButton {
                                     implicitWidth: height
    -                                onClicked: MaterialThemeLoader.toggleLightDark()
    +                                onClicked: root.useDarkMode = !root.useDarkMode
                                     text: root.useDarkMode ? "dark_mode" : "light_mode"
                                     StyledToolTip {
    -                                    text: Translation.tr("Toggle desktop light/dark mode")
    +                                    text: Translation.tr("Apply light or dark mode when you choose a wallpaper")
                                     }
                                 }
    @@ -447,4 +470,8 @@
         }
     
    +    Component.onCompleted: {
    +        Wallpapers.scheduleScan()
    +        root.forceActiveFocus()
    +    }
         Connections {
             target: GlobalStates
    --- a/ii/modules/ii/wallpaperSelector/WallpaperSelector.qml
    +++ b/ii/modules/ii/wallpaperSelector/WallpaperSelector.qml
    @@ -38,6 +38,10 @@
                 }
     
    -            implicitHeight: Appearance.sizes.wallpaperSelectorHeight
    -            implicitWidth: Appearance.sizes.wallpaperSelectorWidth
    +            // Screen sizes are already in logical coordinates, including fractional scales.
    +            implicitWidth: Math.min(Appearance.sizes.wallpaperSelectorWidth, Math.max(1,
    +                (screen?.width ?? 1220) - (Config.options.bar.vertical ? Appearance.sizes.barHeight : 0) - 18))
    +            implicitHeight: Math.min(Appearance.sizes.wallpaperSelectorHeight, Math.max(1,
    +                (screen?.height ?? 790) - Math.max(0, margins.top) - Appearance.sizes.barHeight - 18))
    +            function chooseRandom() { content.chooseRandom() }
     
                 Component.onCompleted: {
    @@ -71,4 +75,11 @@
         }
     
    +    function pickRandom() {
    +        if (wallpaperSelectorLoader.active && wallpaperSelectorLoader.item)
    +            wallpaperSelectorLoader.item.chooseRandom()
    +        else
    +            Wallpapers.randomFromCurrentFolder()
    +    }
    +
         IpcHandler {
             target: "wallpaperSelector"
    @@ -79,5 +90,5 @@
     
             function random(): void {
    -            Wallpapers.randomFromCurrentFolder();
    +            root.pickRandom();
             }
         }
    @@ -95,5 +106,5 @@
             description: "Select random wallpaper in current folder"
             onPressed: {
    -            Wallpapers.randomFromCurrentFolder();
    +            root.pickRandom();
             }
         }
    --- a/ii/modules/ii/wallpaperSelector/WallpaperDirectoryItem.qml
    +++ b/ii/modules/ii/wallpaperSelector/WallpaperDirectoryItem.qml
    @@ -5,4 +5,5 @@
     import QtQuick
     import QtQuick.Layouts
    +import QtQuick.Window
     import Qt5Compat.GraphicalEffects
     
    @@ -11,5 +12,5 @@
         required property var fileModelData
         property bool isDirectory: fileModelData.fileIsDir
    -    property bool useThumbnail: Images.isValidImageByName(fileModelData.fileName)
    +    property bool useThumbnail: !isDirectory && /\.(jpe?g|png|bmp|webp|avif|svg)$/i.test(fileModelData.fileName)
     
         property alias colBackground: background.color
    @@ -46,5 +47,5 @@
                     Loader {
                         id: thumbnailShadowLoader
    -                    active: thumbnailImageLoader.active && thumbnailImageLoader.item.status === Image.Ready
    +                    active: thumbnailImageLoader.item?.status === Image.Ready
                         anchors.fill: thumbnailImageLoader
                         sourceComponent: StyledRectangularShadow {
    @@ -59,10 +60,9 @@
                         anchors.fill: parent
                         active: root.useThumbnail
    -                    sourceComponent: Config.options.background.hideExplicitWallpapers ? scannedPreview : cachedPreview
    -                    // Decode the approved image itself. A cached thumbnail can belong to an older file at the same path.
    -                    property Component scannedPreview: Image {
    +                    // visibleEntries contains only the results allowed by the current policy.
    +                    sourceComponent: Image {
                             source: "file://" + root.fileModelData.filePath.split("/").map(encodeURIComponent).join("/")
    -                        sourceSize.width: Math.max(1, Math.round(thumbnailImageLoader.width))
    -                        sourceSize.height: Math.max(1, Math.round(thumbnailImageLoader.height))
    +                        sourceSize.width: Math.max(1, Math.ceil(thumbnailImageLoader.width * Screen.devicePixelRatio))
    +                        sourceSize.height: Math.max(1, Math.ceil(thumbnailImageLoader.height * Screen.devicePixelRatio))
                             asynchronous: true
                             autoTransform: true
    @@ -71,43 +71,9 @@
                             clip: true
                         }
    -                    property Component cachedPreview: ThumbnailImage {
    -                        id: thumbnailImage
    -                        generateThumbnail: false
    -                        sourcePath: fileModelData.filePath
    -
    -                        cache: false
    -                        fillMode: Image.PreserveAspectCrop
    -                        clip: true
    -
    -                        Connections {
    -                            target: Wallpapers
    -                            function onThumbnailGenerated(directory) {
    -                                if (thumbnailImage.status !== Image.Error) return;
    -                                if (FileUtils.parentDirectory(thumbnailImage.sourcePath) !== FileUtils.trimFileProtocol(directory)) return;
    -                                thumbnailImage.source = "";
    -                                thumbnailImage.source = thumbnailImage.thumbnailPath;
    -                            }
    -                            function onThumbnailGeneratedFile(filePath) {
    -                                if (thumbnailImage.status !== Image.Error) return;
    -                                if (Qt.resolvedUrl(thumbnailImage.sourcePath) !== Qt.resolvedUrl(filePath)) return;
    -                                thumbnailImage.source = "";
    -                                thumbnailImage.source = thumbnailImage.thumbnailPath;
    -                            }
    -                        }
    -
    -                        layer.enabled: true
    -                        layer.effect: OpacityMask {
    -                            maskSource: Rectangle {
    -                                width: wallpaperItemImageContainer.width
    -                                height: wallpaperItemImageContainer.height
    -                                radius: Appearance.rounding.small
    -                            }
    -                        }
    -                    }
                     }
     
                     Loader {
                         id: iconLoader
    -                    active: !root.useThumbnail
    +                    active: !root.useThumbnail || thumbnailImageLoader.item?.status === Image.Error
                         anchors.fill: parent
                         sourceComponent: DirectoryIcon {
    --- a/ii/services/Wallpapers.qml
    +++ b/ii/services/Wallpapers.qml
    @@ -45,4 +45,5 @@
         property var visibleEntries: []
         property bool scanning: false
    +    property bool scanFailed: false
         property int generation: 0
         property var activeScan: null
    @@ -51,4 +52,5 @@
         function scheduleScan() {
             ++root.generation
    +        root.scanFailed = false
             root.visibleEntries = []
             if (root.activeScan) {
    @@ -83,6 +85,10 @@
                     }
                 }
    -            onExited: {
    -                if (root.activeScan === scan) { root.activeScan = null; root.scanning = false }
    +            onExited: (code, status) => {
    +                if (root.activeScan === scan) {
    +                    root.activeScan = null
    +                    root.scanning = false
    +                    root.scanFailed = code !== 0
    +                }
                     Qt.callLater(() => scan.destroy())
                 }
    @@ -164,5 +170,14 @@
     
         function randomFromCurrentFolder(darkMode = Appearance.m3colors.darkmode, query = "") {
    -        Quickshell.execDetached(["end4-random-wallpaper", "folder", root.effectiveDirectory, query])
    +        if (!folderShuffle.running && root.effectiveDirectory)
    +            folderShuffle.exec(["end4-random-wallpaper", "folder", root.effectiveDirectory, query, darkMode ? "dark" : "light"])
    +    }
    +
    +    readonly property bool randomBusy: folderShuffle.running
    +    Process {
    +        id: folderShuffle
    +        onExited: (code, status) => {
    +            if (code === 0) root.changed()
    +        }
         }
     
    --- a/ii/services/LauncherSearch.qml
    +++ b/ii/services/LauncherSearch.qml
    @@ -14,4 +14,12 @@
     
         property string query: ""
    +
    +    // Preserve the argv boundaries supplied by the desktop entry, including spaces.
    +    function launchTerminal(command) {
    +        const args = Array.from(command || []).filter(v => !/^%[uUfFiIckdDnNvm]$/.test(v))
    +        if (args.length === 0) return
    +        const terminal = (Config.options.apps.terminal.trim() || "kitty").split(/\s+/)
    +        Quickshell.execDetached(terminal.concat(["-e"], args))
    +    }
     
         function ensurePrefix(prefix) {
    @@ -252,6 +260,5 @@
                             entry.execute();
                         else {
    -                        // Probably needs more proper escaping, but this will do for now
    -                        Quickshell.execDetached(["bash", '-c', `''${Config.options.apps.terminal} -e ${"'"}''${StringUtils.shellSingleQuoteEscape(entry.command.join(' '))}'`]);
    +                        root.launchTerminal(entry.command);
                         }
                     },
    @@ -269,5 +276,5 @@
                                     action.execute();
                                 else {
    -                                Quickshell.execDetached(["bash", '-c', `''${Config.options.apps.terminal} -e ${"'"}''${StringUtils.shellSingleQuoteEscape(action.command.join(' '))}'`]);
    +                                root.launchTerminal(action.command);
                                 }
                             }
    --- a/ii/modules/common/Config.qml
    +++ b/ii/modules/common/Config.qml
    @@ -151,10 +151,10 @@
     
                 property JsonObject apps: JsonObject {
    -                property string bluetooth: "kcmshell6 kcm_bluetooth"
    +                property string bluetooth: "blueman-manager"
                     property string changePassword: "kitty --hold passwd"
    -                property string network: "kcmshell6 kcm_networkmanagement"
    +                property string network: "kitty nmtui"
                     property string manageUser: "end4-users"
    -                property string networkEthernet: "kcmshell6 kcm_networkmanagement"
    -                property string taskManager: "plasma-systemmonitor --page-name Processes"
    +                property string networkEthernet: "kitty nmtui"
    +                property string taskManager: "kitty btop"
                     property string terminal: "kitty -1" // This is only for shell actions
                     property string update: "kitty --hold end4-updates"
    --- a/ii/modules/waffle/screenSnip/WRegionSelectionPanel.qml
    +++ b/ii/modules/waffle/screenSnip/WRegionSelectionPanel.qml
    @@ -41,4 +41,5 @@
         }
     
    +    property var videoAction: WRegionSelectionPanel.VideoAction.Record
         property var mediaType: WRegionSelectionPanel.MediaType.Image
         property var imageAction: WRegionSelectionPanel.ImageAction.Copy
    @@ -60,5 +61,7 @@
         // Hyprland stuff
         readonly property HyprlandMonitor hyprlandMonitor: Hyprland.monitorFor(screen)
    -    readonly property real monitorScale: hyprlandMonitor.scale
    +    readonly property real monitorScale: hyprlandMonitor?.scale ?? 1
    +    readonly property int monitorX: hyprlandMonitor?.x ?? 0
    +    readonly property int monitorY: hyprlandMonitor?.y ?? 0
         readonly property var windows: [...HyprlandData.windowList].sort((a, b) => {
             // Sort floating=true windows before others
    @@ -69,5 +72,5 @@
     
         property string screenshotDir: Directories.screenshotTemp
    -    property string screenshotPath: `''${root.screenshotDir}/image-''${screen.name}`
    +    property string screenshotPath: `''${root.screenshotDir}/waffle-''${screen.name}.png`
         TempScreenshotProcess {
             id: screenshotProc
    @@ -75,6 +78,12 @@
             screen: root.screen
             screenshotDir: root.screenshotDir
    +        captureScale: root.monitorScale
             screenshotPath: root.screenshotPath
             onExited: (exitCode, exitStatus) => {
    +            if (exitCode !== 0) {
    +                Quickshell.execDetached(["notify-send", "Screenshot", "Could not capture the selected output"])
    +                root.close()
    +                return
    +            }
                 root.preparationDone = true;
             }
    @@ -85,4 +94,12 @@
                 return;
             root.visible = true;
    +    }
    +
    +    function recordArgs(x, y, w, h) {
    +        const geo = String(Math.round(root.monitorX + x)) + "," + Math.round(root.monitorY + y)
    +            + " " + Math.max(1, Math.round(w)) + "x" + Math.max(1, Math.round(h))
    +        const args = ["end4-record", "--region", geo]
    +        if (root.videoAction === WRegionSelectionPanel.VideoAction.RecordWithSound) args.push("--sound")
    +        return args
         }
     
    @@ -145,12 +162,12 @@
                 property bool isWindowSelection: root.selectionMode === WRegionSelectionPanel.SelectionMode.Window
                 property var hoveredWindow: root.windows.find(w => {
    -                const inCurrentWorkspace = w.workspace.id === HyprlandData.activeWorkspace.id;
    -                const withinXRange = w.at[0] <= dragArea.mouseX && dragArea.mouseX <= w.at[0] + w.size[0];
    -                const withinYRange = w.at[1] <= dragArea.mouseY && dragArea.mouseY <= w.at[1] + w.size[1];
    +                const inCurrentWorkspace = w.workspace.id === (root.hyprlandMonitor?.activeWorkspace?.id ?? HyprlandData.activeWorkspace.id);
    +                const withinXRange = w.at[0] <= root.monitorX + dragArea.mouseX && root.monitorX + dragArea.mouseX <= w.at[0] + w.size[0];
    +                const withinYRange = w.at[1] <= root.monitorY + dragArea.mouseY && root.monitorY + dragArea.mouseY <= w.at[1] + w.size[1];
                     return inCurrentWorkspace && withinXRange && withinYRange;
                 })
                 property int winPadding: 1
    -            property int selectionX: isWindowSelection ? ((hoveredWindow?.at[0] ?? 0) - winPadding) : regionTopLeftX
    -            property int selectionY: isWindowSelection ? ((hoveredWindow?.at[1] ?? 0) - winPadding) : regionTopLeftY
    +            property int selectionX: isWindowSelection ? ((hoveredWindow?.at[0] ?? 0) - root.monitorX - winPadding) : regionTopLeftX
    +            property int selectionY: isWindowSelection ? ((hoveredWindow?.at[1] ?? 0) - root.monitorY - winPadding) : regionTopLeftY
                 property int selectionWidth: isWindowSelection ? ((hoveredWindow?.size[0] ?? 0) + winPadding * 2) : regionWidth
                 property int selectionHeight: isWindowSelection ? ((hoveredWindow?.size[1] ?? 0) + winPadding * 2) : regionHeight
    @@ -159,4 +176,11 @@
                     if (selectionWidth === 0 || selectionHeight === 0) {
                         return;
    +                }
    +                if (root.mediaType === WRegionSelectionPanel.MediaType.Video) {
    +                    Quickshell.execDetached(root.recordArgs(dragArea.selectionX, dragArea.selectionY,
    +                        dragArea.selectionWidth, dragArea.selectionHeight))
    +                    Quickshell.execDetached(["rm", "-f", "--", root.screenshotPath])
    +                    root.close()
    +                    return
                     }
                     const screenshotDir = Config.options.screenSnip.savePath !== "" ? Config.options.screenSnip.savePath : "";
    --- a/ii/modules/waffle/screenSnip/WScreenSnip.qml
    +++ b/ii/modules/waffle/screenSnip/WScreenSnip.qml
    @@ -22,4 +22,7 @@
         }
     
    +    property var medium: WRegionSelectionPanel.MediaType.Image
    +    property var imageChoice: WRegionSelectionPanel.ImageAction.Copy
    +    property var videoChoice: WRegionSelectionPanel.VideoAction.Record
         Loader {
             id: regionSelectorLoader
    @@ -27,34 +30,32 @@
     
             sourceComponent: WRegionSelectionPanel {
    +            screen: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0]
    +            mediaType: root.medium
    +            imageAction: root.imageChoice
    +            videoAction: root.videoChoice
                 onClosed: root.dismiss()
             }
         }
     
    +    function choose(medium, image, video) {
    +        root.medium = medium
    +        root.imageChoice = image
    +        root.videoChoice = video
    +        GlobalStates.regionSelectorOpen = true
    +    }
         function screenshot() {
    -        GlobalStates.regionSelectorOpen = true;
    +        choose(WRegionSelectionPanel.MediaType.Image, WRegionSelectionPanel.ImageAction.Copy, WRegionSelectionPanel.VideoAction.Record)
         }
    -
         function ocr() {
    -        GlobalStates.regionSelectorOpen = true;
    -        regionSelectorLoader.item.mediaType = WRegionSelectionPanel.MediaType.Image;
    -        regionSelectorLoader.item.imageAction = WRegionSelectionPanel.ImageAction.CharRecognition;
    +        choose(WRegionSelectionPanel.MediaType.Image, WRegionSelectionPanel.ImageAction.CharRecognition, WRegionSelectionPanel.VideoAction.Record)
         }
    -
         function record() {
    -        GlobalStates.regionSelectorOpen = true;
    -        regionSelectorLoader.item.mediaType = WRegionSelectionPanel.MediaType.Video;
    -        regionSelectorLoader.item.videoAction = WRegionSelectionPanel.VideoAction.Record;
    +        choose(WRegionSelectionPanel.MediaType.Video, WRegionSelectionPanel.ImageAction.Copy, WRegionSelectionPanel.VideoAction.Record)
         }
    -
         function recordWithSound() {
    -        GlobalStates.regionSelectorOpen = true;
    -        regionSelectorLoader.item.mediaType = WRegionSelectionPanel.MediaType.Video;
    -        regionSelectorLoader.item.videoAction = WRegionSelectionPanel.VideoAction.RecordWithSound;
    +        choose(WRegionSelectionPanel.MediaType.Video, WRegionSelectionPanel.ImageAction.Copy, WRegionSelectionPanel.VideoAction.RecordWithSound)
         }
    -
         function search() {
    -        GlobalStates.regionSelectorOpen = true;
    -        regionSelectorLoader.item.mediaType = WRegionSelectionPanel.MediaType.Image;
    -        regionSelectorLoader.item.imageAction = WRegionSelectionPanel.ImageAction.Search;
    +        choose(WRegionSelectionPanel.MediaType.Image, WRegionSelectionPanel.ImageAction.Search, WRegionSelectionPanel.VideoAction.Record)
         }
     
    --- a/ii/scripts/ai/gemini-translate.sh
    +++ b/ii/scripts/ai/gemini-translate.sh
    @@ -13,39 +13,26 @@
     TRANSLATIONS_DIR="''${SCRIPT_DIR}/../../translations"
     TRANSLATIONS_TARGET_DIR="''${SHELL_CONFIG_DIR}/translations"
    -SOURCE_LOCALE="en_US"
    +umask 077
    +set -eo pipefail
     NOTIFICATION_APP_NAME="Shell"
     TARGET_LOCALE="$1"
     MODEL="''${2:-''${GEMINI_MODEL:-gemini-2.5-flash}}"
     
    -# Update the source keys for translation
    -"''${TRANSLATIONS_DIR}/tools/manage-translations.sh" update -l "$SOURCE_LOCALE" --yes
    +# English keys have already been merged in the Nix derivation.
    +[[ "$TARGET_LOCALE" =~ ^[A-Za-z]{2,3}([_-][A-Za-z0-9]{2,8})*$ ]] || exit 2
    +[[ "$MODEL" =~ ^[A-Za-z0-9._-]+$ ]] || exit 2
    +[[ ! -L "$SHELL_CONFIG_FILE" && -w "$SHELL_CONFIG_FILE" ]] || exit 1
     mkdir -p "$TRANSLATIONS_TARGET_DIR"
     
     # Construct the prompt string
     instruction='You are to translate the user interface of a **desktop shell**. Given a JSON object of key-value pairs, return a JSON with the same structure, with keys unchanged and values translated to '"$TARGET_LOCALE"'. Be as **concise** as possible to save screen space, and make sure terminology is relevant (e.g. "discharging" refers to the battery status).'
    -content=$(cat "''${TRANSLATIONS_DIR}/en_US.json")
    -prompt_json=$(jq -n --arg prompt_text "$instruction" --arg content "$content" '$prompt_text + "\n```\n" + $content + "\n```\n"')
    -
    -# Prepare request data using jq
    -payload=$(jq -n \
    -    --arg prompt "$prompt_json" \
    -    --arg temperature "0" \
    -    --arg model "$MODEL" \
    -    '{
    -        contents: [{
    -            parts: [
    -                {text: $prompt}
    -            ]
    -        }],
    -        generationConfig: {
    -            temperature: ($temperature | tonumber),
    -            "responseMimeType": "application/json",
    -        }
    -    }'
    -)
    -# echo "$payload" | jq
    +# Stream the body so large translation dictionaries fit as well.
    +payload=$(jq -n --arg instruction "$instruction" --rawfile content "$TRANSLATIONS_DIR/en_US.json" '{
    +    contents:[{parts:[{text:($instruction + "\n" + $content)}]}],
    +    generationConfig:{temperature:0,responseMimeType:"application/json"}
    +}')
     
     # Get API key
    -API_KEY=$(secret-tool lookup 'application' 'illogical-impulse' | jq -r '.apiKeys.gemini')
    +API_KEY=$(secret-tool lookup 'application' 'illogical-impulse' | jq -er '.apiKeys.gemini | strings | select(length>0)')
     
     # Notify start
    @@ -53,13 +40,18 @@
     
     # Make the request
    -response=$(curl "https://generativelanguage.googleapis.com/v1beta/models/''${MODEL}:generateContent" \
    +response=$(printf '%s' "$payload" | curl --max-time 300 -fsS "https://generativelanguage.googleapis.com/v1beta/models/''${MODEL}:generateContent" \
     -H "x-goog-api-key: $API_KEY" \
     -H 'Content-Type: application/json' \
     -X POST \
    --d "$payload" 2> /dev/null)
    +--data-binary @-)
     # echo "$response" | jq
     
    -# Write the result
    -echo "$response" | jq -r '.candidates[0].content.parts[0].text' > "''${TRANSLATIONS_TARGET_DIR}/''${TARGET_LOCALE}.json"
    -jq --arg locale "$TARGET_LOCALE" '.language.ui = $locale' "$SHELL_CONFIG_FILE" > "''${SHELL_CONFIG_FILE}.tmp" && mv "''${SHELL_CONFIG_FILE}.tmp" "$SHELL_CONFIG_FILE"
    +# Validate first so failed requests leave existing translations untouched.
    +td=$(mktemp -d "$SHELL_CONFIG_DIR/.translate-XXXXXXXX")
    +trap 'rm -rf -- "$td"' EXIT
    +printf '%s' "$response" | jq -e '.candidates[0].content.parts[0].text | fromjson |
    +    select(type == "object" and length > 0 and all(.[];type == "string"))' > "$td/locale"
    +jq -e --arg locale "$TARGET_LOCALE" '.language.ui = $locale' "$SHELL_CONFIG_FILE" > "$td/config"
    +mv -fT -- "$td/locale" "$TRANSLATIONS_TARGET_DIR/$TARGET_LOCALE.json"
    +mv -fT -- "$td/config" "$SHELL_CONFIG_FILE"
     notify-send "Translation complete" "Enjoy! In case you wanna refine it, the file is in ''${TRANSLATIONS_TARGET_DIR}/''${TARGET_LOCALE}.json" -a "$NOTIFICATION_APP_NAME"
  '';

  wallpaperProfileSource = pkgs.writeText "end4-wallpaper-profile.py" ''
    """Remember visual settings by the full path of each wallpaper."""
    import copy, fcntl, hashlib, json, math, os, re, sys, tempfile
    from pathlib import Path

    os.umask(0o077)
    home = Path.home()
    cfg = Path(os.environ.get("XDG_CONFIG_HOME") or home/".config")/"illogical-impulse/config.json"
    state = Path(os.environ.get("XDG_STATE_HOME") or home/".local/state")
    directory = state/"end4/wallpaper-profiles"
    mode_file = state/"quickshell/user/generated/appearance-mode"
    # Visual values only. No commands, credentials, safety policy or power settings.
    defaults = {
        'background.lyricsPlacement': 'auto',
        'background.lyricsX': 0.045,
        'background.lyricsY': 0.85,
        'background.lyricsGlass': 36,
        'background.pauseVideo': False,
        'background.holdVideo': False,
        'background.liveEffect': 'auto',
        'background.livePointer': True,
        'appearance.extraBackgroundTint': True,
        'appearance.fakeScreenRounding': 2,
        'appearance.transparency.enable': False,
        'appearance.transparency.automatic': True,
        'appearance.transparency.backgroundTransparency': 0.11,
        'appearance.transparency.contentTransparency': 0.57,
        'appearance.wallpaperTheming.terminalGenerationProps.harmony': 0.6,
        'appearance.wallpaperTheming.terminalGenerationProps.harmonizeThreshold': 100,
        'appearance.wallpaperTheming.terminalGenerationProps.termFgBoost': 0.35,
        'appearance.wallpaperTheming.terminalGenerationProps.forceDarkMode': False,
        'appearance.palette.type': 'auto',
        'appearance.palette.accentColor': ${"'"}',
        'background.widgets.clock.enable': True,
        'background.widgets.clock.showOnlyWhenLocked': False,
        'background.widgets.clock.placementStrategy': 'leastBusy',
        'background.widgets.clock.x': 100,
        'background.widgets.clock.y': 100,
        'background.widgets.clock.style': 'cookie',
        'background.widgets.clock.styleLocked': 'cookie',
        'background.widgets.clock.cookie.sides': 14,
        'background.widgets.clock.cookie.dialNumberStyle': 'full',
        'background.widgets.clock.cookie.hourHandStyle': 'fill',
        'background.widgets.clock.cookie.minuteHandStyle': 'medium',
        'background.widgets.clock.cookie.secondHandStyle': 'dot',
        'background.widgets.clock.cookie.dateStyle': 'bubble',
        'background.widgets.clock.cookie.timeIndicators': True,
        'background.widgets.clock.cookie.hourMarks': False,
        'background.widgets.clock.cookie.dateInClock': True,
        'background.widgets.clock.cookie.constantlyRotate': False,
        'background.widgets.clock.cookie.useSineCookie': False,
        'background.widgets.clock.digital.adaptiveAlignment': True,
        'background.widgets.clock.digital.showDate': True,
        'background.widgets.clock.digital.animateChange': True,
        'background.widgets.clock.digital.vertical': False,
        'background.widgets.clock.digital.font.family': 'Google Sans Flex',
        'background.widgets.clock.digital.font.weight': 350,
        'background.widgets.clock.digital.font.width': 100,
        'background.widgets.clock.digital.font.size': 90,
        'background.widgets.clock.digital.font.roundness': 0,
        'background.widgets.clock.quote.enable': False,
        'background.widgets.clock.quote.text': ${"'"}',
        'background.widgets.weather.enable': False,
        'background.widgets.weather.placementStrategy': 'free',
        'background.widgets.weather.x': 400,
        'background.widgets.weather.y': 100,
        'background.transitionStyle': 'circle',
        'background.transitionDuration': 800,
        'background.parallax.vertical': False,
        'background.parallax.autoVertical': False,
        'background.parallax.enableWorkspace': False,
        'background.parallax.workspaceZoom': 1.07,
        'background.parallax.enableSidebar': False,
        'background.parallax.widgetsFactor': 1.2,
        'bar.autoHide.enable': False,
        'bar.autoHide.hoverRegionWidth': 2,
        'bar.autoHide.pushWindows': False,
        'bar.autoHide.showWhenPressingSuper.enable': True,
        'bar.autoHide.showWhenPressingSuper.delay': 140,
        'bar.bottom': False,
        'bar.cornerStyle': 0,
        'bar.floatStyleShadow': True,
        'bar.borderless': False,
        'bar.showBackground': True,
        'bar.verbose': True,
        'bar.vertical': False,
        'dock.enable': False,
        'dock.monochromeIcons': True,
        'dock.height': 60,
        'dock.hoverRegionHeight': 2,
        'dock.pinnedOnStartup': False,
        'dock.hoverToReveal': True,
        'lock.blur.enable': True,
        'lock.blur.radius': 100,
        'lock.blur.extraZoom': 1.1,
        'lock.materialShapeChars': True,
    }
    schemes = {"auto", "scheme-content", "scheme-expressive", "scheme-fidelity", "scheme-fruit-salad",
               "scheme-monochrome", "scheme-neutral", "scheme-rainbow", "scheme-tonal-spot", "scheme-vibrant"}

    def get(obj, key, default=None):
        for part in key.split("."):
            if not isinstance(obj, dict) or part not in obj:
                return default
            obj = obj[part]
        return obj

    def put(obj, key, value):
        *parents, leaf = key.split(".")
        for part in parents:
            obj = obj.setdefault(part, {})
        obj[leaf] = value

    def checked(key, value, default):
        if isinstance(default, bool):
            return value if type(value) is bool else default
        if isinstance(default, (int, float)):
            if type(value) not in (float, int) or not math.isfinite(value):
                return default
            if key in ("background.lyricsX","background.lyricsY"):
                return min(1.,max(0.,value))
            if key == "background.lyricsGlass":
                return min(80,max(0,int(value)))
            if key == "background.transitionDuration":
                return min(2000, max(200, int(value)))
            return value
        if not isinstance(value, str):
            return default
        if key == "background.lyricsPlacement" and value not in {"free","auto","leastBusy","mostBusy"}:
            return "auto"
        if key == "appearance.palette.type" and value not in schemes:
            return "auto"
        if key == "appearance.palette.accentColor" and not re.fullmatch(r"#?[0-9a-fA-F]{6}", value):
            return ""
        if key == "background.liveEffect" and value not in {"auto","off","rain","snow","lanterns","aurora"}:
            return "auto"
        if key == "background.transitionStyle" and value not in {"circle","wipe","slide","zoom","fade","none"}:
            return "circle"
        return value

    def snapshot(cfg_data, mode):
        fields = {}
        for key, default in defaults.items():
            fields[key] = checked(key, get(cfg_data, key, default), default)
        return {"version": 1, "mode": mode, "fields": fields}

    def atomic(path, data):
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        if path.is_symlink():
            raise ValueError("Cannot update a symlinked settings file")
        with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as stream:
            tmp = Path(stream.name)
            json.dump(data, stream, ensure_ascii=True, indent=2, allow_nan=False)
            stream.write("\n")
        try:
            os.replace(tmp, path)
        finally:
            tmp.unlink(missing_ok=True)

    def profile_path(name):
        key = hashlib.sha256(os.fsencode(os.path.abspath(name))).hexdigest()
        return directory/(key+".json")

    def read_profile(name):
        p = profile_path(name)
        try:
            data = json.loads(p.read_bytes())
            if data.get("version") == 1 and isinstance(data.get("fields"), dict):
                return data
        except FileNotFoundError:
            pass
        except (ValueError, AttributeError):
            # Keep an unreadable copy for recovery without interrupting the picker.
            if not p.with_suffix(".invalid").exists():
                p.rename(p.with_suffix(".invalid"))
        return None

    def main():
        action = sys.argv[1]
        if action not in ("save", "switch"):
            raise ValueError("Invalid action")
        try:
            saved_mode = mode_file.read_text().strip()
        except FileNotFoundError:
            saved_mode = "dark"
        if saved_mode not in ("light", "dark"):
            saved_mode = "dark"
        for _ in range(4):
            before = cfg.read_bytes()
            config = json.loads(before)
            current = get(config,"background.wallpaperPath","")
            enabled = get(config, "background.perWallpaper", True) is not False
            if action == "save":
                if not enabled or not current:
                    raise ValueError("Choose a wallpaper and enable profiles first")
                atomic(profile_path(current),snapshot(config,saved_mode))
                return
            name, requested = sys.argv[2:4]
            if not os.path.isabs(name) or not os.path.isfile(name):
                raise ValueError("Wallpaper unavailable")
            updated = copy.deepcopy(config)
            different = current != name
            target = read_profile(name) if enabled and different else None
            mode = saved_mode
            if different and enabled:
                put(updated, "background.liveEffect", "auto")
                if get(config,"background.lyricsPlacement","auto")=="free":
                    put(updated,"background.lyricsPlacement","auto")
                if not target:
                    put(updated, "background.holdVideo", False)
            if target:
                mode = target.get("mode", saved_mode)
                if mode not in ("dark","light"):
                    mode = saved_mode
                for key, default in defaults.items():
                    if key in target["fields"]:
                        put(updated,key,checked(key,target["fields"][key],default))
            elif different:
                put(updated, "appearance.palette.accentColor", "")
            if requested in ("dark","light"):
                mode = requested
            cover = sys.argv[4] if len(sys.argv)>4 else ""
            if Path(name).suffix.lower() in {".mp4",".mkv",".mov",".webm",".avi"}:
                if not cover or not os.path.isabs(cover) or not os.path.isfile(cover):
                    raise ValueError("Missing video preview")
            put(updated,"background.wallpaperPath",name)
            put(updated,"background.thumbnailPath",cover or name)
            if cfg.read_bytes()!=before:
                continue
            if enabled and different and current:
                atomic(profile_path(current),snapshot(config,saved_mode))
            if cfg.read_bytes()!=before:
                continue
            if updated != config:
                atomic(cfg,updated)
            if enabled:
                atomic(profile_path(name),snapshot(updated,mode))
            print(mode)
            return
        raise ValueError("Desktop settings are still changing")

    if __name__ == "__main__":
        try:
            if sys.argv[1]=="save":
                with (Path(os.environ["XDG_RUNTIME_DIR"])/"end4-wallpaper.lock").open("a") as lock:
                    fcntl.flock(lock, fcntl.LOCK_EX)
                    main()
            else:
                # switchwall already holds the same lock for the complete switch.
                main()
        except (OSError,ValueError,TypeError,AttributeError,KeyError,OverflowError) as exc:
            print("Wallpaper profile:",exc,file=sys.stderr)
            sys.exit(1)
  '';
  wallpaperProfile = pkgs.writeShellScriptBin "end4-wallpaper-profile" ''
    exec ${pkgs.python3}/bin/python3 ${wallpaperProfileSource} "$@"
  '';
  wallpaperTransition = pkgs.writeText "End4Wallpaper.qml" ''
    pragma ComponentBehavior: Bound
    import QtQuick
    import QtQuick.Window
    import QtMultimedia
    import Qt5Compat.GraphicalEffects

    // The background panel still owns parallax and the widget canvas. Keep the
    // previous image resident only while the next one decodes and animates.
    Item {
        id: deck
        required property string path
        required property string effect
        required property int durationMs
        property bool animate: true
        property string videoPath: ""
        property bool playVideo: true
        signal videoFailed()
        property bool blocked: false
        property bool waitingForApproval: false
        property bool strict: false
        property bool initialized: false
        property var front: null
        property var incoming: null
        property real progress: 1
        property string style: "none"
        readonly property bool hasImage: front !== null || (incoming !== null && incoming.ready)
        readonly property bool busy: motion.running
        property bool previewing: false
        clip: true

        function urlFor(value) {
            if (value.startsWith("file://")) return value
            if (!value.startsWith("/")) return value
            return "file://" + value.split("/").map(encodeURIComponent).join("/")
        }
        function clear() {
            motion.stop()
            previewing = false
            incoming = null
            front = null
            first.picture = ""
            second.picture = ""
            progress = 1
        }
        function finish() {
            motion.stop()
            progress = 1
            if (previewing) {
                previewing = false
                return
            }
            if (!incoming || !incoming.ready) return
            const outgoing = front
            front = incoming
            incoming = null
            if (outgoing) outgoing.picture = ""
        }
        function reveal() {
            style = effect === "circle" && GraphicsInfo.api === GraphicsInfo.Software ? "wipe" : effect
            if (!animate || style === "none" || durationMs <= 0) {
                finish()
                return
            }
            progress = 0
            motion.duration = Math.max(200, Math.min(2000, durationMs))
            motion.restart()
        }
        function preview() {
            if (!front || incoming || blocked || waitingForApproval || !animate) return
            motion.stop()
            previewing = true
            reveal()
        }
        function loaded(frame) {
            if (frame !== incoming || frame.picture !== path || blocked || waitingForApproval) return
            if (frame.failed) {
                incoming = null
                frame.picture = ""
                return
            }
            if (!frame.ready || motion.running) return
            if (!front) finish()
            else reveal()
        }
        function refresh() {
            if (!initialized) return
            if (!path || blocked) {
                clear()
                return
            }
            if (motion.running) finish()
            if (incoming) {
                const cancelled = incoming
                incoming = null
                cancelled.picture = ""
            }
            if (waitingForApproval || front?.picture === path) return
            incoming = (front === first ? second : first)
            incoming.picture = path
            Qt.callLater(checkReady)
        }
        function checkReady() { if (incoming) loaded(incoming) }
        onAnimateChanged: if (!animate && motion.running) finish()
        onBlockedChanged: {
            if (blocked && initialized) clear()
            Qt.callLater(refresh)
        }
        onStrictChanged: {
            if (strict && initialized) clear()
            Qt.callLater(refresh)
        }
        onPathChanged: Qt.callLater(refresh)
        onWaitingForApprovalChanged: Qt.callLater(refresh)
        Component.onCompleted: {
            initialized = true
            Qt.callLater(refresh)
        }
        NumberAnimation {
            id: motion
            target: deck
            property: "progress"
            from: 0
            to: 1
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.22, 0.7, 0.18, 1, 1, 1]
            onFinished: deck.finish()
        }
        Rectangle {
            anchors.fill: parent
            color: "#151820"
            visible: deck.previewing
        }
        component Frame: Item {
            id: frame
            property string picture: ""
            readonly property bool ready: surface.status === Image.Ready
            readonly property bool failed: surface.status === Image.Error
            readonly property bool arriving: deck.previewing ? deck.front === frame : deck.incoming === frame
            readonly property real amount: arriving ? deck.progress : 1
            readonly property bool circular: arriving && deck.style === "circle" && amount < 1
            z: arriving ? 2 : 1
            visible: ready && (deck.front === frame || arriving)
            width: deck.width * (arriving && deck.style === "wipe" ? amount : 1)
            height: deck.height
            clip: arriving && deck.style === "wipe"
            x: arriving && deck.style === "slide" ? Math.round(deck.width * (1 - amount)) : 0
            opacity: (deck.style === "fade" || deck.style === "zoom") ? amount : 1
            layer.enabled: circular
            layer.effect: OpacityMask {
                maskSource: Item {
                    width: frame.width
                    height: frame.height
                    Rectangle {
                        anchors.centerIn: parent
                        width: (Math.sqrt(parent.width * parent.width + parent.height * parent.height) + 4) * frame.amount
                        height: width
                        radius: width / 2
                        antialiasing: true
                        color: "white"
                    }
                }
            }
            Image {
                id: surface
                width: deck.width
                height: deck.height
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                autoTransform: true
                cache: false
                smooth: true
                source: frame.picture ? deck.urlFor(frame.picture) : ""
                scale: deck.style === "zoom" ? 1 + (1 - frame.amount) * 0.115 : 1
                onStatusChanged: Qt.callLater(deck.checkReady)
            }
            // Start the decoder only after the screened poster has taken its place.
            Loader {
                id: live
                width: deck.width
                height: deck.height
                active: deck.videoPath.length > 0 && deck.front === frame && frame.ready
                    && frame.picture === deck.path && !deck.waitingForApproval && !deck.blocked
                    && deck.animate && deck.playVideo && !deck.previewing
                sourceComponent: VideoOutput {
                    id: movie
                    fillMode: VideoOutput.PreserveAspectCrop
                    // Keep the poster underneath until the decoder supplies video.
                    opacity: sourceRect.width > 0 && player.playbackState === MediaPlayer.PlayingState ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                    MediaPlayer {
                        id: player
                        source: deck.urlFor(deck.videoPath)
                        loops: MediaPlayer.Infinite
                        audioOutput: null
                        videoOutput: movie
                        onErrorOccurred: (error, message) => {
                            console.warn("Wallpaper playback:",message)
                            deck.videoFailed()
                        }
                        Component.onCompleted: play()
                        Component.onDestruction: stop()
                    }
                }
            }
        }
        Frame { id: first }
        Frame { id: second }
    }
  '';
  motionPatch = pkgs.writeText "end4-wallpaper-motion.patch" ''
    --- a/ii/modules/common/Config.qml
    +++ b/ii/modules/common/Config.qml
    @@ -211,6 +211,9 @@
                         }
                     }
                     property bool hideExplicitWallpapers: true
    +                property bool perWallpaper: true
    +                property string transitionStyle: "circle"
    +                property int transitionDuration: 800
                     property bool rotationEnabled: true
                     property bool rotationWallhaven: true
                     property int rotationMinutes: 30
    --- a/ii/modules/settings/BackgroundConfig.qml
    +++ b/ii/modules/settings/BackgroundConfig.qml
    @@ -1,11 +1,96 @@
     import QtQuick
     import QtQuick.Layouts
    +import Quickshell
    +import Quickshell.Io
     import qs.services
     import qs.modules.common
     import qs.modules.common.widgets
     
     ContentPage {
         forceWidth: true
    +
    +    ContentSection {
    +        id: wallpaperProfiles
    +        title: Translation.tr("Wallpaper transitions and profiles")
    +        icon: "transition_fade"
    +        property string feedback: ""
    +        Process {
    +            id: profileSave
    +            command: ["end4-wallpaper-profile", "save"]
    +            onExited: (code, status) => {
    +                wallpaperProfiles.feedback = code === 0 ? Translation.tr("Profile saved") : Translation.tr("Could not save this profile")
    +                clearFeedback.restart()
    +            }
    +        }
    +        Timer {
    +            id: clearFeedback
    +            interval: 2400
    +            onTriggered: wallpaperProfiles.feedback = ""
    +        }
    +        Timer {
    +            id: flushSelection
    +            interval: 180
    +            property bool save: false
    +            onTriggered: {
    +                if (save) profileSave.running = true
    +                else Quickshell.execDetached(["qs", "-c", "ii", "ipc", "call", "wallpapers", "previewTransition"])
    +            }
    +        }
    +        ConfigSwitch {
    +            buttonIcon: "collections"
    +            text: Translation.tr("Remember settings for each wallpaper")
    +            checked: Config.options.background.perWallpaper
    +            onCheckedChanged: Config.options.background.perWallpaper = checked
    +        }
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.WordWrap
    +            text: Config.options.background.perWallpaper
    +                ? Translation.tr("Switching saves this wallpaper’s transition, colors, light or dark mode, widgets, clock, bar, dock and effects. Select it again to restore them.")
    +                : Translation.tr("Use the same settings for all wallpapers. Saved profiles are kept.")
    +        }
    +        ConfigSelectionArray {
    +            currentValue: Config.options.background.transitionStyle
    +            onSelected: choice => Config.options.background.transitionStyle = choice
    +            options: [
    +                {value: "circle", displayName: Translation.tr("Circle")},
    +                {value: "wipe", displayName: Translation.tr("Wipe")},
    +                {value: "slide", displayName: Translation.tr("Slide")},
    +                {value: "fade", displayName: Translation.tr("Fade")},
    +                {value: "zoom", displayName: Translation.tr("Zoom")},
    +                {value: "none", displayName: Translation.tr("Instant")}
    +            ]
    +        }
    +        ConfigSpinBox {
    +            icon: "timer"
    +            text: Translation.tr("Transition duration (ms)")
    +            enabled: Config.options.background.transitionStyle !== "none"
    +            value: Config.options.background.transitionDuration
    +            from: 200
    +            to: 2000
    +            stepSize: 50
    +            onValueChanged: Config.options.background.transitionDuration = value
    +        }
    +        RowLayout {
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Preview")
    +                materialIcon: "play_arrow"
    +                enabled: Config.options.background.transitionStyle !== "none" && !flushSelection.running
    +                onClicked: { flushSelection.save = false; flushSelection.restart() }
    +            }
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Save profile")
    +                materialIcon: "save"
    +                enabled: Config.options.background.perWallpaper && !profileSave.running && !flushSelection.running
    +                onClicked: { flushSelection.save = true; flushSelection.restart() }
    +            }
    +        }
    +        StyledText {
    +            visible: wallpaperProfiles.feedback.length > 0
    +            text: wallpaperProfiles.feedback
    +        }
    +    }
    +
     
         ContentSection {
             icon: "sync_alt"
    --- a/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    +++ b/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    @@ -15,6 +15,8 @@
         readonly property int columns: Math.max(1, Math.min(4, Math.floor(gridDisplayRegion.width / 202)))
         property real previewCellAspectRatio: 4 / 3
         property bool useDarkMode: Appearance.m3colors.darkmode
    +    property bool overrideMode: false
    +    readonly property var chosenMode: overrideMode ? useDarkMode : null
     
         readonly property var filteredEntries: {
             const query = (filterField?.text ?? "").trim().toLocaleLowerCase()
    @@ -28,7 +30,7 @@
     
         function chooseRandom() {
             if (!Wallpapers.effectiveDirectory || Wallpapers.scanning) return
    -        Wallpapers.randomFromCurrentFolder(root.useDarkMode, filterField.text)
    +        Wallpapers.randomFromCurrentFolder(root.chosenMode, filterField.text)
         }
     
         Connections {
    @@ -51,7 +53,7 @@
     
         function selectWallpaperPath(filePath) {
             if (filePath && filePath.length > 0) {
    -            Wallpapers.select(filePath, root.useDarkMode);
    +            Wallpapers.select(filePath, root.chosenMode);
             }
         }
     
    @@ -419,11 +421,11 @@
                                     visible: !Config.options.background.hideExplicitWallpapers
                                     implicitWidth: height
                                     onClicked: {
    -                                    Wallpapers.openFallbackPicker(root.useDarkMode);
    +                                    Wallpapers.openFallbackPicker(root.chosenMode);
                                         GlobalStates.wallpaperSelectorOpen = false;
                                     }
                                     altAction: () => {
    -                                    Wallpapers.openFallbackPicker(root.useDarkMode);
    +                                    Wallpapers.openFallbackPicker(root.chosenMode);
                                         GlobalStates.wallpaperSelectorOpen = false;
                                         Config.options.wallpaperSelector.useSystemFileDialog = true;
                                     }
    @@ -447,10 +449,10 @@
     
                                 IconToolbarButton {
                                     implicitWidth: height
    -                                onClicked: root.useDarkMode = !root.useDarkMode
    +                                onClicked: { root.overrideMode = true; root.useDarkMode = !root.useDarkMode }
                                     text: root.useDarkMode ? "dark_mode" : "light_mode"
                                     StyledToolTip {
    -                                    text: Translation.tr("Apply light or dark mode when you choose a wallpaper")
    +                                    text: Translation.tr("Override the saved light or dark mode for this selection")
                                     }
                                 }
     
    --- a/ii/services/Wallpapers.qml
    +++ b/ii/services/Wallpapers.qml
    @@ -38,6 +38,7 @@
         property real thumbnailGenerationProgress: 0
     
         signal changed()
    +    signal previewTransitionRequested()
         signal thumbnailGenerated(directory: string)
         signal thumbnailGeneratedFile(filePath: string)
     
    @@ -135,22 +136,26 @@
     
         function load () {} // For forcing initialization
         
    -    function openFallbackPicker(darkMode = Appearance.m3colors.darkmode) {
    +    function openFallbackPicker(darkMode = null) {
             if (root.filterEnabled) { GlobalStates.wallpaperSelectorOpen = true; return }
    -        Quickshell.execDetached([Directories.wallpaperSwitchScriptPath, "--mode", darkMode ? "dark" : "light"]);
    -    }
    -
    -    function apply(path, darkMode = Appearance.m3colors.darkmode) {
    +        const args = [Directories.wallpaperSwitchScriptPath]
    +        if (typeof darkMode === "boolean") args.push("--mode", darkMode ? "dark" : "light")
    +        Quickshell.execDetached(args)
    +    }
    +
    +    function apply(path, darkMode = null) {
             if (!path || path.length === 0) return;
    -        Quickshell.execDetached([Directories.wallpaperSwitchScriptPath, "--mode", darkMode ? "dark" : "light", "--image", path]);
    +        const args = [Directories.wallpaperSwitchScriptPath, "--image", path]
    +        if (typeof darkMode === "boolean") args.push("--mode", darkMode ? "dark" : "light")
    +        Quickshell.execDetached(args)
             root.changed()
         }
     
         Process {
             id: selectProc
             property string filePath: ""
    -        property bool darkMode: Appearance.m3colors.darkmode
    -        function select(filePath, darkMode = Appearance.m3colors.darkmode) {
    +        property var darkMode: null
    +        function select(filePath, darkMode = null) {
                 selectProc.filePath = filePath
                 selectProc.darkMode = darkMode
                 selectProc.exec(["test", "-d", root.localPath(filePath)])
    @@ -164,13 +169,13 @@
             }
         }
     
    -    function select(filePath, darkMode = Appearance.m3colors.darkmode) {
    +    function select(filePath, darkMode = null) {
             selectProc.select(filePath, darkMode);
         }
     
    -    function randomFromCurrentFolder(darkMode = Appearance.m3colors.darkmode, query = "") {
    +    function randomFromCurrentFolder(darkMode = null, query = "") {
             if (!folderShuffle.running && root.effectiveDirectory)
    -            folderShuffle.exec(["end4-random-wallpaper", "folder", root.effectiveDirectory, query, darkMode ? "dark" : "light"])
    +            folderShuffle.exec(["end4-random-wallpaper", "folder", root.effectiveDirectory, query, typeof darkMode !== "boolean" ? "" : darkMode ? "dark" : "light"])
         }
     
         readonly property bool randomBusy: folderShuffle.running
    @@ -279,6 +284,7 @@
         IpcHandler {
             target: "wallpapers"
             function openPicker(): void { GlobalStates.wallpaperSelectorOpen = true }
    +        function previewTransition(): void { root.previewTransitionRequested() }
     
             function apply(path: string): void {
                 root.apply(path);
    --- a/ii/modules/ii/background/Background.qml
    +++ b/ii/modules/ii/background/Background.qml
    @@ -99,12 +99,16 @@
     
             // Wallpaper zoom scale
             function updateZoomScale() {
    +            if (getWallpaperSizeProc.running || !bgRoot.wallpaperPath) return;
                 getWallpaperSizeProc.path = bgRoot.wallpaperPath;
                 getWallpaperSizeProc.running = true;
             }
             Process {
                 id: getWallpaperSizeProc
                 property string path: bgRoot.wallpaperPath
    +            onExited: (code, status) => {
    +                if (path !== bgRoot.wallpaperPath) Qt.callLater(bgRoot.updateZoomScale)
    +            }
                 command: ["magick", "identify", "-format", "%w %h", path]
                 stdout: StdioCollector {
                     id: wallpaperSizeOutputCollector
    @@ -112,6 +116,7 @@
                         const output = wallpaperSizeOutputCollector.text;
                         const [width, height] = output.split(" ").map(Number);
                         const [screenWidth, screenHeight] = [bgRoot.screen.width, bgRoot.screen.height];
    +                    if (!(width > 0 && height > 0 && Number.isFinite(width) && Number.isFinite(height))) return
                         bgRoot.wallpaperWidth = width;
                         bgRoot.wallpaperHeight = height;
     
    @@ -128,12 +133,20 @@
                 anchors.fill: parent
     
                 // Wallpaper
    -            StyledImage {
    +            End4Wallpaper {
                     id: wallpaper
    -                visible: opacity > 0 && !blurLoader.active
    -                opacity: (status === Image.Ready && !bgRoot.wallpaperIsVideo) ? 1 : 0
    -                cache: false
    -                smooth: false
    +                visible: hasImage && !blocked && !blurLoader.active
    +                blocked: bgRoot.wallpaperSafetyTriggered || bgRoot.wallpaperIsVideo
    +                path: bgRoot.wallpaperPath
    +                effect: Config.options.background.transitionStyle
    +                durationMs: Config.options.background.transitionDuration
    +                strict: Config.options.background.hideExplicitWallpapers
    +                waitingForApproval: strict && Wallpapers.approvedCurrentImage !== path
    +                animate: !GlobalStates.screenLocked
    +                Connections {
    +                    target: Wallpapers
    +                    function onPreviewTransitionRequested() { wallpaper.preview() }
    +                }
     
                     property int workspaceIndex: (bgRoot.monitor.activeWorkspace?.id ?? 1) - 1
                     property real middleFraction: 0.5
    @@ -180,8 +193,6 @@
                         return - bgRoot.parallaxTotalPixelsY * usedFractionY;
                     }
     
    -                source: bgRoot.wallpaperSafetyTriggered ? "" : bgRoot.wallpaperPath
    -                fillMode: Image.PreserveAspectCrop
                     Behavior on x {
                         NumberAnimation {
                             duration: 600
    --- a/ii/modules/waffle/background/WaffleBackground.qml
    +++ b/ii/modules/waffle/background/WaffleBackground.qml
    @@ -37,10 +37,21 @@
             }
             color: "transparent"
     
    -        StyledImage {
    +        End4Wallpaper {
    +            id: wallpaper
                 anchors.fill: parent
    -            source: Config.options.background.wallpaperPath
    -            fillMode: Image.PreserveAspectCrop
    +            path: Config.options.background.wallpaperPath
    +            blocked: /\.(mp4|webm|mkv|mov|avi)$/i.test(path)
    +            visible: hasImage && !blocked
    +            effect: Config.options.background.transitionStyle
    +            durationMs: Config.options.background.transitionDuration
    +            strict: Config.options.background.hideExplicitWallpapers
    +            waitingForApproval: strict && Wallpapers.approvedCurrentImage !== path
    +            animate: !GlobalStates.screenLocked
    +            Connections {
    +                target: Wallpapers
    +                function onPreviewTransitionRequested() { wallpaper.preview() }
    +            }
             }
         }
     }
    --- a/ii/scripts/colors/switchwall.sh
    +++ b/ii/scripts/colors/switchwall.sh
    @@ -111,6 +111,7 @@
     
     set_wallpaper_path() {
         local path="$1"
    +    if [[ "$profile_selected" == 1 ]]; then return 0; fi
         if [ -f "$SHELL_CONFIG_FILE" ]; then
             jq --arg path "$path" '.background.wallpaperPath = $path' "$SHELL_CONFIG_FILE" > "$SHELL_CONFIG_FILE.tmp" && mv "$SHELL_CONFIG_FILE.tmp" "$SHELL_CONFIG_FILE"
         fi
    @@ -215,6 +216,11 @@
             fi
         fi
     
    +    # A restored custom accent changes the palette, never the selected image.
    +    if [[ "$profile_selected" == 1 && "$profile_accent" =~ ^#?[A-Fa-f0-9]{6}$ ]]; then
    +        matugen_args=(--source-color-index 0 color hex "$profile_accent")
    +        generate_colors_material_args=(--color "$profile_accent")
    +    fi
         # Determine mode if not set
         if [[ -z "$mode_flag" ]]; then
             current_mode=$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null | tr -d "'")
    @@ -350,14 +356,27 @@
             notify-send "Wallpaper" "This image was hidden by your wallpaper filter."
             return 1
         fi
    +    local profile_selected=0 profile_accent=""
         if [[ -n "$imgpath" && -z "$noswitch_flag" ]]; then
    -        set_accent_color ""
    +        [[ "$imgpath" == /* ]] || imgpath="$PWD/$imgpath"
    +        [[ -f "$imgpath" ]] || return 1
    +        # The wrapper holds the wallpaper lock. Commit the target and its
    +        # settings together only after it has passed the wallpaper filter.
    +        mode_flag=$(end4-wallpaper-profile switch "$imgpath" "$mode_flag") || {
    +            notify-send "Wallpaper" "Could not load this wallpaper profile."
    +            return 1
    +        }
    +        profile_selected=1
    +        profile_accent=$(get_accent_color_from_config)
    +        type_flag=$(get_type_from_config)
             color_flag=""
             color=""
         fi
     
         # If mode_flag is dark or light, try to find a variant with that mode suffix
    -    if [[ "$mode_flag" == "dark" || "$mode_flag" == "light" ]]; then
    +    # Explicit selections use their own path. A mode-only change can still
    +    # select a paired light or dark variant of the active wallpaper.
    +    if [[ "$profile_selected" == 0 && ( "$mode_flag" == "dark" || "$mode_flag" == "light" ) ]]; then
             # Get directory, filename without extension, and extension
             local imgdir="$(dirname "$imgpath")"
             local imgbase="$(basename "$imgpath")"
  '';

  videoPatch = pkgs.writeText "end4-video.patch" ''
    --- a/ii/modules/common/Config.qml
    +++ b/ii/modules/common/Config.qml
    @@ -211,6 +211,8 @@
                         }
                     }
                     property bool hideExplicitWallpapers: true
    +                property bool pauseVideo: false
    +                property bool holdVideo: true
                     property bool perWallpaper: true
                     property string transitionStyle: "circle"
                     property int transitionDuration: 800
    --- a/ii/modules/settings/BackgroundConfig.qml
    +++ b/ii/modules/settings/BackgroundConfig.qml
    @@ -8,6 +8,34 @@
     
     ContentPage {
         forceWidth: true
    +
    +    ContentSection {
    +        title: Translation.tr("Video wallpaper")
    +        icon: "movie"
    +        RippleButtonWithIcon {
    +            mainText: Translation.tr("Choose a video")
    +            materialIcon: "video_library"
    +            onClicked: Quickshell.execDetached(["qs", "-c", "ii", "ipc", "call", "wallpapers", "openVideos"])
    +        }
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.WordWrap
    +            text: Translation.tr("Local MP4, WebM, MKV, MOV and AVI clips loop silently. The lock screen uses a still frame. For best results use H.264 MP4. The wallpaper filter checks sample frames and can miss content between them.")
    +        }
    +        ConfigSwitch {
    +            buttonIcon: "pause_circle"
    +            text: Translation.tr("Pause video and show its still frame")
    +            checked: Config.options.background.pauseVideo
    +            onCheckedChanged: Config.options.background.pauseVideo = checked
    +        }
    +        ConfigSwitch {
    +            buttonIcon: "repeat"
    +            text: Translation.tr("Keep this video until I choose another wallpaper")
    +            checked: Config.options.background.holdVideo
    +            onCheckedChanged: Config.options.background.holdVideo = checked
    +        }
    +    }
    +
     
         ContentSection {
             id: wallpaperProfiles
    --- a/ii/modules/settings/QuickConfig.qml
    +++ b/ii/modules/settings/QuickConfig.qml
    @@ -151,7 +151,11 @@
                         id: wallpaperPreview
                         anchors.fill: parent
                         fillMode: Image.PreserveAspectCrop
    -                    source: Config.options.background.hideExplicitWallpapers ? Wallpapers.approvedCurrentImage : Config.options.background.wallpaperPath
    +                    source: {
    +                        if (Wallpapers.filterEnabled && Wallpapers.approvedCurrentImage !== Wallpapers.currentImage) return ""
    +                        const path = Wallpapers.currentIsVideo ? Config.options.background.thumbnailPath : Wallpapers.currentImage
    +                        return path.startsWith("/") ? "file://" + path.split("/").map(encodeURIComponent).join("/") : path
    +                    }
                         cache: false
                         layer.enabled: true
                         layer.effect: OpacityMask {
    --- a/ii/services/Wallpapers.qml
    +++ b/ii/services/Wallpapers.qml
    @@ -30,8 +30,8 @@
         }
         property url defaultFolder: root.folderUrl(`''${Directories.pictures}/Wallpapers`)
         property alias folderModel: folderModel // Expose for direct binding when needed
    -    readonly property list<string> extensions: [ // TODO: add videos
    -        "jpg", "jpeg", "png", "webp", "avif", "bmp", "svg"
    +    readonly property list<string> extensions: [
    +        "jpg", "jpeg", "png", "webp", "avif", "bmp", "svg", "mp4", "webm", "mov", "mkv", "avi"
         ]
         readonly property list<string> wallpapers: root.visibleEntries.filter(entry => !entry.fileIsDir).map(entry => entry.filePath)
         readonly property bool thumbnailGenerationRunning: thumbgenProc.running
    @@ -96,6 +96,7 @@
             }
         }
         // Also check the active wallpaper when the filter is enabled mid-session.
    +    readonly property bool currentIsVideo: /\.(mp4|webm|mkv|mov|avi)$/i.test(currentImage)
         readonly property string currentImage: Config.options.background.wallpaperPath
         function checkCurrent() {
             root.approvedCurrentImage = ""
    @@ -284,6 +285,11 @@
         IpcHandler {
             target: "wallpapers"
             function openPicker(): void { GlobalStates.wallpaperSelectorOpen = true }
    +        function openVideos(): void {
    +            GlobalStates.wallpaperSelectorOpen = true
    +            if (Directories.videos) root.setDirectory(Directories.videos)
    +            root.scheduleScan()
    +        }
             function previewTransition(): void { root.previewTransitionRequested() }
     
             function apply(path: string): void {
    --- a/ii/modules/ii/wallpaperSelector/WallpaperDirectoryItem.qml
    +++ b/ii/modules/ii/wallpaperSelector/WallpaperDirectoryItem.qml
    @@ -11,7 +11,9 @@
         id: root
         required property var fileModelData
         property bool isDirectory: fileModelData.fileIsDir
    -    property bool useThumbnail: !isDirectory && /\.(jpe?g|png|bmp|webp|avif|svg)$/i.test(fileModelData.fileName)
    +    readonly property string previewPath: fileModelData.posterPath || fileModelData.filePath
    +    readonly property bool video: !!fileModelData.posterPath
    +    property bool useThumbnail: video || !isDirectory && /\.(jpe?g|png|bmp|webp|avif|svg)$/i.test(fileModelData.fileName)
     
         property alias colBackground: background.color
         property alias colText: wallpaperItemName.color
    @@ -61,7 +63,7 @@
                         active: root.useThumbnail
                         // visibleEntries contains only the results allowed by the current policy.
                         sourceComponent: Image {
    -                        source: "file://" + root.fileModelData.filePath.split("/").map(encodeURIComponent).join("/")
    +                        source: "file://" + root.previewPath.split("/").map(encodeURIComponent).join("/")
                             sourceSize.width: Math.max(1, Math.ceil(thumbnailImageLoader.width * Screen.devicePixelRatio))
                             sourceSize.height: Math.max(1, Math.ceil(thumbnailImageLoader.height * Screen.devicePixelRatio))
                             asynchronous: true
    @@ -94,7 +96,7 @@
                     Behavior on color {
                         animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
                     }
    -                text: fileModelData.fileName
    +                text: (root.video ? "▶  " : "") + fileModelData.fileName
                 }
             }
         }
    --- a/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    +++ b/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    @@ -339,10 +339,10 @@
                             horizontalAlignment: Text.AlignHCenter
                             wrapMode: Text.Wrap
                             visible: root.filteredEntries.length === 0
    -                        text: Wallpapers.scanning ? Translation.tr("Checking wallpapers…")
    +                        text: Wallpapers.scanning ? Translation.tr("Checking images and videos…")
                                 : Wallpapers.scanFailed ? Translation.tr("Cannot read this folder. Choose another folder.")
                                 : filterField.text.trim().length ? Translation.tr("No matches. Clear the search to see all pictures.")
    -                            : Wallpapers.filterEnabled ? Translation.tr("No screened pictures here. Try the Wallpapers folder.")
    +                            : Wallpapers.filterEnabled ? Translation.tr("No screened images or videos here. Try another folder.")
                                 : Translation.tr("No wallpapers to show")
                         }
     
    --- a/ii/modules/common/Appearance.qml
    +++ b/ii/modules/common/Appearance.qml
    @@ -19,8 +19,11 @@
         ColorQuantizer {
             id: wallColorQuant
             property string wallpaperPath: Config.options.background.wallpaperPath
    -        property bool wallpaperIsVideo: wallpaperPath.endsWith(".mp4") || wallpaperPath.endsWith(".webm") || wallpaperPath.endsWith(".mkv") || wallpaperPath.endsWith(".avi") || wallpaperPath.endsWith(".mov")
    -        source: Qt.resolvedUrl(wallpaperIsVideo ? Config.options.background.thumbnailPath : Config.options.background.wallpaperPath)
    +        property bool wallpaperIsVideo: /\.(mp4|webm|mkv|mov|avi)$/i.test(wallpaperPath)
    +        source: {
    +            const path = wallpaperIsVideo ? Config.options.background.thumbnailPath : wallpaperPath
    +            return path.startsWith("/") ? "file://" + path.split("/").map(encodeURIComponent).join("/") : Qt.resolvedUrl(path)
    +        }
             depth: 0 // 2^0 = 1 color
             rescaleSize: 10
         }
    --- a/ii/modules/ii/background/Background.qml
    +++ b/ii/modules/ii/background/Background.qml
    @@ -40,11 +40,11 @@
             property int workspaceChunkSize: Config?.options.bar.workspaces.shown ?? 10
             property int totalWorkspaces: Math.ceil(lastWorkspaceId / workspaceChunkSize) * workspaceChunkSize
             // Wallpaper
    -        property bool wallpaperIsVideo: Config.options.background.wallpaperPath.endsWith(".mp4") || Config.options.background.wallpaperPath.endsWith(".webm") || Config.options.background.wallpaperPath.endsWith(".mkv") || Config.options.background.wallpaperPath.endsWith(".avi") || Config.options.background.wallpaperPath.endsWith(".mov")
    +        property bool wallpaperIsVideo: Wallpapers.currentIsVideo
             property string wallpaperPath: wallpaperIsVideo ? Config.options.background.thumbnailPath : Config.options.background.wallpaperPath
             property bool wallpaperSafetyTriggered: {
                 const enabled = Config.options.workSafety.enable.wallpaper;
    -            const sensitiveWallpaper = (CF.StringUtils.stringListContainsSubstring(wallpaperPath.toLowerCase(), Config.options.workSafety.triggerCondition.fileKeywords));
    +            const sensitiveWallpaper = (CF.StringUtils.stringListContainsSubstring(Config.options.background.wallpaperPath.toLowerCase(), Config.options.workSafety.triggerCondition.fileKeywords));
                 const sensitiveNetwork = (CF.StringUtils.stringListContainsSubstring(Network.networkName.toLowerCase(), Config.options.workSafety.triggerCondition.networkNameKeywords));
                 return enabled && sensitiveWallpaper && sensitiveNetwork;
             }
    @@ -84,7 +84,7 @@
                 right: true
             }
             color: {
    -            if (!bgRoot.wallpaperSafetyTriggered || bgRoot.wallpaperIsVideo)
    +            if (!bgRoot.wallpaperSafetyTriggered)
                     return "transparent";
                 return CF.ColorUtils.mix(Appearance.colors.colLayer0, Appearance.colors.colPrimary, 0.75);
             }
    @@ -136,12 +136,15 @@
                 End4Wallpaper {
                     id: wallpaper
                     visible: hasImage && !blocked && !blurLoader.active
    -                blocked: bgRoot.wallpaperSafetyTriggered || bgRoot.wallpaperIsVideo
    +                blocked: bgRoot.wallpaperSafetyTriggered
    +                videoPath: bgRoot.wallpaperIsVideo ? Wallpapers.currentImage : ""
    +                playVideo: bgRoot.visible && !bgRoot.activeWorkspaceWithFullscreen && !Config.options.background.pauseVideo
    +                onVideoFailed: Quickshell.execDetached(["notify-send","Wallpaper","Video could not play. Showing its still frame. Try H.264 MP4."])
                     path: bgRoot.wallpaperPath
                     effect: Config.options.background.transitionStyle
                     durationMs: Config.options.background.transitionDuration
                     strict: Config.options.background.hideExplicitWallpapers
    -                waitingForApproval: strict && Wallpapers.approvedCurrentImage !== path
    +                waitingForApproval: strict && Wallpapers.approvedCurrentImage !== Wallpapers.currentImage
                     animate: !GlobalStates.screenLocked
                     Connections {
                         target: Wallpapers
    --- a/ii/modules/waffle/background/WaffleBackground.qml
    +++ b/ii/modules/waffle/background/WaffleBackground.qml
    @@ -40,13 +40,17 @@
             End4Wallpaper {
                 id: wallpaper
                 anchors.fill: parent
    -            path: Config.options.background.wallpaperPath
    -            blocked: /\.(mp4|webm|mkv|mov|avi)$/i.test(path)
    +            path: Wallpapers.currentIsVideo ? Config.options.background.thumbnailPath : Wallpapers.currentImage
    +            videoPath: Wallpapers.currentIsVideo ? Wallpapers.currentImage : ""
    +            readonly property var monitor: Hyprland.monitorFor(panelRoot.modelData)
    +            readonly property bool fullscreen: Hyprland.workspaces.values.some(ws => ws.active && ws.monitor?.name === monitor?.name && ws.toplevels.values.some(t => t.wayland?.fullscreen))
    +            playVideo: panelRoot.visible && !fullscreen && !Config.options.background.pauseVideo
    +            onVideoFailed: Quickshell.execDetached(["notify-send","Wallpaper","Video could not play. Showing its still frame. Try H.264 MP4."])
                 visible: hasImage && !blocked
                 effect: Config.options.background.transitionStyle
                 durationMs: Config.options.background.transitionDuration
                 strict: Config.options.background.hideExplicitWallpapers
    -            waitingForApproval: strict && Wallpapers.approvedCurrentImage !== path
    +            waitingForApproval: strict && Wallpapers.approvedCurrentImage !== Wallpapers.currentImage
                 animate: !GlobalStates.screenLocked
                 Connections {
                     target: Wallpapers
    --- a/ii/scripts/colors/switchwall.sh
    +++ b/ii/scripts/colors/switchwall.sh
    @@ -89,38 +89,17 @@
         fi
     }
     
    -CUSTOM_DIR="$XDG_CONFIG_HOME/hypr/custom"
    -RESTORE_SCRIPT_DIR="$CUSTOM_DIR/scripts"
    -RESTORE_SCRIPT="$RESTORE_SCRIPT_DIR/__restore_video_wallpaper.sh"
    -THUMBNAIL_DIR="$RESTORE_SCRIPT_DIR/mpvpaper_thumbnails"
    -VIDEO_OPTS="no-audio loop hwdec=auto scale=bilinear interpolation=no video-sync=display-resample panscan=1.0 video-scale-x=1.0 video-scale-y=1.0 video-align-x=0.5 video-align-y=0.5 load-scripts=no"
    -
     is_video() {
         local extension="''${1##*.}"
         extension="''${extension,,}"
         [[ "$extension" == "mp4" || "$extension" == "webm" || "$extension" == "mkv" || "$extension" == "avi" || "$extension" == "mov" ]] && return 0 || return 1
     }
    -
    -kill_existing_mpvpaper() {
    -    pkill -u "$UID" -x mpvpaper || true
    -}
    -
    -# The NixOS service reads the path from JSON. Never generate commands from filenames.
    -create_restore_script() { :; }
    -remove_restore() { :; }
     
     set_wallpaper_path() {
         local path="$1"
         if [[ "$profile_selected" == 1 ]]; then return 0; fi
         if [ -f "$SHELL_CONFIG_FILE" ]; then
             jq --arg path "$path" '.background.wallpaperPath = $path' "$SHELL_CONFIG_FILE" > "$SHELL_CONFIG_FILE.tmp" && mv "$SHELL_CONFIG_FILE.tmp" "$SHELL_CONFIG_FILE"
    -    fi
    -}
    -
    -set_thumbnail_path() {
    -    local path="$1"
    -    if [ -f "$SHELL_CONFIG_FILE" ]; then
    -        jq --arg path "$path" '.background.thumbnailPath = $path' "$SHELL_CONFIG_FILE" > "$SHELL_CONFIG_FILE.tmp" && mv "$SHELL_CONFIG_FILE.tmp" "$SHELL_CONFIG_FILE"
         fi
     }
     
    @@ -140,7 +119,7 @@
         # Start Gemini auto-categorization if enabled
         aiStylingEnabled=$(jq -r '.background.widgets.clock.cookie.aiStyling' "$SHELL_CONFIG_FILE")
         if [[ "$aiStylingEnabled" == "true" ]]; then
    -        categorize_wallpaper "$imgpath" &
    +        categorize_wallpaper "''${video_poster:-$imgpath}" &
         fi
     
         read scale screenx screeny screensizey < <(hyprctl monitors -j | jq '.[] | select(.focused) | .scale, .x, .y, .height' | xargs)
    @@ -162,57 +141,14 @@
             fi
     
             check_and_prompt_upscale "$imgpath" &
    -        kill_existing_mpvpaper
    -
             if is_video "$imgpath"; then
    -            mkdir -p "$THUMBNAIL_DIR"
    -
    -            missing_deps=()
    -            if ! command -v mpvpaper &> /dev/null; then
    -                missing_deps+=("mpvpaper")
    -            fi
    -            if ! command -v ffmpeg &> /dev/null; then
    -                missing_deps+=("ffmpeg")
    -            fi
    -            if [ ''${#missing_deps[@]} -gt 0 ]; then
    -                echo "Missing deps: ''${missing_deps[*]}"
    -                notify-send "Video wallpaper unavailable" "Check the mpvpaper and ffmpeg packages."
    -                exit 0
    -            fi
    -
    -            # Set wallpaper path
    -            set_wallpaper_path "$imgpath"
    -
    -            # Set video wallpaper
    -            local video_path="$imgpath"
    -            monitors=$(hyprctl monitors -j | jq -r '.[] | .name')
    -            for monitor in $monitors; do
    -                mpvpaper -o "$VIDEO_OPTS" "$monitor" "$video_path" &
    -                sleep 0.1
    -            done
    -
    -            # Extract first frame for color generation
    -            thumbnail="$THUMBNAIL_DIR/$(basename "$imgpath").jpg"
    -            ffmpeg -y -i "$imgpath" -vframes 1 "$thumbnail" 2>/dev/null
    -
    -            # Set thumbnail path
    -            set_thumbnail_path "$thumbnail"
    -
    -            if [ -f "$thumbnail" ]; then
    -                matugen_args+=(image "$thumbnail")
    -                generate_colors_material_args=(--path "$thumbnail")
    -                create_restore_script "$video_path"
    -            else
    -                echo "Cannot create image to colorgen"
    -                remove_restore
    -                exit 1
    -            fi
    +            [[ -f "$video_poster" ]] || return 1
    +            matugen_args+=(image "$video_poster")
    +            generate_colors_material_args=(--path "$video_poster")
             else
                 matugen_args+=(image "$imgpath")
                 generate_colors_material_args=(--path "$imgpath")
    -            # Update wallpaper path in config
                 set_wallpaper_path "$imgpath"
    -            remove_restore
             fi
         fi
     
    @@ -352,7 +288,15 @@
             imgpath="$(kdialog --getopenfilename . --title 'Choose wallpaper')"
         fi
     
    -    if [[ -n "$imgpath" ]] && ! end4-wallpaper-filter check "$imgpath"; then
    +    local video_poster=""
    +    if [[ -n "$imgpath" ]] && is_video "$imgpath"; then
    +        [[ "$imgpath" == /* ]] || imgpath="$PWD/$imgpath"
    +        video_poster=$(end4-wallpaper-filter poster "$imgpath") || {
    +            notify-send "Video wallpaper" "Unsupported clip or a frame did not pass screening. Your wallpaper has been kept."
    +            return 1
    +        }
    +        [[ -s "$video_poster" ]] || return 1
    +    elif [[ -n "$imgpath" ]] && ! end4-wallpaper-filter check "$imgpath"; then
             notify-send "Wallpaper" "This image was hidden by your wallpaper filter."
             return 1
         fi
    @@ -362,7 +306,7 @@
             [[ -f "$imgpath" ]] || return 1
             # The wrapper holds the wallpaper lock. Commit the target and its
             # settings together only after it has passed the wallpaper filter.
    -        mode_flag=$(end4-wallpaper-profile switch "$imgpath" "$mode_flag") || {
    +        mode_flag=$(end4-wallpaper-profile switch "$imgpath" "$mode_flag" "$video_poster") || {
                 notify-send "Wallpaper" "Could not load this wallpaper profile."
                 return 1
             }
    @@ -376,7 +320,7 @@
         # If mode_flag is dark or light, try to find a variant with that mode suffix
         # Explicit selections use their own path. A mode-only change can still
         # select a paired light or dark variant of the active wallpaper.
    -    if [[ "$profile_selected" == 0 && ( "$mode_flag" == "dark" || "$mode_flag" == "light" ) ]]; then
    +    if [[ -z "$video_poster" && "$profile_selected" == 0 && ( "$explicit_mode" == "dark" || "$explicit_mode" == "light" ) ]]; then
             # Get directory, filename without extension, and extension
             local imgdir="$(dirname "$imgpath")"
             local imgbase="$(basename "$imgpath")"
    @@ -399,7 +343,7 @@
             fi
         fi
     
    -    type_flag=$(end4-palette-type "$type_flag" "$imgpath") || return 1
    +    type_flag=$(end4-palette-type "$type_flag" "''${video_poster:-$imgpath}") || return 1
         switch "$imgpath" "$mode_flag" "$type_flag" "$color_flag" "$color"
     }
     
  '';

  # On-demand sources use only public metadata until a clip is selected.
  videoSourceScript = pkgs.writeText "end4-video-source.py" ''
    """User-initiated video search. Only play complete, locally screened downloads."""
    import hashlib
    from functools import lru_cache
    import json
    import os
    from pathlib import Path
    import re
    import shutil
    import subprocess
    import sys
    import tempfile
    import time
    from urllib.error import HTTPError, URLError
    from urllib.parse import quote, urlencode, urlsplit
    from urllib.request import build_opener, HTTPRedirectHandler, Request

    MIB = 1024 * 1024
    LIMIT = 100 * MIB
    CACHE = Path(os.getenv("XDG_CACHE_HOME") or Path.home()/".cache")/"end4-video-source"
    AGENT = "End4VideoSource/1.0 (https://github.com/yousefosm25/hyprlan-dots; desktop wallpaper search)"
    STRICT = {**os.environ, "END4_STRICT_WALLPAPER": "1"}


    class Problem(Exception):
        pass


    class TooLarge(Problem):
        pass


    from html.parser import HTMLParser
    from urllib.parse import urljoin,unquote
    import random

    HOME="https://motionbgs.com/"
    STUDIO=Path(os.getenv("END4_ANIME_DIR") or "/no-asset")
    LOOP="afterglow-express"
    LABEL={"lofi":"Lo-fi","samurai":"Samurai","rain":"City lights","sakura":"Sakura"}
    TAGS={"lofi":"anime lofi lo-fi train cozy study sunset", "samurai":"anime sword samurai katana action warrior",
          "rain":"anime neon city tokyo rain cyberpunk night","sakura":"anime spring shrine japan sakura cherry blossom landscape"}
    # Public links to the publisher's HD files. No third-party clips bundled.
    CLIPS={
        LOOP:("afterglow-express","lofi",0),
        "5255": ("anime-train-at-sunset","lofi",2.2),
        "4193": ("blade-of-the-anime-samurai","samurai",10.2),
        "2555": ("anime-town-rainfall","rain",8.2),
        "3635": ("cherry-blossom-anime","sakura",1.7),
        "2886": ("cozy-room","lofi",6.1),
        "5645": ("samurai-girl-on-roof","samurai",6.3),
        "2556": ("rainy-nights-in-tokyo","rain",2.8),
        "2915": ("sakura-street","sakura",12.9),
        "9919": ("rooftop-anime-sunset","lofi",11),
        "4121": ("full-moon-samurai","samurai",2.2),
        "6849": ("night-railway","rain",2.1),
        "5842": ("sakura-with-full-moon","sakura",6.7),
        "3321": ("anime-train","lofi",2.8),
        "5868": ("girl-with-katana","samurai",3.4),
        "4557": ("cyberpunk-girl-urban-glow","rain",8),
        "5016": ("japanese-house","sakura",3.9),
        "3695": ("lofi-cafe-in-evening","lofi",1.4),
        "4424": ("green-lightning-katana-samurai","samurai",8.2),
        "2790": ("raining-village-in-japan","rain",16.2),
        "5656": ("torii-at-sunset","sakura",1),
        "2621": ("night-study-on-the-balcony","lofi",6.7),
        "3784": ("samurai-girl-in-the-rain","samurai",11.6),
        "3972": ("street-in-japan","rain",1.7),
        "5315": ("japanese-night-village","sakura",3.5),
        "119": ("living-room-anime","lofi",8),
        "2763": ("samurai-spirit-under-the-moon","samurai",3.4),
        "5772": ("cyberpunk-girl-playing-guitar","rain",2.6),
        "9383": ("pink-cherry-blossom","sakura",7.2),
        "8744": ("lofi-girl-summer-night-fireworks","lofi",8.9),
        "6637": ("crimson-moon-samurai","samurai",5.3),
        "280": ("cyberpunk-city3","rain",3.9),
        "7665": ("field-of-cherry-blossom","sakura",3.4),
        "5296": ("orange-train-at-sunset","lofi",3),
        "2971": ("samurai-in-japan-city","samurai",38.9),
        "1825": ("rainy-anime-girls","rain",15.2),
        "4311": ("torii-gates","sakura",1.1),
        "6310": ("japanese-train","lofi",4.1),
        "447": ("night-samurai-warrior","samurai",10.2),
        "7873": ("collapse-city","rain",4.5),
        "7177": ("japanese-village","sakura",9.6),
    }
    def item_for(key):
        if key not in CLIPS:
            raise Problem("This wallpaper is no longer in the anime collection.")
        slug,kind,mb=CLIPS[key]
        built=key==LOOP
        title=slug.replace("-"," ").title().replace("City3","City").replace("Lofi","Lo-fi")
        return dict(provider="anime",ref=key,title=title,
            info=("Original  ·  Offline  ·  1080p" if built else f"{LABEL[kind]}  ·  1080p  ·  {mb:g} MB"),
            credit="End4 local animation" if built else "MotionBGS",page="" if built else HOME+slug,
            thumb=key,local=(STUDIO/"afterglow.jpg").as_uri() if built else "")

    def search(provider,words,offset):
        if provider in ("commons","archive","nasa","eso"):
            provider,words="anime",""
        if provider!="anime" and provider not in LABEL:
            raise Problem("Select an anime collection.")
        words=re.findall(r"\w+",words[:100].casefold().replace("lo-fi","lofi"))
        result=[]
        for key,(slug,kind,mb) in CLIPS.items():
            if provider!="anime" and kind!=provider: continue
            terms=slug.replace("-"," ")+" "+TAGS[kind]+(" offline train sunset flower japan" if key==LOOP else "")
            if all(word in terms for word in words):
                result.append(item_for(key))
        return dict(items=result,more=-1)

    def checked(url):
        u=urlsplit(url)
        if (u.scheme!="https" or not re.fullmatch(r"(?:[a-z0-9-]+\.)*motionbgs\.com",u.netloc)
            or u.fragment or "\\" in unquote(url) or re.search(r"[\x00-\x20\x7f]",url)
            or ".." in unquote(u.path).split("/") or not u.path.startswith("/")):
            raise Problem("Unexpected destination. The download was stopped.")
        return url

    class OnlyProviders(HTTPRedirectHandler):
        def redirect_request(self,req,fp,code,msg,headers,newurl):
            return super().redirect_request(req,fp,code,msg,headers,checked(newurl))
    def fetch(url):
        req=Request(checked(url),headers={"User-Agent":AGENT,"Accept-Encoding":"identity"})
        return build_opener(OnlyProviders()).open(req,timeout=10)
    def clean(text):
        return " ".join(str(text).split())[:160]

    class Poster(HTMLParser):
        # Only read passive poster metadata. No script, embedded frame or player runs.
        def __init__(self):
            super().__init__()
            self.urls=[]
        def handle_starttag(self,tag,attrs):
            a=dict(attrs)
            if tag=="meta" and (a.get("property") or a.get("name")) in ("og:image","og:image:secure_url","twitter:image","twitter:image:src"):
                self.urls.append(a.get("content",""))
            if tag=="video" and a.get("poster"):
                self.urls.insert(0,a["poster"])
            if tag=="link" and a.get("rel")=="image_src":
                self.urls.append(a.get("href",""))
    def poster_url(page):
        with fetch(page) as resp:
            raw=resp.read(MIB+1)
        if len(raw)>MIB:
            raise Problem("Wallpaper page is too large.")
        p=Poster()
        p.feed(raw.decode("utf-8","replace"))
        for s in p.urls:
            if s:
                try:return checked(urljoin(page,s))
                except Problem:continue
        raise Problem("Thumbnail unavailable.")

    def variants(item):
        key=item["ref"]
        if key==LOOP or key not in CLIPS:raise Problem("Invalid MotionBGS selection.")
        return [HOME+"dl/hd/"+key+"/"]


    # The gallery uses compact poster URLs verified against the provider. Some
    # filenames have a resolution suffix that isn't part of the wallpaper slug.
    def compact_url(key):
        name=CLIPS[key][0]
        if key in {"9919","9383","7873","7665","8744"}:
            name+=".3840x2160"
        elif key=="119":
            name+=".1920x1080"
        return HOME+"i/c/364x205/media/"+key+"/"+name+".jpg"

    # SHA-256 of the exact poster bytes screened with the release. Full video
    # files never use this list. A changed poster must pass both local checks.
    POSTER_DIGESTS={
        "119": "ed1fb548c5d3135ebb315b64ab45f8358b2fcf185c92248a76975dd8fc1e7641",
        "1825": "a6fee93f2b37c263f493be44a12e50b1246910d51797b415adb762adc530e85c",
        "2555": "26517bb53aacff666a27de72b29fd5b0424d204ad5691d676059dc318acec8ee",
        "2556": "4cad6b9d9a99226faa68d05e026f69bd62a8bfc54b84bd5d77d55bb9f9973565",
        "2621": "bb496305a2ddefce47e6c246e0f627fad534d49dacc54f8c9a02a1566bd2ce97",
        "2763": "bddd585789ffd4a92f2d4d6939b2eb21bbdad49191ae182adadbe75e228502ec",
        "2790": "927507c20bb227cd4f6385dcf5634bf0e031186a297180c9fa28f285e46e09d2",
        "280": "9a6c304c8658dee40807db71b6411ce1be3709eb2764448d5721b5117f724885",
        "2915": "aa81faefdbe85e511d1aa6e5243a173229c7ee69fe1b8ba8ceddd0a74015404e",
        "2971": "cbaa233924b7282d72fd71ee507c3c7141a257c9ecdd04aa241f4755197ba13f",
        "3321": "dc8f5bc2e473843b8f19b9b754d415fe6b1d10a2497dd00b5f7f58087eb10e2e",
        "3635": "661dc3ed6c03a41fc14422ff0a4ac92124c9bf6c468686dc7c9cae27d2a6fe12",
        "3695": "f8544ad18663f2d9dd6b30ee76e9706ed4f897bbbd9ab6844561c67c26be521e",
        "3784": "acc10a94d62502d78b278b33ec96299085c8b9d29ff690e23ebd27e98337d2bb",
        "3972": "1f05dc429c930245402e393612d274ff4c3290889c689e299c37a0300aa9fab6",
        "4121": "5223deee8b8e18aad3666e71412b3f9de61f61c4ccea1970356e2ca6835c0761",
        "4193": "cd2975642acb7d2a6d91840e4abbd6923fc62bd3013458d2d9ce37615491a52c",
        "4311": "4c44cb70265f55d66cb4966674ffe934f58f2cc783a1da9fac95a24fb7ca1e50",
        "4424": "ea246b076d2f3fdd99e01310dd74f510fb2594499fe75cd727417edc2e1e60e0",
        "447": "e06c962227dc79ea98a5440e3026fe5d90c9511a77619ae929b22803b96106eb",
        "4557": "a71a7b1209afe601879d94b7ae3d604d5ba26dbc3132d20d91c3928da2b42193",
        "5016": "5dfe30495fe0837fc0af87b8115c701f7270b4abcfee4712fc6be829657a3cfa",
        "5255": "47ca59c10e293cf518cb60971c7d36ae775a04e381281446b2cda9c353cf6424",
        "5296": "a072c27703b0064137b2f42fd965011c7783b49a62062e215c71350121e07397",
        "5315": "c72cfa31c00fa998dd8f6bc7f8a3a3045fd8914eface92aed0378cd2b32b255a",
        "5645": "067851239a2f8296bf16b4dfbbc485bdc70452af2e17fbd13c5bcb1e853ed6b8",
        "5656": "a68bd5426a5e2c3c5f66a349a681be7504476237a0e6259234c5c9ed97c07563",
        "5772": "5167e1415e91269d10402142a13ba249ca4aa870546cb823e25571289f7498aa",
        "5842": "684c925215eb4275973c9c162ee4631e301bea466b3d03ec451c9882da6c4a2c",
        "5868": "06bf24bb03e9d66347aa9bebbb63dbfedff4f38c999f3bf32b5d05a012fc02a4",
        "6310": "21912d10d8d9a1b30b04861d3832fd20095fa844cf652688b3d067f7c128e18d",
        "6637": "e6576f5519737227761088852dc8b9e08c5d466e0590f6ed7a48e32a095394b3",
        "6849": "73cbf4538bca6a7a70e46823d96f43f69c3eb29f71e29264cc1e32cae5f4307a",
        "7177": "9c131bcaa7036f1d497ae76ba680aac2bf9716f9ccba6d5d0d321699da75293c",
        "7665": "2cb631fa227c60437b1e203820d8ef968e54e1a9995e67cad288fb26992b2df9",
        "7873": "2c9f5a276ed0c5f650362578cef605eba3aebc4d3710676370c0b62ec71a82e0",
        "8744": "8a2b1e0cd893ed47c396b397bc5b71defab0e08ccb855e6d478907b537ddfdbe",
        "9383": "9801b2af2c4d473b02a534605bcef9b53402f60349741cc467097f0470df173a",
        "9919": "202f19137e775c7ff7895f2aa6a82a4644c9842055ee86896fb5207bbcfcd612",
        "2886": "3cb9d780e1bc262a5e6d2677444ee239d20d6dec7208dcec487bb0ca186f2a65"
    }

    def scan_files(paths):
        try:
            proc=subprocess.run(["end4-media-check",*map(str,paths)],capture_output=True,text=True,timeout=185)
        except FileNotFoundError:
            raise Problem("Media scanner missing. Rebuild with both updated Nix modules.")
        except subprocess.TimeoutExpired:
            raise Problem("ClamAV timed out. Wait for the signature update, then retry.")
        if proc.returncode:
            message=(proc.stderr or "").strip()
            raise Problem(message[:225] if message.startswith("ClamAV") else
                "ClamAV did not clear the file. Wait for freshclam and retry.")

    def thumbnails(rows):
        from concurrent.futures import ThreadPoolExecutor
        cache=CACHE/"cards-v2"
        cache.mkdir(mode=0o700,parents=True,exist_ok=True)
        thumbs={}
        warnings=[]
        keys=[item_for(row["thumb"])["ref"] for row in rows]
        with tempfile.TemporaryDirectory(dir=cache) as temp:
            def picture(key):
                if key==LOOP:return STUDIO/"afterglow.jpg"
                dest=cache/(key+".jpg")
                try:
                    if (not dest.is_symlink() and dest.is_file() and 0<dest.stat().st_size<=2*MIB
                        and checksum(dest).hex()==POSTER_DIGESTS[key]):
                        return dest
                    if dest.is_file() and not dest.is_symlink() and 0<dest.stat().st_size<=2*MIB and 0<=time.time()-dest.stat().st_mtime<86400:
                        p=Path(temp)/dest.name
                        shutil.copyfile(dest,p)
                        return p
                except OSError:
                    pass
                for direct in (True,False):
                    try:
                        url=compact_url(key) if direct else poster_url(item_for(key)["page"])
                        with fetch(url) as resp:
                            if resp.headers.get("Content-Type","").split(";")[0].strip().lower() not in ("image/png","image/jpeg","image/webp"):
                                continue
                            content=resp.read(2*MIB+1)
                        if not 0<len(content)<=2*MIB:continue
                        p=Path(temp)/dest.name
                        p.write_bytes(content)
                        if hashlib.sha256(content).hexdigest()==POSTER_DIGESTS[key]:
                            os.replace(p,dest)
                            return dest
                        return p
                    except HTTPError as err:
                        if err.code in (403,429):return "MotionBGS returned HTTP "+str(err.code)+". Try again later."
                    except (OSError,ValueError,Problem,URLError):
                        pass
                return "Some images did not load. Check the connection and retry."
            unique=list(dict.fromkeys(keys))
            with ThreadPoolExecutor(max_workers=4) as pool:
                result=dict(zip(unique,pool.map(picture,unique)))
            pending=[p for p in result.values() if isinstance(p,Path) and p.parent==Path(temp)]
            if pending:
                try:
                    scan_files(pending)
                    r=subprocess.run(["end4-wallpaper-filter","list",temp],env=STRICT,capture_output=True,
                                     text=True,timeout=120,check=True)
                    approved={row["fileName"] for row in json.loads(r.stdout.splitlines()[-1]) if not row.get("fileIsDir")}
                    for p in pending:
                        if p.name in approved:
                            os.replace(p,cache/p.name)
                            result[p.stem]=cache/p.name
                        else:
                            warnings.append("The content filter withheld a thumbnail.")
                except Problem as err:
                    warnings.append(str(err))
                except (ValueError,KeyError,IndexError,OSError,subprocess.SubprocessError):
                    warnings.append("The local content check failed. Unchecked thumbnails stayed hidden.")
            for index,key in enumerate(keys):
                p=result[key]
                if isinstance(p,str):
                    warnings.append(p)
                elif p.parent!=Path(temp) and p.is_file():
                    thumbs[str(index)]=p.as_uri()
        return dict(thumbs=thumbs,warning=next(iter(warnings),""))


    import socket, ssl
    from http.client import IncompleteRead, BadStatusLine

    class Unavailable(Problem):
        """The network or a specific download failed. Security checks are separate."""

    class HostDown(Unavailable):
        pass

    def explain(err):
        if isinstance(err,HTTPError):
            if err.code==429:
                return HostDown("MotionBGS is rate limiting downloads. Try again later.")
            if err.code in (401,403):
                return Unavailable("MotionBGS refused this download (HTTP %d). Open the source page or retry later." % err.code)
            return Unavailable("MotionBGS returned HTTP %d. Retry or choose another clip." % err.code)
        why=getattr(err,"reason",err)
        if isinstance(why,socket.gaierror):
            return HostDown("Could not resolve motionbgs.com. Check DNS or select an offline clip.")
        if isinstance(why,ssl.SSLError):
            return HostDown("Could not verify the secure connection to MotionBGS. Check the system clock and certificates.")
        if isinstance(why,TimeoutError):
            return Unavailable("MotionBGS timed out. Retry or use a saved clip.")
        if isinstance(why,IncompleteRead):
            return Unavailable("The video download was interrupted. Retry this clip.")
        return Unavailable("The connection to MotionBGS failed. Retry or use a saved clip.")

    NETWORK=(HTTPError,URLError,ConnectionError,TimeoutError,IncompleteRead,BadStatusLine,ssl.SSLError,socket.gaierror)
    MIME=("video/mp4","video/x-m4v","video/m4v","video/webm","application/octet-stream","binary/octet-stream")

    def check_mime(kind):
        if kind.split(";")[0].strip().lower() not in MIME:
            raise Unavailable("MotionBGS returned a page instead of a video. Open Source or retry later.")

    def alternate(url,path):
        # Retry an interrupted transfer with curl's IPv4 transport. Validate every
        # redirect before issuing the next request and keep certificate checks on.
        for hop in range(4):
            cmd=["curl","-q","--ipv4","--silent","--proto","=https","--connect-timeout","6",
                 "--max-time","50","--max-filesize",str(LIMIT),"--user-agent",AGENT,
                 "--output",str(path),"--write-out",r"%{http_code}\n%{content_type}\n%{redirect_url}\n",
                 "--url",checked(url)]
            try:
                res=subprocess.run(cmd,text=True,capture_output=True,timeout=53)
            except subprocess.TimeoutExpired:
                raise Unavailable("MotionBGS timed out. Try another clip.")
            if res.returncode:
                if res.returncode in (5,6):raise HostDown("Could not resolve MotionBGS or the configured proxy. Check DNS.")
                if res.returncode in (60,77):raise HostDown("MotionBGS certificate verification failed. Check the clock and system certificates.")
                if res.returncode==63:raise TooLarge("This clip exceeds 100 MiB.")
                if res.returncode==23:raise Problem("Could not save the video. Check disk space.")
                if res.returncode==28:raise Unavailable("MotionBGS timed out. Try again or open a saved clip.")
                raise Unavailable("MotionBGS download failed (curl %d). Try again or open a saved clip."%res.returncode)
            code,kind,urlnext=(res.stdout.split("\n")+["",""])[:3]
            if code in ("301","302","303","307","308"):
                url=checked(urlnext)
                continue
            if code!="200":
                if code=="429":raise HostDown("MotionBGS is rate limiting downloads. Retry later.")
                raise Unavailable("MotionBGS returned HTTP "+code[:3]+". Try another clip.")
            check_mime(kind)
            if not 0<path.stat().st_size<=LIMIT:raise Problem("Invalid video size.")
            return
        raise Unavailable("The video source redirected too many times.")

    def download(url,path):
        try:
            transfer(url,path)
        except NETWORK as exc:
            if isinstance(exc,HTTPError) and exc.code not in (408,500,502,503,504):
                raise explain(exc)
            if isinstance(getattr(exc,"reason",exc),ssl.SSLCertVerificationError):
                raise explain(exc)
            path.unlink(missing_ok=True)
            try:
                alternate(url,path)
            except FileNotFoundError:
                raise explain(exc)

    def transfer(url, path):
        deadline=time.monotonic()+90
        with fetch(url) as response,path.open("wb") as dest:
            if getattr(response,"status",200)!=200:raise Unavailable("MotionBGS returned an incomplete response.")
            check_mime(response.headers.get("Content-Type",""))
            try:length=int(response.headers.get("Content-Length",-1))
            except ValueError:raise Unavailable("Invalid content length from MotionBGS.")
            if length>LIMIT:raise TooLarge("This clip exceeds 100 MiB.")
            while True:
                if time.monotonic()>deadline:raise Unavailable("MotionBGS timed out. Try another clip.")
                block=response.read(128*1024)
                if not block:break
                if dest.tell()+len(block)>LIMIT:raise TooLarge("Video exceeds 100 MiB.")
                dest.write(block)
            if not dest.tell() or (length>=0 and dest.tell()!=length):
                raise Unavailable("The video download was incomplete. Retry this clip.")



    def screen(path):
        probe = subprocess.run(["ffprobe", "-v", "error", "-protocol_whitelist", "file",
            "-format_whitelist", "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm", "-select_streams", "V:0",
            "-show_entries", "stream=width,height,codec_name,duration:format=duration", "-of", "json",
            str(path)], capture_output=True, timeout=12)
        try:
            result = json.loads(probe.stdout)
            stream = result["streams"][0]
            w, h = stream["width"], stream["height"]
            seconds = float(stream.get("duration", result.get("format", {}).get("duration", 0)))
            if (probe.returncode or stream["codec_name"] not in ("h264", "hevc", "vp8", "vp9", "av1")
                    or not (0 < w <= 4096 and 0 < h <= 2304 and 0 < seconds <= 600)):
                raise ValueError
        except (KeyError, IndexError, TypeError, ValueError):
            raise Problem("Unsupported or damaged video. Choose a clip up to 4K and 10 minutes.")
        check = subprocess.run(["end4-wallpaper-filter", "poster", str(path)],
                               env=STRICT, capture_output=True, text=True, timeout=190)
        poster = Path(check.stdout.strip())
        if check.returncode or not poster.is_absolute() or not poster.is_file():
            raise Problem("The wallpaper filter blocked this clip or could not check it.")
        return dict(video=path.as_uri(), poster=poster.as_uri(),
                    info=f"{w} × {h}  ·  {seconds:.1f} s  ·  {path.stat().st_size/MIB:.1f} MiB")


    def cache_path(item):
        key = hashlib.sha256((item["provider"] + "\n" + item["ref"]).encode()).hexdigest()
        if item["ref"]==LOOP: return STUDIO/"afterglow.mp4"
        return CACHE/(key+".mp4")


    def clean_media(path):
        scan_files([path])

    def mini_path(item):
        return CACHE/"previews"/cache_path(item).name

    def saved_path(item):
        label=re.sub(r"[^\w-]+","-",clean(item["title"])).strip("-")[:42] or "Video"
        p=cache_path(item)
        return video_folder()/(label+"-"+p.stem[:14]+p.suffix)

    def sources(item):
        path=cache_path(item)
        if item["ref"]==LOOP:return [path,CACHE/"rotation"/path.name]
        return [path,CACHE/"rotation"/path.name,saved_path(item)]

    def existing(item):
        return next((f for f in sources(item) if not f.is_symlink() and f.is_file() and 0<f.stat().st_size<=LIMIT),None)

    def trim_cache(path,keep):
        # Leave the applied rotation and all files in Videos/Wallpapers alone.
        try:
            others=sorted((f for f in path.parent.iterdir() if f!=path and not f.is_symlink()
                           and re.fullmatch("[0-9a-f]{64}[.]mp4",f.name)),key=lambda f:f.stat().st_mtime,reverse=True)
            for f in others[keep-1:]:f.unlink(missing_ok=True)
        except OSError:pass

    def load_clip(item,small=False,offline=False):
        CACHE.mkdir(mode=0o700, parents=True, exist_ok=True)
        target=mini_path(item) if small else cache_path(item)
        if item["ref"]==LOOP:
            target=cache_path(item)
            if not target.is_file():raise Problem("The included loop was unavailable. Rebuild the desktop module.")
            return screen(target)
        if target.is_symlink():raise Problem("Refusing a linked video cache entry.")
        target.parent.mkdir(mode=0o700,parents=True,exist_ok=True)
        if not target.is_file():
            local=None if small else existing(item)
            with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
                part=Path(tmp)/target.name
                if local:
                    shutil.copyfile(local,part)
                else:
                    if offline: raise Unavailable("No matching downloaded video is available.")
                    key=item["ref"]
                    url=HOME+"media/"+key+"/"+CLIPS[key][0]+".960x540.mp4" if small else variants(item)[0]
                    download(url,part)
                # Never expose partial network transfers or unscanned downloads to Qt.
                clean_media(part)
                details=screen(part)
                os.replace(part,target)
                details["video"]=target.as_uri()
        else:
            try:
                clean_media(target)
                details=screen(target)
            except Exception:
                target.unlink(missing_ok=True)
                raise
        trim_cache(target,6 if small else 3)
        if small: details["info"]+="  ·  Preview"
        return details

    def preview(item):
        # The two official links refer to the same item. Never substitute a
        # different wallpaper on a manual preview or manual Apply.
        if existing(item) is not None:
            return load_clip(item)
        try:return load_clip(item,small=True)
        except HostDown:raise
        except Unavailable:return load_clip(item)



    @lru_cache(maxsize=1)
    def video_folder():
        try:
            raw = subprocess.check_output(["xdg-user-dir", "VIDEOS"], text=True, timeout=5).strip()
            base = Path(raw)
        except (OSError, subprocess.SubprocessError):
            base = Path()
        if not base.is_absolute() or base == Path.home():
            base = Path.home()/"Videos"
        return base/"Wallpapers"


    def checksum(path):
        with path.open("rb") as stream:
            return hashlib.file_digest(stream, "sha256").digest()


    def apply(item,verified=False):
        path = cache_path(item)
        if not path.is_file() or path.is_symlink():
            raise Problem("Preview this video again before applying it.")
        if not verified and item["ref"]!=LOOP:
            clean_media(path)
        screen(path)
        folder = video_folder()
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        target = saved_path(item)
        if not target.exists():
            with tempfile.TemporaryDirectory(dir=folder) as tmp:
                temp = Path(tmp)/target.name
                shutil.copyfile(path, temp)
                os.link(temp, target)
        if target.is_symlink() or not target.is_file() or target.stat().st_size != path.stat().st_size or \
                checksum(target) != checksum(path):
            raise Problem("A different local file has this name. It was left unchanged.")
        credit = folder/("." + target.name + ".source.json")
        try:
            with credit.open("x", encoding="utf-8") as f:
                json.dump({k:item[k] for k in ("provider", "title", "page", "ref", "credit") if k in item}, f,
                          ensure_ascii=False, indent=2)
        except FileExistsError:
            pass
        result = subprocess.run([os.environ["END4_SWITCHWALL"], "--image", str(target)],
                                env=STRICT, stdout=subprocess.DEVNULL, timeout=100)
        if result.returncode:
            raise Problem("Saved the video, but switching failed. Try Choose a video.")
        return dict(path=str(target))


    def random_ready(provider,words):
        rows=search(provider,words,0)["items"]
        if not rows:raise Problem("No matching videos. Try different words.")
        folder=CACHE/"rotation"
        folder.mkdir(mode=0o700,parents=True,exist_ok=True)
        try:
            config=Path(os.getenv("XDG_CONFIG_HOME") or Path.home()/".config")/"illogical-impulse/config.json"
            current=Path(json.loads(config.read_text())["background"]["wallpaperPath"])
        except (OSError,KeyError,ValueError,TypeError):
            current=None
        rows=[r for r in rows if current not in sources(r) and
              not (current and current.stem.endswith("-"+cache_path(r).stem[:14]))]
        if not rows:raise Problem("No other clips matched this search.")
        random.SystemRandom().shuffle(rows)
        # Prefer a fresh result. Keep previously screened matching videos and
        # the original offline loop available if the provider is unreachable.
        local,remote=[],[]
        for row in rows:
            (local if existing(row) else remote).append(row)
        pool=remote[:2]+[r for r in local if folder/cache_path(r).name!=current]
        offline=False
        error=None
        start=time.monotonic()
        # Retain the chance to rotate back to a locally available clip.
        if local and remote and random.SystemRandom().randrange(len(rows))<len(local):
            pool.insert(0,pool.pop(len(remote[:2])))
        for row in pool:
            cached=row in local
            if not cached and (offline or time.monotonic()-start>34):continue
            try:
                load_clip(row,offline=cached)
                return row, current, bool(error and cached)
            except HostDown as exc:
                offline=True
                error=exc
            except (Unavailable,TooLarge) as exc:
                error=exc
        if error:raise error
        raise Problem("No matching wallpaper was available.")

    def shuffle(provider,words):
        item,current,fallback=random_ready(provider,words)
        folder=CACHE/"rotation"
        path=cache_path(item)
        dest=folder/path.name
        with tempfile.TemporaryDirectory(dir=folder) as tmp:
            stage=Path(tmp)/path.name
            shutil.copyfile(path,stage)
            os.replace(stage,dest)
        recent=sorted((p for p in folder.iterdir() if not p.is_symlink() and
            re.fullmatch(r"(?:[0-9a-f]{64}|afterglow)[.]mp4",p.name)),
            key=lambda p:p.stat().st_mtime,reverse=True)
        for old in [p for p in recent if p!=dest and p!=current][2:]:
            old.unlink(missing_ok=True)
        return dict(path=str(dest),fallback=fallback)



    def dispatch(args):
        if len(args)==2 and args[0]=="cards":
            rows=json.loads(args[1])
            if not isinstance(rows,list) or len(rows)>12:
                raise Problem("Invalid preview page.")
            return thumbnails(rows)
        if len(args)==3 and args[0]=="pick":
            item,_,fallback=random_ready(args[1],args[2])
            return dict(**apply(item,verified=True),fallback=fallback)
        if len(args)==3 and args[0]=="shuffle":
            return shuffle(args[1],args[2])
        if len(args) == 4 and args[0] == "search":
            return search(args[1], args[2], int(args[3]))
        if len(args) == 2 and args[0] in ("preview", "apply", "pick"):
            item = json.loads(args[1])
            item=item_for(item["ref"])
            if args[0]=="preview":
                return preview(item)
            load_clip(item)
            return apply(item,verified=True)
        raise Problem("Select a video source and search first.")


    if __name__ == "__main__":
        os.umask(0o077)
        try:
            reply = dict(ok=True, **dispatch(sys.argv[1:]))
        except Problem as exc:
            reply = dict(ok=False, error=str(exc))
        except NETWORK as exc:
            reply = dict(ok=False,error=str(explain(exc)))
        except subprocess.TimeoutExpired:
            reply = dict(ok=False, error="Video processing timed out. Try a shorter clip.")
        except OSError:
            reply = dict(ok=False, error="Could not read or save the clip. Check available space and permissions.")
        except Exception:
            reply = dict(ok=False, error="The video source returned an unexpected result. Try another search.")
        print(json.dumps(reply))
  '';
  videoSource = pkgs.writeShellScriptBin "end4-video-source" ''
    export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.curl pkgs.ffmpeg pkgs.xdg-user-dirs wallpaperFilter mediaCheck ]}:$PATH
    export END4_SWITCHWALL=${lib.escapeShellArg "${configDir}/quickshell/ii/scripts/colors/switchwall.sh"}
    if [ -r /etc/ssl/certs/ca-certificates.crt ]; then
      export SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
    else
      export SSL_CERT_FILE="${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
    fi
    export CURL_CA_BUNDLE="$SSL_CERT_FILE"
    export END4_ANIME_DIR="${animeArt}"
    exec ${pkgs.python3}/bin/python3 ${videoSourceScript} "$@"
  '';
  onlinePatch = pkgs.writeText "end4-online-video.patch" ''
    --- a/ii/modules/settings/BackgroundConfig.qml
    +++ b/ii/modules/settings/BackgroundConfig.qml
    @@ -1,5 +1,6 @@
     import QtQuick
     import QtQuick.Layouts
    +import QtMultimedia as OnlineMedia
     import Quickshell
     import Quickshell.Io
     import qs.services
    @@ -36,6 +37,279 @@
             }
         }
     
    +
    +    ContentSection {
    +        id: videoCatalog
    +        title: Translation.tr("Online video wallpapers")
    +        icon: "video_search"
    +        property string provider: "commons"
    +        property string query: ""
    +        property var results: []
    +        property int more: -1
    +        property var history: []
    +        property int offset: 0
    +        property var selectedClip: null
    +        property var mediaInfo: null
    +        property string statusText: ""
    +        property string operation: ""
    +        readonly property bool busy: videoTask.running || operation.length > 0
    +        function closePreview() {
    +            mediaInfo = null
    +            selectedClip = null
    +        }
    +        function clearList() {
    +            closePreview()
    +            results = []
    +            more = -1
    +            statusText = ""
    +            query = ""
    +            history = []
    +            offset = 0
    +        }
    +        function start(action, args) {
    +            operation = action
    +            videoTask.command = ["end4-video-source", action].concat(args)
    +            videoTask.running = true
    +        }
    +        function search(page, back = false) {
    +            if (busy || !videoWords.text.trim()) return
    +            const previous = back ? history.slice(0, -1) : (page > 0 ? history.concat([offset]) : [])
    +            clearList()
    +            history = previous
    +            offset = page
    +            query = videoWords.text.trim()
    +            start("search", [provider, query, String(offset)])
    +        }
    +        function preview(row) {
    +            if (busy) return
    +            closePreview()
    +            selectedClip = row
    +            start("preview", [JSON.stringify(row)])
    +        }
    +        function applyClip() {
    +            if (busy || !mediaInfo || !selectedClip) return
    +            start("apply", [JSON.stringify(selectedClip)])
    +        }
    +        function finish(message) {
    +            const task = operation
    +            operation = ""
    +            if (!message.ok) {
    +                statusText = message.error || Translation.tr("Could not load video. Try another result.")
    +                return
    +            }
    +            if (task === "search") {
    +                results = message.items
    +                more = message.more
    +                statusText = results.length ? "" : Translation.tr("No compatible videos on this page. Try another search or the next page.")
    +            } else if (task === "preview") {
    +                statusText = ""
    +                mediaInfo = message
    +            } else if (task === "apply") {
    +                closePreview()
    +                statusText = Translation.tr("Saved and applied") + "  ·  " + message.path
    +            }
    +        }
    +        Process {
    +            id: videoTask
    +            stdout: SplitParser {
    +                onRead: line => {
    +                    if (!videoCatalog.operation || !line.trim()) return
    +                    try { videoCatalog.finish(JSON.parse(line)) }
    +                    catch (e) { videoCatalog.finish({ok: false}) }
    +                }
    +            }
    +            onExited: (code, status) => {
    +                if (videoCatalog.operation) videoCatalog.finish({ok: false})
    +            }
    +        }
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.WordWrap
    +            text: Translation.tr("Search Wikimedia Commons for scenery or NASA for space footage.")
    +        }
    +        ConfigSelectionArray {
    +            enabled: !videoCatalog.busy
    +            currentValue: videoCatalog.provider
    +            onSelected: choice => {
    +                if (choice === videoCatalog.provider) return
    +                videoCatalog.clearList()
    +                videoCatalog.provider = choice
    +            }
    +            options: [
    +                {value: "commons", displayName: "Wikimedia Commons"},
    +                {value: "nasa", displayName: "NASA"}
    +            ]
    +        }
    +        RowLayout {
    +            Layout.fillWidth: true
    +            ToolbarTextField {
    +                id: videoWords
    +                Layout.fillHeight: false
    +                Layout.fillWidth: true
    +                Layout.minimumWidth: 80
    +                maximumLength: 100
    +                enabled: !videoCatalog.busy
    +                placeholderText: videoCatalog.provider === "nasa"
    +                    ? Translation.tr("Try aurora, Earth timelapse or nebula")
    +                    : Translation.tr("Try waterfall, waves or night sky")
    +                onAccepted: videoCatalog.search(0)
    +                onTextEdited: videoCatalog.clearList()
    +            }
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Search")
    +                materialIcon: "search"
    +                enabled: !videoCatalog.busy && videoWords.text.trim().length > 0
    +                onClicked: videoCatalog.search(0)
    +            }
    +        }
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.WordWrap
    +            text: Translation.tr("Preview downloads one clip up to 100 MiB and checks sample frames. Apply saves it in Videos/Wallpapers. Samples can miss sensitive content.")
    +        }
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.Wrap
    +            textFormat: Text.PlainText
    +            visible: text.length > 0
    +            text: videoCatalog.operation === "search" ? Translation.tr("Searching for videos…")
    +                : videoCatalog.operation === "preview" ? Translation.tr("Downloading and checking video…")
    +                : videoCatalog.operation === "apply" ? Translation.tr("Saving and applying wallpaper…")
    +                : videoCatalog.statusText
    +        }
    +        ColumnLayout {
    +            Layout.fillWidth: true
    +            visible: videoCatalog.mediaInfo !== null
    +            StyledText {
    +                Layout.fillWidth: true
    +                textFormat: Text.PlainText
    +                wrapMode: Text.Wrap
    +                text: (videoCatalog.selectedClip?.title ?? "") + "  ·  " + (videoCatalog.mediaInfo?.info ?? "")
    +            }
    +            Item {
    +                Layout.fillWidth: true
    +                Layout.preferredHeight: 208
    +                Image {
    +                    anchors.fill: parent
    +                    asynchronous: true
    +                    sourceSize: Qt.size(800, 450)
    +                    source: videoCatalog.mediaInfo?.poster ?? ""
    +                    fillMode: Image.PreserveAspectFit
    +                }
    +                Loader {
    +                    id: clipPlayer
    +                    anchors.fill: parent
    +                    active: visible && videoCatalog.mediaInfo !== null && videoCatalog.operation === ""
    +                    sourceComponent: OnlineMedia.VideoOutput {
    +                        id: clipOutput
    +                        fillMode: OnlineMedia.VideoOutput.PreserveAspectFit
    +                        opacity: sourceRect.width > 0 && clipMovie.playbackState === OnlineMedia.MediaPlayer.PlayingState ? 1 : 0
    +                        Behavior on opacity { NumberAnimation { duration: 200 } }
    +                        OnlineMedia.MediaPlayer {
    +                            id: clipMovie
    +                            source: videoCatalog.mediaInfo?.video ?? ""
    +                            audioOutput: null
    +                            loops: OnlineMedia.MediaPlayer.Infinite
    +                            videoOutput: clipOutput
    +                            Component.onCompleted: play()
    +                            Component.onDestruction: stop()
    +                            onErrorOccurred: (error, reason) => {
    +                                if (videoCatalog.mediaInfo)
    +                                    videoCatalog.statusText = Translation.tr("Video preview unavailable. Showing the checked still frame.")
    +                            }
    +                        }
    +                    }
    +                }
    +            }
    +            RowLayout {
    +                enabled: !videoCatalog.busy
    +                RippleButtonWithIcon {
    +                    mainText: Translation.tr("Apply")
    +                    materialIcon: "wallpaper"
    +                    onClicked: videoCatalog.applyClip()
    +                }
    +                RippleButtonWithIcon {
    +                    mainText: Translation.tr("Source")
    +                    materialIcon: "open_in_new"
    +                    onClicked: Qt.openUrlExternally(videoCatalog.selectedClip.page)
    +                }
    +                RippleButtonWithIcon {
    +                    mainText: Translation.tr("Close")
    +                    materialIcon: "close"
    +                    onClicked: videoCatalog.closePreview()
    +                }
    +            }
    +        }
    +        ListView {
    +            id: clipList
    +            visible: count > 0
    +            Layout.fillWidth: true
    +            Layout.preferredHeight: Math.min(count, 4) * 56
    +            clip: true
    +            boundsBehavior: Flickable.StopAtBounds
    +            model: videoCatalog.results
    +            onModelChanged: positionViewAtBeginning()
    +            Rectangle {
    +                z: 2
    +                width: 3
    +                radius: 2
    +                opacity: 0.6
    +                color: videoWords.color
    +                visible: clipList.contentHeight > clipList.height
    +                x: clipList.width - width
    +                y: clipList.height * clipList.visibleArea.yPosition
    +                height: clipList.height * clipList.visibleArea.heightRatio
    +            }
    +            delegate: RowLayout {
    +                required property var modelData
    +                id: clipRow
    +                width: clipList.width - 8
    +                height: 56
    +                ColumnLayout {
    +                    Layout.fillWidth: true
    +                    Layout.minimumWidth: 0
    +                    spacing: 2
    +                    StyledText {
    +                        Layout.fillWidth: true
    +                        Layout.minimumWidth: 0
    +                        textFormat: Text.PlainText
    +                        text: clipRow.modelData.title
    +                        elide: Text.ElideRight
    +                    }
    +                    StyledText {
    +                        Layout.fillWidth: true
    +                        Layout.minimumWidth: 0
    +                        textFormat: Text.PlainText
    +                        text: clipRow.modelData.info
    +                        opacity: 0.76
    +                        elide: Text.ElideRight
    +                    }
    +                }
    +                RippleButtonWithIcon {
    +                    mainText: Translation.tr("Preview")
    +                    materialIcon: "play_arrow"
    +                    enabled: !videoCatalog.busy
    +                    onClicked: videoCatalog.preview(clipRow.modelData)
    +                }
    +            }
    +        }
    +        RowLayout {
    +            visible: videoCatalog.history.length > 0 || videoCatalog.more >= 0
    +            enabled: !videoCatalog.busy && videoCatalog.query === videoWords.text.trim()
    +            RippleButtonWithIcon {
    +                visible: videoCatalog.history.length > 0
    +                mainText: Translation.tr("Previous page")
    +                materialIcon: "arrow_back"
    +                onClicked: videoCatalog.search(videoCatalog.history[videoCatalog.history.length - 1], true)
    +            }
    +            RippleButtonWithIcon {
    +                visible: videoCatalog.more >= 0
    +                mainText: Translation.tr("Next page")
    +                materialIcon: "arrow_forward"
    +                onClicked: videoCatalog.search(videoCatalog.more)
    +            }
    +        }
    +    }
     
         ContentSection {
             id: wallpaperProfiles
  '';

  lyricsCode = pkgs.writeText "lyrics.py" ''
    """Read local LRC first. Network use requires the user's lyrics switch."""
    from pathlib import Path
    import json, os, re, sys, unicodedata
    from urllib.request import Request, build_opener, HTTPRedirectHandler
    from urllib.parse import urlencode

    class NoRedirect(HTTPRedirectHandler):
        def redirect_request(self,*args):
            return None

    def parse(lrc, plain=""):
        lines=[]
        offset=re.search(r"(?i)\[offset:\s*([+-]?\d+)\]",lrc)
        shift=int(offset[1])/1000 if offset else 0
        pattern=re.compile(r"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]")
        for line in lrc.splitlines()[:2000]:
            line=line[:900]
            text=pattern.sub("",line).strip()[:360]
            for m in list(pattern.finditer(line))[:12]:
                ts=int(m[1])*60+int(m[2])+float("0."+(m[3] or "0"))-shift
                lines.append([max(0,round(ts,3)),text or "♪"])
        if lines:
            return dict(mode="sync",lines=sorted(lines,key=lambda x:x[0])[:1600])
        text=plain or lrc
        section=[[0,s.strip()[:360]] for s in text.splitlines() if s.strip()][:1200]
        return dict(mode="plain" if section else "missing",lines=section)

    def request(endpoint,query):
        req=Request("https://lrclib.net/api/"+endpoint+"?"+urlencode(query),
            headers={"User-Agent":"end4-desktop/1.0 (https://github.com/yousefosm25/hyprlan-dots)"})
        with build_opener(NoRedirect()).open(req,timeout=6) as response:
            data=response.read(1048577)
        if len(data)>1048576:
            raise ValueError
        return json.loads(data)

    def key(text):
        return "".join(c for c in unicodedata.normalize("NFKC",text).casefold() if c.isalnum())

    def lyrics(title,artist,album,duration,online):
        def safe(s):
            return re.sub(r"[/\\\x00-\x1f]", "_",s[:100])
        folder=Path(os.getenv("XDG_DATA_HOME") or Path.home()/".local/share")/"end4/lyrics"
        for name in (safe(artist)+" - "+safe(title),safe(title)):
            f=folder/(name+".lrc")
            if len(os.fsencode(f.name))<=255 and f.is_file() and f.stat().st_size<=512*1024:
                return parse(f.read_text(encoding="utf-8-sig",errors="replace"))
        if online!="yes":
            return {"mode":"local","lines":[]}
        q=dict(track_name=title[:200],artist_name=artist[:200])
        length=int(duration)
        rows=[]
        if album and length>0:
            try:
                rows=[request("get",dict(q,album_name=album[:200],duration=length))]
            except Exception:
                pass
        if not rows:
            rows=request("search",q)
        matches=[r for r in rows if key(r.get("trackName") or "")==key(title)
            and key(r.get("artistName") or "")==key(artist)
            and (length<=0 or abs(float(r.get("duration") or 0)-length)<=3)]
        if not matches:
            return {"mode":"missing","lines":[]}
        best=max(matches,key=lambda r:(bool(r.get("syncedLyrics")),key(r.get("albumName") or "")==key(album)))
        if best.get("instrumental"):
            return {"mode":"instrumental","lines":[]}
        return parse(best.get("syncedLyrics") or "",best.get("plainLyrics") or "")

    if __name__=="__main__":
        try:
            result=lyrics(*sys.argv[1:6])
        except Exception:
            result={"mode":"offline","lines":[]}
        print(json.dumps(result))
  '';
  radioCode = pkgs.writeText "radio.py" ''
    """Read-only checks for the current login. Do not print device names or addresses."""
    import os, re, subprocess, json, shutil

    def run(*cmd):
        try:
            return subprocess.run(cmd, env={**os.environ,"LC_ALL":"C"}, text=True,
                capture_output=True,timeout=4).stdout.strip()
        except (OSError,subprocess.SubprocessError):
            return ""

    def check():
        service=run("systemctl","is-active","bluetooth.service")
        state=run("bluetoothctl","show")
        devices=run("bluetoothctl","devices","Connected")
        try:
            radios=json.loads(run("rfkill","--json","--output","TYPE,SOFT,HARD")).get("rfkilldevices",[])
        except ValueError:
            radios=[]
        radios=[r for r in radios if r.get("type")=="bluetooth"]
        blocked=lambda attr:any(r.get(attr) in ("blocked","yes",True) for r in radios)
        connected=len(re.findall(r"^Device [0-9A-Fa-f:]{17} ",devices,re.M))
        status=[]
        if blocked("hard"):
            status.append("Bluetooth is hardware blocked. Check the laptop radio switch or firmware.")
        elif blocked("soft"):
            status.append("Bluetooth is blocked by software. Turn off airplane mode.")
        elif service!="active":
            status.append("BlueZ is not active. Check the adapter and bluetooth.service.")
        elif "Controller " not in state:
            status.append("BlueZ is active but no Bluetooth controller was detected.")
        elif not re.search(r"Powered:\s*yes",state):
            status.append("Adapter detected. Bluetooth is off.")
        else:
            status.append("BlueZ active  ·  Adapter on  ·  Connected devices  "+str(connected))
        app=run("pgrep","-u",str(os.getuid()),"-f",r"(^|/| )blueman-applet( |$)")
        status.append("Pairing applet running" if app else "Blueman applet not detected. Open Bluetooth manager.")
        missing=[unit for unit in ("pipewire","wireplumber","pipewire-pulse")
                 if run("systemctl","--user","is-active",unit+".service")!="active"]
        if missing:
            status.append("Inactive audio services  ·  "+", ".join(missing))
        else:
            sinks=run("pactl","list","short","sinks")
            status.append("Audio services active  ·  "+("Bluetooth audio output ready" if "bluez_output" in sinks
                         else "No Bluetooth audio output connected"))
        return "\n".join(status)

    if __name__=="__main__":
        print(check())
  '';
  mediaCode = pkgs.writeText "media-check.py" ''
    """Use one scanner process for a batch of gallery cards, fail closed on errors."""
    from pathlib import Path
    import os,stat,sys,subprocess
    def fingerprint(p):
        s=p.lstat()
        if not stat.S_ISREG(s.st_mode) or not 0<s.st_size<=100*1024*1024:
            return None
        return (s.st_dev,s.st_ino,s.st_size,s.st_ctime_ns)
    def scan(*paths):
        if not 1<=len(paths)<=12:
            return False
        before=[fingerprint(p) for p in paths]
        if not all(before):
            return False
        cmd=["clamscan","--database=/var/lib/clamav","--fail-if-cvd-older-than=7",
             "--max-filesize=110M","--max-scansize=160M","--alert-exceeds-max=yes",
             "--stdout","--no-summary",*[str(p.absolute()) for p in paths]]
        result=subprocess.run(cmd,capture_output=True,timeout=170,env={**os.environ,"LC_ALL":"C"})
        output=(result.stdout+b" "+(getattr(result,"stderr",b"") or b"")).lower()
        if result.returncode:
            if b"found" in output and result.returncode==1:
                msg="ClamAV flagged the file. It was blocked."
            elif b"older than" in output or b"outdated" in output:
                msg="ClamAV signatures are out of date. Check clamav-freshclam.service and retry after it updates."
            elif b"permission denied" in output:
                msg="ClamAV could not read the file or the signature database."
            else:
                msg="ClamAV could not load the database or finish checking. Wait for freshclam and retry."
            print(msg,file=sys.stderr)
        ok=[line for line in result.stdout.splitlines() if line.endswith(b": OK")]
        return (result.returncode==0 and len(ok)==len(paths) and before==[fingerprint(p) for p in paths])
    if __name__=="__main__":
        try:
            if not any((Path("/var/lib/clamav")/name).is_file() for name in ("daily.cvd","daily.cld")):
                print("ClamAV daily signatures are missing. Wait for the initial freshclam update, then retry.",file=sys.stderr)
                sys.exit(2)
            sys.exit(0 if scan(*map(Path,sys.argv[1:])) else 1)
        except (IndexError,OSError,subprocess.SubprocessError):
            sys.exit(2)
  '';
  sceneCode = pkgs.writeText "art.py" ''
    """Generate deterministic scene layers and color sources in the Nix build."""
    from PIL import Image, ImageDraw, ImageFilter, ImageColor
    from pathlib import Path
    from math import sin, cos, exp, pi
    from random import Random
    import sys

    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    W,H=2560,1440
    def rgb(c):
        return ImageColor.getrgb("#"+c)
    def mix(a,b,u):
        u=min(1,max(0,u))
        return tuple(round(i+(j-i)*u) for i,j in zip(a,b))
    def gradient(stops):
        result=Image.new("RGB",(W,H))
        pen=ImageDraw.Draw(result)
        for (u,a),(v,b) in zip(stops,stops[1:]):
            for y in range(u,v):
                pen.line((0,y,W,y),mix(rgb(a),rgb(b),(y-u)/(v-u)))
        return result
    def glow(image,x,y,r,color,alpha=155):
        layer=Image.new("RGBA",image.size)
        ImageDraw.Draw(layer).ellipse((x-r,y-r,x+r,y+r),rgb(color)+(alpha,))
        layer=layer.filter(ImageFilter.GaussianBlur(r*.58))
        image.paste(layer,(0,0),layer)
    def ridge(image,rng,level,amp,col,phase,trees=False):
        d=ImageDraw.Draw(image)
        y0=0
        for x in range(W):
            y0=.966*y0+rng.uniform(-2.7,2.7)
            y=int(level+amp*(sin(x*.0038+phase)+.36*sin(x*.009+phase*2)+.10*cos(x*.034))+y0)
            d.line((x,y,x,H),fill=rgb(col))
            if trees and rng.random()<.29:
                h=rng.randint(14,75)
                for i in range(4):
                    a=y-h+i*h*.19
                    b=(.07+.026*i)*h
                    d.polygon([(x,a),(x-b,a+.54*h),(x+b,a+.54*h)],fill=rgb(col))
    def water(image,rng,y,tint):
        d=ImageDraw.Draw(image)
        src=image.copy().filter(ImageFilter.GaussianBlur(4))
        for t in range(H-y):
            z=y-t
            shift=int(rng.gauss(0,1+t*.036))
            strip=src.crop((0,z,W,z+1))
            image.paste(strip,(shift,y+t))
            if shift:
                x=0 if shift>0 else W+shift
                d.line((x,y+t,x+abs(shift),y+t),src.getpixel((max(0,x),z)))
            for k in range(7):
                x=rng.randint(0,W-1)
                c=mix(image.getpixel((x,y+t)),rgb(tint),rng.uniform(.04,.24))
                d.line((x,y+t,x+rng.randint(2,20+t//7),y+t),c)
        shade=Image.new("RGB",(W,H-y),rgb("060e23"))
        mask=Image.new("L",shade.size)
        pen=ImageDraw.Draw(mask)
        for i in range(H-y):
            pen.line((0,i,W,i),int(45+115*i/(H-y)))
        image.paste(shade,(0,y),mask)

    def paint(name,seed,sky,sun,moon,land):
        r=Random(seed)
        img=gradient([(0,sky[0]),(540,sky[1]),(950,sky[2]),(H,sky[0])])
        d=ImageDraw.Draw(img)
        for i in range(1250):
            x,y=r.randrange(W),r.randrange(710)
            luminance=r.uniform(.15,.95)*(1-y/850)
            d.ellipse((x,y,x+1+i%2,y+1+i%2),mix(img.getpixel((x,y)),(241,245,255),luminance))
        x,y,rad=sun
        glow(img,x,y,rad*2,moon,125)
        d.ellipse((x-rad,y-rad,x+rad,y+rad),rgb(moon))
        if name=="aurora":
            for j,shade in enumerate(["7c68ff","41f6ea","5ef7bc"]):
                layer=Image.new("RGBA",img.size)
                brush=ImageDraw.Draw(layer)
                for i in range(W):
                    z=i/W
                    k=int(390+j*116+148*sin(z*6+2*j)+51*cos(z*13+j))
                    length=int((200+190*(.5+.5*sin(z*13)))*r.uniform(.56,1))
                    alpha=int((67+23*sin(z*40)+10*cos(z*180))*r.uniform(.4,1.36))
                    brush.line((i,k,i+length*.28,k-length),rgb(shade)+(alpha,),width=2)
                layer=layer.filter(ImageFilter.GaussianBlur(16))
                img.paste(layer,(0,0),layer)
        if name=="rain":
            for j,col in enumerate(land):
                left=-8
                while left<W:
                    width=r.randint(25,87)+j*23
                    top=r.randint(395+j*95,920)
                    d.rectangle((left,top,left+width,1080),rgb(col))
                    if r.random()<.35:
                        d.line((left+14,top,left+14,top-47),rgb(col),3)
                        d.ellipse((left+12,top-50,left+16,top-46),rgb("ff6378"))
                    for xx in range(left+8,left+width-6,12+j*3):
                        for yy in range(top+15,1020,14+j*4):
                            if r.random()<.29:
                                d.rectangle((xx,yy,xx+6,yy+3),mix(rgb(col),rgb(r.choice(["ff996e","4fe2ff","ffd38f","ec77de"])),r.uniform(.1,.88)))
                    if r.random()<.41:
                        d.line((left,top,left+width,top),rgb(r.choice(["2ba6b6","c7559f","4975ba"])),3)
                    left+=width+r.randint(1,22)
        else:
            for j,col in enumerate(land):
                ridge(img,r,705+j*93,152-j*28,col,seed+j*2.4,j>=2)
        water(img,r,1030,moon)
        if name!="rain":
            for i in range(100):
                yy=r.randint(1040,1400)
                xx=x+r.randint(-85,85)
                d.line((xx,yy,xx+r.randint(7,60),yy),mix(img.getpixel((xx,yy)),rgb(moon),r.uniform(.08,.4)))
            for side in [-1,1]:
                for i in range(60):
                    a=r.randint(0,460)
                    x=a if side<0 else W-a
                    height=r.randint(110,215)+int(410*exp(-a/130))
                    for n in range(11):
                        w=(.018+.014*n)*height
                        y=H-height+height*n*.085
                        d.polygon([(x,y),(x-w,y+.27*height),(x+w,y+.27*height)],fill=rgb("060c18"))
        img.save(out/(name+".png"),compress_level=5)

    paint("aurora",13,["040e22","124060","53bfaa"],(1990,363,64),"dbffec",["376382","143247","0d1e2b","091623"])
    paint("rain",42,["05091d","382461","d7658a"],(727,510,177),"ff92aa",["543866","342654","161b38","09132a"])
    paint("lanterns",61,["26143e","b33d64","ffb674"],(1850,659,165),"ffe6a4",["b55969","773759","422044","241633"])
    paint("snow",5,["0b1633","384e84","a9b8df"],(665,411,110),"fff1ce",["899bcc","566a9f","243759","08162d"])
  '';
  liveSceneQml = pkgs.writeText "End4LiveScene.qml" ''
    pragma ComponentBehavior: Bound
    import QtQuick

    // Native scene-graph elements. No web view, external shaders or Workshop code.
    Item {
        id: sky
        required property string scene
        property bool interactive: true
        property bool compact: false
        readonly property bool rainy: scene === "rain"
        readonly property bool lights: scene === "aurora"
        readonly property bool warm: scene === "lanterns"
        property real t: 0
        readonly property real unit: Math.max(.25,Math.min(width/1366,height/768))
        property real px: interactive && pointer.hovered ? pointer.point.position.x / Math.max(1,width) - .5 : 0
        property real py: interactive && pointer.hovered ? pointer.point.position.y / Math.max(1,height) - .5 : 0
        Behavior on px { SmoothedAnimation { velocity: 1.8 } }
        Behavior on py { SmoothedAnimation { velocity: 1.8 } }
        HoverHandler { id: pointer; enabled: sky.interactive; blocking: false }
        clip: true
        Timer {
            interval: sky.compact ? 66 : 41
            repeat: true
            running: sky.visible && sky.scene !== "off" && sky.width > 0 && sky.height > 0
            onTriggered: sky.t += interval * .001
        }
        Repeater {
            model: sky.lights ? (sky.compact ? 32 : 82) : 0
            delegate: Rectangle {
                required property int index
                readonly property real f: index / (sky.compact ? 32 : 82)
                width: sky.width / (sky.compact ? 32 : 82) * 1.7
                height: sky.height * (.18 + .06*Math.cos(f*17 + sky.t*.5))
                x: f*sky.width + sky.px*sky.unit*24
                y: sky.height*(.105+.07*Math.sin(f*6.3+sky.t*.5)+.022*Math.cos(f*16-sky.t*.4)) + sky.py*20*sky.unit
                rotation: 15
                opacity: .17 + .08*Math.cos(f*25+sky.t)
                gradient: Gradient {
                    GradientStop {position:0; color:"#0058b9ed"}
                    GradientStop {position:.68; color:"#cc65ffdc"}
                    GradientStop {position:1; color:"#0071ebff"}
                }
            }
        }
        Repeater {
            model: sky.compact ? 18 : sky.warm ? 24 : sky.rainy ? 100 : 64
            delegate: Rectangle {
                id: mote
                required property int index
                readonly property real seed: (index*.618033989)%1
                readonly property real depth: .32 + ((index*47)%79)/103
                readonly property real u: ((index*.37613 + sky.t * depth * (sky.rainy ? .86 : sky.warm ? .04 : .087))%1)
                readonly property real alpha: Math.min(1,Math.min(u,1-u)*9)
                width: sky.unit * depth * (sky.warm ? 16 : sky.rainy ? 1.6 : sky.lights ? 3.6 : 6) + .5
                height: sky.rainy ? 21*depth*sky.unit : sky.warm ? width*1.22 : width
                radius: sky.warm ? width*.3 : width/2
                rotation: sky.rainy ? 13 : sky.warm ? Math.sin(sky.t+index)*9 : 0
                opacity: alpha * depth * (sky.rainy ? .46 : .81+.15*Math.sin(sky.t*1.6+index))
                x: seed*sky.width + sky.px*depth*74*sky.unit +
                    (sky.rainy ? (.5-u)*sky.height*.23 : Math.sin(sky.t*.7+index)*sky.unit*23)
                y: (sky.warm || sky.lights ? 1-u : u)*sky.height + sky.py*depth*38*sky.unit
                color: sky.warm ? "#ff9241" : sky.rainy ? "#96c7f9" : sky.lights ? "#a5fff6" : "#e6f5ff"
                Rectangle {
                    visible: sky.warm
                    anchors.centerIn: parent
                    radius: width*.38
                    width: parent.width*.62
                    height: parent.height*.85
                    color: "#fff3ac"
                }
                Rectangle {
                    visible: sky.warm || sky.lights
                    anchors.centerIn: parent
                    radius: width/2
                    width: parent.width*2.15
                    height: width
                    color: sky.warm ? "#29ffa13b" : "#258affd6"
                }
            }
        }
    }
  '';
  lyricsQml = pkgs.writeText "End4Lyrics.qml" ''
    pragma ComponentBehavior: Bound
    import QtQuick
    import Quickshell.Io
    import Quickshell.Services.Mpris
    import qs.modules.common
    
    Item {
        id: root
        readonly property var prefs: Config.options.background
        readonly property var player: {
            const choices = Mpris.players.values.filter(p => p &&
                (/^org\.mpris\.MediaPlayer2\.spotify($|[._-])/i.test(p.dbusName) || /^spotify$/i.test(p.identity)))
            return choices.find(p => p.isPlaying) ?? choices[0] ?? null
        }
        readonly property string title: player?.trackTitle ?? ""
        readonly property string artist: player?.trackArtist || player?.trackAlbumArtist || ""
        readonly property string album: player?.trackAlbum ?? ""
        readonly property int duration: player?.lengthSupported ? Math.round(player.length) : 0
        readonly property string trackKey: player && title && artist ?
            JSON.stringify([title,artist,album,duration,prefs.lyricsOnline]) : ""
        property var rows: []
        property string mode: ""
        property int line: -1
        property string sentKey: ""
        property bool pending: false
        property bool ready: false
        function refresh() {
            if (!ready) return
            wait.stop()
            pending = false
            rows = []
            line = -1
            mode = "loading"
            if (trackKey) wait.restart()
        }
        onTrackKeyChanged: refresh()
        Component.onCompleted: { ready = true; refresh() }
        function start() {
            if (!trackKey) return
            if (lookup.running) { pending = true; return }
            pending = false
            sentKey = trackKey
            lookup.command = ["end4-fetch-lyrics", title, artist, album, String(duration), prefs.lyricsOnline ? "yes" : "no"]
            lookup.running = true
        }
        function sync() {
            songPosition = player?.positionSupported ? player.position : 0
            if (!player?.positionSupported || !rows.length || mode !== "sync") return
            const stamp = player.position + prefs.lyricsOffset / 1000
            let lo=0, hi=rows.length
            while (lo<hi) {
                const mid=(lo+hi)>>1
                if (rows[mid][0] <= stamp) lo=mid+1
                else hi=mid
            }
            line = lo-1
        }
        Timer { id: wait; interval: 480; onTriggered: root.start() }
        Process {
            id: lookup
            stdout: SplitParser {
                onRead: data => {
                    if (root.sentKey !== root.trackKey || !data.trim()) return
                    try {
                        const obj=JSON.parse(data)
                        root.mode=obj.mode
                        root.rows=obj.lines
                        lines.positionViewAtBeginning()
                        root.sync()
                    } catch(e) { root.mode="offline" }
                }
            }
            onExited: (code, status) => {
                if (root.pending) Qt.callLater(root.start)
                else if (root.sentKey === root.trackKey && root.mode === "loading") root.mode="offline"
            }
        }
        Timer {
            interval: 200
            repeat: true
            running: root.visible && root.player !== null && (root.player.isPlaying || root.mode==="sync")
            onTriggered: root.sync()
        }
        // Sample the wallpaper deck alone. Neither widgets nor lyrics feed back into this texture.
        property Item backdrop: null
        property string placementImage: ""
        property var reserved: []
        property string strategy: prefs.lyricsPlacement ?? "auto"
        readonly property bool showSpectrum: prefs.lyricsSpectrum ?? true
        property var proposed: null
        readonly property bool automatic: strategy!=="free"
        readonly property string locationKey: {
            if (!ready || !automatic || !trackKey || !placementImage || !visible || !backdrop ||
                width < card.width || height < card.height || width < 120 || !backdrop.visible) return ""
            return JSON.stringify({mode:strategy,image:placementImage,
                size:[Math.round(width),Math.round(height),Math.round(card.width),Math.round(card.height)],
                deck:[Math.round(backdrop.x),Math.round(backdrop.y),Math.round(backdrop.width),Math.round(backdrop.height)],
                avoid:reserved})
        }
        onLocationKeyChanged: {
            settle.stop()
            if (locationKey) settle.restart()
        }
        onStrategyChanged: if (!automatic) proposed=null
        Timer {
            id: settle
            interval: 360
            onTriggered: {
                if (!root.locationKey) return
                if (locator.running) { restart(); return }
                locator.snapshot=root.locationKey
                locator.command=["end4-lyrics-place",locator.snapshot]
                locator.running=true
            }
        }
        Process {
            id:locator
            property string snapshot:""
            stdout: SplitParser {
                onRead: data=>{
                    if (locator.snapshot!==root.locationKey || !root.automatic) return
                    try {
                        const answer=JSON.parse(data)
                        if (Number.isFinite(answer.x) && Number.isFinite(answer.y)) root.proposed=answer
                    } catch (e) { console.warn("Lyrics placement response unavailable") }
                }
            }
        }
        function bandValues(data) {
            const bands=data.trim().replace(/;$/, "").split(";").map(Number)
            if (bands.length===40 && bands.every(n=>Number.isFinite(n) && n>=0 && n<=100))
                return bands
            return null
        }
        readonly property bool listen: showSpectrum && visible && !!trackKey && !!player?.isPlaying
        Loader {
            id:spectrumReader
            active:root.listen
            sourceComponent: Process {
                id:analyzer
                property var levels:[]
                command:["end4-lyrics-spectrum"]
                running:true
                stdout:SplitParser {
                    onRead: data=>{
                        const bands=root.bandValues(data)
                        if (bands) analyzer.levels=bands
                    }
                }
                onExited: { levels=[]; if (root.listen) again.restart() }
                property Timer again: Timer {
                    interval:3600
                    onTriggered: if(root.listen) analyzer.running=true
                }
            }
        }
        readonly property var bandLevels: spectrumReader.item?.levels ?? []
    
    
        property color accent: Appearance.colors.colPrimary
        property real songPosition: 0
        property color wallpaperTone: accent
        readonly property bool monochrome: Appearance.monochromeShell
        readonly property bool brightWallpaper: !Appearance.m3colors.darkmode
        readonly property color panelTone: Appearance.m3colors.m3background
        readonly property real localLevel: automatic && (proposed?.brightness ?? -1)>=0 ?
            proposed.brightness : (.2126*wallpaperTone.r+.7152*wallpaperTone.g+.0722*wallpaperTone.b)
        readonly property real contrastLift: Math.max(0, (brightWallpaper ? 1-localLevel : localLevel) - .36)
        property color ink: accent
        property color light: Appearance.m3colors.m3onSurface
        property color rim: panelTone
        Behavior on ink { ColorAnimation {duration:310} }
        Behavior on light { ColorAnimation {duration:310} }
        Behavior on rim { ColorAnimation {duration:310} }
        readonly property bool glass: (prefs.lyricsGlass ?? 36)>0
        Item {
            id: card
            visible: root.trackKey.length>0
            width: Math.max(1,Math.min(464,root.width-32))
            height: Math.min(root.height,root.showSpectrum ? 244 : 206)
            readonly property real dx: Math.max(1,root.width-width-32)
            readonly property real dy: Math.max(1,root.height-height-32)
            readonly property real px: root.automatic && root.proposed ? root.proposed.x : 16+root.prefs.lyricsX*dx
            readonly property real py: root.automatic && root.proposed ? root.proposed.y : 16+root.prefs.lyricsY*dy
            x: Math.round(Math.max(0,Math.min(root.width-width,drag.moving ? drag.mx : px)))
            y: Math.round(Math.max(0,Math.min(root.height-height,drag.moving ? drag.my : py)))
            Behavior on x {
                enabled: !drag.moving
                NumberAnimation {duration:420;easing.type:Easing.OutCubic}
            }
            Behavior on y {
                enabled: !drag.moving
                NumberAnimation {duration:420;easing.type:Easing.OutCubic}
            }
            opacity: root.player?.isPlaying || hover.hovered ? 1 : .83
            Behavior on opacity {NumberAnimation{duration:260}}
            HoverHandler { id:hover;blocking:false }
            readonly property real tint: Math.max(0,Math.min(.8,(root.prefs.lyricsGlass ?? 36)/100))
            Loader {
                id:lens
                anchors.fill:parent
                active: card.visible && root.glass && !!root.backdrop && root.backdrop.visible
                    && GraphicsInfo.api!==GraphicsInfo.Software
                sourceComponent: Item {
                    readonly property bool available: optics.status!==ShaderEffect.Error
                    ShaderEffectSource {
                        id:sample
                        visible:false
                        width:card.width
                        height:card.height
                        sourceItem:root.backdrop
                        sourceRect:Qt.rect(card.x-(root.backdrop?.x ?? 0),card.y-(root.backdrop?.y ?? 0),card.width,card.height)
                        textureSize:Qt.size(Math.ceil(card.width),Math.ceil(card.height))
                        smooth:true
                        mipmap:true
                        live:true
                        hideSource:false
                    }
                    ShaderEffect {
                        id:optics
                        anchors.fill:parent
                        property var backdropTex:sample
                        property vector2d panelSize: Qt.vector2d(width,height)
                        property vector2d pointerPos: Qt.vector2d(hover.point.position.x/Math.max(1,width),hover.point.position.y/Math.max(1,height))
                        property real tintStrength: Math.min(.9,card.tint+root.contrastLift*.72)
                        property color glassBase:root.panelTone
                        property real hoverAmount:hover.hovered ? 1 : 0
                        property color accentInk:root.ink
                        property real monochrome:root.monochrome ? 1 : 0
                        Behavior on hoverAmount {NumberAnimation{duration:200}}
                        Behavior on glassBase {ColorAnimation{duration:230}}
                        fragmentShader:Qt.resolvedUrl("End4Liquid.frag.qsb")
                    }
                }
            }
            Rectangle {
                anchors.fill:parent
                visible:root.glass && !(lens.item?.available ?? false)
                color: Qt.rgba(root.panelTone.r,root.panelTone.g,root.panelTone.b,
                               Math.min(.96,.35+card.tint*.65+root.contrastLift*.59))
                radius:38
                antialiasing:true
            }
            // Live playback level, sampled from the lock screen's monitor configuration.
            Item {
                id:visualizer
                visible:root.showSpectrum
                x:28
                y:card.height-66
                width:card.width-56
                height:30
                readonly property real pitch:width/40
                Repeater {
                    model:root.showSpectrum ? 40 : 0
                    delegate:Rectangle {
                        required property int index
                        property real magnitude:(root.bandLevels[index] ?? 0)/100
                        x:index*visualizer.pitch+(visualizer.pitch-width)/2
                        width:Math.max(2,visualizer.pitch*.59)
                        height:3+(visualizer.height-3)*Math.pow(magnitude,.8)
                        radius:width/2
                        anchors.bottom:visualizer.bottom
                        color:root.ink
                        opacity:root.listen ? .7+.3*magnitude : .32
                        Behavior on height {NumberAnimation{duration:70;easing.type:Easing.OutQuad}}
                    }
                }
            }
    
    
            Rectangle {
                x:25; y:18; width:19; height:19; radius:10
                color:root.ink
                opacity: root.player?.isPlaying ? 1 : .62
                Rectangle {anchors.centerIn:parent; width:7; height:7; radius:4; color:root.rim}
                Rectangle {anchors.centerIn:parent; width:3; height:3; radius:2; color:root.light}
            }
            Text {
                x:57; y:15; height:24
                width:card.width-95
                font.pixelSize:14
                font.weight:Font.DemiBold
                text:root.title+"   ·   "+root.artist
                textFormat:Text.PlainText
                verticalAlignment:Text.AlignVCenter
                elide:Text.ElideRight
                color:root.ink
                style: Text.Normal
            }
            Text {
                anchors.right:parent.right
                anchors.rightMargin:20
                y:14
                text:"⠿"
                font.pixelSize:20
                opacity:drag.containsMouse ? .78 : 0
                Behavior on opacity {NumberAnimation{duration:170}}
                color:root.ink
            }
            MouseArea {
                id: drag
                hoverEnabled:true
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: 48
                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                property point origin
                property point initial
                property bool moving:false
                property real mx:0
                property real my:0
                onPressed: e=>{
                    origin=mapToItem(root,e.x,e.y)
                    initial=Qt.point(card.x,card.y)
                }
                onPositionChanged: e=>{
                    if (!pressed) return
                    const here=mapToItem(root,e.x,e.y)
                    if (!moving && Math.hypot(here.x-origin.x,here.y-origin.y)<5) return
                    mx=Math.max(16,Math.min(16+card.dx,initial.x+here.x-origin.x))
                    my=Math.max(16,Math.min(16+card.dy,initial.y+here.y-origin.y))
                    moving=true
                }
                onReleased: {
                    if (!moving) return
                    root.prefs.lyricsX=(mx-16)/card.dx
                    root.prefs.lyricsY=(my-16)/card.dy
                    root.prefs.lyricsPlacement="free"
                    moving=false
                }
                onCanceled: moving=false
            }
    
            ListView {
                id:lines
                x:24; y:45; width:card.width-48; height:132
                clip:true
                visible:count>0
                model:root.rows
                interactive:root.mode==="plain" || !root.player?.positionSupported
                currentIndex:root.line
                highlightRangeMode:interactive ? ListView.NoHighlightRange : ListView.StrictlyEnforceRange
                preferredHighlightBegin:44
                preferredHighlightEnd:88
                highlightMoveDuration:280
                highlightMoveVelocity:-1
                delegate: Text {
                    required property var modelData
                    required property int index
                    readonly property bool activeLine: !lines.interactive && index===root.line
                    width:lines.width
                    height:44
                    text:modelData[1]
                    textFormat:Text.PlainText
                    font.pixelSize:activeLine ? 20 : lines.interactive ? 16 : 15
                    font.weight:activeLine ? Font.Bold : Font.Medium
                    fontSizeMode:Text.Fit
                    minimumPixelSize:13
                    color:activeLine || lines.interactive ? root.ink : root.light
                    opacity:activeLine || lines.interactive ? 1 : root.monochrome ? .90 : .84
                    style: Text.Normal
                    wrapMode:Text.Wrap
                    maximumLineCount:2
                    elide:Text.ElideRight
                    verticalAlignment:Text.AlignVCenter
                    Behavior on color {ColorAnimation{duration:135}}
                    Behavior on opacity {NumberAnimation{duration:200}}
                    Behavior on font.pixelSize {NumberAnimation{duration:210;easing.type:Easing.OutCubic}}
                }
            }
            Rectangle {
                visible:root.duration>0 && !!root.player?.positionSupported
                x:28; y:card.height-22
                width:Math.max(1,card.width-56)
                radius:2
                height:2
                color:Qt.rgba(root.ink.r,root.ink.g,root.ink.b,.23)
                Rectangle {
                    radius:2
                    height:parent.height
                    color:root.ink
                    width:parent.width*Math.max(0,Math.min(1,root.songPosition/Math.max(1,root.duration)))
                    Behavior on width {NumberAnimation{duration:200}}
                }
            }
    
            Text {
                x: 24; y: 46; width: card.width-48; height: 126
                visible: !root.rows.length
                wrapMode: Text.WordWrap
                verticalAlignment: Text.AlignVCenter
                color: root.light
                style: Text.Normal
                font.pixelSize: 15
                text: root.mode==="local" ? "No local lyrics. Click to share song details with LRCLIB and enable online lyrics."
                    : root.mode==="loading" ? "Finding lyrics…"
                    : root.mode==="instrumental" ? "Instrumental"
                    : root.mode==="offline" ? "Lyrics unavailable. Click to retry."
                    : "No matching lyrics for this track."
                MouseArea {
                    anchors.fill: parent
                    enabled: root.mode==="local" || root.mode==="offline"
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.mode==="local") root.prefs.lyricsOnline=true
                        else root.refresh()
                    }
                }
            }
        }
    }
  '';
  livePatch = pkgs.writeText "end4-live.patch" ''
    --- a/ii/modules/settings/BackgroundConfig.qml
    +++ b/ii/modules/settings/BackgroundConfig.qml
    @@ -9,6 +9,259 @@
     
     ContentPage {
         forceWidth: true
    +
    +    ContentSection {
    +        id: liveSettings
    +        icon: "animation"
    +        title: Translation.tr("Live scenes and shuffle")
    +        readonly property var prefs: Config.options.background
    +        property string message: ""
    +        function choose(args) {
    +            if (changer.running) return
    +            message = ""
    +            changer.command = ["end4-random-wallpaper"].concat(args)
    +            changer.running = true
    +        }
    +        Process {
    +            id: changer
    +            onExited: (code, status) => {
    +                if (code !== 0) liveSettings.message = Translation.tr("The wallpaper was not changed. Check the desktop notification for details.")
    +            }
    +        }
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.Wrap
    +            text: Translation.tr("Choose an offline scene. The lights, rain, snow and lanterns respond to the pointer.")
    +        }
    +        GridLayout {
    +            columns: 2
    +            Layout.fillWidth: true
    +            columnSpacing: 10
    +            rowSpacing: 10
    +            Repeater {
    +                model: [
    +                    {key:"aurora", name:Translation.tr("Polar lights")},
    +                    {key:"rain", name:Translation.tr("Neon rain")},
    +                    {key:"lanterns", name:Translation.tr("Lantern bay")},
    +                    {key:"snow", name:Translation.tr("Moonlit snow")}
    +                ]
    +                delegate: Rectangle {
    +                    id: sceneTile
    +                    required property var modelData
    +                    Layout.fillWidth: true
    +                    Layout.preferredWidth: 220
    +                    Layout.preferredHeight: 128
    +                    radius: 16
    +                    clip: true
    +                    color: "#111726"
    +                    Image {
    +                        anchors.fill: parent
    +                        asynchronous: true
    +                        sourceSize: Qt.size(580,320)
    +                        fillMode: Image.PreserveAspectCrop
    +                        source: "file://"+Quickshell.env("END4_SCENES").split("/").map(encodeURIComponent).join("/")+"/"+sceneTile.modelData.key+".png"
    +                    }
    +                    Loader {
    +                        anchors.fill: parent
    +                        active: sceneHover.hovered
    +                        sourceComponent: End4LiveScene { scene: sceneTile.modelData.key; compact: true }
    +                    }
    +                    HoverHandler { id: sceneHover }
    +                    Rectangle {
    +                        anchors.fill: parent
    +                        color: "transparent"
    +                        border.width: sceneHover.hovered ? 2 : 0
    +                        border.color: "white"
    +                        radius: 3
    +                    }
    +                    Rectangle {
    +                        x: 10; y: parent.height-height-9
    +                        color: "#cf101722"
    +                        radius: 13
    +                        width: sceneName.implicitWidth+22; height: 28
    +                        StyledText { id: sceneName; anchors.centerIn: parent; color:"white"; text: sceneTile.modelData.name }
    +                    }
    +                    TapHandler { onTapped: liveSettings.choose(["scene",sceneTile.modelData.key]) }
    +                }
    +            }
    +        }
    +        StyledText { text: Translation.tr("Effect on this wallpaper") }
    +        ConfigSelectionArray {
    +            currentValue: liveSettings.prefs.liveEffect
    +            onSelected: v => liveSettings.prefs.liveEffect = v
    +            options: [
    +                {value:"auto",displayName:Translation.tr("Auto")},
    +                {value:"aurora",displayName:Translation.tr("Aurora")},
    +                {value:"rain",displayName:Translation.tr("Rain")},
    +                {value:"lanterns",displayName:Translation.tr("Lanterns")},
    +                {value:"snow",displayName:Translation.tr("Snow")},
    +                {value:"off",displayName:Translation.tr("Off")}
    +            ]
    +        }
    +        ConfigSwitch {
    +            buttonIcon: "mouse"
    +            text: Translation.tr("React to the pointer")
    +            checked: liveSettings.prefs.livePointer
    +            onCheckedChanged: liveSettings.prefs.livePointer = checked
    +        }
    +        StyledText { text: Translation.tr("Shuffle source") }
    +        ConfigSelectionArray {
    +            currentValue: liveSettings.prefs.rotationSource
    +            onSelected: v => {
    +                liveSettings.prefs.rotationSource = v
    +                if (v === "videos" || v === "mix") liveSettings.prefs.holdVideo = false
    +            }
    +            options: [
    +                {value:"mix",displayName:Translation.tr("Mixed")},
    +                {value:"live",displayName:Translation.tr("Live scenes")},
    +                {value:"stills",displayName:Translation.tr("Pictures")},
    +                {value:"videos",displayName:Translation.tr("Videos")},
    +                {value:"workshop",displayName:Translation.tr("Workshop")}
    +            ]
    +        }
    +        ConfigSwitch {
    +            buttonIcon: "shuffle"
    +            text: Translation.tr("Rotate wallpapers automatically")
    +            checked: liveSettings.prefs.rotationEnabled
    +            onCheckedChanged: liveSettings.prefs.rotationEnabled = checked
    +        }
    +        ConfigSpinBox {
    +            icon: "timer"
    +            text: Translation.tr("Minutes between wallpapers")
    +            enabled: liveSettings.prefs.rotationEnabled
    +            value: liveSettings.prefs.rotationMinutes
    +            from: 5
    +            to: 1440
    +            stepSize: 5
    +            onValueChanged: liveSettings.prefs.rotationMinutes = value
    +        }
    +        ConfigSwitch {
    +            buttonIcon: "cloud_download"
    +            text: Translation.tr("Allow online video downloads in Mixed and Videos")
    +            checked: liveSettings.prefs.onlineRotation
    +            onCheckedChanged: liveSettings.prefs.onlineRotation = checked
    +        }
    +        ColumnLayout {
    +            visible: liveSettings.prefs.onlineRotation
    +            Layout.fillWidth: true
    +            StyledText {
    +                Layout.fillWidth: true
    +                wrapMode: Text.Wrap
    +                text: Translation.tr("Each automatic video download can use up to 100 MiB. Clips are checked before playback.")
    +            }
    +            ConfigSelectionArray {
    +                currentValue: liveSettings.prefs.videoProvider
    +                onSelected: v => liveSettings.prefs.videoProvider = v
    +                options: [{value:"commons",displayName:"Wikimedia Commons"},{value:"nasa",displayName:"NASA"}]
    +            }
    +            ToolbarTextField {
    +                Layout.fillWidth: true
    +                Layout.fillHeight: false
    +                maximumLength: 100
    +                text: liveSettings.prefs.videoKeyword
    +                placeholderText: Translation.tr("Search words for automatic video downloads")
    +                onEditingFinished: liveSettings.prefs.videoKeyword = text.trim() || "waterfall"
    +            }
    +        }
    +        RowLayout {
    +            enabled: !changer.running
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Shuffle now")
    +                materialIcon: "shuffle"
    +                onClicked: liveSettings.choose(["shuffle"])
    +            }
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Random scene")
    +                materialIcon: "landscape"
    +                onClicked: liveSettings.choose(["scene"])
    +            }
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Random video")
    +                materialIcon: "movie"
    +                onClicked: liveSettings.choose(["videos"])
    +            }
    +        }
    +        StyledText {
    +            visible: text.length > 0
    +            Layout.fillWidth: true
    +            wrapMode: Text.Wrap
    +            text: changer.running ? Translation.tr("Checking wallpaper…") : liveSettings.message
    +        }
    +    }
    +
    +    ContentSection {
    +        title: Translation.tr("Steam Workshop media")
    +        icon: "shield"
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.Wrap
    +            text: Translation.tr("Import a local Wallpaper Engine item by ID or leave it blank to shuffle. MP4 and WebM play directly. Scene packages use a JPG or PNG preview with local effects. Scripts, web projects and packages never run. Imports require a clean ClamAV scan.")
    +        }
    +        RowLayout {
    +            Layout.fillWidth: true
    +            ToolbarTextField {
    +                id: workshopId
    +                Layout.fillWidth: true
    +                Layout.fillHeight: false
    +                maximumLength: 20
    +                placeholderText: Translation.tr("Optional Workshop ID")
    +            }
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Scan and apply")
    +                materialIcon: "verified_user"
    +                onClicked: liveSettings.choose(["workshop", workshopId.text.trim()])
    +            }
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Browse")
    +                materialIcon: "open_in_new"
    +                onClicked: Qt.openUrlExternally("https://steamcommunity.com/workshop/browse/?appid=431960")
    +            }
    +        }
    +    }
    +
    +    ContentSection {
    +        title: Translation.tr("Spotify lyrics")
    +        icon: "lyrics"
    +        ConfigSwitch {
    +            buttonIcon: "music_note"
    +            text: Translation.tr("Show Spotify lyrics on the desktop")
    +            checked: Config.options.background.lyricsEnabled
    +            onCheckedChanged: Config.options.background.lyricsEnabled = checked
    +        }
    +        ConfigSwitch {
    +            buttonIcon: "language"
    +            text: Translation.tr("Send song details to LRCLIB for missing lyrics")
    +            checked: Config.options.background.lyricsOnline
    +            onCheckedChanged: Config.options.background.lyricsOnline = checked
    +        }
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.Wrap
    +            text: Translation.tr("Drag the header to move the panel. Local lyrics are read from ~/.local/share/end4/lyrics/Artist - Title.lrc. Online lookup sends the title, artist, album and duration.")
    +        }
    +        ConfigSpinBox {
    +            icon: "timer"
    +            text: Translation.tr("Lyrics advance (ms)")
    +            from: -5000
    +            to: 5000
    +            stepSize: 100
    +            value: Config.options.background.lyricsOffset
    +            onValueChanged: Config.options.background.lyricsOffset = value
    +        }
    +        RowLayout {
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Open Spotify")
    +                materialIcon: "play_arrow"
    +                onClicked: Quickshell.execDetached(["spotify"])
    +            }
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Reset position")
    +                materialIcon: "my_location"
    +                onClicked: { Config.options.background.lyricsX=.045; Config.options.background.lyricsY=.85 }
    +            }
    +        }
    +    }
    +
     
         ContentSection {
             title: Translation.tr("Video wallpaper")
    @@ -165,7 +418,7 @@
             StyledText {
                 Layout.fillWidth: true
                 wrapMode: Text.WordWrap
    -            text: Translation.tr("Preview downloads one clip up to 100 MiB and checks sample frames. Apply saves it in Videos/Wallpapers. Samples can miss sensitive content.")
    +            text: Translation.tr("Preview downloads up to 100 MiB, scans with ClamAV and checks sample frames. Apply saves it in Videos/Wallpapers. Samples can miss sensitive content.")
             }
             StyledText {
                 Layout.fillWidth: true
    @@ -173,7 +426,7 @@
                 textFormat: Text.PlainText
                 visible: text.length > 0
                 text: videoCatalog.operation === "search" ? Translation.tr("Searching for videos…")
    -                : videoCatalog.operation === "preview" ? Translation.tr("Downloading and checking video…")
    +                : videoCatalog.operation === "preview" ? Translation.tr("Downloading, scanning and checking video…")
                     : videoCatalog.operation === "apply" ? Translation.tr("Saving and applying wallpaper…")
                     : videoCatalog.statusText
             }
    --- a/ii/modules/settings/QuickConfig.qml
    +++ b/ii/modules/settings/QuickConfig.qml
    @@ -54,6 +54,43 @@
         }
     
         ContentSection {
    +        id: bluetoothCheck
    +        title: Translation.tr("Bluetooth and audio")
    +        icon: "bluetooth_audio"
    +        property string report: ""
    +        Process {
    +            id: inspectRadio
    +            command: ["end4-bluetooth-status"]
    +            stdout: StdioCollector {
    +                onStreamFinished: bluetoothCheck.report = text.trim()
    +            }
    +            onExited: (code, status) => {
    +                if (code !== 0) bluetoothCheck.report = Translation.tr("Could not inspect Bluetooth services.")
    +            }
    +        }
    +        RowLayout {
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Check Bluetooth")
    +                materialIcon: "network_check"
    +                enabled: !inspectRadio.running
    +                onClicked: inspectRadio.running = true
    +            }
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Bluetooth manager")
    +                materialIcon: "bluetooth"
    +                onClicked: Quickshell.execDetached(["blueman-manager"])
    +            }
    +        }
    +        StyledText {
    +            Layout.fillWidth: true
    +            visible: text.length > 0
    +            textFormat: Text.PlainText
    +            wrapMode: Text.Wrap
    +            text: inspectRadio.running ? Translation.tr("Checking adapter, pairing and audio…") : bluetoothCheck.report
    +        }
    +    }
    +
    +    ContentSection {
             id: desktopControls
             Layout.fillWidth: true
             title: Translation.tr("Desktop controls")
    @@ -137,7 +174,7 @@
             StyledText {
                 Layout.fillWidth: true
                 wrapMode: Text.Wrap
    -            text: Translation.tr("When downloads are off or Wallhaven is unavailable, rotation uses screened images from Pictures/Wallpapers.")
    +            text: Translation.tr("Change your shuffle sources in Background. Picture rotation falls back to Pictures/Wallpapers.")
             }
     
             RowLayout {
    --- a/ii/modules/common/Config.qml
    +++ b/ii/modules/common/Config.qml
    @@ -212,7 +212,18 @@
                     }
                     property bool hideExplicitWallpapers: true
                     property bool pauseVideo: false
    -                property bool holdVideo: true
    +                property bool holdVideo: false
    +                property string liveEffect: "auto"
    +                property bool livePointer: true
    +                property string rotationSource: "mix"
    +                property bool onlineRotation: false
    +                property string videoProvider: "commons"
    +                property string videoKeyword: "waterfall"
    +                property bool lyricsEnabled: true
    +                property bool lyricsOnline: false
    +                property int lyricsOffset: 0
    +                property real lyricsX: 0.045
    +                property real lyricsY: 0.85
                     property bool perWallpaper: true
                     property string transitionStyle: "circle"
                     property int transitionDuration: 800
    --- a/ii/modules/ii/background/Background.qml
    +++ b/ii/modules/ii/background/Background.qml
    @@ -238,6 +238,29 @@
                     }
                 }
     
    +            // Only animate an approved background when the desktop can be seen.
    +            Loader {
    +                id: end4Effects
    +                anchors.fill: parent
    +                readonly property string kind: {
    +                    const effect = Config.options.background.liveEffect
    +                    if (effect !== "auto") return ["aurora","lanterns","rain","snow"].includes(effect) ? effect : "off"
    +                    const path = Wallpapers.currentImage
    +                    if (!bgRoot.wallpaperIsVideo && path.includes("/end4/workshop-media/steam-")) return "aurora"
    +                    const directory = Quickshell.env("END4_SCENES")
    +                    if (!directory || !path.startsWith(directory+"/")) return "off"
    +                    const filename = path.slice(directory.length+1)
    +                    return ["aurora.png","lanterns.png","rain.png","snow.png"].includes(filename) ? filename.slice(0,-4) : "off"
    +                }
    +                active: bgRoot.visible && !GlobalStates.screenLocked && !bgRoot.activeWorkspaceWithFullscreen
    +                        && wallpaper.visible && !wallpaper.waitingForApproval && !wallpaper.busy
    +                        && !wallpaper.blocked && kind !== "off"
    +                sourceComponent: End4LiveScene {
    +                    scene: end4Effects.kind
    +                    interactive: Config.options.background.livePointer
    +                }
    +            }
    +
                 WidgetCanvas {
                     id: widgetCanvas
                     width: parent.width
    @@ -291,6 +314,14 @@
                         }
                     }
                 }
    +
    +            Loader {
    +                anchors.fill: parent
    +                active: Config.options.background.lyricsEnabled && bgRoot.visible && !GlobalStates.screenLocked
    +                    && !bgRoot.activeWorkspaceWithFullscreen && !bgRoot.wallpaperSafetyTriggered
    +                    && bgRoot.modelData === Quickshell.screens[0]
    +                sourceComponent: End4Lyrics {}
    +            }
             }
         }
     }
    --- a/ii/modules/ii/wallpaperSelector/WallpaperSelector.qml
    +++ b/ii/modules/ii/wallpaperSelector/WallpaperSelector.qml
    @@ -78,7 +78,7 @@
             if (wallpaperSelectorLoader.active && wallpaperSelectorLoader.item)
                 wallpaperSelectorLoader.item.chooseRandom()
             else
    -            Wallpapers.randomFromCurrentFolder()
    +            Wallpapers.shuffleSources()
         }
     
         IpcHandler {
    @@ -103,7 +103,7 @@
     
         GlobalShortcut {
             name: "wallpaperSelectorRandom"
    -        description: "Select random wallpaper in current folder"
    +        description: "Shuffle selected sources or the open picker folder"
             onPressed: {
                 root.pickRandom();
             }
    --- a/ii/services/Wallpapers.qml
    +++ b/ii/services/Wallpapers.qml
    @@ -177,6 +177,10 @@
         function randomFromCurrentFolder(darkMode = null, query = "") {
             if (!folderShuffle.running && root.effectiveDirectory)
                 folderShuffle.exec(["end4-random-wallpaper", "folder", root.effectiveDirectory, query, typeof darkMode !== "boolean" ? "" : darkMode ? "dark" : "light"])
    +    }
    +
    +    function shuffleSources() {
    +        if (!folderShuffle.running) folderShuffle.exec(["end4-random-wallpaper","shuffle"])
         }
     
         readonly property bool randomBusy: folderShuffle.running
    @@ -290,6 +294,7 @@
                 if (Directories.videos) root.setDirectory(Directories.videos)
                 root.scheduleScan()
             }
    +        function shuffle(): void { root.shuffleSources() }
             function previewTransition(): void { root.previewTransitionRequested() }
     
             function apply(path: string): void {
    --- a/hypr/variables.lua
    +++ b/hypr/variables.lua
    @@ -6,14 +6,14 @@
     
     -- Apps
     -- PULL REQUESTS ADDING MORE WILL NOT BE ACCEPTED, CONFIG FOR YOURSELF
    -terminal = "uwsm app -- kitty --start-as=normal"
    -fileManager = "uwsm app -- dolphin"
    -browser = "uwsm app -- end4-open-browser"
    +terminal = "kitty --start-as=normal"
    +fileManager = "dolphin"
    +browser = "end4-open-browser"
     codeEditor = "~/.config/hypr/hyprland/scripts/launch_first_available.sh 'zeditor' 'zed' 'windsurf' 'antigravity' 'code' 'codium' 'cursor' 'zedit' 'kate' 'gnome-text-editor' 'emacs' 'command -v nvim && kitty -1 nvim' 'kitty nano'"
     officeSoftware = "~/.config/hypr/hyprland/scripts/launch_first_available.sh 'wps' 'onlyoffice-desktopeditors' 'libreoffice'"
     textEditor = "~/.config/hypr/hyprland/scripts/launch_first_available.sh 'kate' 'gnome-text-editor' 'emacs' 'kitty nano'"
    -volumeMixer = "uwsm app -- pavucontrol-qt"
    +volumeMixer = "pavucontrol-qt"
     settingsApp = "qs -p \"''${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/ii/settings.qml\""
    -taskManager = "uwsm app -- kitty btop"
    +taskManager = "kitty btop"
     
     workspaceGroupSize = 10
  '';
  sceneRoot = "${config.xdg.dataHome}/end4/scenes";
  sceneArt = pkgs.runCommand "end4-live-scenes" { } ''
    ${pkgs.python3.withPackages (p: [ p.pillow ])}/bin/python3 ${sceneCode} "$out"
  '';
  mediaCheck = pkgs.writeShellScriptBin "end4-media-check" ''
    export PATH=${lib.makeBinPath [ pkgs.clamav ]}:$PATH
    exec ${pkgs.python3}/bin/python3 ${mediaCode} "$@"
  '';
  lyricsTool = pkgs.writeShellScriptBin "end4-fetch-lyrics" ''
    export SSL_CERT_FILE="${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
    exec ${pkgs.python3}/bin/python3 ${lyricsCode} "$@"
  '';
  bluetoothStatus = pkgs.writeShellScriptBin "end4-bluetooth-status" ''
    export PATH=${lib.makeBinPath (with pkgs; [ systemd bluez util-linux procps (lib.getBin pulseaudio) ])}:$PATH
    exec ${pkgs.python3}/bin/python3 ${radioCode}
  '';
  # Normal UWSM autostart handles the applet. Fill in only if it did not start.
  pairingAgent = pkgs.writeShellScript "end4-blueman-fallback" ''
    ${pkgs.coreutils}/bin/sleep 5
    if ${pkgs.procps}/bin/pgrep -u "$UID" -f '(^|/| )blueman-applet( |$)' >/dev/null; then exit 0; fi
    exec ${pkgs.blueman}/bin/blueman-applet
  '';

  galleryQml = pkgs.writeText "End4VideoGrid.qml" ''
    pragma ComponentBehavior: Bound
    import QtQuick
    import QtQuick.Layouts
    import QtQuick.Controls
    import QtMultimedia as Media
    import Quickshell.Io
    import qs.modules.common
    import qs.modules.common.widgets
    import qs.services

    ColumnLayout {
        id: gallery
        signal applied()
        signal leave()
        property string provider: "anime"
        property var sources: [
            {key:"anime", label:"All anime", term:""},
            {key:"lofi", label:"Lo-fi", term:""},
            {key:"samurai", label:"Samurai", term:""},
            {key:"rain", label:"City lights", term:""},
            {key:"sakura", label:"Sakura", term:""}
        ]
        property string action: ""
        property string feedback: ""
        property string hint: ""
        property int offset: 0
        property int more: -1
        property var pages: []
        property var results: []
        property var posters: ({})
        property int generation: 0
        property var selectedClip: null
        property var preview: null
        property int first: 0
        readonly property int pageSize: 8
        readonly property var currentRows: results.slice(first,first+pageSize)
        readonly property bool busy: task.running || action.length>0
        readonly property bool canNext: first+pageSize < results.length || more>=0
        spacing: 8

        function call(name, params) {
            if (busy) return
            feedback=""
            action=name
            task.command=["end4-video-source",name].concat(params)
            task.running=true
        }
        function search(page,back) {
            if (busy) return
            preview=null
            selectedClip=null
            generation++
            hint=""
            posters=({})
            results=[]
            if (back) pages=pages.slice(0,-1)
            else if (page===0) pages=[]
            else pages=pages.concat([offset])
            offset=page
            first=0
            more=-1
            call("search",[provider,keywords.text.trim(),String(page)])
        }
        function changeSource(option) {
            if (busy) return
            provider=option.key
            keywords.text=option.term
            search(0,false)
        }
        function loadPosters() {
            generation++
            posters=({})
            hint=""
            tiles.currentIndex=currentRows.length ? 0 : -1
            tiles.positionViewAtBeginning()
            if (!currentRows.length) return
            images.startPending=true
            images.startBatch()
        }
        function nextPage() {
            if (busy || !canNext) return
            if (first+pageSize<results.length) { first+=pageSize;loadPosters() }
            else search(more,false)
        }
        function previousPage() {
            if (busy) return
            if (first>0) { first-=pageSize;loadPosters() }
            else if (pages.length) search(pages[pages.length-1],true)
        }
        function select(row) {
            if (!row || busy) return
            selectedClip=row
            call("preview",[JSON.stringify(row)])
        }
        function chooseRandom() {
            if (busy || !results.length) return
            selectedClip=null
            preview=null
            call("pick",[provider,keywords.text.trim()])
        }
        function goBack() {
            if (preview && !busy) { preview=null;tiles.forceActiveFocus() }
            else leave()
        }
        function finish(response) {
            const name=action
            action=""
            if (!response.ok) {
                feedback=response.error || Translation.tr("Unable to load this video. Try another selection.")
                return
            }
            if (name==="search") {
                results=response.items
                more=response.more
                if (!results.length) feedback=Translation.tr("No matches here. Clear your search or choose All anime.")
                loadPosters()
            } else if (name==="preview") {
                preview=response
            } else if (name==="apply" || name==="pick") {
                preview=null
                applied()
            }
        }
        Component.onCompleted: search(0,false)
        Process {
            id: task
            stdout: SplitParser {
                onRead: data=>{
                    if (!gallery.action || !data.trim()) return
                    try { gallery.finish(JSON.parse(data)) }
                    catch(e) { gallery.finish({ok:false}) }
                }
            }
            onExited: (code,status)=>{
                if (gallery.action) {
                    const last=gallery.action
                    Qt.callLater(()=>{if (gallery.action===last && !task.running) gallery.finish({ok:false,error:Translation.tr("Video helper stopped. Retry or open the source page.")})})
                }
            }
        }
        Process {
            id: images
            property int ticket: 0
            property bool startPending: false
            function startBatch() {
                if (running || !startPending) return
                startPending=false
                if (!gallery.currentRows.length) return
                ticket=gallery.generation
                command=["end4-video-source","cards",JSON.stringify(gallery.currentRows.map(row=>({thumb:row.thumb ?? ""})))]
                running=true
            }
            stdout: SplitParser {
                onRead: line=>{
                    if (images.ticket!==gallery.generation || !line.trim()) return
                    try {
                        const r=JSON.parse(line)
                        if (r.ok) { gallery.posters=r.thumbs; gallery.hint=r.warning || "" }
                        else gallery.hint=r.error || Translation.tr("Previews unavailable")
                    } catch(e) { gallery.hint=Translation.tr("Previews unavailable") }
                }
            }
            onExited: (code,status)=>{
                if(code!==0 && images.ticket===gallery.generation) gallery.hint=Translation.tr("Thumbnail helper stopped. Please retry.")
                Qt.callLater(images.startBatch)
            }
        }
        Flow {
            Layout.fillWidth: true
            spacing: 5
            enabled: !gallery.busy
            Repeater {
                model: gallery.sources
                delegate: RippleButton {
                    id: source
                    required property var modelData
                    implicitWidth: buttonLabel.implicitWidth+28
                    implicitHeight: 36
                    buttonRadius: 18
                    toggled: gallery.provider===modelData.key
                    colBackgroundToggled: Appearance.colors.colSecondaryContainer
                    contentItem: StyledText {
                        id: buttonLabel
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: source.modelData.label
                        color: source.toggled ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnLayer1
                    }
                    onClicked: gallery.changeSource(source.modelData)
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: !gallery.preview
            ToolbarTextField {
                id: keywords
                enabled: !gallery.busy
                Layout.fillWidth: true
                Layout.minimumWidth: 50
                Layout.fillHeight: false
                maximumLength: 100
                placeholderText: Translation.tr("Search anime wallpapers — train, rain, katana…")
                onAccepted: gallery.search(0,false)
            }
            RippleButtonWithIcon {
                mainText: Translation.tr("Search")
                materialIcon: "search"
                enabled: !gallery.busy
                onClicked: gallery.search(0,false)
            }
            RippleButtonWithIcon {
                mainText: Translation.tr("Random video")
                materialIcon: "shuffle"
                enabled: !gallery.busy && gallery.results.length>0
                onClicked: gallery.chooseRandom()
            }
        }
        StyledText {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            visible: text.length>0
            text: gallery.action==="search" ? Translation.tr("Searching…")
                : gallery.action==="pick" ? Translation.tr("Checking and applying a random video…")
                : gallery.action==="preview" ? Translation.tr("Checking the video preview…")
                : gallery.action==="apply" ? Translation.tr("Checking and applying the HD video…")
                : gallery.feedback || gallery.hint
        }
        RippleButtonWithIcon {
            mainText: Translation.tr("Retry thumbnails")
            materialIcon: "refresh"
            visible: !gallery.preview && !!gallery.hint && !images.running
            enabled: !gallery.busy
            onClicked: gallery.loadPosters()
        }
        RowLayout {
            visible: !gallery.preview && !!gallery.selectedClip?.page && gallery.feedback.length>0
            RippleButtonWithIcon {
                mainText: Translation.tr("Retry preview")
                materialIcon: "refresh"
                enabled: !gallery.busy
                onClicked: gallery.select(gallery.selectedClip)
            }
            RippleButtonWithIcon {
            mainText: Translation.tr("Open on MotionBGS")
            materialIcon: "open_in_new"
            onClicked: Qt.openUrlExternally(gallery.selectedClip.page)
            }
        }
        GridView {
            id: tiles
            visible: !gallery.preview
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 75
            readonly property int columns: Math.max(1,Math.min(4,Math.floor(width/215)))
            cellWidth: Math.floor(width/columns)
            cellHeight: Math.max(148,Math.floor(cellWidth*.6)+70)
            clip: true
            keyNavigationEnabled: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
            model: gallery.currentRows
            Keys.onReturnPressed: gallery.select(gallery.currentRows[currentIndex])
            Keys.onEnterPressed: gallery.select(gallery.currentRows[currentIndex])
            delegate: Item {
                id: tile
                required property var modelData
                required property int index
                width: tiles.cellWidth
                height: tiles.cellHeight
                readonly property string photo: tile.modelData.local || gallery.posters[String(index)] || ""
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 4
                    color: Appearance.colors.colLayer2
                    radius: 15
                    border.color: hover.hovered || (tiles.activeFocus && tiles.currentIndex===tile.index) ? Appearance.colors.colPrimary : "transparent"
                    border.width: 2
                    Image {
                        id: picture
                        anchors {top: parent.top;left:parent.left;right:parent.right;margins:8}
                        height: parent.height-74
                        clip: true
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        sourceSize: Qt.size(560,320)
                        source: tile.photo
                        visible: status===Image.Ready
                    }
                    Rectangle {
                        anchors.centerIn: picture
                        width: 40
                        height: 40
                        radius: 20
                        color: "#ad101218"
                        MaterialSymbol { anchors.centerIn:parent; text:"play_arrow"; iconSize:25; color:"white" }
                    }
                    StyledText {
                        anchors {top:picture.bottom;topMargin:5;left:parent.left;right:parent.right;leftMargin:11;rightMargin:11}
                        id: title
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: tile.modelData.title
                        font.weight: Font.DemiBold
                    }
                    StyledText {
                        anchors {top:title.bottom;topMargin:2;left:parent.left;right:parent.right;leftMargin:11;rightMargin:11}
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        font.pixelSize: 12
                        color: Appearance.colors.colSubtext
                        text: tile.modelData.info
                    }
                    HoverHandler {id:hover;cursorShape:Qt.PointingHandCursor}
                    TapHandler {onTapped: {tiles.currentIndex=tile.index;gallery.select(tile.modelData)}}
                }
            }
        }
        ColumnLayout {
            visible: gallery.preview!==null
            Layout.fillHeight: true
            Layout.fillWidth: true
            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                text: (gallery.selectedClip?.title ?? "")+"  ·  "+(gallery.selectedClip?.credit ?? gallery.selectedClip?.info ?? "")
            }
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 75
                Image {
                    anchors.fill: parent
                    source: gallery.preview?.poster ?? ""
                    fillMode: Image.PreserveAspectFit
                }
                Loader {
                    anchors.fill: parent
                    active: gallery.preview!==null && !gallery.busy && gallery.visible
                    sourceComponent: Media.VideoOutput {
                        id: display
                        fillMode: Media.VideoOutput.PreserveAspectFit
                        Media.MediaPlayer {
                            id: movie
                            source: gallery.preview?.video ?? ""
                            videoOutput: display
                            audioOutput: null
                            loops: Media.MediaPlayer.Infinite
                            Component.onCompleted: play()
                            Component.onDestruction: stop()
                            onErrorOccurred: (code,error) => gallery.feedback=Translation.tr("Could not play this clip. Try another video.")
                        }
                    }
                }
            }
            RowLayout {
                enabled: !gallery.busy
                RippleButtonWithIcon { mainText:Translation.tr("Back");materialIcon:"arrow_back";onClicked:gallery.goBack() }
                RippleButtonWithIcon {
                    mainText:Translation.tr("Apply HD")
                    materialIcon:"wallpaper"
                    onClicked:gallery.call("apply",[JSON.stringify(gallery.selectedClip)])
                }
                RippleButtonWithIcon {
                    visible: !!gallery.selectedClip?.page
                    mainText:Translation.tr("Source")
                    materialIcon:"open_in_new"
                    onClicked:Qt.openUrlExternally(gallery.selectedClip.page)
                }
                StyledText {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: gallery.preview?.info ?? ""
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            visible: gallery.preview===null
            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                font.pixelSize: 12
                color: Appearance.colors.colSubtext
                text: images.running ? Translation.tr("Checking thumbnails…")
                    : Translation.tr("MotionBGS  ·  Preview a clip or apply a random video immediately.")
            }
            RippleButtonWithIcon {
                mainText: Translation.tr("Previous")
                materialIcon: "chevron_left"
                enabled: !gallery.busy && (gallery.first>0 || gallery.pages.length>0)
                visible: gallery.first>0 || gallery.pages.length>0
                onClicked: gallery.previousPage()
            }
            RippleButtonWithIcon {
                mainText: Translation.tr("Next")
                materialIcon: "chevron_right"
                enabled: !gallery.busy && gallery.canNext
                visible: gallery.canNext
                onClicked: gallery.nextPage()
            }
        }
    }
  '';
  galleryPatch = pkgs.writeText "end4-gallery.patch" ''
    --- a/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    +++ b/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    @@ -16,6 +16,7 @@
         property real previewCellAspectRatio: 4 / 3
         property bool useDarkMode: Appearance.m3colors.darkmode
         property bool overrideMode: false
    +    property bool onlineVideos: false
         readonly property var chosenMode: overrideMode ? useDarkMode : null
     
         readonly property var filteredEntries: {
    @@ -29,6 +30,10 @@
         }
     
         function chooseRandom() {
    +        if (root.onlineVideos) {
    +            movieBrowser.item?.chooseRandom()
    +            return
    +        }
             if (!Wallpapers.effectiveDirectory || Wallpapers.scanning) return
             Wallpapers.randomFromCurrentFolder(root.chosenMode, filterField.text)
         }
    @@ -67,6 +72,13 @@
         }
     
         Keys.onPressed: event => {
    +        if (root.onlineVideos) {
    +            if (event.key === Qt.Key_Escape) {
    +                movieBrowser.item?.goBack()
    +                event.accepted = true
    +            } else event.accepted=false
    +            return
    +        }
             if (event.key === Qt.Key_Slash || ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_F)) {
                 filterField.forceActiveFocus()
                 filterField.selectAll()
    @@ -196,6 +208,11 @@
                                     icon: "movie",
                                     name: "Videos",
                                     path: Directories.videos
    +                            },
    +                            {
    +                                icon: "video_library",
    +                                name: Translation.tr("Online videos"),
    +                                path: "END4_ONLINE_VIDEOS"
                                 },
                                 {
                                     icon: "",
    @@ -221,9 +238,13 @@
                                     left: parent.left
                                     right: parent.right
                                 }
    -                            onClicked: Wallpapers.setDirectory(quickDirButton.modelData.path)
    +                            onClicked: {
    +                                root.onlineVideos = modelData.path === "END4_ONLINE_VIDEOS"
    +                                if (!root.onlineVideos) Wallpapers.setDirectory(modelData.path)
    +                                root.forceActiveFocus()
    +                            }
                                 enabled: modelData.icon.length > 0
    -                            toggled: Wallpapers.directory === Qt.resolvedUrl(modelData.path)
    +                            toggled: root.onlineVideos ? modelData.path === "END4_ONLINE_VIDEOS" : Wallpapers.directory === Qt.resolvedUrl(modelData.path)
                                 colBackgroundToggled: Appearance.colors.colSecondaryContainer
                                 colBackgroundToggledHover: Appearance.colors.colSecondaryContainerHover
                                 colRippleToggled: Appearance.colors.colSecondaryContainerActive
    @@ -249,8 +270,23 @@
                     }
                 }
     
    +            Loader {
    +                id: movieBrowser
    +                Layout.fillWidth: true
    +                Layout.fillHeight: true
    +                Layout.minimumWidth: 0
    +                Layout.minimumHeight: 0
    +                Layout.margins: 12
    +                active: root.onlineVideos
    +                visible: active
    +                sourceComponent: End4VideoGrid {
    +                    onLeave: { root.onlineVideos=false; root.forceActiveFocus() }
    +                    onApplied: { Wallpapers.scheduleScan(); GlobalStates.wallpaperSelectorOpen=false }
    +                }
    +            }
                 ColumnLayout {
                     id: gridColumnLayout
    +                visible: !root.onlineVideos
                     Layout.fillWidth: true
                     Layout.fillHeight: true
                     Layout.minimumWidth: 0
    --- a/ii/modules/settings/BackgroundConfig.qml
    +++ b/ii/modules/settings/BackgroundConfig.qml
    @@ -152,12 +152,13 @@
                 ConfigSelectionArray {
                     currentValue: liveSettings.prefs.videoProvider
                     onSelected: v => liveSettings.prefs.videoProvider = v
    -                options: [{value:"commons",displayName:"Wikimedia Commons"},{value:"nasa",displayName:"NASA"}]
    +                options: [{value:"commons",displayName:"Wikimedia Commons"},{value:"nasa",displayName:"NASA"},{value:"archive",displayName:"Internet Archive"},{value:"eso",displayName:"ESO"}]
                 }
                 ToolbarTextField {
                     Layout.fillWidth: true
                     Layout.fillHeight: false
                     maximumLength: 100
    +                visible: liveSettings.prefs.videoProvider !== "eso"
                     text: liveSettings.prefs.videoKeyword
                     placeholderText: Translation.tr("Search words for automatic video downloads")
                     onEditingFinished: liveSettings.prefs.videoKeyword = text.trim() || "waterfall"
    @@ -294,6 +295,12 @@
         ContentSection {
             id: videoCatalog
             title: Translation.tr("Online video wallpapers")
    +        RippleButtonWithIcon {
    +            mainText: Translation.tr("Random online video")
    +            materialIcon: "shuffle"
    +            enabled: !videoCatalog.busy && !changer.running
    +            onClicked: liveSettings.choose(["remote-video", videoCatalog.provider, videoWords.text.trim() || (videoCatalog.provider==="nasa" ? "aurora" : "waves")])
    +        }
             icon: "video_search"
             property string provider: "commons"
             property string query: ""
    @@ -378,7 +385,7 @@
             StyledText {
                 Layout.fillWidth: true
                 wrapMode: Text.WordWrap
    -            text: Translation.tr("Search Wikimedia Commons for scenery or NASA for space footage.")
    +            text: Translation.tr("Browse thumbnail cards in the wallpaper picker under Online videos.")
             }
             ConfigSelectionArray {
                 enabled: !videoCatalog.busy
    @@ -387,10 +394,16 @@
                     if (choice === videoCatalog.provider) return
                     videoCatalog.clearList()
                     videoCatalog.provider = choice
    +                if (choice === "eso") {
    +                    videoWords.text = "Night sky"
    +                    videoCatalog.search(0)
    +                } else if (videoWords.text === "Night sky") videoWords.text = ""
                 }
                 options: [
                     {value: "commons", displayName: "Wikimedia Commons"},
    -                {value: "nasa", displayName: "NASA"}
    +                {value: "nasa", displayName: "NASA"},
    +                {value: "archive", displayName: "Internet Archive"},
    +                {value: "eso", displayName: "ESO • Night sky"}
                 ]
             }
             RowLayout {
    @@ -401,7 +414,7 @@
                     Layout.fillWidth: true
                     Layout.minimumWidth: 80
                     maximumLength: 100
    -                enabled: !videoCatalog.busy
    +                enabled: !videoCatalog.busy && videoCatalog.provider !== "eso"
                     placeholderText: videoCatalog.provider === "nasa"
                         ? Translation.tr("Try aurora, Earth timelapse or nebula")
                         : Translation.tr("Try waterfall, waves or night sky")
    --- a/ii/modules/settings/QuickConfig.qml
    +++ b/ii/modules/settings/QuickConfig.qml
    @@ -209,6 +209,7 @@
                     Repeater {
                         model: [
                             { source: "wallhaven", label: Translation.tr("Random from Wallhaven") },
    +                        { source: "remote-video", label: Translation.tr("Random online video") },
                             { source: "konachan", label: Translation.tr("Random from Konachan") }
                         ]
                         delegate: RippleButtonWithIcon {
  '';

  animePatch = pkgs.writeText "anime.patch" ''
    --- a/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    +++ b/ii/modules/ii/wallpaperSelector/WallpaperSelectorContent.qml
    @@ -211,7 +211,7 @@
                                 },
                                 {
                                     icon: "video_library",
    -                                name: Translation.tr("Online videos"),
    +                                name: Translation.tr("Anime live"),
                                     path: "END4_ONLINE_VIDEOS"
                                 },
                                 {
    --- a/ii/modules/common/Config.qml
    +++ b/ii/modules/common/Config.qml
    @@ -217,8 +217,9 @@
                     property bool livePointer: true
                     property string rotationSource: "mix"
                     property bool onlineRotation: false
    -                property string videoProvider: "commons"
    -                property string videoKeyword: "waterfall"
    +                property string animeCollection: "anime"
    +                property string animeSearch: ""
    +                property int lyricsGlass: 36
                     property bool lyricsEnabled: true
                     property bool lyricsOnline: false
                     property int lyricsOffset: 0
    --- a/ii/modules/ii/background/Background.qml
    +++ b/ii/modules/ii/background/Background.qml
    @@ -320,7 +320,10 @@
                     active: Config.options.background.lyricsEnabled && bgRoot.visible && !GlobalStates.screenLocked
                         && !bgRoot.activeWorkspaceWithFullscreen && !bgRoot.wallpaperSafetyTriggered
                         && bgRoot.modelData === Quickshell.screens[0]
    -                sourceComponent: End4Lyrics {}
    +                sourceComponent: End4Lyrics {
    +                    backdrop: wallpaper
    +                    accent: Appearance.colors.colPrimary; wallpaperTone: Appearance.lyricWallpaperTone
    +                }
                 }
             }
         }
    --- a/ii/modules/settings/QuickConfig.qml
    +++ b/ii/modules/settings/QuickConfig.qml
    @@ -209,7 +209,7 @@
                     Repeater {
                         model: [
                             { source: "wallhaven", label: Translation.tr("Random from Wallhaven") },
    -                        { source: "remote-video", label: Translation.tr("Random online video") },
    +                        { source: "remote-video", label: Translation.tr("Random anime video") },
                             { source: "konachan", label: Translation.tr("Random from Konachan") }
                         ]
                         delegate: RippleButtonWithIcon {
    --- a/ii/modules/settings/BackgroundConfig.qml
    +++ b/ii/modules/settings/BackgroundConfig.qml
    @@ -137,7 +137,7 @@
             }
             ConfigSwitch {
                 buttonIcon: "cloud_download"
    -            text: Translation.tr("Allow online video downloads in Mixed and Videos")
    +            text: Translation.tr("Include anime downloads in Mixed and Videos")
                 checked: liveSettings.prefs.onlineRotation
                 onCheckedChanged: liveSettings.prefs.onlineRotation = checked
             }
    @@ -147,21 +147,20 @@
                 StyledText {
                     Layout.fillWidth: true
                     wrapMode: Text.Wrap
    -                text: Translation.tr("Each automatic video download can use up to 100 MiB. Clips are checked before playback.")
    +                text: Translation.tr("Choose an anime collection for Quick Settings and rotation. MotionBGS downloads are checked before playback. Up to 100 MiB each.")
                 }
                 ConfigSelectionArray {
    -                currentValue: liveSettings.prefs.videoProvider
    -                onSelected: v => liveSettings.prefs.videoProvider = v
    -                options: [{value:"commons",displayName:"Wikimedia Commons"},{value:"nasa",displayName:"NASA"},{value:"archive",displayName:"Internet Archive"},{value:"eso",displayName:"ESO"}]
    +                currentValue: liveSettings.prefs.animeCollection
    +                onSelected: v => liveSettings.prefs.animeCollection = v
    +                options: [{value:"anime",displayName:"All anime"},{value:"lofi",displayName:"Lo-fi"},{value:"samurai",displayName:"Samurai"},{value:"rain",displayName:"City"},{value:"sakura",displayName:"Sakura"}]
                 }
                 ToolbarTextField {
                     Layout.fillWidth: true
                     Layout.fillHeight: false
                     maximumLength: 100
    -                visible: liveSettings.prefs.videoProvider !== "eso"
    -                text: liveSettings.prefs.videoKeyword
    -                placeholderText: Translation.tr("Search words for automatic video downloads")
    -                onEditingFinished: liveSettings.prefs.videoKeyword = text.trim() || "waterfall"
    +                text: liveSettings.prefs.animeSearch
    +                placeholderText: Translation.tr("Optional filter, e.g. train or moon")
    +                onEditingFinished: liveSettings.prefs.animeSearch = text.trim()
                 }
             }
             RowLayout {
    @@ -191,7 +190,7 @@
         }
     
         ContentSection {
    -        title: Translation.tr("Steam Workshop media")
    +        title: Translation.tr("Wallpaper Engine • Local Workshop")
             icon: "shield"
             StyledText {
                 Layout.fillWidth: true
    @@ -238,7 +237,16 @@
             StyledText {
                 Layout.fillWidth: true
                 wrapMode: Text.Wrap
    -            text: Translation.tr("Drag the header to move the panel. Local lyrics are read from ~/.local/share/end4/lyrics/Artist - Title.lrc. Online lookup sends the title, artist, album and duration.")
    +            text: Translation.tr("Drag the song title to move the lyrics. Set glass tint to zero for text alone. Local lyrics are read from ~/.local/share/end4/lyrics/Artist - Title.lrc. Online lookup sends the title, artist, album and duration.")
    +        }
    +        ConfigSpinBox {
    +            icon: "opacity"
    +            text: Translation.tr("Glass tint (%)")
    +            from: 0
    +            to: 80
    +            stepSize: 4
    +            value: Config.options.background.lyricsGlass
    +            onValueChanged: Config.options.background.lyricsGlass = value
             }
             ConfigSpinBox {
                 icon: "timer"
    @@ -294,15 +302,15 @@
     
         ContentSection {
             id: videoCatalog
    -        title: Translation.tr("Online video wallpapers")
    +        title: Translation.tr("Anime live wallpapers")
             RippleButtonWithIcon {
    -            mainText: Translation.tr("Random online video")
    +            mainText: Translation.tr("Random anime video")
                 materialIcon: "shuffle"
                 enabled: !videoCatalog.busy && !changer.running
    -            onClicked: liveSettings.choose(["remote-video", videoCatalog.provider, videoWords.text.trim() || (videoCatalog.provider==="nasa" ? "aurora" : "waves")])
    +            onClicked: liveSettings.choose(["remote-video", videoCatalog.provider, videoWords.text.trim()])
             }
             icon: "video_search"
    -        property string provider: "commons"
    +        property string provider: "anime"
             property string query: ""
             property var results: []
             property int more: -1
    @@ -332,7 +340,7 @@
                 videoTask.running = true
             }
             function search(page, back = false) {
    -            if (busy || !videoWords.text.trim()) return
    +            if (busy) return
                 const previous = back ? history.slice(0, -1) : (page > 0 ? history.concat([offset]) : [])
                 clearList()
                 history = previous
    @@ -385,7 +393,7 @@
             StyledText {
                 Layout.fillWidth: true
                 wrapMode: Text.WordWrap
    -            text: Translation.tr("Browse thumbnail cards in the wallpaper picker under Online videos.")
    +            text: Translation.tr("Open Anime live in the wallpaper picker for the full gallery. Search 40 free MotionBGS wallpapers or try the included Afterglow Express loop offline.")
             }
             ConfigSelectionArray {
                 enabled: !videoCatalog.busy
    @@ -394,17 +402,10 @@
                     if (choice === videoCatalog.provider) return
                     videoCatalog.clearList()
                     videoCatalog.provider = choice
    -                if (choice === "eso") {
    -                    videoWords.text = "Night sky"
    -                    videoCatalog.search(0)
    -                } else if (videoWords.text === "Night sky") videoWords.text = ""
    -            }
    -            options: [
    -                {value: "commons", displayName: "Wikimedia Commons"},
    -                {value: "nasa", displayName: "NASA"},
    -                {value: "archive", displayName: "Internet Archive"},
    -                {value: "eso", displayName: "ESO • Night sky"}
    -            ]
    +                videoWords.text = ""
    +                videoCatalog.search(0)
    +            }
    +            options: [{value:"anime",displayName:"All anime"},{value:"lofi",displayName:"Lo-fi"},{value:"samurai",displayName:"Samurai"},{value:"rain",displayName:"City"},{value:"sakura",displayName:"Sakura"}]
             }
             RowLayout {
                 Layout.fillWidth: true
    @@ -414,24 +415,22 @@
                     Layout.fillWidth: true
                     Layout.minimumWidth: 80
                     maximumLength: 100
    -                enabled: !videoCatalog.busy && videoCatalog.provider !== "eso"
    -                placeholderText: videoCatalog.provider === "nasa"
    -                    ? Translation.tr("Try aurora, Earth timelapse or nebula")
    -                    : Translation.tr("Try waterfall, waves or night sky")
    +                enabled: !videoCatalog.busy
    +                placeholderText: Translation.tr("Search anime wallpapers or leave blank for all")
                     onAccepted: videoCatalog.search(0)
                     onTextEdited: videoCatalog.clearList()
                 }
                 RippleButtonWithIcon {
                     mainText: Translation.tr("Search")
                     materialIcon: "search"
    -                enabled: !videoCatalog.busy && videoWords.text.trim().length > 0
    +                enabled: !videoCatalog.busy
                     onClicked: videoCatalog.search(0)
                 }
             }
             StyledText {
                 Layout.fillWidth: true
                 wrapMode: Text.WordWrap
    -            text: Translation.tr("Preview downloads up to 100 MiB, scans with ClamAV and checks sample frames. Apply saves it in Videos/Wallpapers. Samples can miss sensitive content.")
    +            text: Translation.tr("Online clips are scanned with ClamAV and sample frames are checked. Filters can miss content. Apply saves a copy in Videos/Wallpapers.")
             }
             StyledText {
                 Layout.fillWidth: true
    @@ -497,6 +496,7 @@
                     RippleButtonWithIcon {
                         mainText: Translation.tr("Source")
                         materialIcon: "open_in_new"
    +                    visible: !!videoCatalog.selectedClip?.page
                         onClicked: Qt.openUrlExternally(videoCatalog.selectedClip.page)
                     }
                     RippleButtonWithIcon {
  '';
  animeMovie = pkgs.writeText "afterglow.py" ''
    """Afterglow Express. Original, locally rendered wallpaper."""
    from PIL import Image,ImageDraw,ImageFilter
    from math import pi,cos,sin
    from random import Random
    from pathlib import Path
    import sys,subprocess
    out=Path(sys.argv[1])
    out.mkdir(parents=True,exist_ok=True)
    W,H=1920,1080
    tau=2*pi
    rnd=Random(87)
    R=rnd.randint
    U=rnd.uniform
    sky=Image.new('RGB',(W,H))
    def ink(surface):
        global d
        d=ImageDraw.Draw(surface,'RGBA')
    def rect(box,c):d.rectangle(box,fill='#'+c)
    def dot(x,y,r,c,b=None):
        b=r if b==None else b
        d.ellipse((x-r,y-b,x+r,y+b),fill='#'+c)
    def stroke(points,c,n=1):d.line(points,fill='#'+c,width=n,joint='curve')
    def curve(points,n=22):
        result=[]
        for i in range(0,len(points)-1,3):
            a,b,c,e=points[i:i+4]
            for j in range(n+1):
                t=j/n
                result.append(tuple((1-t)**3*a[k]+3*(1-t)**2*t*b[k]+3*(1-t)*t*t*c[k]+t**3*e[k] for k in (0,1)))
        return result
    def path(c,*pts):d.polygon(curve(pts),fill='#'+c)
    def poly(c,*pts):d.polygon(pts,fill='#'+c)
    def glow(img,x,y,r,c,alpha):
        area=Image.new("RGBA",(4*r,4*r))
        ImageDraw.Draw(area).ellipse((r,r,3*r,3*r),fill='#'+c+('%02x'%alpha))
        area=area.filter(ImageFilter.GaussianBlur(.46*r))
        img.paste(area,(x-2*r,y-2*r),area)
    ink(sky)
    stops=[(0,'242359'),(175,'5551a7'),(354,'c689dd'),(486,'ff96a1'),(580,'ffc581'),(636,'ffe6aa'),(644,'aa6999'),(819,'423d7a'),(H,'352e67')]
    for (lo,a),(hi,b) in zip(stops,stops[1:]):
        for y in range(lo,hi):
            rgb=tuple(round(x+(z-x)*(y-lo)/(hi-lo)) for x,z in zip(bytes.fromhex(a),bytes.fromhex(b)))
            d.line((0,y,W,y),fill=rgb)
    glow(sky,780,504,327,'ff9c6c',175)
    for i in range(240):
        x=R(0,W);y=R(0,338)
        dot(x,y,U(.2,1.32),'fff7fa'+('%02x'%R(60,200)))
        if i%31==0:
            stroke([(x-4,y),(x+4,y)],'fff4efab')
            stroke([(x,y-5),(x,y+5)],'fff4efdc')
    for i in range(2):
        stroke([(703,360+i*4),(1240,126+i*5)],'ffd6d177',2)
    def cloud(x,y,w,h,shade,light):
        groups=[]
        for j in range(53):
            u=U(-1,1);k=(1-abs(u))**.77
            v=k*h*(.88+.21*sin(u*10+1.5))
            r=U(.04,.19)*w*(.12+.88*k)
            groups.append((x+u*w,y-v*.58,r,min(v*.66,r*1.05)))
        for oy,col in [(-5,light),(0,shade)]:
            for a,b,r,v in groups:
                dot(a,b+oy,r,col,v)
                dot(a,y-v*.35,r,col,v*.59)
            dot(x,y,w*.96,col,max(1,.081*h))
        for j in range(29):
            u=U(-1,1)
            dot(x+u*w,y-h*U(0,.26)*(1-abs(u)),w*U(.01,.20),light+'42',U(1,3))
    for i in range(45):
        dot(R(-120,2020),R(180,565),U(24,264),'ffbfb255',U(1,5))
    for x,y,w,h in [(138,368,513,235),(200,435,609,124),(1760,358,578,166),(1622,422,578,218),(1268,461,219,86),(479,484,309,108),(98,529,541,134),(1587,535,576,80)]:
        cloud(x,y,w,h,'915a91' if y>395 else '544587','ffb6a7' if y>410 else 'e892c2')
    glow(sky,772,519,121,'ffd972',220)
    ink(sky)
    dot(772,521,57,'fffbd6')
    for i in range(15):dot(R(490,1100),R(492,569),R(18,122),'ffb38296',U(.8,2.8))
    for j in range(3):
        walk=0
        for x in range(W):
            walk=.95*walk+U(-1.6,1.6)
            y=574+21*j-abs(x-763)*(.14-.024*j)+sin(x*.014+j)*16+walk+sin(x*.003+7*j)*28
            stroke([(x,y),(x,644)],['a5618d','7c558a','53497c'][j])
    for i in range(350):
        x=R(-5,W);w=R(6,30);y=R(583,638)-int(.03*abs(x-766));col=rnd.choice(['5e4774','433d69','765281'])
        rect((x,y,x+w,644),col)
        if i%6==0:rect((x+3,y-6,x+w-2,y),col)
        for k in range(6):dot(x+R(1,w-2),R(y+3,642),1,'ffce9b',.63)
    for x in [428,1172,1534]:
        y=559 if x!=428 else 530
        for side in [-1,1]:stroke([(x+15*side,612),(x+4*side,y+10),(x,y-46)],'403764',3)
        rect((x-9,y,x+9,y+5),'433768')
        stroke([(x,y-45),(x,y-71)],'533464',2)
        dot(x,y-71,2,'ff5765')
    glow(sky,767,587,113,'ffa36b',125)
    ink(sky)
    for y in range(644,832):
        for k in range(16):dot(R(0,W),y,U(1,37),'ffcfb33c',.47)
        for k in range(3):dot(rnd.gauss(772,48+(y-644)*.44),y,R(2,33),'ffde9caa',.69)
    for x in range(-120,W,247):
        rect((x,778,x+36,859),'211e45')
        poly('27244d',(x-33,781),(x+72,781),(x+36,814),(x,814))
        for j in range(5):
            a=x+j*50
            stroke([(a,779),(a+25,801),(a+50,779)],'302846',4)
    rect((0,765,W,781),'231f43')
    stroke([(0,766),(W,766)],'eb998f',3)
    for x in range(150,2000,424):
        rect((x,576,x+7,767),'33294c')
        stroke([(x-48,595),(x+49,595)],'352a49',6)
        stroke([(x,627),(x-39,595)],'352a49',4)
        for a in [584,608]:
            stroke([(x+j,a+11*sin(j*pi/424)) for j in range(425)],'40314d',2)
    train=Image.new('RGBA',(2218,158))
    ink(train)
    for car in range(6):
        x=car*370+2
        rect((x-2,62,x+367,130),'382942')
        d.rounded_rectangle((x,36,x+363,144),radius=12,fill='#dbb1b4',outline='#392955',width=3)
        for j in (31,285):
            rect((x+j,140,x+j+40,155),'151932')
            rect((x+j,27,x+j+53,36),'594161')
        for y,color,h in [(47,'fff4cd',3),(53,'812f51',7),(106,'b64250',9),(121,'724059',3),(134,'563755',9)]:
            rect((x+2,y,x+361,y+h),color)
        for j in [11,61,112,162,213,263,313]:
            a=x+j
            if j in (61,263):
                rect((a-1,62,a+42,135),'79506b')
                for off in [1,21]:
                    rect((a+off,63,a+off+18,134),'c3939f')
                    rect((a+off+3,68,a+off+15,94),'604068')
                    rect((a+off+5,70,a+off+14,92),'ffcf85')
            else:
                rect((a,65,a+41,101),'503351')
                rect((a+2,67,a+39,98),'ffd78f')
                rect((a+2,67,a+39,70),'fff5bf')
                for _ in range(R(0,3)):
                    k=R(7,35);top=R(79,90)
                    dot(a+k,top,4,'855368')
                    rect((a+k-5,top+4,a+k+5,98),'855368')
                rect((a+20,67,a+21,99),'6c465c')
        if car in [1,4]:
            stroke([(x+144,36),(x+119,21),(x+155,3)],'372944',3)
            stroke([(x+137,4),(x+169,4)],'372944',3)
        if car==0:rect((x+3,112,x+14,117),'fff7bb')
        if car==5:rect((x+347,111,x+360,116),'ff5360')

    front=Image.new('RGBA',(W,H))
    ink(front)
    # Foreground rooftops, walkway, barrier, electric poles and suspended cables.
    for i in range(40):
        x=R(-60,1910);y=R(807,945)
        rect((x,y,x+180,H),'161636')
        poly('181833',(x-12,y),(x+17,y-38),(x+166,y-38),(x+200,y))
        stroke([(x+17,y-38),(x+164,y-38)],'aa6275',3)
        for k in range(3):
            rect((x+20+44*k,y+29,x+49+44*k,y+48),'332549' if i%4 else 'c67577')
    rect((0,970,W,H),'121630')
    for i in range(-15,W,117):
        rect((i,814,i+7,972),'10132a')
        stroke([(i,824),(i,958)],'744364',1)
    rect((0,802,W,817),'121429')
    rect((0,952,W,965),'10112a')
    stroke([(0,802),(W,802)],'fbad92',3)
    for x,y,w in [(1792,14,50),(235,73,32),(76,300,21)]:
        col='151531'
        rect((x-w//2,y,x+w//2,H),col)
        rect((x+w//2-4,y,x+w//2-1,H),'4f3452')
        for off in [53,141,237]:
            rect((x-111,y+off,x+112,y+off+11),col)
            stroke([(x-80,y+off),(x,y+off+46),(x+75,y+off)],col,6)
            for a in [-100,-83,-45,55,96]:
                rect((x+a-4,y+off-22,x+a+5,y+off),col)
                for z in range(3):rect((x+a-7,y+off-8*z,x+a+7,y+off-8*z+3),col)
        rect((x-47,y+225,x-4,y+307),col)
        for z in range(4):rect((x-49,y+231+z*19,x-42,y+239+z*19),'bd6e62')
        for z in range(20):
            xx=x+(-1 if z%2 else 1)*w
            stroke([(x,400+z*34),(xx,400+z*34)],col,4)
    for a,b,h,n in [(46,29,113,3),(109,30,147,4),(158,101,89,2),(175,97,93,2),(298,-158,151,4),(332,-88,147,2),(400,202,60,2),(412,203,60,2)]:
        stroke([(x,a+(b-a)*(x-230)/1550+h*sin(pi*(x-230)/1550)) for x in range(-5,1930,2)],'191431',n)
    for j in range(5):
        stroke([(235,220+j*6),(0,375+j*28)],'17132e',4)
    # Wind-blown cherry canopy
    for base,sign in [(1940,-1),(-68,1)]:
        length=650 if sign<0 else 242
        for i in range(18):
            tx=base+sign*R(40,length);ty=R(-75,174)
            stroke([(base,374),(base+sign*115,235),(tx,ty)],'1e1839',R(4,19))
            for _ in range(39):
                x=tx+rnd.gauss(0,64);y=ty+rnd.gauss(0,42)
                p=rnd.choice(['261735','3d204f','6f325e','542252','351d49'])
                for j in range(8):
                    dot(x+R(-20,20),y+R(-21,21),R(4,15),p)
                for j in range(5):dot(x+R(-21,21),y+R(2,26),R(2,6),rnd.choice(['f59099','b75b82','873769','642555']),3)
    # Commuter in a hooded jacket seen in profile, facing the sunset.
    c='141431'
    path('f3a28d',(1284,414),(1247,409),(1249,447),(1245,467),(1235,485),(1224,485),(1241,491),(1244,505),(1248,523),(1257,526),(1306,525),(1274,559),(1260,567),(1318,613),(1389,605),(1372,518),(1388,446),(1354,400),(1284,414))
    path('ba5c70',(1261,523),(1303,517),(1317,503),(1330,463),(1354,432),(1360,530),(1370,568),(1334,593),(1307,567),(1291,553))
    path(c,(1270,554),(1205,557),(1182,594),(1197,648),(1171,712),(1170,909),(1143,1085),(1223,1092),(1423,1094),(1515,1088),(1513,918),(1463,812),(1480,707),(1483,621),(1417,583),(1389,534))
    path('363263',(1272,592),(1212,616),(1206,680),(1215,724),(1220,784),(1182,953),(1181,997),(1198,955),(1301,866),(1287,760),(1286,701),(1265,655),(1326,632))
    path('28254d',(1236,679),(1229,728),(1231,811),(1202,868),(1295,775),(1261,752),(1251,670))
    stroke([(1195,634),(1186,675),(1176,784),(1167,873),(1145,1060)],'fc997f',4)
    # Bag and shoulder seam
    path('0e132d',(1362,712),(1414,620),(1531,629),(1544,729),(1562,770),(1598,1015),(1578,1080),(1550,1094),(1412,1087),(1340,1083))
    path('302947',(1403,704),(1495,626),(1531,693),(1526,786),(1511,746),(1470,716),(1403,748))
    stroke(curve([(1227,595),(1324,553),(1379,697),(1360,808)]),'100e23',36)
    stroke(curve([(1227,595),(1324,553),(1379,697),(1360,808)]),'453963',16)
    stroke([(1431,823),(1532,805),(1548,902),(1430,917),(1431,823)],'403357',5)
    rect((1510,805,1517,829),'c78376')
    # Red scarf
    path('822545',(1206,567),(1242,534),(1366,519),(1414,560),(1434,575),(1409,616),(1346,615),(1294,616),(1215,606),(1206,567))
    path('dc4553',(1207,566),(1235,538),(1320,533),(1340,534),(1313,569),(1251,556),(1210,580))
    stroke(curve([(1212,568),(1224,549),(1250,540),(1308,539)]),'ffaf76',5)
    path('441830',(1238,589),(1279,581),(1386,578),(1419,562),(1393,584),(1277,600),(1238,589))
    # Layered hair and headphone band.
    path('171431',(1240,450),(1220,339),(1347,299),(1418,366),(1474,411),(1434,500),(1497,555),(1445,549),(1428,533),(1411,515),(1415,540),(1431,548),(1446,566),(1386,570),(1324,531),(1311,491),(1302,469),(1300,451),(1285,440),(1279,463),(1276,487),(1259,505),(1270,466),(1256,445),(1262,420),(1254,440),(1247,443),(1240,450))
    path('352652',(1243,413),(1271,333),(1400,323),(1426,421),(1393,409),(1351,392),(1308,409),(1321,394),(1287,404),(1243,413))
    path('19152f',(1275,414),(1336,367),(1423,401),(1437,452),(1391,403),(1332,412),(1275,414))
    stroke(curve([(1239,442),(1226,370),(1314,307),(1390,347)]),'fc987d',4)
    for j in range(6):
        stroke(curve([(1245+j*5,420),(1233+j*4,455),(1276+j*4,501),(1222+j*10,545)]),'231734',j%3+1)
    stroke([(1249,463),(1259,465),(1250,470)],'611f40',3)
    stroke(curve([(1304,339),(1342,346),(1351,396),(1343,449)]),'090e24',17)
    stroke(curve([(1306,336),(1343,342),(1358,397),(1345,449)]),'997092',4)
    for r,color in [(37,'10102b'),(32,'604262'),(29,'232045'),(18,'151630')]:dot(1341,463,r,color,r*1.12)
    stroke([(1338,450),(1337,474),(1352,465),(1338,450)],'ea8478',3)
    # Foreground lit leaves
    for x in range(0,W,4):
        if 510<x<1620:continue
        y=R(930,1090)+int(min(x,W-x)*.19)
        stroke([(x,H),(x+R(-61,74),y)],'0d1129',3)
        dot(x,y,3,'764360',6)


    petals=[(U(0,1),U(0,1),R(1,2),U(1,6),U(0,6)) for _ in range(125)]
    def frame(f):
        t=f*tau
        pic=sky.copy()
        ink(pic)
        for j in range(105):
            x=754+184*sin(j*13.23)+26*sin(j+t);y=650+(j*739%154)
            dot(x,y,(1+sin(j+3*t))*9,'ffddb487',.9)
        for j in range(8):
            x=610+70*cos(j*4.7)+68*sin(t+j*.22)
            y=345+j*15+23*cos(t+j*.34)
            dy=4*sin(t*9+j*2)-4
            stroke([(x-11,y+dy),(x-6,y-3),(x,y),(x+5,y-5),(x+10,y+dy-3)],'5c3656',2)
        pic.paste(train,(int(W+160-f*(W+2560)),610),train)
        pic.paste(front,(0,0),front)
        ink(pic)
        bend=22*sin(t*2)+9*cos(t*5)
        path('a62848',(1374,558),(1502,573+bend),(1563,478-bend),(1743,536+bend),(1615,506-bend),(1555,605+bend),(1373,595))
        path('ef5457',(1386,559),(1512,560+bend),(1593,473-bend),(1743,536+bend),(1602,480-bend),(1493,582+bend),(1386,559))
        for i in range(15):
            fp=15*sin(t*3+i*.32)+8*sin(t*2)
            x=1495+128*sin(pi*(i+1)/17)+36*sin(i*2.5)+12*sin(t*2+i)
            y=397+i*12+fp+14*sin(i*2.4)
            path('181432' if i%4 else '28204a',(1400,371+i*8),(1469,422+i*8+fp),(1488,391+i*13-bend), (x,y),(1483,404+i*13-bend),(1465,460+i*8+fp),(1390,405+i*8))
        for a,b,k,r,z in petals:
            x=W*((a+f+.024*sin(t*2+z))%1.0)
            y=(H+50)*((b+f*k+.038*sin(t*3+z))%1.0)-25
            dx=r*1.45*cos(t*4+z);dy=r*.76*sin(t*4+z)
            col='ffd1c6' if r<4 else 'fa97b5'
            poly(col,(x-dx,y-dy),(x-dy*.57,y+dx*.4),(x+dx,y+dy),(x+dy*.51,y-dx*.43))
        return pic
    cover=frame(.412)
    cover.resize((640,360),Image.Resampling.LANCZOS).save(out/'afterglow.jpg',quality=93)
    if len(sys.argv)>2:
        cover.save(out/'test.png')
    else:
        args=['ffmpeg','-v','error','-nostdin','-y','-f','rawvideo','-pixel_format','rgb24','-s','1920x1080','-r','24','-i','pipe:0','-an','-c:v','libx264','-threads','3','-pix_fmt','yuv420p','-crf','17','-preset','veryfast','-movflags','+faststart',str(out/'afterglow.mp4')]
        with subprocess.Popen(args,stdin=subprocess.PIPE) as p:
            for i in range(288):p.stdin.write(frame(i/288).tobytes())
            p.stdin.close()
            if p.wait():sys.exit("Unable to encode the original video")
  '';

  animeArt = pkgs.runCommand "end4-afterglow" { nativeBuildInputs = [ pkgs.ffmpeg ]; } ''
    ${pkgs.python3.withPackages (p: [ p.pillow ])}/bin/python3 ${animeMovie} "$out"
    test -s "$out/afterglow.mp4"
    test -s "$out/afterglow.jpg"
  '';

  placementCode = pkgs.writeText "lyrics-placement.py" ''
    """Locate the lyrics using the visible part of a local photo or video poster."""
    import hashlib, json, math, os, sys, tempfile
    from pathlib import Path
    import numpy as np
    from PIL import Image, ImageOps
    os.umask(0o077)

    def salient(image, model):
        import onnxruntime as ort
        options=ort.SessionOptions()
        options.inter_op_num_threads=1
        options.intra_op_num_threads=2
        opts=ort.InferenceSession(str(model),sess_options=options,providers=["CPUExecutionProvider"])
        pixels=np.array(image.resize((320,320), Image.Resampling.BILINEAR), dtype=np.float32)
        pixels/=max(1,float(pixels.max()))
        pixels-=[.485,.456,.406]
        pixels/=[.229,.224,.225]
        feed=np.ascontiguousarray(pixels.transpose(2,0,1)[None])
        result=opts.run([opts.get_outputs()[0].name],{opts.get_inputs()[0].name:feed})[0][0,0]
        if result.ndim!=2 or not np.isfinite(result).all():raise ValueError("saliency output")
        # Don't amplify numerical noise on nearly featureless skies.
        return np.clip((result-.06)/.86,0,1)

    def maps(image,model,ai):
        st=image.stat()
        ident=(str(image),st.st_size,st.st_mtime_ns,st.st_ctime_ns,ai,str(model),"scene-v1")
        root=Path(os.getenv("XDG_CACHE_HOME") or Path.home()/".cache")/"end4-lyrics-layout"
        target=root/(hashlib.sha256(os.fsencode(str(ident))).hexdigest()+".npz")
        try:
            with np.load(target,allow_pickle=False) as data:
                return data["fields"],True
        except Exception:pass
        with Image.open(image) as source:
            source.draft("RGB",(960,540))
            if source.width*source.height>90000000: raise ValueError("image size")
            source.thumbnail((1024,1024),Image.Resampling.LANCZOS)
            thumb=ImageOps.exif_transpose(source).convert("RGB")
        # Retain low resolution structure maps, without any track or account data.
        w,h=thumb.size
        size=(max(48,int(w*230/max(w,h))),max(48,int(h*230/max(w,h))))
        y=np.asarray(thumb.convert("L").resize(size,Image.Resampling.LANCZOS),dtype=np.float32)/255
        edge=np.hypot(*np.gradient(y))
        sal=np.zeros_like(y)
        inferred=False
        if ai:
            try:
                heat=salient(thumb,model)
                sal=np.asarray(Image.fromarray(heat).resize(size, Image.Resampling.BILINEAR))
                inferred=True
            except Exception as error:
                print("Using quiet regions instead of saliency:",type(error).__name__,file=sys.stderr)
        fields=np.uint8(255*np.clip(np.stack((y,edge*5,sal)),0,1))
        if not ai or inferred:
            try:
                root.mkdir(parents=True,mode=0o700,exist_ok=True)
                with tempfile.NamedTemporaryFile(dir=root,delete=False) as tmp:
                    np.savez_compressed(tmp,fields=fields)
                os.replace(tmp.name,target)
                for f in sorted(root.glob("*.npz"),key=lambda i:i.stat().st_mtime,reverse=True)[32:]:
                    f.unlink(missing_ok=True)
            except OSError:pass
        return fields,inferred

    def score(req, model):
        sw,sh,cw,ch=map(int,req["size"])
        if not (0<cw<=sw<=32768 and 0<ch<=sh<=32768):raise ValueError("layout size")
        mode=req["mode"]
        ai=mode=="auto"
        try:
            raw,ok=maps(Path(req["image"]),model,ai)
            y,edges,heat=raw.astype(np.float32)/255.
            method="local-ai" if ai and ok else "texture"
        except (OSError,ValueError,Image.DecompressionBombError):
            y,edges,heat=np.zeros((3,16,16))
            method="geometry"
        ox,oy,dw,dh=req.get("deck",[0,0,sw,sh])
        if not dw or not dh:ox,oy,dw,dh=0,0,sw,sh
        height,width=y.shape
        mx=min(58,max(0,(sw-cw)//2))
        top=min(67,max(0,(sh-ch)//2))
        below=min(90,sh-ch-top)
        left=mx;right=sw-cw-mx;bottom=sh-ch-below
        def positions(a,b,n):
            return sorted({int(round(x)) for x in np.linspace(a,b,n)})
        xs=positions(left,right,13)
        ys=positions(top,bottom,11)
        obstacles=req.get("avoid",[])[:4]
        # Add the boundaries of the free areas in case a coarse grid misses one.
        for x0,y0,w0,h0 in obstacles:
            xs+= [round(n) for n in (x0-cw-24,x0+w0+24) if left<=n<=right]
            ys+= [round(n) for n in (y0-ch-24,y0+h0+24) if top<=n<=bottom]
        def measure(x,y0):
            a=min(width-1,max(0,int((x-ox)/dw*width)))
            b=min(height-1,max(0,int((y0-oy)/dh*height)))
            r=max(a+1,min(width,math.ceil((x+cw-ox)/dw*width)))
            t=max(b+1,min(height,math.ceil((y0+ch-oy)/dh*height)))
            crop=np.s_[b:t,a:r]
            lum=y[crop]
            detail=edges[crop].mean()+lum.std()*.64
            if mode=="mostBusy":detail=-detail
            salient_area=heat[crop]
            cost=float(detail)+float(salient_area.mean()*3.8+salient_area.max()*.76)
            # Tie-break toward an edge, keeping the centre of the wallpaper clear.
            cost+=.053*min(x-left,right-x)/sw+.027*(bottom-y0)/sh
            cover=0
            for xx,yy,w,h in obstacles:
                dx=max(0,min(x+cw,xx+w+18)-max(x,xx-18))
                dy=max(0,min(y0+ch,yy+h+18)-max(y0,yy-18))
                cover+=dx*dy
            return (cover,cost,x,y0,round(float(lum.mean()),4))
        cover,cost,x,y0,lum=min(measure(x,y0) for x in set(xs) for y0 in set(ys))
        return dict(x=x,y=y0,brightness=lum if method!="geometry" else -1,method=method)

    if __name__=="__main__":
        print(json.dumps(score(json.loads(sys.argv[2]),Path(sys.argv[1]))))
  '';
  liquidSource = pkgs.writeText "liquid.frag" ''
    #version 440
    layout(location=0) in vec2 qt_TexCoord0;
    layout(location=0) out vec4 outColor;
    layout(std140,binding=0) uniform Uniforms {
        mat4 qt_Matrix;
        float qt_Opacity;
        vec2 panelSize;
        vec2 pointerPos;
        float tintStrength;
        vec4 glassBase;
        float hoverAmount;
        vec4 accentInk;
        float monochrome;
    } ub;
    layout(binding=1) uniform sampler2D backdropTex;
    
    float roundedBox(vec2 p, vec2 halfSize, float r) {
        vec2 q=abs(p)-halfSize+r;
        return length(max(q,0.0))+min(max(q.x,q.y),0.0)-r;
    }
    vec3 sampleAt(vec2 p,float lod) {
        return textureLod(backdropTex,clamp(p,vec2(.002),vec2(.998)),lod).rgb;
    }
    void main(){
        vec2 uv=qt_TexCoord0;
        vec2 size=ub.panelSize;
        vec2 p=(uv-.5)*size;
        vec2 halfSize=.5*size-1.;
        float rad=min(38.,min(halfSize.x,halfSize.y)*.45);
        float dist=roundedBox(p,halfSize,rad);
        float aa=max(.5,fwidth(dist)*.68);
        float mask=1.-smoothstep(-3.8-aa,aa,dist);
        if(mask<.0001){outColor=vec4(0.);return;}
        vec2 q=max(abs(p)-halfSize+rad,vec2(0.));
        vec2 normal=sign(p)*q/(length(q)+.0001);
        float depth=max(0.,-dist);
        float lens=1.-smoothstep(0.,29.,depth);
        float curve=sqrt(max(0.,1.-(1.-lens)*(1.-lens)));
        vec2 stepPx=1./size;
        vec2 pull=(ub.pointerPos-uv)*size;
        float highlight=ub.hoverAmount*exp(-dot(pull,pull)/36000.);
        vec2 ray=uv-normal*(5.2+1.6*highlight)*curve*stepPx;
        ray+=.012*highlight*pull*stepPx;
        vec2 fringe=normal*curve*stepPx*.32;
        float lod=2.55-.80*lens;
        vec3 refracted=vec3(sampleAt(ray+fringe,lod).r,sampleAt(ray,lod).g,sampleAt(ray-fringe,lod).b);
        vec2 v=vec2(4.,4.)*stepPx;
        vec3 diffuse=(sampleAt(ray+v,3.)+sampleAt(ray-v,3.)+
            sampleAt(ray+vec2(-v.x,v.y),3.)+sampleAt(ray+vec2(v.x,-v.y),3.))*.25;
        vec3 col=mix(refracted,diffuse,.64*(1.-lens));
        vec3 base=ub.glassBase.rgb;
        // A continuous frosted surface with broad, low contrast reflections.
        // Feather its silhouette into the unmodified wallpaper without a stroke.
        float tint=clamp(ub.tintStrength*.94+.095*uv.y+.018-.11*curve,.015,.89);
        col=mix(col,base,tint);
        float sheen=exp(-2.8*uv.y)*(.039+.036*(1.-uv.x))+.055*highlight;
        col+=mix(vec3(1.),ub.accentInk.rgb,.24)*sheen;
        col+=ub.accentInk.rgb*(.028*curve+.010*highlight);
        // Neutralize both the glass tint and the lens's RGB edge separation.
        if (ub.monochrome > .5) col=vec3(dot(col,vec3(.2126,.7152,.0722)));
        float alpha=mask*ub.qt_Opacity;
        outColor=vec4(clamp(col,0.,1.)*alpha,alpha);
    }
  '';
  liquidPatch = pkgs.writeText "end4-liquid.patch" ''
    --- a/ii/modules/ii/background/Background.qml
    +++ b/ii/modules/ii/background/Background.qml
    @@ -292,6 +292,7 @@
                     }
     
                     FadeLoader {
    +                    id: lyricWeatherAnchor
                         shown: Config.options.background.widgets.weather.enable
                         sourceComponent: WeatherWidget {
                             screenWidth: bgRoot.screen.width
    @@ -303,6 +304,7 @@
                     }
     
                     FadeLoader {
    +                    id: lyricClockAnchor
                         shown: Config.options.background.widgets.clock.enable
                         sourceComponent: ClockWidget {
                             screenWidth: bgRoot.screen.width
    @@ -322,6 +324,21 @@
                         && bgRoot.modelData === Quickshell.screens[0]
                     sourceComponent: End4Lyrics {
                         backdrop: wallpaper
    +                    placementImage: wallpaper.visible && !wallpaper.blocked && !wallpaper.busy
    +                        && !wallpaper.waitingForApproval ? bgRoot.wallpaperPath : ""
    +                    reserved: {
    +                        const list=[]
    +                        for (const holder of [lyricClockAnchor,lyricWeatherAnchor]) {
    +                            const w=holder.item
    +                            if (!holder.shown || !w || !w.visible || w.shouldShow===false) continue
    +                            const bw=Math.round(w.width || w.implicitWidth)
    +                            const bh=Math.round(w.height || w.implicitHeight)
    +                            if (bw>0 && bh>0) list.push([
    +                                Math.round(widgetCanvas.x+holder.x+w.x),
    +                                Math.round(widgetCanvas.y+holder.y+w.y),bw,bh])
    +                        }
    +                        return list
    +                    }
                         accent: Appearance.colors.colPrimary; wallpaperTone: Appearance.lyricWallpaperTone
                     }
                 }
    --- a/ii/modules/common/Config.qml
    +++ b/ii/modules/common/Config.qml
    @@ -220,6 +220,8 @@
                     property string animeCollection: "anime"
                     property string animeSearch: ""
                     property int lyricsGlass: 36
    +                property string lyricsPlacement: "auto"
    +                property bool lyricsSpectrum: true
                     property bool lyricsEnabled: true
                     property bool lyricsOnline: false
                     property int lyricsOffset: 0
    --- a/ii/modules/settings/BackgroundConfig.qml
    +++ b/ii/modules/settings/BackgroundConfig.qml
    @@ -229,6 +229,28 @@
                 onCheckedChanged: Config.options.background.lyricsEnabled = checked
             }
             ConfigSwitch {
    +            buttonIcon: "graphic_eq"
    +            text: Translation.tr("Show the lock screen visualizer during Spotify playback")
    +            checked: Config.options.background.lyricsSpectrum
    +            onCheckedChanged: Config.options.background.lyricsSpectrum = checked
    +        }
    +        StyledText { text: Translation.tr("Lyrics placement") }
    +        ConfigSelectionArray {
    +            currentValue: Config.options.background.lyricsPlacement
    +            onSelected: mode => Config.options.background.lyricsPlacement = mode
    +            options: [
    +                {displayName:Translation.tr("AI Auto"),value:"auto"},
    +                {displayName:Translation.tr("Least busy"),value:"leastBusy"},
    +                {displayName:Translation.tr("Most busy"),value:"mostBusy"},
    +                {displayName:Translation.tr("Draggable"),value:"free"}
    +            ]
    +        }
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.WordWrap
    +            text: Translation.tr("AI Auto looks for open space around the main subject, clock and weather. It analyzes the picture or video poster on this device. Drag the song title to pin the panel to a spot. The visualizer follows system playback.")
    +        }
    +        ConfigSwitch {
                 buttonIcon: "language"
                 text: Translation.tr("Send song details to LRCLIB for missing lyrics")
                 checked: Config.options.background.lyricsOnline
    @@ -237,11 +259,11 @@
             StyledText {
                 Layout.fillWidth: true
                 wrapMode: Text.Wrap
    -            text: Translation.tr("Drag the song title to move the lyrics. Set glass tint to zero for text alone. Local lyrics are read from ~/.local/share/end4/lyrics/Artist - Title.lrc. Online lookup sends the title, artist, album and duration.")
    +            text: Translation.tr("Set tint to zero to hide the glass. Local lyrics are read from ~/.local/share/end4/lyrics/Artist - Title.lrc. Online lookup sends the title, artist, album and duration.")
             }
             ConfigSpinBox {
                 icon: "opacity"
    -            text: Translation.tr("Glass tint (%)")
    +            text: Translation.tr("Liquid glass tint (%)")
                 from: 0
                 to: 80
                 stepSize: 4
    @@ -264,9 +286,9 @@
                     onClicked: Quickshell.execDetached(["spotify"])
                 }
                 RippleButtonWithIcon {
    -                mainText: Translation.tr("Reset position")
    +                mainText: Translation.tr("Reset to AI Auto")
                     materialIcon: "my_location"
    -                onClicked: { Config.options.background.lyricsX=.045; Config.options.background.lyricsY=.85 }
    +                onClicked: { Config.options.background.lyricsX=.045; Config.options.background.lyricsY=.85; Config.options.background.lyricsPlacement="auto" }
                 }
             }
         }
    @@ -322,6 +344,7 @@
             property string operation: ""
             readonly property bool busy: videoTask.running || operation.length > 0
             function closePreview() {
    +            statusText = ""
                 mediaInfo = null
                 selectedClip = null
             }
    @@ -335,6 +358,7 @@
                 offset = 0
             }
             function start(action, args) {
    +            statusText = ""
                 operation = action
                 videoTask.command = ["end4-video-source", action].concat(args)
                 videoTask.running = true
    @@ -387,7 +411,10 @@
                     }
                 }
                 onExited: (code, status) => {
    -                if (videoCatalog.operation) videoCatalog.finish({ok: false})
    +                const previous=videoCatalog.operation
    +                if (previous) Qt.callLater(()=>{
    +                    if (!videoTask.running && previous===videoCatalog.operation) videoCatalog.finish({ok:false})
    +                })
                 }
             }
             StyledText {
    @@ -438,9 +465,22 @@
                 textFormat: Text.PlainText
                 visible: text.length > 0
                 text: videoCatalog.operation === "search" ? Translation.tr("Searching for videos…")
    -                : videoCatalog.operation === "preview" ? Translation.tr("Downloading, scanning and checking video…")
    -                : videoCatalog.operation === "apply" ? Translation.tr("Saving and applying wallpaper…")
    +                : videoCatalog.operation === "preview" ? Translation.tr("Checking video preview…")
    +                : videoCatalog.operation === "apply" ? Translation.tr("Checking and applying HD wallpaper…")
                     : videoCatalog.statusText
    +        }
    +        RowLayout {
    +            visible: !!videoCatalog.selectedClip?.page && !videoCatalog.mediaInfo && !!videoCatalog.statusText && !videoCatalog.busy
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Retry preview")
    +                materialIcon: "refresh"
    +                onClicked: videoCatalog.preview(videoCatalog.selectedClip)
    +            }
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Open on MotionBGS")
    +                materialIcon: "open_in_new"
    +                onClicked: Qt.openUrlExternally(videoCatalog.selectedClip.page)
    +            }
             }
             ColumnLayout {
                 Layout.fillWidth: true
    @@ -489,7 +529,7 @@
                 RowLayout {
                     enabled: !videoCatalog.busy
                     RippleButtonWithIcon {
    -                    mainText: Translation.tr("Apply")
    +                    mainText: Translation.tr("Apply HD")
                         materialIcon: "wallpaper"
                         onClicked: videoCatalog.applyClip()
                     }
  '';

  # One local U²-Net model for theme selection and lyric placement.
  sceneModel = pkgs.fetchurl {
    url = "https://github.com/danielgatis/rembg/releases/download/v0.0.0/u2netp.onnx";
    hash = "sha256-MJyEaSWN2nQnk9zg6+qObdOTF0+Jk0cz7MixTHb03dg=";
  };
  lyricsPlacement = pkgs.writeShellScriptBin "end4-lyrics-place" ''
    export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=2
    exec ${filterPython}/bin/python3 ${placementCode} ${sceneModel} "$@"
  '';
  lyricsBands = pkgs.writeShellScriptBin "end4-lyrics-spectrum" ''
    exec ${pkgs.cava}/bin/cava -p ${lockSpectrumConfig}
  '';
  glassShader = pkgs.runCommand "end4-liquid.frag.qsb" { } ''
    qsb=${lib.getExe pkgs.kdePackages.qtshadertools}
    if [ ! -x "$qsb" ]; then
      qsb="$(find -L ${lib.getBin pkgs.kdePackages.qtshadertools} ${pkgs.kdePackages.qtshadertools} -type f -name qsb -print -quit)"
    fi
    "$qsb" --glsl '300 es,150' -o "$out" ${liquidSource}
  '';

  assets = pkgs.runCommand "end4-desktop-files" { } ''
    mkdir -p "$out"
    cp -R ${upstream}/quickshell/ii "$out/ii"
    mkdir -p "$out/hypr"
    cp -R ${upstream}/hypr/hyprland/{general.lua,variables.lua,keybinds.lua,rules.lua,lib,services} "$out/hypr/"
    cp -R ${upstream}/hypr/hyprland/scripts "$out/hypr-scripts"
    cp -R ${upstream}/hypr/hyprlock "$out/hyprlock"
    chmod -R u+w "$out"
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out/ii" -p1 --fuzz=0 < ${shellPatch}
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${featuresPatch}
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${integrationPatch}
    install -m 0644 ${mathService} "$out/ii/services/LatexRenderer.qml"
    install -m 0644 ${updateService} "$out/ii/services/Updates.qml"
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${extrasPatch}
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${parityPatch}
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${desktopPatch}
    install -m 0644 ${quickSettings} "$out/ii/modules/settings/QuickConfig.qml"
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${reviewPatch}
    install -m 0644 ${wallpaperTransition} "$out/ii/modules/common/widgets/End4Wallpaper.qml"
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${motionPatch}
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${videoPatch}
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${onlinePatch}
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${livePatch}
    install -m 0644 ${liveSceneQml} "$out/ii/modules/common/widgets/End4LiveScene.qml"
    install -m 0644 ${lyricsQml} "$out/ii/modules/common/widgets/End4Lyrics.qml"
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${galleryPatch}
    install -m 0644 ${galleryQml} "$out/ii/modules/common/widgets/End4VideoGrid.qml"
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${animePatch}
    substituteInPlace "$out/ii/modules/common/Appearance.qml" \
      --replace-fail 'property string syntaxHighlightingTheme' 'property string syntaxHighlightingTheme
        readonly property color lyricWallpaperTone: wallColorQuant.colors[0] ?? root.colors?.colPrimary ?? "#aec4ef"'
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${liquidPatch}
    install -m 0644 ${glassShader} "$out/ii/modules/common/widgets/End4Liquid.frag.qsb"
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${warpBarPatch}
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${shellTonePatch}
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${desktopModePatch}
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${wallpaperControlsPatch}
    ${pkgs.gnupatch}/bin/patch --batch --no-backup-if-mismatch -d "$out" -p1 --fuzz=0 < ${sharedWidgetColors}
    install -m 0644 ${warpStatus} "$out/ii/services/WarpStatus.qml"
    install -m 0644 ${warpIndicator} "$out/ii/modules/common/widgets/WarpIndicator.qml"
    install -m 0644 ${warpModel} "$out/ii/modules/common/models/quickToggles/CloudflareWarpToggle.qml"
    install -m 0644 ${warpClassic} "$out/ii/modules/ii/sidebarRight/quickToggles/classicStyle/CloudflareWarp.qml"
    # Refresh translation keys during the build while the source is writable.
    ${pkgs.python3}/bin/python3 -B - "$out/ii" <<'PY'
    import runpy, json, sys
    from pathlib import Path
    root = Path(sys.argv[1])
    locale = root / "translations/en_US.json"
    manager = runpy.run_path(str(locale.parent / "tools/translation-manager.py"))["TranslationManager"]
    labels = manager(str(locale.parent), str(root), yes_mode=True).extract_translatable_texts()
    known = json.loads(locale.read_text())
    for label in sorted(labels):
        known.setdefault(label, label)
    locale.write_text(json.dumps(known, ensure_ascii=False, sort_keys=True))
    PY
    install -m 0755 ${applyTerminal} "$out/ii/scripts/colors/applycolor.sh"
    rm -f -- "$out/ii/scripts/colors/random/random_osu_wall.sh"
    ${pkgs.python3}/bin/python3 ${settingsSearchIndex} "$out/ii/modules/settings"

    # Some Python helpers have a distro-specific virtualenv shebang.
    find "$out" -type f -name '*.py' -exec sed -i '1s|^#!.*|#!${python}/bin/python3|' {} +
    find "$out" -type f -name '*.sh' -exec sed -i \
      -e '1s|^#!/usr/bin/env bash$|#!${pkgs.bash}/bin/bash|' \
      -e 's|^#!/bin/bash$|#!${pkgs.bash}/bin/bash|' {} +
    ln -sf ${recorder}/bin/end4-record "$out/ii/scripts/videos/record.sh"
    ln -sf ${recognizeMusic}/bin/end4-recognize-music "$out/ii/scripts/musicRecognition/recognize-music.sh"
    # Apply the private palette and reload the compositor when its colors are ready.
    substituteInPlace "$out/ii/scripts/colors/switchwall.sh" \
      --replace-fail 'matugen "''${matugen_args[@]}"' \
                     '${renderShellPalette} "$explicit_mode" "''${matugen_args[@]}" || return 1' \
      --replace-fail '# If mode_flag is dark or light, try to find a variant with that mode suffix' \
                     'mode_flag="$(${themeMode}/bin/end4-theme-mode "$mode_flag" "$imgpath" "''${video_poster:-$imgpath}" "$explicit_mode" "$noswitch_flag")" || return 1' \
      --replace-fail '    pre_process "$mode_flag"' \
                     '    ${syncLockImage}/bin/end4-lock-wallpaper' \
      --replace-fail 'post_process "$max_width_desired" "$max_height_desired" "$imgpath"' \
                     '${applyQtPalette} "$mode_flag" "$type_flag" && hyprctl reload config-only >/dev/null; pre_process "$mode_flag"'
    # Serialize the upstream script's writes to the settings and palette files.
    mv "$out/ii/scripts/colors/switchwall.sh" "$out/ii/scripts/colors/switchwall-impl.sh"
    cat > "$out/ii/scripts/colors/switchwall.sh" <<'SH'
    #!${pkgs.bash}/bin/bash
    set -eu
    dir="''${XDG_RUNTIME_DIR:?}"
    export ILLOGICAL_IMPULSE_VIRTUAL_ENV=${venv}
    export PATH=${lib.makeBinPath wallpaperTools}:$PATH
    exec ${pkgs.util-linux}/bin/flock --close "$dir/end4-wallpaper.lock" \
      "$(dirname "$0")/switchwall-impl.sh" "$@"
    SH
    chmod +x "$out/ii/scripts/colors/switchwall.sh"
    substituteInPlace "$out/ii/modules/common/panels/lock/LockScreen.qml" \
      --replace-fail '["bash", "-c", "pidof hyprlock || hyprlock"]' '["${nativeLock}"]'
    # UWSM owns logout for this session.
    substituteInPlace "$out/ii/modules/common/functions/Session.qml" \
      --replace-fail '["pkill", "-i", "Hyprland"]' '["uwsm", "stop"]'
    test -s "$out/ii/shell.qml"
    # Catch syntax and missing helper errors at build time.
    for script in "$out"/hypr/*.lua; do
      LUA_FILE="$script" ${pkgs.lua5_4}/bin/lua -e 'assert(loadfile(os.getenv("LUA_FILE")))'
    done
    test -x "$out/ii/scripts/videos/record.sh"
    test -s "$out/ii/scripts/images/lens-search.sh"
    test -s "$out/hypr/lib/init.lua"
    test -s "$out/ii/modules/common/widgets/shapes/ShapeCanvas.qml"
  '';

  wallpaperTools = with pkgs; [
    bash coreutils gnugrep gnused gawk findutils util-linux bc jq which psmisc procps
    libnotify glib xdg-user-dirs imagemagick ffmpeg hyprpicker kdePackages.kdialog
    wallpaperFilter wallpaperProfile generateColors resolvePalette
  ] ++ lib.optional (installUpscayl && pkgs.stdenv.hostPlatform.system == "x86_64-linux") pkgs.upscayl;
  # Programs launched by the shell's buttons and scripts.
  shellTools = wallpaperTools ++ (with pkgs; [
    warpControl
    lyricsTool lyricsPlacement lyricsBands bluetoothStatus videoSource python curl inetutils libsecret xdg-utils networkmanager bluez blueman btop lxqt.pavucontrol-qt
    playerctl brightnessctl ddcutil cava libqalculate cliphist wl-clipboard
    hyprsunset hyprshot grim slurp randomWallpaper swappy satty wf-recorder ocr recognizeText recorder
    translate-shell pulseaudio songrec easyeffects screenshot renderMath updateTool userPanel zsh kitty busyTool soundTool transitionTool
  ]);
  qs = pkgs.runCommand "end4-quickshell" { nativeBuildInputs = [ pkgs.makeWrapper ]; } ''
    mkdir -p "$out/bin"
    rules="${pkgs.xkeyboard-config}/share/xkeyboard-config-2/rules/base.lst"
    if [[ ! -r "$rules" ]]; then rules="${pkgs.xkeyboard-config}/share/X11/xkb/rules/base.lst"; fi
    test -r "$rules"
    makeWrapper ${quickshell}/bin/qs "$out/bin/qs" \
      --set qsConfig ii \
      --set END4_EASYEFFECTS_ICON "file://${easyEffectsIcons}/com.github.wwmm.easyeffects.svg" \
      --set END4_EASYEFFECTS_ICON_DIR "file://${easyEffectsIcons}" \
      --set END4_LOCK_WALLPAPER ${lib.escapeShellArg lockImage} \
      --set END4_SCENES ${lib.escapeShellArg sceneRoot} \
      --set END4_SAFE_WALLPAPER ${safeWallpaper} \
      --set END4_XKB_RULES "$rules" \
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
    appearance.wallpaperTheming = { enableQtApps = true; enableTerminal = true; };
    appearance.transparency = {
      enable = true; automatic = false;
      backgroundTransparency = 0.26; contentTransparency = 0.60;
    };
    background = {
      wallpaperPath = defaultWallpaper;
      aiThemeMode = true;
      hideExplicitWallpapers = true;
      rotationEnabled = true;
      rotationWallhaven = true;
      rotationSource = "mix";
      onlineRotation = false;
      holdVideo = false;
      liveEffect = "auto";
      lyricsEnabled = true;
      lyricsOnline = false;
      rotationMinutes = 30;
    };
    screenSnip.ocrLanguages = "all";
    sidebar.quickToggles.android.toggles = [
      { type = "network"; size = 2; } { type = "bluetooth"; size = 2; }
      { type = "idleInhibitor"; size = 1; } { type = "mic"; size = 1; }
      { type = "audio"; size = 2; } { type = "nightLight"; size = 2; }
      { type = "darkMode"; size = 1; } { type = "musicRecognition"; size = 1; }
      { type = "cloudflareWarp"; size = 1; }
      { type = "screenSnip"; size = 1; }
    ];
    musicRecognition.timeout = 28;
    apps = {
      terminal = "kitty"; taskManager = "kitty btop"; bluetooth = "blueman-manager";
      network = "kitty nmtui"; networkEthernet = "kitty nmtui"; volumeMixer = "pavucontrol-qt";
      changePassword = "kitty --hold passwd"; update = "kitty --hold end4-updates";
      manageUser = "end4-users";
    };
    lock = { useHyprlock = false; security.unlockKeyring = true; };
    updates.enableCheck = true;
  });

  preferencesSource = pkgs.writeText "end4-preferences.py" ''
    """Apply or undo a desktop reset with the Quickshell service stopped."""
    import base64
    from contextlib import contextmanager
    import fcntl
    import json
    import os
    from pathlib import Path
    import subprocess
    import sys
    import tempfile

    config, generated, state, defaults, overlay = map(Path, sys.argv[1:6])
    action = sys.argv[6]
    os.umask(0o077)
    state.mkdir(mode=0o700, exist_ok=True, parents=True)
    pending, backup = state / "pending.json", state / "before-reset.json"
    targets = (config / "illogical-impulse/config.json", generated / "appearance-mode",
               config / "hypr/hyprland/shellOverrides/main.lua")


    @contextmanager
    def exclusive(path):
        with path.open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            yield


    def write(path, content):
        path.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temp:
            try:
                temp.write(content)
                temp.flush()
                os.fsync(temp.fileno())
            except BaseException:
                Path(temp.name).unlink(missing_ok=True)
                raise
        os.replace(temp.name, path)


    def read(path):
        if path.is_symlink():
            raise RuntimeError(f"Settings are managed by another module: {path}")
        return base64.b64encode(path.read_bytes()).decode() if path.exists() else None


    def apply():
        if not pending.exists():
            return
        job = json.loads(pending.read_text())
        if any(p.is_symlink() for p in targets):
            raise RuntimeError("A desktop setting is a managed symlink")
        if "files" not in job:
            if job["action"] == "reset":
                write(backup, json.dumps([read(p) for p in targets]).encode())
                job["files"] = [base64.b64encode(source).decode() for source in (defaults.read_bytes(), b"dark\n", overlay.read_bytes())]
            else:
                job["files"] = json.loads(backup.read_text())
            write(pending, json.dumps(job).encode())
        for target, entry in zip(targets, job["files"], strict=True):
            if entry is None:
                target.unlink(missing_ok=True)
            else:
                write(target, base64.b64decode(entry))
        (generated / ".end4-integrated-profile-v5").unlink(missing_ok=True)
        pending.unlink()


    def notify(message):
        subprocess.run(["notify-send", "Desktop settings", message], check=False)


    def request():
        if pending.exists():
            notify("A settings change is already queued.")
            return
        if action == "undo" and not backup.is_file():
            notify("There is no earlier reset to undo.")
            return
        if any(p.is_symlink() for p in targets):
            notify("A settings file is managed by another module. Edit its Nix definition to reset it.")
            return
        write(pending, json.dumps({"action": action}).encode())
        try:
            status = subprocess.run(["qs", "-c", "ii", "ipc", "call", "lock", "status"],
                                    capture_output=True, text=True, timeout=2)
            if status.returncode == 0 and status.stdout.strip() == "idle":
                subprocess.run(["systemctl", "--user", "--no-block", "restart", "end4-shell.service"], check=True)
                return
        except (OSError, subprocess.SubprocessError):
            pass
        notify("Your change will apply the next time the desktop starts.")


    with exclusive(state / "settings.lock"):
        if action == "apply":
            with exclusive(Path(os.environ["XDG_RUNTIME_DIR"]) / "end4-wallpaper.lock"):
                apply()
        elif action in ("reset", "undo"):
            request()
        else:
            sys.exit(2)
  '';
  preferences = pkgs.writeShellScript "end4-preferences" ''
    export PATH=${lib.makeBinPath [ qs pkgs.systemd pkgs.libnotify ]}:$PATH
    exec ${pkgs.python3}/bin/python3 ${preferencesSource} ${lib.escapeShellArg configDir} \
      ${lib.escapeShellArg generated} ${lib.escapeShellArg "${config.xdg.stateHome}/illogical-impulse/desktop-preferences"} \
      ${firstSettings} ${upstream}/hypr/hyprland/shellOverrides/main.lua "$@"
  '';

  windowAppearance = pkgs.writeText "end4-window-appearance.py" ''
    """Publish the desktop opacity and installed browser IDs for Hyprland."""
    import configparser
    import fcntl
    import json
    import math
    import os
    from pathlib import Path
    import re
    import subprocess
    import sys
    import tempfile

    settings, profile = map(Path, sys.argv[1:3])

    def app_opacity():
        config = json.loads(settings.read_text())
        prefs = config.get("appearance", {}).get("transparency", {})
        if not prefs.get("enable", True):
            return 1.0
        if prefs.get("automatic", False):
            return 0.85
        def fraction(key, default):
            value = prefs.get(key, default)
            return value if type(value) in (int, float) and math.isfinite(value) and 0 <= value <= 1 else default
        # The Settings content pane stacks two translucent surfaces. Apps also
        # fade their text, so keep it legible at the strongest slider setting.
        return max(0.72, 1 - fraction("backgroundTransparency", 0.26) * fraction("contentTransparency", 0.60))

    def browser_classes():
        home = Path.home()
        data_home = Path(os.environ.get("XDG_DATA_HOME") or home / ".local/share")
        system = os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share"
        roots = [data_home, *map(Path, system.split(":")), home / ".nix-profile/share",
                 Path("/run/current-system/sw/share"), data_home / "flatpak/exports/share",
                 Path("/var/lib/flatpak/exports/share")]
        seen, classes = set(), set()
        for root in dict.fromkeys(roots):
            apps = root / "applications"
            for path in apps.glob("**/*.desktop"):
                name = "-".join(path.relative_to(apps).parts)
                if name in seen:
                    continue
                seen.add(name)
                entry = configparser.ConfigParser(interpolation=None, strict=False, delimiters=("=",))
                try:
                    entry.read_string(path.read_text(encoding="utf-8"))
                    app = entry["Desktop Entry"]
                except (OSError, UnicodeError, KeyError, configparser.Error):
                    continue
                if app.get("Hidden", "").lower() == "true":
                    continue
                types = app.get("MimeType", "").split(";")
                if "WebBrowser" not in app.get("Categories", "").split(";") and not {"x-scheme-handler/http", "x-scheme-handler/https"} <= set(types):
                    continue
                for value in (name[:-8], app.get("StartupWMClass", ""), app.get("X-Flatpak", "")):
                    if re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.+ -]{0,160}", value):
                        classes.add(value.lower().replace(".", "[.]").replace("+", "[+]"))
        return "|".join(sorted(classes))

    profile.parent.mkdir(parents=True, exist_ok=True)
    with profile.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            opacity = app_opacity()
        except (OSError, UnicodeError, ValueError, AttributeError):
            # A partial settings write must not replace the last working profile.
            sys.exit(0)
        old = profile.read_text() if profile.exists() else ""
        lines = old.splitlines()
        ids = browser_classes() if "--refresh" in sys.argv[4:] or len(lines) < 2 else lines[1]
        body = f"{opacity:.4f}\n{ids}\n"
        if body == old:
            sys.exit(0)
        with tempfile.NamedTemporaryFile("w", dir=profile.parent, delete=False) as out:
            out.write(body)
        os.replace(out.name, profile)
    if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        subprocess.run([sys.argv[3], "reload", "config-only"], check=False)
  '';

  syncWindowAppearance = pkgs.writeShellScript "end4-window-appearance" ''
    exec ${pkgs.python3}/bin/python3 ${windowAppearance} ${lib.escapeShellArg settingsFile} \
      ${lib.escapeShellArg "${generated}/window-appearance"} ${pkgs.hyprland}/bin/hyprctl "$@"
  '';

  # Run once with the shell stopped, including when upgrading from the
  # earlier modules. Keep the user's wallpaper, custom tiles and other settings.
  prepareDesktop = pkgs.writeShellApplication {
    name = "end4-prepare-desktop";
    runtimeInputs = with pkgs; [ coreutils jq glib matugen ];
    text = ''
      cfg=${lib.escapeShellArg settingsFile}
      state=${lib.escapeShellArg generated}
      marker="$state/.end4-integrated-profile-v5"
      mkdir -p -- "$state/wallpaper"
      mode=$(${themeMode}/bin/end4-theme-mode)
      if [[ ! -e "$state/.end4-frosted-style-v1" && ! -L "$cfg" ]]; then
        tmp=$(mktemp -- "$(dirname "$cfg")/.end4-settings-XXXXXXXX")
        trap 'rm -f -- "$tmp"' EXIT
        legacy=false
        [[ -e "$state/.glass-settings-v2" ]] || legacy=true
        configured=false
        [[ ! -e "$state/.end4-material-settings-v1" ]] || configured=true
        jq --argjson legacy "$legacy" --argjson configured "$configured" --slurpfile defaults ${firstSettings} '
          $defaults[0] as $d |
          .appearance.transparency = ((.appearance.transparency // {}) + $d.appearance.transparency) |
          if $configured then . else
            .appearance.wallpaperTheming.enableTerminal = true |
            if ((.background // {}) | has("hideExplicitWallpapers")) then .
            else .background.hideExplicitWallpapers = true end |
            if $legacy then
              .lock.useHyprlock = false | .lock.security.unlockKeyring = true |
              .musicRecognition.timeout //= $d.musicRecognition.timeout |
              .sidebar.quickToggles.android.toggles |= (
                (. // $d.sidebar.quickToggles.android.toggles) |
                reduce ["musicRecognition","screenSnip"][] as $type (.;
                  if any(.[]; .type == $type) then . else . + [{type:$type,size:1}] end))
            else . end
          end' "$cfg" > "$tmp"
        mv -fT -- "$tmp" "$cfg"
        touch -- "$state/.end4-material-settings-v1" "$state/.end4-frosted-style-v1"
      fi
      # Pin WARP on an existing desktop just once. Keep custom order and sizes.
      warpMarker="$state/.end4-warp-tile-v1"
      if [[ ! -e "$warpMarker" && -f "$cfg" && ! -L "$cfg" ]]; then
        tmp=$(mktemp -- "$(dirname "$cfg")/.end4-warp-XXXXXXXX")
        if jq -e --slurpfile defaults ${firstSettings} '
          .sidebar.quickToggles.android.toggles |= (
            (if . == null then $defaults[0].sidebar.quickToggles.android.toggles else . end) |
            if type != "array" then error("Invalid Quick Settings layout")
            elif any(.[]; .type? == "cloudflareWarp") then .
            else
              (map(.type? // null) | index("musicRecognition")) as $music |
              (if $music == null then length else ($music + 1) end) as $i |
              .[:$i] + [{type:"cloudflareWarp", size:1}] + .[$i:]
            end)' "$cfg" > "$tmp"; then
          mv -fT -- "$tmp" "$cfg"
          touch -- "$warpMarker"
        else
          rm -f -- "$tmp"
        fi
      fi
      # One-time repair for profiles that had terminal colors disabled.
      if [[ ! -e "$marker" && ! -L "$cfg" ]] && jq -e '.appearance.wallpaperTheming.enableTerminal == false' "$cfg" >/dev/null; then
        repair=$(mktemp -- "$(dirname "$cfg")/.end4-terminal-XXXXXXXX")
        jq '.appearance.wallpaperTheming.enableTerminal = true' "$cfg" > "$repair"
        mv -fT -- "$repair" "$cfg"
      fi
      ${syncWindowAppearance} --refresh
      # Refresh the wallpaper-derived palette on upgrade, including a video still.
      if [[ -e "$marker" && -e "$state/.end4-shared-wallpaper-v2" && -s "$state/colors.json" ]] &&
          { [[ -s "$state/terminal/kitty-theme.conf" ]] ||
          jq -e '.appearance.wallpaperTheming.enableTerminal == false' "$cfg" >/dev/null; }; then
        ${applyQtPalette} "$mode"
        exit 0
      fi
      img=$(readlink -f -- ${lib.escapeShellArg lockImage})
      selected=$(jq -r '.background.wallpaperPath // empty' "$cfg")
      mode=$(${themeMode}/bin/end4-theme-mode "$mode" "$selected" "$img" "" startup)
      accent=$(jq -r '.appearance.palette.accentColor // empty' "$cfg")
      scheme=$(jq -r '.appearance.palette.type // "auto"' "$cfg")
      scheme=$(${resolvePalette}/bin/end4-palette-type "$scheme" "$img")
      source_args=(image "$img")
      term_args=(--path "$img")
      if [[ "$accent" =~ ^#?[[:xdigit:]]{6}$ ]]; then
        accent="#''${accent#\#}"
        source_args=(color hex "$accent")
        term_args=(--color "$accent")
      fi
      if jq -e '.appearance.wallpaperTheming.enableTerminal != false' "$cfg" >/dev/null; then
        term_mode="$mode"
        if jq -e '.appearance.wallpaperTheming.terminalGenerationProps.forceDarkMode == true' "$cfg" >/dev/null; then term_mode=dark; fi
        END4_KITTY_ONLY=1 ${generateColors}/bin/end4-generate-colors "''${term_args[@]}" --mode "$term_mode" --scheme "$scheme"
      fi
      if jq -e '.appearance.wallpaperTheming.enableAppsAndShell != false' "$cfg" >/dev/null; then
        ${renderShellPalette} "" --source-color-index 0 "''${source_args[@]}" --mode "$mode" --type "$scheme"
        touch -- "$state/.end4-shared-wallpaper-v2"
        hyprctl reload config-only >/dev/null || true
      fi
      ${applyQtPalette} "$mode" "$scheme"
      touch -- "$marker"
    '';
  };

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

in
{
  # Programs launched directly by Hyprland also need to be on the session PATH.
  home.packages = [
    qs screenshot recognizeMusic lyricsTool lyricsPlacement lyricsBands bluetoothStatus videoSource wallpaperFilter wallpaperProfile randomWallpaper generateColors
    openBrowser recorder regionTool userPanel updateTool renderMath busyTool soundTool
    wallpaperPicker diagnostic transitionTool scratch shellProbe frozenSnip
    pkgs.xdg-utils pkgs.kde-material-you-colors
  ] ++ (with pkgs; [
    easyeffects btop lxqt.pavucontrol-qt hyprpicker wlogout cliphist wtype
    libnotify jq curl bc procps psmisc nano kdePackages.kdialog gawk
  ]) ++ lib.optional installOffice pkgs.libreoffice
     ++ lib.optional (installUpscayl && pkgs.stdenv.hostPlatform.system == "x86_64-linux") pkgs.upscayl
     ++ lib.optionals installSecondaryPresets (with pkgs; [ starship eza foot kdePackages.konsole mpv ]);
  home.pointerCursor = {
    enable = lib.mkDefault true;
    package = lib.mkDefault pkgs.bibata-cursors;
    name = lib.mkDefault "Bibata-Modern-Classic";
    size = lib.mkDefault 24;
  };

  xdg.dataFile."end4/scenes".source = sceneArt;
  xdg.dataFile."icons/hicolor/scalable/apps/illogical-impulse.svg".source =
    "${dots}/dots/.local/share/icons/illogical-impulse.svg";

  # A direct hyprlock invocation checks personal configuration before this default.
  xdg.systemDirs.config = lib.mkAfter [ "${configDir}/${lockDefaults}" ];
  xdg.configFile = {
    "end4/home-packages.json".text = packageVersions config.home.packages;
    "zshrc.d/end4-desktop.zsh".text = ''
      # Kitty owns its colors. Do not let cached OSC sequences in a new tab
      # override the theme reloaded by the running Kitty process.
      [[ -o interactive ]] || return 0
      if [[ -z "''${_END4_ZSH_DONE:-}" ]]; then
        typeset -g _END4_ZSH_DONE=1
        bindkey '^H' backward-kill-word
        bindkey '^Z' undo
        if [[ -t 1 && -z "''${KITTY_WINDOW_ID:-}" && "$TERM" != xterm-kitty && "$TERM" != linux && "$TERM" != dumb ]]; then
          typeset _end4_seq="''${XDG_STATE_HOME:-$HOME/.local/state}/quickshell/user/generated/terminal/sequences.txt"
          if [[ -s "$_end4_seq" && -O "$_end4_seq" ]]; then
            command cat -- "$_end4_seq"
          fi
          unset _end4_seq
        fi
      fi
    '';
    "quickshell/ii".source = "${assets}/ii";
    "hypr/hyprland/general.lua".source = "${assets}/hypr/general.lua";
    "hypr/hyprland/keybinds.lua".source = "${assets}/hypr/keybinds.lua";
    "hypr/hyprland/variables.lua".source = "${assets}/hypr/variables.lua";
    "hypr/hyprland/rules.lua".source = "${assets}/hypr/rules.lua";
    "hypr/hyprland/lib".source = "${assets}/hypr/lib";
    "hypr/hyprland/services".source = "${assets}/hypr/services";
    "hypr/hyprland/scripts".source = "${assets}/hypr-scripts";
    "hypr/hyprlock/status.sh".source = "${assets}/hyprlock/status.sh";
    ${lockConfig}.text = ''
      source = ${configDir}/hypr/hyprlock/colors.conf
      animations {
          enabled = true
          bezier = end4Enter, 0.05, 0.70, 0.10, 1.00
          bezier = end4Exit, 0.30, 0.00, 0.80, 0.15
          animation = fadeIn, 1, 4, end4Enter
          animation = fadeOut, 1, 2, end4Exit
          animation = inputFieldDots, 1, 2, end4Enter
      }
      background {
          monitor =
          path = ${lockImage}
          color = rgba(151820ff)
          blur_passes = 3
          blur_size = 7
          brightness = 1.0
      }
      label {
          monitor =
          text = $TIME
          font_family = Rubik
          font_size = 68
          color = $text_color
          shadow_passes = 3
          shadow_size = 3
          shadow_color = $entry_background_color
          position = 0, 112
          halign = center
          valign = center
      }
      label {
          monitor =
          text = cmd[update:60000] ${pkgs.coreutils}/bin/date "+%A, %d %B"
          font_family = Rubik
          font_size = 16
          color = $text_color
          shadow_passes = 3
          shadow_size = 3
          shadow_color = $entry_background_color
          position = 0, 48
          halign = center
          valign = center
      }
      input-field {
          monitor =
          size = 288, 52
          rounding = 26
          outline_thickness = 2
          outer_color = $entry_border_color
          inner_color = $entry_background_color
          font_color = $entry_color
          capslock_color = rgba(ffc875ff)
          font_family = Rubik
          fade_on_empty = false
          position = 0, -24
          halign = center
          valign = center
      }
      label {
          monitor =
          text = cmd[update:500] ${capsWarning}
          font_family = Rubik
          font_size = 13
          color = rgba(ffb59eff)
          position = 0, -113
          halign = center
          valign = center
      }
      label {
          monitor =
          text = $USER  ·  $LAYOUT
          font_family = Rubik
          font_size = 14
          color = $text_color
          shadow_passes = 3
          shadow_size = 3
          shadow_color = $entry_background_color
          position = 0, -82
          halign = center
          valign = center
      }
      label {
          monitor =
          text = cmd[update:125] exec ${nativeSpectrumLabel}
          font_family = JetBrainsMono Nerd Font
          font_size = 15
          color = $text_color
          shadow_passes = 3
          shadow_size = 3
          shadow_color = $entry_background_color
          position = 0, 28
          halign = center
          valign = bottom
      }
      label {
          monitor =
          text = cmd[update:30000] ${assets}/hyprlock/status.sh
          font_family = Rubik
          font_size = 14
          color = $text_color
          shadow_passes = 3
          shadow_size = 3
          shadow_color = $entry_background_color
          position = 24, -24
          halign = left
          valign = top
      }
    '';
    "hypr/hypridle.conf".text = ''
      general {
          lock_cmd = ${startLock}
          before_sleep_cmd = loginctl lock-session
          after_sleep_cmd = ${qs}/bin/qs -c ii ipc call lock focus
          inhibit_sleep = 3
      }
      listener {
          timeout = 300
          on-timeout = loginctl lock-session
      }
      listener {
          timeout = 600
          on-timeout = hyprctl dispatch 'hl.dsp.dpms({ action = "disable" })'
          on-resume = hyprctl dispatch 'hl.dsp.dpms({ action = "enable" })'
      }
      listener {
          timeout = 900
          on-timeout = systemctl suspend || loginctl suspend
      }
    '';
    # Upstream end-4 installs ~/.config/fontconfig/fonts.conf to switch subpixel text rendering off.
    # Without it Qt follows the system's rgba setting, which shows as coloured fringes on every glyph
    # in the shell (the sidebar screenshot showed a vertical subpixel order).
    "fontconfig/conf.d/99-end4-grayscale-text.conf".text = ''
      <?xml version="1.0"?>
      <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
      <fontconfig>
        <match target="font">
          <edit name="rgba" mode="assign"><const>none</const></edit>
        </match>
      </fontconfig>
    '';
  };

  home.activation.end4Defaults = lib.hm.dag.entryBetween [ "reloadSystemd" ] [ "linkGeneration" ] ''
    seed() {
      if [[ ! -e "$2" && ! -L "$2" ]]; then
        run ${pkgs.coreutils}/bin/install -Dm644 "$1" "$2"
      fi
    }
    seed ${upstream}/wlogout/style.css ${lib.escapeShellArg "${configDir}/wlogout/style.css"}
    seed ${wlogoutLayout} ${lib.escapeShellArg "${configDir}/wlogout/layout"}
    ${lib.optionalString installSecondaryPresets ''
      seed ${presets}/foot/foot.ini ${lib.escapeShellArg "${configDir}/foot/foot.ini"}
      seed ${presets}/mpv/mpv.conf ${lib.escapeShellArg "${configDir}/mpv/mpv.conf"}
      seed ${presets}/starship.toml ${lib.escapeShellArg "${configDir}/starship.toml"}
      seed ${presets}/konsolerc ${lib.escapeShellArg "${configDir}/konsolerc"}
      seed ${dots}/dots/.local/share/kxmlgui5/konsole/sessionui.rc ${lib.escapeShellArg "${config.xdg.dataHome}/kxmlgui5/konsole/sessionui.rc"}
      run ${pkgs.python3}/bin/python3 ${profileMigration} \
        ${lib.escapeShellArg "${config.xdg.dataHome}/konsole/Profile 1.profile"} \
        "${dots}/dots/.local/share/konsole/Profile 1.profile" ${presets}/profile
      seed ${presets}/profile ${lib.escapeShellArg "${config.xdg.dataHome}/konsole/Profile 1.profile"}
      seed ${presets}/darklyrc ${lib.escapeShellArg "${configDir}/darklyrc"}
      for app in chrome thorium code; do
        seed "${presets}/$app-flags.conf" ${lib.escapeShellArg configDir}/"$app-flags.conf"
      done
      while IFS= read -r -d $'\0' part; do
        relative="''${part#${presets}/}"
        seed "$part" ${lib.escapeShellArg configDir}/"$relative"
      done < <(${pkgs.findutils}/bin/find ${presets}/Kvantum -type f -print0)
    ''}
    seed ${upstream}/hypr/custom/keybinds.lua ${lib.escapeShellArg "${configDir}/hypr/custom/keybinds.lua"}
    seed ${upstream}/kde-material-you-colors/config.conf ${lib.escapeShellArg "${configDir}/kde-material-you-colors/config.conf"}
    seed ${firstSettings} ${lib.escapeShellArg "${configDir}/illogical-impulse/config.json"}
    seed ${upstream}/hypr/hyprland/colors.lua ${lib.escapeShellArg "${configDir}/hypr/hyprland/colors.lua"}
    seed ${upstream}/hypr/hyprland/shellOverrides/main.lua ${lib.escapeShellArg "${configDir}/hypr/hyprland/shellOverrides/main.lua"}
    seed ${assets}/hyprlock/colors.conf ${lib.escapeShellArg "${configDir}/hypr/hyprlock/colors.conf"}
    run ${pkgs.coreutils}/bin/mkdir -p ${lib.escapeShellArg "${configDir}/hypr/custom/scripts"} ${lib.escapeShellArg "${generated}/wallpaper"}

    run ${syncApps} init
    run ${syncWindowAppearance} --refresh
    # No argument: keep the saved light/dark mode, so a rebuild does not switch it.
    run ${applyQtPalette}

    # Give the wallpaper picker an image on a fresh account.
    pictures="$(${pkgs.xdg-user-dirs}/bin/xdg-user-dir PICTURES)"
    if [[ "$pictures" == "$HOME" && ! -f ${lib.escapeShellArg "${configDir}/user-dirs.dirs"} ]]; then
      pictures="$HOME/Pictures"
    fi
    if [[ -n "$pictures" && "$pictures" != "$HOME" ]]; then
      seed ${assets}/ii/assets/images/default_wallpaper.png "$pictures/Wallpapers/illogical-impulse.png"
    fi
  '';

  systemd.user.paths.end4-window-appearance = {
    Unit = { Description = "Watch the end-4 transparency settings"; PartOf = [ "graphical-session.target" ]; };
    Path.PathChanged = settingsFile;
    Install.WantedBy = [ "graphical-session.target" ];
  };
  # New Zen profiles are registered after the first run. Only watch the
  # registry, so changes to our own CSS never trigger another install.
  systemd.user.paths.end4-zen-profile = {
    Unit = { Description = "Watch for new Zen profiles"; PartOf = [ "graphical-session.target" ]; };
    Path.PathChanged = let
      home = config.home.homeDirectory;
    in [
      "${home}/.zen/profiles.ini"
      "${configDir}/zen/profiles.ini"
    ];
    Install.WantedBy = [ "graphical-session.target" ];
  };
  systemd.user.paths.end4-desktop-mode = {
    Unit = { Description = "Watch the completed wallpaper palette"; PartOf = [ "graphical-session.target" ]; };
    Path.PathChanged = "${generated}/colors.json";
    Install.WantedBy = [ "graphical-session.target" ];
  };
  systemd.user.services = {
    end4-desktop-mode = {
      Unit = { Description = "Sync GTK and the desktop appearance preference"; PartOf = [ "graphical-session.target" ]; };
      Service = {
        Type = "oneshot";
        ExecStartPre = "${pkgs.coreutils}/bin/sleep 0.5";
        ExecStart = "${applyDesktopMode}";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
    end4-zen-profile = {
      Unit.Description = "Apply end-4 glass to newly registered Zen profiles";
      Service = { Type = "oneshot"; ExecStart = "${syncApps} zen-profile"; };
    };
    end4-browser-palette = {
      Unit = {
        Description = "Share wallpaper colors with the local browser extension";
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        Type = "simple";
        ExecStart = "${pkgs.python3}/bin/python3 -I -B ${browserPaletteSource} ${lib.escapeShellArg generated}";
        NoNewPrivileges = true;
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
    end4-window-appearance = {
      Unit = { Description = "Apply end-4 window transparency"; StartLimitIntervalSec = 0; };
      Service = { Type = "oneshot"; ExecStartPre = "${pkgs.coreutils}/bin/sleep 0.3"; ExecStart = "${syncWindowAppearance}"; };
    };
    # Start independently of the shell. Reopening Quick Settings or restarting
    # Quickshell must never turn WARP back on after a manual disconnect.
    end4-warp-connect = lib.recursiveUpdate
      (sessionService "Connect Cloudflare WARP at Hyprland login" "${warpControl}/bin/end4-warp login") {
        Unit.After = [ "graphical-session.target" "end4-shell.service" ];
        Service = { Type = "exec"; RemainAfterExit = true; Restart = "no"; };
      };
    end4-blueman-fallback = sessionService "Check the Hyprland Bluetooth pairing agent" "${pairingAgent}";
    end4-easyeffects = sessionService "EasyEffects for Hyprland"
      "${pkgs.easyeffects}/bin/easyeffects --hide-window --service-mode";
    end4-shell = lib.recursiveUpdate (sessionService "end-4 desktop shell" "${qs}/bin/qs -c ii") {
      Service.ExecStartPre = [
        "${preferences} apply"
        "-${syncApps} init"
        "${wallpaperFilter}/bin/end4-wallpaper-filter sanitize"
        "-${syncLockImage}/bin/end4-lock-wallpaper"
        "-${prepareDesktop}/bin/end4-prepare-desktop"
      ];
    };
    end4-reset-settings = {
      Unit.Description = "Reset end-4 desktop settings";
      Service = { Type = "oneshot"; ExecStart = "${preferences} reset"; };
    };
    end4-undo-settings = {
      Unit.Description = "Restore the desktop settings saved before reset";
      Service = { Type = "oneshot"; ExecStart = "${preferences} undo"; };
    };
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
    # Start the compositor from the pinned Lua modules. UWSM and user units
    # own startup, so the original execs.lua would start duplicate services.
    extraConfig = ''
      require("hyprland.lib")
      require("hyprland.services")
      local function custom(name)
          if is_file_exists(HOME .. "/.config/hypr/custom/" .. name .. ".lua") then
              require("custom." .. name)
          end
      end

      hl.env("qsConfig", "ii")
      hl.env("XDG_MENU_PREFIX", "plasma-")
      custom("env")
      require("hyprland.general")
      require("hyprland.rules")
      require("hyprland.colors")
      require("hyprland.keybinds")
      custom("execs")
      custom("general")
      custom("rules")
      custom("keybinds")
      -- The upstream installer supplies this in custom/keybinds.lua. Preserve personal bindings.
      local function hasEditorChord(path)
          local file = io.open(path, "r")
          if not file then return false end
          local found = false
          for line in file:lines() do
              local chord = line:upper():gsub("%-%-.*", ""):match("HL%.BIND%s*%(%s*['\"]([^'\"]+)")
              if chord then
                  local keys = {}
                  for token in chord:gmatch("[%w_]+") do table.insert(keys,token) end
                  table.sort(keys)
                  if table.concat(keys, "+") == "ALT+CTRL+SLASH+SUPER" then
                      found = true
                      break
                  end
              end
          end
          file:close()
          return found
      end
      if not hasEditorChord(HOME .. "/.config/hypr/custom/keybinds.lua") then
          hl.bind("CTRL + SUPER + ALT + Slash",
              hl.dsp.exec_cmd('xdg-open "$HOME/.config/hypr/custom/keybinds.lua"'),
              { description = "Edit user keybinds" })
      end
      if is_file_exists(HOME .. "/.config/hypr/workspaces.lua") then require("workspaces") end
      if is_file_exists(HOME .. "/.config/hypr/monitors.lua") then require("monitors") end
      require("hyprland.shellOverrides.main")
      -- Windows are never forced translucent, and compositor blur is on
      -- for all of them. Blur only shows where an app draws a see-through background
      -- of its own (Kitty, Zen, the Settings window), so opaque apps such as Dolphin
      -- look exactly as they normally do.
      hl.config({
          -- Keep the configured sensitivity and remove speed-dependent acceleration.
          input = { accel_profile = "flat" },
          general = { border_size = 0 },
          decoration = { active_opacity = 1.0, inactive_opacity = 1.0, fullscreen_opacity = 1.0 },
      })

      -- A connected Wayland output normally accepts 1.1 directly. If a backend
      -- reports another scale, ask it for 1.2 once for that output.
      local function checkScale(monitor)
          if is_file_exists(HOME .. "/.config/hypr/monitors.lua") then return end
          local current = monitor.scale
          if current and current > 0 and math.abs(current - 1.1) > 0.01 and math.abs(current - 1.2) > 0.01 then
              hl.monitor({ output = monitor.name, scale = 1.2 })
          end
      end
      hl.on("monitor.added", checkScale)
      hl.on("hyprland.start", function()
          for _, monitor in ipairs(hl.get_monitors()) do checkScale(monitor) end
      end)

    '';
  };
}
