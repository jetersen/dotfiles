{
  lib,
  callPackage,
  craneLib,
  pkg-config,
}:
{
  src,
  buildInputs,
  checkInputs ? [ ],
  description,
  extra ? { },
}:
let
  common = {
    pname = builtins.baseNameOf src;
    version = "0.1.0";
    src = craneLib.cleanCargoSource src;
    nativeBuildInputs = [ pkg-config ];
    inherit buildInputs;
  };
  checks = callPackage ./rust-checks.nix { };
  cargoArtifacts = craneLib.buildDepsOnly common;
in
craneLib.buildPackage (
  common
  // {
    inherit cargoArtifacts;
    passthru = { inherit cargoArtifacts; };
    nativeCheckInputs = checks.nativeCheckInputs ++ checkInputs;
    preCheck = checks.preCheck;
    meta = {
      inherit description;
      platforms = lib.platforms.linux;
    };
  }
  // extra
)
