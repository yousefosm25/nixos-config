# Yousef’s NixOS configuration

[![NixOS CI](https://github.com/yousefosm25/nixos-config/actions/workflows/nixos.yml/badge.svg?branch=master)](https://github.com/yousefosm25/nixos-config/actions/workflows/nixos.yml)

My daily desktop runs Hyprland with a customized [end-4](https://github.com/end-4/dots-hyprland) shell built on Quickshell. I use Kitty with Zsh, switch between English and Arabic, and keep KDE Plasma 6 available as a second session in SDDM.

The flake defines one **x86_64-linux** host, `nixos`. It tracks `nixos-unstable` through [flake.lock](flake.lock) and builds the `yousef` Home Manager profile as part of the system.

## Try the configuration without switching

With Git and a flake-enabled Nix installation, clone into your home directory. You can run all three commands as your regular user without changing ownership or permissions in `/etc/nixos`.

```bash
git clone https://github.com/yousefosm25/nixos-config.git "$HOME/nixos-config"
cd "$HOME/nixos-config"
nix flake check --no-build --no-update-lock-file --show-trace
```

To build the full system without activating it, run this from the clone. The first build can take substantial disk space and time.

```bash
nix build --no-link --no-update-lock-file --show-trace '.#nixosConfigurations.nixos.config.system.build.toplevel'
```

## Adapt it to your machine

> [!WARNING]
> This configuration includes my disk identifiers, GPU settings and user account. Review these before activating it on another machine.

1. Replace [hardware-configuration.nix](hardware-configuration.nix) with the hardware configuration generated for your machine. Verify the root filesystem, EFI partition and swap.
2. Review systemd-boot, the NVIDIA driver and the AMD/NVIDIA PCI bus IDs in [configuration.nix](configuration.nix). The default profile uses PRIME offload. The `gaming-time` specialisation uses PRIME sync.
3. Run `git grep -n yousef -- '*.nix'` to find the account, home directory, desktop user and group assignments. Update them together. If you rename the flake output, replace `#nixos` in the rebuild command too.
4. Stage any new Nix modules with `git add` so the Git-backed flake can see them. Repeat the checks above.

Once you have reviewed the changes and built the system, activate it from the repository root on NixOS.

```bash
sudo nixos-rebuild switch --flake .#nixos
```

Select **Hyprland (UWSM)** in SDDM for the customized desktop. Home Manager runs as part of the rebuild.

## Hyprland shortcuts

**Super** is the Windows key. These bindings apply to the Hyprland session.

| Keys | Action |
| --- | --- |
| `Super + Space` | Switch between English and Arabic |
| `Super + R` | Search applications |
| `Super + S` | Toggle the Kitty scratchpad |
| `Super + Tab` / `Super + Shift + Tab` | Move to the next or previous open workspace |
| `Super + V` | Open clipboard history |
| `Super + Shift + S` | Capture a screen region |
| `Ctrl + Super + T` | Open the wallpaper selector |
| `Ctrl + Super + R` | Restart Quickshell |
| `Super + Shift + R` | Reload the Hyprland configuration |

If the bar or sidebars fail to load, inspect the shell logs for the current boot with `journalctl --user -u end4-shell.service -b -n 80`.

## Where to make changes

| File | What it controls |
| --- | --- |
| [flake.nix](flake.nix) | Inputs, host definition and Home Manager integration |
| [configuration.nix](configuration.nix) | Boot, graphics, users, audio, Plasma and gaming |
| [hyprland.nix](hyprland.nix) | Hyprland, UWSM, desktop portals and system services |
| [hyprdot.nix](hyprdot.nix) | Quickshell, keybindings, wallpaper colors and user services |
| [home.nix](home.nix) and [packages.nix](packages.nix) | Home Manager modules and user applications |
| [kitty.nix](kitty.nix), [zsh.nix](terminal/zsh.nix) and [nvim.nix](terminal/nvim.nix) | Terminal, shell and editor settings |
| [virtualisation.nix](virtualisation.nix) and [waydroid.nix](waydroid.nix) | libvirt, virt-manager and the Android container |

When updating end-4, keep the `dots` revision in `hyprdot.nix` and `kitty.nix` in sync. Check the matching Quickshell revision in `hyprdot.nix` as well. These pins live outside `flake.lock`.

## GitHub Actions

[NixOS CI](.github/workflows/nixos.yml) parses every tracked `.nix` file and evaluates the locked flake on pushes and pull requests targeting `master`. A green automatic run confirms those checks passed. It does not verify a full build or boot the desktop.

For a full build, open [NixOS CI](https://github.com/yousefosm25/nixos-config/actions/workflows/nixos.yml), select **Run workflow**, and enable **Build the full NixOS system after validation**. The build runs on GitHub’s runner and leaves the laptop unchanged.
