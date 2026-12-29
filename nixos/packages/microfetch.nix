{
  lib,
  callPackage,
  rustPlatform,
  nix,
  niri,
  iproute2,
  hwdata,
}:
let
  checks = callPackage ./rust-checks.nix { };
  font = (builtins.fromTOML (builtins.readFile ../assets/config/alacritty/alacritty.toml)).font;
in
rustPlatform.buildRustPackage {
  inherit (checks) nativeCheckInputs preCheck;
  pname = "microfetch";
  version = "0.1.0";
  src = lib.fileset.toSource {
    root = ./microfetch;
    fileset = lib.fileset.unions [
      ./microfetch/Cargo.toml
      ./microfetch/Cargo.lock
      ./microfetch/src
    ];
  };
  cargoLock.lockFile = ./microfetch/Cargo.lock;

  MICROFETCH_ALACRITTY_FONT = "${font.normal.family} (${builtins.toJSON font.size}pt)";
  MICROFETCH_NIX_STORE = "${nix}/bin/nix-store";
  MICROFETCH_NIRI = "${niri}/bin/niri";
  MICROFETCH_IP = "${iproute2}/bin/ip";
  MICROFETCH_PCI_IDS = "${hwdata}/share/hwdata/pci.ids";

  meta = {
    description = "Personal system information card for NixOS workstations";
    mainProgram = "microfetch";
    platforms = lib.platforms.linux;
  };
}
