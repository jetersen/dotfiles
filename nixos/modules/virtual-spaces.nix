{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dotfiles.virtualSpaces;
  tailscaleBinDir = "${config.services.tailscale.package}/bin";
in
{
  options.dotfiles.virtualSpaces = {
    enable = lib.mkEnableOption "per-agent isolated Xvnc virtual displays and desktop MCP server";
    memoryMax = lib.mkOption {
      type = lib.types.str;
      default = "6G";
      description = "Hard memory ceiling per agent virtual space slice.";
    };
    memorySwapMax = lib.mkOption {
      type = lib.types.str;
      default = "1G";
      description = "Swap ceiling per agent virtual space slice.";
    };
    shareOverTailscale = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Expose active virtual-space VNC ports on the tailnet via tailscale serve.";
    };
  };

  config = lib.mkIf cfg.enable {
    # Allow Xvnc to use GPU render nodes (/dev/dri/renderD*) for WebGL/Unity/Chromium.
    users.users.joseph.extraGroups = [
      "render"
      "video"
    ];

    # Keep systemd-tmpfiles from pruning the live control socket while clearing
    # stale state cleanly on reboot.
    systemd.tmpfiles.rules = [
      "x /tmp/virtual-spaces"
      "R! /tmp/virtual-space[s]"
    ];

    systemd.user.slices."virtual-space-" = {
      sliceConfig = {
        MemoryMax = cfg.memoryMax;
        MemorySwapMax = cfg.memorySwapMax;
      };
    };

    environment.systemPackages = [
      inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.virtual-spaces
    ];

    home-manager.users.joseph =
      {
        dotfilesPackages,
        ...
      }:
      {
        # Keep DISPLAY unset in the daemon and default user environment so stray
        # commands never grab a virtual screen unexpectedly.
        systemd.user.services.virtual-spaced = {
          Unit = {
            Description = "Per-agent isolated Xvnc virtual display daemon";
            After = [ "default.target" ];
          };
          Service = {
            ExecStart = "${dotfilesPackages.virtual-spaces}/bin/virtual-space daemon";
            Restart = "always";
            RestartSec = 5;
            UnsetEnvironment = [ "DISPLAY" ];
            Environment = [
              "VIRTUAL_SPACES_SHARE_TAILSCALE=${if cfg.shareOverTailscale then "1" else "0"}"
            ]
            ++ lib.optional cfg.shareOverTailscale "PATH=${tailscaleBinDir}:${pkgs.coreutils}/bin";
          };
          Install.WantedBy = [ "default.target" ];
        };
      };
  };
}
