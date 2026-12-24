# Import into Rocket's host once its hardware and installation layout are ready.
{ pkgs, ... }:
{
  # The LG can miss the initial DisplayPort hotplug event during boot.
  systemd.services.rocket-displayport = {
    description = "Retry detection of Rocket's LG DisplayPort monitor";
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    script = ''
      while (( SECONDS < 60 )); do
        for connector in /sys/class/drm/card*-DP-1; do
          [[ -e "$connector/status" ]] || continue
          case $(< "$connector/status") in
            connected) exit 0 ;;
            disconnected) echo detect > "$connector/status" ;;
            *) continue ;;
          esac
          if [[ $(< "$connector/status") == connected ]]; then
            # Notify the compositor when the manual probe finds the monitor.
            echo change > "''${connector%-DP-1}/uevent"
            exit 0
          fi
        done
        sleep 1
      done
    '';
  };

  services.input-remapper = {
    enable = true;
    # Keep remapping opt-in, matching the current disabled service and empty autoload list.
    serviceWantedBy = [ ];
  };

  # Slack is also used on the personal desktop, without company access setup.
  home-manager.users.joseph.home.packages = [ pkgs.slack ];

  # Reuse the installed game on the games SSD inside Steam's Linux runtime.
  home-manager.users.joseph.xdg.desktopEntries.warthunder-launcher = {
    name = "War Thunder";
    exec = "${pkgs.steam-run}/bin/steam-run /media/games/WarThunder/launcher";
    terminal = false;
    categories = [ "Game" ];
    settings = {
      Path = "/media/games/WarThunder";
      StartupWMClass = "War Thunder (Vulkan, 64bit)";
    };
  };

  home-manager.users.joseph.dotfiles.niri = {
    workspaceOutputs.browser = "DP-1";
    workspaceOutputs.music = "Lenovo Group Limited LEN P27h-10 0x344D3533";
    extraConfig = ''
      // GLKVM remains available for diagnostics while the LG uses DisplayPort.
      workspace "diagnostics" {
        open-on-output "HDMI-A-1"
      }
      window-rule {
        match app-id="zen" title="^(Developer Tools|Browser Console)"
        open-on-workspace "diagnostics"
      }
      window-rule {
        match app-id="sc2_x64.exe"
        open-on-output "DP-1"
      }
    '';
  };
}
