{
  lib,
  callPackage,
  rustPlatform,
  pkg-config,
  sqlite,
}:

rustPlatform.buildRustPackage {
  inherit (callPackage ./rust-checks.nix { }) nativeCheckInputs preCheck;
  pname = "workstation-tools";
  version = "0.1.0";
  src = lib.fileset.toSource {
    root = ./workstation-tools;
    fileset = lib.fileset.unions [
      ./workstation-tools/Cargo.toml
      ./workstation-tools/Cargo.lock
      ./workstation-tools/src
    ];
  };
  cargoLock.lockFile = ./workstation-tools/Cargo.lock;

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ sqlite ];

  meta = {
    description = "Workstation deployment and T3 completion tools";
    platforms = lib.platforms.linux;
  };
}
