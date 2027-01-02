{
  lib,
  pkgs,
  osConfig,
  ...
}:
{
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

  # Dux cycles through this flat directory. Keep the image binaries outside dotfiles.
  home.file."Pictures/Wallpapers".source =
    let
      omarchy =
        theme: file: hash:
        pkgs.fetchurl {
          url = "https://raw.githubusercontent.com/basecamp/omarchy/f4378f0de5b44d331ee943746a97872b718a6c18/themes/${theme}/backgrounds/${file}";
          inherit hash;
        };
      landscape =
        file: hash:
        pkgs.fetchurl {
          url = "https://raw.githubusercontent.com/zhichaoh/catppuccin-wallpapers/1023077979591cdeca76aae94e0359da1707a60e/landscapes/${file}";
          inherit hash;
        };
    in
    pkgs.linkFarm "wallpapers" {
      "sunset-lake.png" =
        omarchy "tokyo-night" "1-sunset-lake.png"
          "sha256-Bt+5/OAp7DWttA6jk5KWd3wrFA0SMrWhaXsVBS1XU2I=";
      "pawel-czerwinski.jpg" =
        omarchy "tokyo-night" "2-pawel-czerwinski.jpg"
          "sha256-acxN1KQHwH9VRgD549BP7AKTuMiF3dhR/lg+/C6ty1I=";
      "milad-fakurian.jpg" =
        omarchy "tokyo-night" "3-milad-fakurian.jpg"
          "sha256-KGjGdDS84QmkhjpH838wJZb+Nt8zQwtQi3TIAMNo8lo=";
      "waves.png" =
        omarchy "catppuccin" "2-waves.png"
          "sha256-VjGQ35WJvrLVEX1A2wLGSSMqtrw8Py622Xqfs1haDP0=";
      "blue-eye.png" =
        omarchy "catppuccin" "3-blue-eye.png"
          "sha256-qVBE3eTe5GtQgW8TA4dTDc8js71CXqqSndMhzmP18Hw=";
      "cosmic.jpg" =
        omarchy "ethereal" "1-cosmic.jpg"
          "sha256-DbAgl8jd06jAKdGLGORZStKJKLL6ZOveeTSZetd/m9A=";

      "clearnight.jpg" = landscape "Clearnight.jpg" "sha256-scfoYBzVdRH4NytizwI938JFbfayeIdsne0FYCdsnfk=";
      "cloudsnight.jpg" =
        landscape "Cloudsnight.jpg" "sha256-jBv9iKBVQbgd1cmv+ubiJQH7qydRJZTShmwzEiJJcDA=";
      "rainnight.jpg" = landscape "Rainnight.jpg" "sha256-rv5A1MY2NMg3whMXD3eHcL0AnUnosTuRPUbLxEOqV4I=";
      "evening-sky.png" =
        landscape "evening-sky.png" "sha256-ZYA0yj704yzbNy+o2Kf+XZliKd4uzUbScW0pMw4/aE0=";
      "shaded-landscape.png" =
        landscape "shaded_landscape.png" "sha256-EZmkN1HxI00/uS7PYU+/NN4sBzNNP901WJEET1G92to=";
      "tropic-island-night.jpg" =
        landscape "tropic_island_night.jpg" "sha256-Fm800h7CbEHqcPDL7oKSBSIpGBhEWLFS6ioV5qM0SVw=";
    };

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
