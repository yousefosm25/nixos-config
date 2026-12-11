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
  settingsFile = "${configDir}/illogical-impulse/config.json";
  defaultWallpaper = "${configDir}/quickshell/ii/assets/images/default_wallpaper.png";
  lockImage = "${generated}/lock-wallpaper";
  lockDefaults = "end4/xdg-defaults";
  lockConfig = "${lockDefaults}/hypr/hyprlock.conf";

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
  lockColors = pkgs.writeText "lock-colors.tpl" ''
    $text_color = rgba({{colors.on_surface.dark.hex_stripped}}FF)
    $entry_background_color = rgba({{colors.surface_container.dark.hex_stripped}}BA)
    $entry_border_color = rgba({{colors.primary.dark.hex_stripped}}CC)
    $entry_color = rgba({{colors.on_surface.dark.hex_stripped}}FF)
  '';
  matugenConfig = (pkgs.formats.toml { }).generate "end4-matugen.toml" {
    config.version_check = false;
    templates = {
      kdeDark = {
        input_path = pkgs.writeText "end4-kde-dark.tpl" (builtins.toJSON
          (lib.genAttrs [ "primary" "on_primary" "secondary" "tertiary" "error" ]
            (key: "{{colors.${key}.dark.hex}}")));
        output_path = "${generated}/kde-dark.json";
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

  qtPalette = pkgs.writeText "end4-qt-palette.py" ''
    import configparser
    import json
    import os
    from pathlib import Path
    import re
    import sys
    import tempfile

    config_home, data_home, state = map(Path, sys.argv[1:4])
    mode, base_scheme = sys.argv[4:]
    scheme = configparser.ConfigParser(interpolation=None, strict=False)
    scheme.optionxform = str
    with open(base_scheme) as handle:
        scheme.read_file(handle)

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


    def luminance(value):
        rgb = [int(value[i:i + 2], 16) / 255 for i in (1, 3, 5)]
        linear = [v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4 for v in rgb]
        return sum(a * b for a, b in zip(linear, (0.2126, 0.7152, 0.0722)))


    def readable(background, foreground):
        a,b = sorted((luminance(background), luminance(foreground)))
        if (b + 0.05) / (a + 0.05) >= 4.5:
            return foreground
        return "#101216" if luminance(background) > 0.18 else "#ffffff"


    try:
        accents = json.loads((state / "kde-dark.json").read_text()) if mode != "fixed" else {}
    except (OSError, ValueError):
        accents = {}
    if not isinstance(accents, dict):
        accents = {}
    accent = accents.get("primary")
    if not isinstance(accent, str) or not re.fullmatch(r"#[0-9a-fA-F]{6}", accent):
        accent = hexcolor("Colors:Selection", "BackgroundNormal")
    selected_text = accents.get("on_primary")
    if not isinstance(selected_text, str) or not re.fullmatch(r"#[0-9a-fA-F]{6}", selected_text):
        selected_text = "#101216"
    scheme["Colors:Selection"]["BackgroundNormal"] = hex_rgb(accent)
    scheme["Colors:Selection"]["ForegroundNormal"] = hex_rgb(readable(accent, selected_text))
    for section in scheme.sections():
        if section.startswith("Colors:"):
            scheme[section]["DecorationFocus"] = hex_rgb(accent)
            scheme[section]["DecorationHover"] = hex_rgb(accent)

    # Use the same identifier and display name on KF5 and KF6. A complete Breeze
    # scheme supplies inactive headers, alternating rows and disabled effects.
    identifier = "End4MaterialDark"
    groups = {s: dict(scheme[s]) for s in scheme if s.startswith(("Colors:", "ColorEffects:")) or s in ("WM", "KDE")}
    meta = {"Name": identifier, "ColorScheme": identifier}
    merge_ini(data_home / "color-schemes" / (identifier + ".colors"), {**groups, "General": meta})
    selection = {"ColorScheme": identifier}
    merge_ini(config_home / "kdeglobals", {**groups, "General": selection, "UiSettings": selection,
              "KDE": {**groups.get("KDE", {}), "widgetStyle": "Breeze"}, "Icons": {"Theme": "breeze-dark"}})
    merge_ini(config_home / "dolphinrc", {"UiSettings": selection})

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
            "style": "Breeze", "icon_theme": "breeze-dark", "custom_palette": "true", "color_scheme_path": str(path)
        }}, refresh=changed)
  '';
  applyQtPalette = pkgs.writeShellScript "end4-apply-qt-palette" ''
    set -eu
    mode="$1"
    if ${pkgs.jq}/bin/jq -e '.appearance.wallpaperTheming.enableQtApps == false' ${lib.escapeShellArg settingsFile} >/dev/null; then mode=fixed; fi
    ${pkgs.python3}/bin/python3 ${qtPalette} ${lib.escapeShellArg configDir} \
      ${lib.escapeShellArg config.xdg.dataHome} ${lib.escapeShellArg generated} "$mode" \
      ${pkgs.kdePackages.breeze}/share/color-schemes/BreezeDark.colors
    ${pkgs.glib}/bin/gdbus emit --session --object-path /KGlobalSettings \
      --signal org.kde.KGlobalSettings.notifyChange 0 0 >/dev/null 2>&1 || true
  '';

  # Only the explicit light/dark action changes the saved mode. The picker
  # can briefly report the previous palette while a new one is being generated.
  themeMode = pkgs.writeShellApplication {
    name = "end4-theme-mode";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      dir=${lib.escapeShellArg generated}
      mkdir -p -- "$dir"
      mode=dark
      if [[ -r "$dir/appearance-mode" ]]; then
        read -r saved < "$dir/appearance-mode" || true
        [[ "$saved" != light ]] || mode=light
      fi
      if [[ "''${1:-}" == 1 && ( "''${2:-}" == light || "''${2:-}" == dark ) ]]; then
        mode="$2"
        tmp=$(mktemp -- "$dir/.appearance-XXXXXXXX")
        trap 'rm -f -- "$tmp"' EXIT
        printf '%s\n' "$mode" > "$tmp"
        mv -fT -- "$tmp" "$dir/appearance-mode"
      fi
      printf '%s\n' "$mode"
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
    import json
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


    def accepted(path):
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
        if background.get("hideExplicitWallpapers") is False:
            return
        image = background.get("wallpaperPath")
        if not image or not accepted(Path(image)):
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


    if action == "enabled":
        sys.exit(0 if enabled() else 1)
    elif action in ("check", "inspect"):
        sys.exit(0 if (action == "check" and not enabled()) or accepted(Path(args[0])) else 1)
    elif action in ("list", "list-all"):
        directory = Path(args[0])
        directories, files = [], []
        try:
            for item in directory.iterdir():
                if item.name.startswith("."):
                    continue
                try:
                    is_dir = item.is_dir()
                    if not is_dir and (item.suffix.lower() not in extensions | {".svg"} or not item.is_file()):
                        continue
                    timestamp = item.stat().st_mtime_ns
                except OSError:
                    continue
                entry = {"filePath": str(item.absolute()), "fileName": item.name, "fileIsDir": is_dir}
                (directories if is_dir else files).append((-timestamp, item.name.casefold(), entry))
        except OSError:
            pass
        directories = [row[2] for row in sorted(directories, key=lambda row: row[:2])]
        print(json.dumps(directories), flush=True)
        entries = list(directories)
        for _, _, entry in sorted(files, key=lambda row: row[:2]):
            if action == "list-all" or accepted(Path(entry["filePath"])):
                entries.append(entry)
        print(json.dumps(entries), flush=True)
    elif action == "sanitize":
        sanitize()
    else:
        sys.exit(2)
  '';
  wallpaperFilter = pkgs.writeShellScriptBin "end4-wallpaper-filter" ''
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
        subprocess.run([SWITCH, "--image", str(path)], check=True,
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
        files = [p for p in directory.iterdir() if p.is_file() and not p.name.startswith(".")
                 and p.suffix.lower() in SUFFIXES and all(t in p.name.casefold() for t in terms)]
        rng.shuffle(files)
        for path in files:
            if path.resolve() != previous and screened(path):
                apply(path)
                return
        if previous is not None and any(p.resolve() == previous for p in files) and screened(previous):
            notify("The current wallpaper is the only matching picture that passed the filter.")
            return
        raise ValueError("No pictures in this folder passed the wallpaper filter.")


    def download(source, urls, domains):
        directory = pictures()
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


    def main():
        try:
            if MODE == "folder":
                path = Path(args[0]) if args and args[0] else pictures()
                local(path, args[1] if len(args) > 1 else "")
            else:
                urls, domains = remote_candidates(MODE)
                download(MODE, urls, domains)
        except (HTTPError, OSError, ValueError, KeyError, TypeError, URLError, subprocess.SubprocessError) as error:
            message = f"Wallpapers returned HTTP {error.code}." if isinstance(error, HTTPError) else str(error)
            notify(message)
            return 1
        return 0


    if __name__ == "__main__":
        sys.exit(main())
  '';

  randomWallpaper = pkgs.writeShellScriptBin "end4-random-wallpaper" ''
    exec ${pkgs.python3}/bin/python3 ${randomSource} \
      ${wallpaperFilter}/bin/end4-wallpaper-filter \
      ${lib.escapeShellArg "${configDir}/quickshell/ii/scripts/colors/switchwall.sh"} \
      ${pkgs.xdg-user-dirs}/bin/xdg-user-dir ${pkgs.libnotify}/bin/notify-send \
      ${lib.escapeShellArg settingsFile} "$@"
  '';
  easyEffectsIcons = "${pkgs.easyeffects}/share/icons/hicolor/scalable/apps";

  kittyPublisherSource = pkgs.writeText "end4-publish-kitty.py" ''
    """Publish a complete Kitty palette, then reload the current user's Kitty windows."""
    import os
    from pathlib import Path
    import re
    import subprocess
    import sys
    import tempfile

    colors, template, output = map(Path, sys.argv[1:4])
    text = colors.read_text()
    palette = dict(re.findall(r"^\$([A-Za-z_0-9]+):\s*(#[0-9a-fA-F]{6});\s*$", text, re.M))
    required = [f"term{i}" for i in range(16)]
    if not all(key in palette for key in required):
        sys.exit("Incomplete terminal colors. Keeping the previous palette.")
    try:
        content = re.sub(r"#\$([A-Za-z_0-9]+) #", lambda m: palette[m[1]], template.read_text())
    except KeyError as error:
        sys.exit(f"Missing terminal color {error}. Keeping the previous palette.")
    if output.exists() and output.read_text() == content:
        sys.exit(0)
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile("w", dir=output.parent, delete=False) as stream:
        stream.write(content)
    try:
        os.replace(stream.name, output)
    finally:
        Path(stream.name).unlink(missing_ok=True)
    # SIGUSR1 is Kitty's documented config reload. Remote control can stay disabled.
    subprocess.run([sys.argv[4], "-USR1", "-u", str(os.getuid()), "-x", "kitty"], check=False)
  '';

  kittyPublisher = pkgs.writeShellScriptBin "end4-publish-kitty" ''
    exec ${pkgs.python3}/bin/python3 ${kittyPublisherSource} "$1" \
      ${upstream}/quickshell/ii/scripts/colors/terminal/kitty-theme.conf \
      ${lib.escapeShellArg "${generated}/terminal/kitty-theme.conf"} ${pkgs.procps}/bin/pkill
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
      options=.appearance.wallpaperTheming.terminalGenerationProps
      harmony=$(jq -r "$options.harmony // 0.6" "$cfg")
      threshold=$(jq -r "$options.harmonizeThreshold // 100" "$cfg")
      boost=$(jq -r "$options.termFgBoost // 0.35" "$cfg")
      ${python}/bin/python3 "$scripts/generate_colors_material.py" "$@" \
        --termscheme "$scripts/terminal/scheme-base.json" --blend_bg_fg --cache "$state/color.txt" \
        --harmony "$harmony" --harmonize_threshold "$threshold" --term_fg_boost "$boost" > "$tmp"
      mv -fT -- "$tmp" "$state/material_colors.scss"
      "$scripts/applycolor.sh"
    '';
  };

  # Hyprlock always opens one local image. A video uses its extracted poster.
  # Keeping the filename outside hyprlock.conf also supports spaces and '#'.
  syncLockImage = pkgs.writeShellApplication {
    name = "end4-lock-wallpaper";
    runtimeInputs = [ pkgs.coreutils pkgs.jq ];
    text = ''
      cfg=${lib.escapeShellArg settingsFile}
      img=$(jq -r '.background.wallpaperPath // empty' "$cfg") || img=
      if [[ -z "$img" ]] || ! ${wallpaperFilter}/bin/end4-wallpaper-filter check "$img"; then
        img=${safeWallpaper}
      fi
      case "''${img,,}" in
        *.mp4|*.webm|*.mkv|*.avi|*.mov)
          img=${lib.escapeShellArg "${configDir}/hypr/custom/scripts/mpvpaper_thumbnails"}/"''${img##*/}.jpg"
          ;;
      esac
      [[ -f "$img" && -r "$img" ]] || img=${safeWallpaper}
      mkdir -p -- ${lib.escapeShellArg generated}
      ln -sfnT -- "$img" ${lib.escapeShellArg lockImage}
    '';
  };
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
    ${syncLockImage}/bin/end4-lock-wallpaper || true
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
  openBrowser = pkgs.writeShellScript "end4-open-browser" ''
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
    @@ -262,8 +262,8 @@
             readonly property list<real> standardAccel: [0.3, 0, 1, 1, 1, 1]
             readonly property list<real> standardDecel: [0, 0, 0, 1, 1, 1]
    -        readonly property real expressiveFastSpatialDuration: 350
    -        readonly property real expressiveDefaultSpatialDuration: 500
    -        readonly property real expressiveSlowSpatialDuration: 650
    -        readonly property real expressiveEffectsDuration: 200
    +        readonly property real expressiveFastSpatialDuration: 298
    +        readonly property real expressiveDefaultSpatialDuration: 425
    +        readonly property real expressiveSlowSpatialDuration: 552
    +        readonly property real expressiveEffectsDuration: 170
         }
     
    @@ -298,5 +298,5 @@
     
             property QtObject elementMoveEnter: QtObject {
    -            property int duration: 400
    +            property int duration: 340
                 property int type: Easing.BezierSpline
                 property list<real> bezierCurve: animationCurves.emphasizedDecel
    @@ -313,5 +313,5 @@
     
             property QtObject elementMoveExit: QtObject {
    -            property int duration: 200
    +            property int duration: 170
                 property int type: Easing.BezierSpline
                 property list<real> bezierCurve: animationCurves.emphasizedAccel
    @@ -346,5 +346,5 @@
     
             property QtObject elementResize: QtObject {
    -            property int duration: 300
    +            property int duration: 255
                 property int type: Easing.BezierSpline
                 property list<real> bezierCurve: animationCurves.emphasized
    @@ -361,5 +361,5 @@
     
             property QtObject clickBounce: QtObject {
    -            property int duration: 400
    +            property int duration: 340
                 property int type: Easing.BezierSpline
                 property list<real> bezierCurve: animationCurves.expressiveDefaultSpatial
    @@ -374,5 +374,5 @@
             
             property QtObject scroll: QtObject {
    -            property int duration: 200
    +            property int duration: 170
                 property int type: Easing.BezierSpline
                 property list<real> bezierCurve: root.animationCurves.standardDecel
    @@ -380,5 +380,5 @@
     
             property QtObject menuDecel: QtObject {
    -            property int duration: 350
    +            property int duration: 298
                 property int type: Easing.OutExpo
             }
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
    @@ -1,76 +1,59 @@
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
    +        Rectangle { anchors.fill: parent; color: "#151820" }
    +        Image {
    +            anchors.fill: parent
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
    @@ -33,4 +33,6 @@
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
    --- a/modules/settings/QuickConfig.qml
    +++ b/modules/settings/QuickConfig.qml
    @@ -11,14 +11,12 @@
     ContentPage {
         forceWidth: true
    -
         Process {
             id: randomWallProc
    -        property string status: ""
    -        property string scriptPath: `''${Directories.scriptPath}/colors/random/random_konachan_wall.sh`
    -        command: ["bash", "-c", FileUtils.trimFileProtocol(randomWallProc.scriptPath)]
    -        stdout: SplitParser {
    -            onRead: data => {
    -                randomWallProc.status = data.trim();
    -            }
    +        property string sourceName: ""
    +        command: ["end4-random-wallpaper", sourceName]
    +        function choose(source) {
    +            if (running) return
    +            sourceName = source
    +            running = true
             }
         }
    @@ -56,4 +54,58 @@
         }
     
    +    ContentSection {
    +        id: desktopControls
    +        Layout.fillWidth: true
    +        title: Translation.tr("Desktop controls")
    +        icon: "tune"
    +        property string pendingAction: ""
    +
    +        ConfigSwitch {
    +            buttonIcon: "hide_image"
    +            text: Translation.tr("Hide explicit wallpapers")
    +            checked: Config.options.background.hideExplicitWallpapers
    +            onCheckedChanged: Config.options.background.hideExplicitWallpapers = checked
    +            StyledToolTip { text: Translation.tr("Check pictures on this device before showing a thumbnail or using them as wallpaper.") }
    +        }
    +        RowLayout {
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Reset desktop settings")
    +                materialIcon: "settings_backup_restore"
    +                onClicked: desktopControls.pendingAction = "reset"
    +            }
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Undo last reset")
    +                materialIcon: "undo"
    +                onClicked: desktopControls.pendingAction = "undo"
    +            }
    +        }
    +        StyledText {
    +            Layout.fillWidth: true
    +            wrapMode: Text.WordWrap
    +            visible: desktopControls.pendingAction !== ""
    +            text: desktopControls.pendingAction === "reset"
    +                ? Translation.tr("Restore the desktop defaults, including your wallpaper, shell preferences, and appearance? Your current settings will be saved.")
    +                : Translation.tr("Restore the desktop settings saved just before your last reset?")
    +        }
    +        RowLayout {
    +            visible: desktopControls.pendingAction !== ""
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Confirm")
    +                materialIcon: "check"
    +                onClicked: {
    +                    const unit = "end4-" + desktopControls.pendingAction + "-settings.service"
    +                    Quickshell.execDetached(["systemctl", "--user", "start", "--no-block", unit])
    +                    desktopControls.pendingAction = ""
    +                    Qt.quit()
    +                }
    +            }
    +            RippleButtonWithIcon {
    +                mainText: Translation.tr("Cancel")
    +                materialIcon: "close"
    +                onClicked: desktopControls.pendingAction = ""
    +            }
    +        }
    +    }
    +
         // Wallpaper selection
         ContentSection {
    @@ -73,5 +125,5 @@
                         anchors.fill: parent
                         fillMode: Image.PreserveAspectCrop
    -                    source: Config.options.background.wallpaperPath
    +                    source: Config.options.background.hideExplicitWallpapers ? Wallpapers.approvedCurrentImage : Config.options.background.wallpaperPath
                         cache: false
                         layer.enabled: true
    @@ -87,32 +139,18 @@
     
                 ColumnLayout {
    -                RippleButtonWithIcon {
    -                    enabled: !randomWallProc.running
    -                    visible: Config.options.policies.weeb === 1
    -                    Layout.fillWidth: true
    -                    buttonRadius: Appearance.rounding.small
    -                    materialIcon: "ifl"
    -                    mainText: randomWallProc.running ? Translation.tr("Be patient...") : Translation.tr("Random: Konachan")
    -                    onClicked: {
    -                        randomWallProc.scriptPath = `''${Directories.scriptPath}/colors/random/random_konachan_wall.sh`;
    -                        randomWallProc.running = true;
    -                    }
    -                    StyledToolTip {
    -                        text: Translation.tr("Random SFW Anime wallpaper from Konachan\nImage is saved to ~/Pictures/Wallpapers")
    -                    }
    -                }
    -                RippleButtonWithIcon {
    -                    enabled: !randomWallProc.running
    -                    visible: Config.options.policies.weeb === 1
    -                    Layout.fillWidth: true
    -                    buttonRadius: Appearance.rounding.small
    -                    materialIcon: "ifl"
    -                    mainText: randomWallProc.running ? Translation.tr("Be patient...") : Translation.tr("Random: osu! seasonal")
    -                    onClicked: {
    -                        randomWallProc.scriptPath = `''${Directories.scriptPath}/colors/random/random_osu_wall.sh`;
    -                        randomWallProc.running = true;
    -                    }
    -                    StyledToolTip {
    -                        text: Translation.tr("Random osu! seasonal background\nImage is saved to ~/Pictures/Wallpapers")
    +                Repeater {
    +                    model: [
    +                        { source: "wallhaven", label: Translation.tr("Random from Wallhaven") },
    +                        { source: "konachan", label: Translation.tr("Random from Konachan") }
    +                    ]
    +                    delegate: RippleButtonWithIcon {
    +                        required property var modelData
    +                        Layout.fillWidth: true
    +                        enabled: !randomWallProc.running
    +                        buttonRadius: Appearance.rounding.small
    +                        materialIcon: "shuffle"
    +                        mainText: randomWallProc.running && randomWallProc.sourceName === modelData.source
    +                            ? Translation.tr("Checking wallpaper…") : modelData.label
    +                        onClicked: randomWallProc.choose(modelData.source)
                         }
                     }
    --- a/scripts/colors/applycolor.sh
    +++ b/scripts/colors/applycolor.sh
    @@ -22,29 +22,12 @@
     colorvalues=()
     
    -colornames=$(cat $STATE_DIR/user/generated/material_colors.scss | cut -d: -f1)
    -colorstrings=$(cat $STATE_DIR/user/generated/material_colors.scss | cut -d: -f2 | cut -d ' ' -f2 | cut -d ";" -f1)
    +colornames=$(cat "$STATE_DIR/user/generated/material_colors.scss" | cut -d: -f1)
    +colorstrings=$(cat "$STATE_DIR/user/generated/material_colors.scss" | cut -d: -f2 | cut -d ' ' -f2 | cut -d ";" -f1)
     IFS=$'\n'
     colorlist=($colornames)     # Array of color names
     colorvalues=($colorstrings) # Array of color values
     
    -apply_kitty() {  
    -  # Check if terminal escape sequence template exists
    -  if [ ! -f "$SCRIPT_DIR/terminal/kitty-theme.conf" ]; then
    -    echo "Template file not found for Kitty theme. Skipping that."
    -    return
    -  fi
    -  # Copy template
    -  mkdir -p "$STATE_DIR"/user/generated/terminal
    -  cp "$SCRIPT_DIR/terminal/kitty-theme.conf" "$STATE_DIR"/user/generated/terminal/kitty-theme.conf
    -  # Apply colors
    -  for i in "''${!colorlist[@]}"; do
    -    sed -i "s/''${colorlist[$i]} #/''${colorvalues[$i]#\#}/g" "$STATE_DIR"/user/generated/terminal/kitty-theme.conf
    -  done
    -
    -  # Reload
    -  if ! pgrep -f kitty >/dev/null; then
    -    return
    -  fi
    -  kill -SIGUSR1 $(pidof kitty)
    +apply_kitty() {
    +  end4-publish-kitty "$STATE_DIR/user/generated/material_colors.scss"
     }
     
    @@ -75,6 +58,6 @@
     
     apply_term() {
    -  apply_anyterm &
    -  apply_kitty &
    +  if [[ "''${END4_KITTY_ONLY:-0}" != 1 ]]; then apply_anyterm & fi
    +  apply_kitty
     }
     
    @@ -83,10 +66,10 @@
     if [ -f "$CONFIG_FILE" ]; then
       enable_terminal=$(jq -r '.appearance.wallpaperTheming.enableTerminal' "$CONFIG_FILE")
    -  if [ "$enable_terminal" = "true" ]; then
    -    apply_term &
    +  if [ "$enable_terminal" != "false" ]; then
    +    apply_term
       fi
     else
       echo "Config file not found at $CONFIG_FILE. Applying terminal theming by default."
    -  apply_term &
    +  apply_term
     fi
     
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
    --- a/scripts/colors/random/random_osu_wall.sh
    +++ /dev/null
    @@ -1,44 +0,0 @@
    -#!/usr/bin/env bash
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
    -
    -response=$(curl "https://osu.ppy.sh/api/v2/seasonal-backgrounds")
    -images=$(echo "$response" | jq '.backgrounds | length' -r);
    -randomIndex=$((RANDOM % images));
    -link=$(echo "$response" | jq ".backgrounds[$randomIndex].url" -r)
    -ext=$(echo "$link" | awk -F. '{print $NF}')
    -downloadPath="$PICTURES_DIR/Wallpapers/random_wallpaper.$ext"
    -illogicalImpulseConfigPath="$HOME/.config/illogical-impulse/config.json"
    -currentWallpaperPath=$(jq -r '.background.wallpaperPath' $illogicalImpulseConfigPath)
    -if [ "$downloadPath" == "$currentWallpaperPath" ]; then
    -    downloadPath="$PICTURES_DIR/Wallpapers/random_wallpaper-1.$ext"
    -fi
    -curl "$link" -o "$downloadPath"
    -"$SCRIPT_DIR/../switchwall.sh" --image "$downloadPath"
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

  assets = pkgs.runCommand "end4-desktop-files" { } ''
    mkdir -p "$out"
    cp -R ${upstream}/quickshell/ii "$out/ii"
    cp -R ${upstream}/hypr/hyprland/scripts "$out/hypr-scripts"
    cp -R ${upstream}/hypr/hyprlock "$out/hyprlock"
    chmod -R u+w "$out"
    ${pkgs.gnupatch}/bin/patch -d "$out/ii" -p1 --fuzz=0 < ${shellPatch}
    ${pkgs.python3}/bin/python3 ${settingsSearchIndex} "$out/ii/modules/settings"

    # Some Python helpers have a distro-specific virtualenv shebang.
    find "$out" -type f -name '*.py' -exec sed -i '1s|^#!.*|#!${python}/bin/python3|' {} +
    find "$out" -type f -name '*.sh' -exec sed -i \
      -e '1s|^#!/usr/bin/env bash$|#!${pkgs.bash}/bin/bash|' \
      -e 's|^#!/bin/bash$|#!${pkgs.bash}/bin/bash|' {} +
    ln -sf ${recognizeMusic}/bin/end4-recognize-music "$out/ii/scripts/musicRecognition/recognize-music.sh"
    # Apply the private palette and reload the compositor when its colors are ready.
    substituteInPlace "$out/ii/scripts/colors/switchwall.sh" \
      --replace-fail 'matugen "''${matugen_args[@]}"' \
                     '${pkgs.matugen}/bin/matugen -c ${matugenConfig} "''${matugen_args[@]}" || return 1' \
      --replace-fail '# If mode_flag is dark or light, try to find a variant with that mode suffix' \
                     'mode_flag="$(${themeMode}/bin/end4-theme-mode "$noswitch_flag" "$mode_flag")" || return 1' \
      --replace-fail '    pre_process "$mode_flag"' \
                     '    ${syncLockImage}/bin/end4-lock-wallpaper; pre_process "$mode_flag"' \
      --replace-fail 'post_process "$max_width_desired" "$max_height_desired" "$imgpath"' \
                     '${applyQtPalette} "$mode_flag" && hyprctl reload config-only >/dev/null'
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
    test -s "$out/ii/modules/common/widgets/shapes/ShapeCanvas.qml"
  '';

  wallpaperTools = with pkgs; [
    bash coreutils gnugrep gnused gawk findutils util-linux bc jq which psmisc procps
    libnotify glib xdg-user-dirs imagemagick ffmpeg mpvpaper hyprpicker kdePackages.kdialog
    wallpaperFilter generateColors
  ];
  # Programs launched by the shell's buttons and scripts.
  shellTools = wallpaperTools ++ (with pkgs; [
    curl inetutils libsecret xdg-utils networkmanager bluez blueman btop lxqt.pavucontrol-qt
    playerctl brightnessctl ddcutil cava libqalculate cliphist wl-clipboard
    hyprsunset hyprshot grim slurp randomWallpaper swappy satty wf-recorder tesseract
    translate-shell pulseaudio songrec easyeffects screenshot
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
    background = { wallpaperPath = defaultWallpaper; hideExplicitWallpapers = true; };
    sidebar.quickToggles.android.toggles = [
      { type = "network"; size = 2; } { type = "bluetooth"; size = 2; }
      { type = "idleInhibitor"; size = 1; } { type = "mic"; size = 1; }
      { type = "audio"; size = 2; } { type = "nightLight"; size = 2; }
      { type = "darkMode"; size = 1; } { type = "musicRecognition"; size = 1; }
      { type = "screenSnip"; size = 1; }
    ];
    musicRecognition.timeout = 28;
    apps = {
      terminal = "kitty"; taskManager = "kitty btop"; bluetooth = "blueman-manager";
      network = "kitty nmtui"; networkEthernet = "kitty nmtui"; volumeMixer = "pavucontrol-qt";
      changePassword = "kitty --hold passwd"; update = "kitty --hold nixos-rebuild dry-build";
    };
    lock = { useHyprlock = false; security.unlockKeyring = false; };
    updates.enableCheck = false;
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
        (generated / ".end4-material-profile-v1").unlink(missing_ok=True)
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
      marker="$state/.end4-material-profile-v1"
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
              .lock.useHyprlock = false | .lock.security.unlockKeyring = false |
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
      ${syncWindowAppearance} --refresh
      ${syncLockImage}/bin/end4-lock-wallpaper
      ${applyQtPalette} "$mode"
      if [[ -e "$marker" ]] && { [[ -s "$state/terminal/kitty-theme.conf" ]] ||
          jq -e '.appearance.wallpaperTheming.enableTerminal == false' "$cfg" >/dev/null; }; then exit 0; fi
      gsettings set org.gnome.desktop.interface color-scheme "prefer-$mode" || true
      accent=$(jq -r '.appearance.palette.accentColor // empty' "$cfg")
      scheme=$(jq -r '.appearance.palette.type // "auto"' "$cfg")
      case "$scheme" in
        scheme-content|scheme-expressive|scheme-fidelity|scheme-fruit-salad|scheme-monochrome|scheme-neutral|scheme-rainbow|scheme-tonal-spot) ;;
        *) scheme="scheme-tonal-spot" ;;
      esac
      img=$(readlink -f -- ${lib.escapeShellArg lockImage})
      source_args=(image "$img")
      term_args=(--path "$img")
      if [[ "$accent" =~ ^#?[[:xdigit:]]{6}$ ]]; then
        accent="#''${accent#\#}"
        source_args=(color hex "$accent")
        term_args=(--color "$accent")
      fi
      if jq -e '.appearance.wallpaperTheming.enableAppsAndShell != false' "$cfg" >/dev/null; then
        matugen -c ${matugenConfig} --source-color-index 0 "''${source_args[@]}" --mode "$mode" --type "$scheme"
        hyprctl reload config-only >/dev/null || true
      fi
      if jq -e '.appearance.wallpaperTheming.enableTerminal != false' "$cfg" >/dev/null; then
        term_mode="$mode"
        if jq -e '.appearance.wallpaperTheming.terminalGenerationProps.forceDarkMode == true' "$cfg" >/dev/null; then term_mode=dark; fi
        END4_KITTY_ONLY=1 ${generateColors}/bin/end4-generate-colors "''${term_args[@]}" --mode "$term_mode" --scheme "$scheme"
      fi
      ${applyQtPalette} "$mode"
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

  # Home Manager renders these as hl.bind(...) calls in hyprland.lua.
  lua = lib.generators.mkLuaInline;
  quote = lib.generators.toLua { };
  run = command: lua "hl.dsp.exec_cmd(${quote command})";
  panel = name: lua "hl.dsp.global(${quote "quickshell:${name}"})";
  bindWith = keys: action: options: { _args = [ keys action options ]; };
  bind = keys: action: description: bindWith keys action { inherit description; };
  repeatKey = key: command: bindWith key (run command) { locked = true; repeating = true; };
  search = run "${qs}/bin/qs -c ii ipc call search toggle || fuzzel --background-color=171b25db --text-color=f1f0f6ff --border-color=adc6ffe8";
in
{
  home.packages = [ qs screenshot recognizeMusic wallpaperFilter randomWallpaper generateColors pkgs.easyeffects ];
  home.pointerCursor = {
    enable = lib.mkDefault true;
    package = lib.mkDefault pkgs.bibata-cursors;
    name = lib.mkDefault "Bibata-Modern-Classic";
    size = lib.mkDefault 24;
  };

  xdg.dataFile."icons/hicolor/scalable/apps/illogical-impulse.svg".source =
    "${dots}/dots/.local/share/icons/illogical-impulse.svg";

  # A direct hyprlock invocation checks personal configuration before this default.
  xdg.systemDirs.config = lib.mkAfter [ "${configDir}/${lockDefaults}" ];
  xdg.configFile = {
    "quickshell/ii".source = "${assets}/ii";
    "hypr/hyprland/scripts".source = "${assets}/hypr-scripts";
    "hypr/hyprlock/status.sh".source = "${assets}/hyprlock/status.sh";
    ${lockConfig}.text = ''
      source = ${configDir}/hypr/hyprlock/colors.conf
      background {
          monitor =
          path = ${lockImage}
          color = rgba(151820ff)
          blur_passes = 3
          blur_size = 7
          brightness = 0.58
      }
      label {
          monitor =
          text = $TIME
          font_family = Rubik
          font_size = 68
          color = $text_color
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
          text = $USER  ·  $LAYOUT
          font_family = Rubik
          font_size = 14
          color = $text_color
          position = 0, -82
          halign = center
          valign = center
      }
      label {
          monitor =
          text = cmd[update:125] exec ${nativeSpectrumLabel}
          font_family = JetBrainsMono Nerd Font
          font_size = 15
          color = rgba(ffffffbf)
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
          timeout = 600
          on-timeout = loginctl lock-session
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
    seed ${firstSettings} ${lib.escapeShellArg "${configDir}/illogical-impulse/config.json"}
    seed ${upstream}/hypr/hyprland/colors.lua ${lib.escapeShellArg "${configDir}/hypr/hyprland/colors.lua"}
    seed ${upstream}/hypr/hyprland/shellOverrides/main.lua ${lib.escapeShellArg "${configDir}/hypr/hyprland/shellOverrides/main.lua"}
    seed ${assets}/hyprlock/colors.conf ${lib.escapeShellArg "${configDir}/hypr/hyprlock/colors.conf"}
    run ${pkgs.coreutils}/bin/mkdir -p ${lib.escapeShellArg "${configDir}/hypr/custom/scripts"} ${lib.escapeShellArg "${generated}/wallpaper"}

    run ${syncWindowAppearance} --refresh
    run ${applyQtPalette} dark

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
  systemd.user.services = {
    end4-window-appearance = {
      Unit = { Description = "Apply end-4 window transparency"; StartLimitIntervalSec = 0; };
      Service = { Type = "oneshot"; ExecStartPre = "${pkgs.coreutils}/bin/sleep 0.3"; ExecStart = "${syncWindowAppearance}"; };
    };
    end4-shell = lib.recursiveUpdate (sessionService "end-4 desktop shell" "${qs}/bin/qs -c ii") {
      Service.ExecStartPre = [
        "${preferences} apply"
        "${wallpaperFilter}/bin/end4-wallpaper-filter sanitize"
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
    settings = {
      monitor = { output = ""; mode = "preferred"; position = "auto"; scale = 1.1; };
      config = {
        # Permit exact fractional scaling on modes such as 1366x768 and 1280x1024.
        debug.disable_scale_checks = true;
        general = {
          layout = "dwindle"; gaps_in = 4; gaps_out = 5;
          border_size = 0; resize_on_border = false;
        };
        decoration = {
          rounding = 18; rounding_power = 2.5;
          blur = {
            enabled = true; size = 7; passes = 3; xray = false; new_optimizations = true;
            ignore_opacity = false; noise = 0.015; contrast = 1.0; vibrancy = 0.15;
          };
          shadow = { enabled = true; range = 20; render_power = 4; color = "rgba(00000020)"; };
        };
        animations.enabled = true;
        dwindle.preserve_split = true;
        misc.disable_hyprland_logo = true;
        input = {
          kb_layout = "us,ara";
          kb_options = "grp:win_space_toggle";
          follow_mouse = 1;
          touchpad = { natural_scroll = true; disable_while_typing = true; };
        };
      };
      gesture = { fingers = 3; direction = "horizontal"; action = "workspace"; };
      curve._args = [ "materialDecel" { type = "bezier"; points = [ [ 0.05 0.7 ] [ 0.1 1 ] ]; } ];
      animation = [
        { leaf = "windowsIn"; enabled = true; speed = 2.55; bezier = "materialDecel"; style = "popin 85%"; }
        { leaf = "windowsOut"; enabled = true; speed = 1.7; bezier = "materialDecel"; style = "popin 92%"; }
        { leaf = "workspaces"; enabled = true; speed = 3.4; bezier = "materialDecel"; style = "slide"; }
      ];
      layer_rule = [
        { match.namespace = "quickshell:(bar|verticalBar|sidebarLeft|sidebarRight|overview|dock|wallpaperSelector|notificationPopup|onScreenDisplay|session|cheatsheet|osk|polkit|search|actionCenter|overlay|mediaControls)"; blur = true; blur_popups = true; ignore_alpha = 0.15; }
        { match.namespace = "(waybar|launcher|fuzzel)"; blur = true; blur_popups = true; ignore_alpha = 0.15; }
        { match.namespace = "quickshell:sidebarLeft"; animation = "slide left"; }
        { match.namespace = "quickshell:sidebarRight"; animation = "slide right"; }
        { match.namespace = "quickshell:wallpaperSelector"; animation = "slide top"; }
        { match.namespace = "quickshell:regionSelector"; no_anim = true; }
      ];
      bind = [
        (bind "SUPER + Return" (run "uwsm app -- kitty --start-as=normal") "Apps: Terminal")
        (bind "SUPER + W" (run "uwsm app -- ${openBrowser}") "Apps: Default browser")
        (bind "SUPER + S" (lua ''hl.dsp.workspace.toggle_special("magic")'') "Workspace: Show or hide scratchpad")
        (bind "SUPER + CTRL + S" (lua ''hl.dsp.window.move({workspace="special:magic",follow=false})'') "Workspace: Send window to scratchpad")
        (bind "SUPER + E" (run "uwsm app -- dolphin") "Apps: File manager")
        (bindWith "SUPER + SUPER_L" search { release = true; description = "Shell: Search apps"; })
        (bindWith "SUPER + SUPER_R" search { release = true; })
        (bind "SUPER + R" search "Shell: Search apps")
        (bind "SUPER + Tab" (lua ''hl.dsp.focus({workspace="e+1"})'') "Workspace: Next open workspace")
        (bind "SUPER + SHIFT + Tab" (lua ''hl.dsp.focus({workspace="e-1"})'') "Workspace: Previous open workspace")
        (bind "SUPER + grave" (panel "overviewWorkspacesToggle") "Shell: Workspace overview")
        (bind "SUPER + A" (panel "sidebarLeftToggle") "Shell: Left sidebar")
        (bind "SUPER + N" (panel "sidebarRightToggle") "Shell: Notifications and quick settings")
        (bind "SUPER + I" (run "${qs}/bin/qs -p ${assets}/ii/settings.qml") "Shell: Desktop settings")
        (bind "SUPER + V" (panel "overviewClipboardToggle") "Shell: Clipboard history")
        (bind "SUPER + Slash" (panel "cheatsheetToggle") "Shell: Shortcut list")
        (bind "CTRL + SUPER + T" (panel "wallpaperSelectorToggle") "Shell: Choose wallpaper")
        (bind "CTRL + SUPER + ALT + T" (panel "wallpaperSelectorRandom") "Shell: Random wallpaper from folder")
        (bind "SUPER + SHIFT + S" (panel "regionScreenshot") "Capture: end-4 region selector")
        (bind "SUPER + ALT + S" (run "${screenshot}/bin/end4-screenshot region") "Capture: Quick region to file and clipboard")
        (bind "Print" (run "${screenshot}/bin/end4-screenshot full") "Capture: Save and copy all screens")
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
      -- Windows are never forced translucent, and blur (decoration.blur above) is on
      -- for all of them. Blur only shows where an app draws a see-through background
      -- of its own (Kitty, Zen, the Settings window), so opaque apps such as Dolphin
      -- look exactly as they normally do.
      hl.config({
          general = { border_size = 0 },
          decoration = { active_opacity = 1.0, inactive_opacity = 1.0, fullscreen_opacity = 1.0 },
      })

      -- A connected Wayland output normally accepts 1.1 directly. If a backend
      -- reports another scale, ask it for 1.2 once for that output.
      local function checkScale(monitor)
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
