{ pkgs }:
pkgs.writeShellApplication {
  name = "emoji-expansion-control";
  runtimeInputs = [
    pkgs.coreutils
    pkgs.util-linux
    pkgs.systemd
    pkgs.espanso-wayland
    pkgs.jq
  ];
  text = builtins.readFile ./emoji-expansion-control.sh;
}
