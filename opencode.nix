{
  programs.opencode.enable = true;
  context = ''
    I use NixOS with Home Manager.
    When I ask to install a tool permanently, show me the declarative Nix option.
    When I only want to try a tool, suggest a nix run or nix shell command.
    When suggesting a config change, show which file to edit.
  '';
}
