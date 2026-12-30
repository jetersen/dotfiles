{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
{
  options.dotfiles.dms = {
    patchScreenIdle = lib.mkEnableOption "ignore screen idle inhibitors in Dux Shell";
    showBatteryWidget = lib.mkEnableOption "show the battery widget in the Dux Shell bar";
    sysmonGpuPciId = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "0000:03:00.0";
      description = "PCI bus address of the GPU to show in the Dux Shell system monitor bar widget.";
    };
    sysmonGpuVals = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "usage" ];
      example = [
        "usage"
        "temp"
        "vram"
      ];
      description = "GPU metric values to display in the Dux Shell system monitor bar widget.";
    };
    extraSettings = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      description = "Host-specific top-level Dux Shell settings merged into settings.json.";
    };
  };

  config = {
    programs.niri = {
      enable = true;
      useNautilus = false;
    };
    programs.dux-shell = {
      enable = true;
      # Override the upstream module's mkDefault while keeping one package definition.
      package = lib.mkOverride 900 (
        pkgs.callPackage ../packages/dms.nix {
          dms = inputs.dms.packages.${pkgs.stdenv.hostPlatform.system}.default;
          inherit (config.dotfiles.dms) patchScreenIdle;
        }
      );
      excludePackages = [ pkgs.cava ];
    };
    programs.dux-files = {
      enable = true;
      systemd.enable = true;
      package = inputs.dux-files.packages.${pkgs.stdenv.hostPlatform.system}.default;
      portal.enable = true;
    };
    services.gvfs.enable = true;
    # graphical-desktop enables speech-dispatcher (and 650 MiB of mbrola voices) by default.
    # Speech-to-text (Whisper dictation / T3 Code) does not use speech-dispatcher.
    services.speechd.enable = lib.mkForce false;
    xdg.portal = {
      config.niri."org.freedesktop.impl.portal.FileChooser" = lib.mkForce [ "dfiles" ];
      config.niri."org.freedesktop.impl.portal.ScreenCast" = "gnome";
    };

    programs.dms-greeter = {
      enable = true;
      compositor.name = "niri";
      configHome = "/home/joseph";
    };
    services.displayManager.defaultSession = "niri";
    environment.etc."greetd/niri_overrides.kdl".text = ''
      input {
        keyboard {
          xkb {
            layout "dk,us"
            options "grp:alt_space_toggle"
          }
        }
      }
    '';

    security.polkit.enable = true;
    security.pam.services = {
      # greetd substacks `login` (nixpkgs sets useDefaultRules = false on greetd), so
      # greetd's own PAM options are ignored. A sufficient pam_fprintd ahead of
      # pam_unix would end auth before pam_gnome_keyring sees the password, leaving
      # the login keyring locked; require the password here.
      login = {
        fprintAuth = false;
        enableGnomeKeyring = true;
      };
      # DMS runs fingerprint authentication separately, alongside this password stack.
      dankshell.fprintAuth = false;
      sudo.fprintAuth = config.services.fprintd.enable;
      polkit-1.fprintAuth = config.services.fprintd.enable;
    };
    services.gnome.gnome-keyring.enable = true;
    qt.enable = true;
    environment.variables = {
      QT_QPA_PLATFORMTHEME = "xdgdesktopportal";
      QT_QPA_PLATFORMTHEME_QT6 = "xdgdesktopportal";
      GTK_USE_PORTAL = "1";
    };
    services.udisks2.enable = true;
    services.upower.enable = true;
    services.power-profiles-daemon.enable = true;
    hardware.bluetooth.enable = true;
    hardware.graphics.enable = true;

    security.rtkit.enable = true;
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
    };
    # Keep greeter and lingered system users from starting audio daemons or writing to /var/empty.
    systemd.user.services = {
      # Desktop entries use TryExec and Exec names from the user's installed apps.
      dfiles.path = [
        "/etc/profiles/per-user/%u"
        "/run/current-system/sw"
      ];
    }
    // lib.genAttrs [ "pipewire" "pipewire-pulse" "wireplumber" ] (_: {
      unitConfig.ConditionUser = "!@system";
    });
    systemd.user.sockets = lib.genAttrs [ "pipewire" "pipewire-pulse" ] (_: {
      unitConfig.ConditionUser = "!@system";
    });

    fonts.packages = with pkgs; [
      nerd-fonts.jetbrains-mono
      noto-fonts
      noto-fonts-color-emoji
    ];

    environment.systemPackages = with pkgs; [
      (hunspell.withDicts (dicts: [
        dicts.da_DK
        dicts.en_GB-ise
        dicts.en_US
      ]))
      alacritty
      xwayland-satellite
      imv
      (papirus-icon-theme.override { color = "violet"; })
      satty
      udiskie
      wl-clipboard
    ];
  };
}
