{
  lib,
  callPackage,
  rustPlatform,
  pkg-config,
  sqlite,
}:

rustPlatform.buildRustPackage {
  inherit (callPackage ./rust-checks.nix { }) nativeCheckInputs preCheck;
  pname = "agent-idle-update";
  version = "0.1.0";
  src = lib.fileset.toSource {
    root = ./agent-idle-update;
    fileset = lib.fileset.unions [
      ./agent-idle-update/Cargo.toml
      ./agent-idle-update/Cargo.lock
      ./agent-idle-update/src
    ];
  };
  cargoLock.lockFile = ./agent-idle-update/Cargo.lock;

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ sqlite ];

  meta = {
    description = "Check for idle T3 Code and Codex servers";
    mainProgram = "agent-idle-update";
    platforms = lib.platforms.linux;
  };
}
