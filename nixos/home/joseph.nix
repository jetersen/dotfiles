{
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  desktopEnabled = osConfig.dotfiles.desktop.enable;
in
{
  imports = [
    ./ai-tools.nix
    ./codex.nix
    ./development.nix
    ./direnv.nix
    ./git.nix
    ./nix-index.nix
    ./shell.nix
    ./ssh.nix
    ./t3code.nix
    ./prompt.nix
  ]
  ++ lib.optionals desktopEnabled [
    ./desktop.nix
    ./dms.nix
    ./remote-clipboard.nix
    ./niri.nix
    ./media.nix
    ./applications.nix
  ];
  home.username = "joseph";
  home.homeDirectory = "/home/joseph";
  home.stateVersion = "26.05";

  home.sessionVariables = {
    EDITOR = if desktopEnabled then "zeditor --wait" else "nvim";
  }
  // lib.optionalAttrs desktopEnabled {
    BROWSER = "zen-browser";
  };

  home.packages = with pkgs; [
    eza
    ripgrep
  ];

}
