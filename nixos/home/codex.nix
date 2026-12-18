{
  dotfilesPackages,
  lib,
  pkgs,
  ...
}:
let
  package = dotfilesPackages.codex;
  codex = lib.getExe package;
  idleUpdate = import ./idle-update.nix { inherit pkgs dotfilesPackages; };
  # Start the shared daemon on first use rather than at login, when the network
  # may not be up yet. The CLI's own auto-start would launch a self-updating
  # copy outside Nix, so the launcher starts the systemd unit instead.
  launcher = pkgs.writeShellApplication {
    name = "codex";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.systemd
    ];
    text = ''
      socket="$HOME/.codex/app-server-control/app-server-control.sock"
      if [[ "''${1-}" != app-server ]] && systemctl --user start codex.service 2>/dev/null; then
        for _ in {1..50}; do
          [[ -S "$socket" ]] && break
          sleep 0.1
        done
      fi
      exec ${codex} "$@"
    '';
  };
  cli = pkgs.symlinkJoin {
    pname = "codex";
    inherit (package) version meta;
    # The launcher comes first so its bin/codex wins over the package's.
    paths = [
      launcher
      package
    ];
    passthru.unwrapped = package;
  };
  disableDaemonAutoStart = pkgs.writeShellScript "codex-disable-daemon-auto-start" ''
    ${codex} features disable daemon_auto_start >/dev/null
  '';
in
{
  home.packages = [
    cli
    pkgs.bubblewrap
  ];

  home.activation.configureCodexDaemon = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    run ${disableDaemonAutoStart}
  '';

  # Use the CLI's standard local socket. T3 launches its own stdio server.
  systemd.user = idleUpdate {
    name = "codex";
    interval = "1min";
    startAtLogin = false;

    Unit = {
      Description = "Codex local app server";
    };
    Service = {
      ExecStart = "${codex} app-server --listen unix://";
      WorkingDirectory = "%h";
      Restart = "always";
      RestartSec = 15;
      KillMode = "mixed";
      UMask = "0077";
    };
  };
}
