{
  lib,
  callPackage,
  craneLib,
  pkg-config,
  sqlite,
  dbus,
  gnome-keyring,
}:
let
  common = {
    pname = "session-tools";
    version = "0.1.0";
    src = craneLib.cleanCargoSource ./session-tools;
    nativeBuildInputs = [ pkg-config ];
    buildInputs = [
      sqlite
      dbus
    ];
  };
  checks = callPackage ./rust-checks.nix { };
  cargoArtifacts = craneLib.buildDepsOnly common;
in
craneLib.buildPackage (
  common
  // {
    inherit cargoArtifacts;
    passthru = { inherit cargoArtifacts; };
    nativeCheckInputs = checks.nativeCheckInputs ++ [
      dbus
      gnome-keyring
    ];
    preCheck = checks.preCheck;
    TEST_KEYRING = "1";
    meta.platforms = lib.platforms.linux;
  }
)
