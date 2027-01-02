{
  lib,
  osConfig,
  ...
}:
let
  desktopEnabled = osConfig.dotfiles.desktop.enable;
in
{
  home.username = "joseph";
  home.homeDirectory = "/home/joseph";
  home.stateVersion = "26.05";

  home.sessionVariables = {
    EDITOR = if desktopEnabled then "zeditor --wait" else "nvim";
  }
  // lib.optionalAttrs desktopEnabled {
    BROWSER = "zen-browser";
  };
}
