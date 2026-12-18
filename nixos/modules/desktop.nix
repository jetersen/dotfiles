{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
{
  imports = [ ./emoji.nix ];
  # DMS 2.1 uses ScriptModel.comparisonMode. Keep every desktop component on
  # this Quickshell version, built against the desktop's Qt libraries.
  nixpkgs.overlays = [
    (_final: prev: {
      quickshell = prev.quickshell.overrideAttrs (_: {
        inherit (inputs.nixpkgs-unstable.legacyPackages.${prev.stdenv.hostPlatform.system}.quickshell)
          src
          version
          ;
      });
    })
  ];
  programs.niri = {
    enable = true;
    useNautilus = false;
  };
  programs.dux-shell = {
    enable = true;
    # Override the upstream module's mkDefault while allowing host packages.
    package = lib.mkOverride 900 (
      pkgs.callPackage ../packages/dms.nix {
        dms = inputs.dms.packages.${pkgs.stdenv.hostPlatform.system}.default;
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
  # Desktop entries use TryExec and Exec names from the user's installed apps.
  systemd.user.services.dfiles.path = [
    "/etc/profiles/per-user/%u"
    "/run/current-system/sw"
  ];
  services.gvfs.enable = true;
  xdg.portal = {
    extraPortals = [ pkgs.kdePackages.xdg-desktop-portal-kde ];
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
    kdePackages.kio-extras
    kdePackages.gwenview
    kdePackages.ffmpegthumbs
    kdePackages.kdegraphics-thumbnailers
    kdePackages.plasma-integration
    (papirus-icon-theme.override { color = "violet"; })
    satty
    udiskie
    wl-clipboard
  ];
}
