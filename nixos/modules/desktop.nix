{ inputs, lib, ... }:
{
  flake.nixosModules = {
    workstation.options.dotfiles.desktop.enable =
      lib.mkEnableOption "Wayland desktop environment and GUI applications";
    desktop =
      { pkgs, ... }:
      {
        imports = [
          ../system/desktop.nix
          inputs.dank-greeter.nixosModules.default
        ];
        dotfiles.desktop.enable = true;
        environment.systemPackages = [
          inputs.zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.beta
          (pkgs.writeShellScriptBin "zen-browser" ''
            exec ${lib.getExe inputs.zen-browser.packages.${pkgs.stdenv.hostPlatform.system}.beta} "$@"
          '')
        ];
        home-manager = {
          extraSpecialArgs = {
            dmsSource = inputs.dms;
            dmsCommonSource = inputs.dms.inputs.dank-qml-common;
          };
          users.joseph.imports = [
            ../home/desktop.nix
            ../home/dms.nix
            ../home/remote-clipboard.nix
            ../home/niri.nix
            ../home/media.nix
            ../home/applications.nix
          ];
        };
      };
    gaming = ../profiles/gaming.nix;
  };
}
