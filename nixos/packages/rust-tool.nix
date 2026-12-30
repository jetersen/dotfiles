{
  lib,
  callPackage,
  craneLib,
  pkg-config,
}:
{
  src,
  buildInputs ? [ ],
  nativeBuildInputs ? [ pkg-config ],
  checkInputs ? [ ],
  description,
  mainProgram ? null,
  extra ? { },
}:
let
  common = {
    pname = builtins.baseNameOf src;
    version = "0.1.0";
    src = craneLib.cleanCargoSource src;
    inherit nativeBuildInputs buildInputs;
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
    inherit (checks) preCheck;
    meta = {
      inherit description;
      platforms = lib.platforms.linux;
    }
    // lib.optionalAttrs (mainProgram != null) { inherit mainProgram; };
  }
  // extra
)
