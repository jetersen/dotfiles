{
  lib,
  pkgs,
  pkgsUnstable,
  ...
}:
let
  jsonMerge = import ../lib/json-merge.nix { inherit lib pkgs; };
  configurePear = jsonMerge.mkApp {
    name = "configure-pear";
    target = "\${XDG_CONFIG_HOME:-$HOME/.config}/YouTube Music/config.json";
    overlay = {
      options = {
        tray = true;
        appVisible = false;
        autoUpdates = false;
        # Open the home page so YouTube Music can restore the latest device queue.
        resumeOnStart = false;
      };
      plugins = {
        video-toggle = {
          enabled = true;
          hideVideo = true;
          forceHide = true;
        };
        discord.enabled = true;
        shortcuts.enabled = true;
        api-server.enabled = false;
      };
    };
  };
  # Keep application volume independent of system volume. Leave identity, secrets,
  # software volume, mute, and all other app-owned settings unchanged.
  configureMusicAssistant = jsonMerge.mkApp {
    name = "configure-music-assistant";
    target = "\${XDG_CONFIG_HOME:-$HOME/.config}/music-assistant-companion/settings.json";
    private = true;
    slurp = true;
    filter = ''
      (if length == 0 then
        # Required fields without serde defaults in desktop-app 0.7.1.
        {discord_rpc_enabled: true, start_minimized: false, autostart: false}
      elif length == 1 and (.[0] | type) == "object" then .[0]
      else error("expected one settings object") end)
      | .volume_control_mode = "software"
    '';
  };
in
{
  programs.mpv.enable = true;

  home.activation.configurePear = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    run ${lib.getExe configurePear}
  '';

  home.packages = [
    pkgsUnstable.music-assistant-desktop
    pkgs.pear-desktop
    (pkgs.writeShellApplication {
      name = "focus-music-assistant";
      runtimeInputs = [
        pkgs.niri
        pkgs.jq
        pkgs.systemd
        pkgsUnstable.music-assistant-desktop
      ];
      text = ''
        exec ${pkgs.bash}/bin/bash ${../assets/scripts/focus-music-assistant.sh} "$@"
      '';
    })
  ];

  home.activation.configureMusicAssistant = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    run ${lib.getExe configureMusicAssistant}
  '';
}
