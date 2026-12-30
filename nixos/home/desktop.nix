{
  dotfilesPackages,
  lib,
  pkgs,
  osConfig,
  ...
}:
{
  home.packages = [
    (pkgs.writeShellScriptBin "host-hygiene" ''
      exec ${dotfilesPackages.session-tools}/bin/session-tools hygiene "$@"
    '')
    (pkgs.writeShellScriptBin "unlock-keyring" ''
      exec ${dotfilesPackages.session-tools}/bin/session-tools unlock "$@"
    '')
  ];

  home.pointerCursor = {
    enable = true;
    package = pkgs.catppuccin-cursors.mochaMauve;
    name = "catppuccin-mocha-mauve-cursors";
    size = 24;
    gtk.enable = true;
    x11.enable = true;
  };

  gtk = {
    enable = true;
    iconTheme.name = "Papirus-Dark";
    gtk3.theme = {
      name = "adw-gtk3-dark";
      package = pkgs.adw-gtk3;
    };
  };

  xdg.userDirs.enable = true;
  xdg.userDirs.createDirectories = true;
  # Keep wallpaper binaries outside dotfiles and verify downloads with Nix.
  home.file."Pictures/Wallpapers".source = pkgs.linkFarm "wallpapers" [
    {
      name = "clearnight.jpg";
      path = pkgs.fetchurl {
        url = "https://raw.githubusercontent.com/zhichaoh/catppuccin-wallpapers/1023077979591cdeca76aae94e0359da1707a60e/landscapes/Clearnight.jpg";
        hash = "sha256-scfoYBzVdRH4NytizwI938JFbfayeIdsne0FYCdsnfk=";
      };
    }
  ];
  # Dux hides non-default NoDisplay handlers from its Open With suggestions.
  xdg.desktopEntries."dev.duxlabs.shell.notepad" = {
    name = "DMS Notepad";
    genericName = "Text Editor";
    comment = "Quick notes and text files in Dux Shell";
    exec = "${lib.getExe osConfig.programs.dux-shell.package} ipc call notepad openFile %f";
    icon = "dev.duxlabs.shell";
    categories = [
      "Utility"
      "TextEditor"
    ];
    mimeType = [
      "text/plain"
      "text/markdown"
    ];
    noDisplay = false;
  };
  xdg.mimeApps = {
    enable = true;
    associations.added."image/heic" = [ "imv.desktop" ];
    defaultApplications =
      lib.genAttrs [
        "image/png"
        "image/jpeg"
        "image/webp"
        "image/avif"
        "image/gif"
        "image/bmp"
        "image/tiff"
        "image/svg+xml"
        "image/heic"
        "image/heif"
      ] (_: [ "imv.desktop" ])
      // lib.genAttrs [
        "video/mp4"
        "video/x-matroska"
        "video/webm"
        "video/quicktime"
        "video/x-msvideo"
        "video/mpeg"
        "video/ogg"
        "video/mp2t"
        "video/x-flv"
      ] (_: [ "mpv.desktop" ])
      // lib.genAttrs [
        "application/zip"
        "application/x-7z-compressed"
        "application/vnd.rar"
        "application/x-rar"
        "application/x-rar-compressed"
        "application/x-tar"
        "application/gzip"
        "application/x-gzip"
        "application/x-bzip2"
        "application/x-bzip2-compressed-tar"
        "application/x-xz"
        "application/zstd"
        "application/x-zstd"
        "application/x-compressed-tar"
        "application/x-bzip-compressed-tar"
        "application/x-xz-compressed-tar"
        "application/x-zstd-compressed-tar"
        "application/x-lzma"
        "application/x-lzma-compressed-tar"
        "application/x-cpio"
      ] (_: [ "dev.duxlabs.files.desktop" ])
      // {
        "application/pdf" = [ "zen-beta.desktop" ];
        "text/html" = [ "zen-beta.desktop" ];
        "x-scheme-handler/http" = [ "zen-beta.desktop" ];
        "x-scheme-handler/https" = [ "zen-beta.desktop" ];
        "inode/directory" = [ "dev.duxlabs.files.desktop" ];
      };
  };

  xdg.configFile = {
    "alacritty/alacritty.toml".source = ../assets/config/alacritty/alacritty.toml;
    # Desktop apps (e.g. Tabularis) rewrite mimeapps.list as a regular file on
    # launch, which otherwise breaks Home Manager's link check on next upgrade.
    "mimeapps.list".force = true;
  };
}
