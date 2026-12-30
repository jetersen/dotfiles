{
  dotfilesPackages,
  lib,
  pkgs,
  ...
}:
let
  codex = lib.getExe dotfilesPackages.codex;
  # Keep standalone CLI runs in-process so Codex does not spawn a self-updating
  # daemon outside Nix. T3 Code launches its own stdio server directly.
  disableDaemonAutoStart = pkgs.writeShellScript "codex-disable-daemon-auto-start" ''
    ${codex} features disable daemon_auto_start >/dev/null
  '';
in
{
  home.packages = [
    dotfilesPackages.codex
    pkgs.bubblewrap
  ];

  home.activation.configureCodexDaemon = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    run ${disableDaemonAutoStart}
  '';
}
