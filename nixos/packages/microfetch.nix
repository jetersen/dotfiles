{
  callPackage,
  microfetch,
  nix,
  niri,
  iproute2,
  hwdata,
}:
let
  checks = callPackage ./rust-checks.nix { };
  font = (builtins.fromTOML (builtins.readFile ../assets/config/alacritty/alacritty.toml)).font;
in
microfetch.overrideAttrs (old: {
  # Use upstream's public library with our own standard-runtime binary.
  patches = (old.patches or [ ]) ++ [ ./microfetch/libc.patch ];
  postPatch = (old.postPatch or "") + ''
    rm .cargo/config.toml
    cp ${./microfetch}/*.rs microfetch/src/
    cp ${./microfetch/Cargo.toml} microfetch/Cargo.toml
  '';
  cargoBuildFlags = [
    "-p"
    "microfetch"
  ];
  MICROFETCH_ALACRITTY_FONT = "${font.normal.family} (${builtins.toJSON font.size}pt)";
  MICROFETCH_NIX_STORE = "${nix}/bin/nix-store";
  MICROFETCH_NIRI = "${niri}/bin/niri";
  MICROFETCH_IP = "${iproute2}/bin/ip";
  MICROFETCH_PCI_IDS = "${hwdata}/share/hwdata/pci.ids";
  doCheck = true;
  inherit (checks) nativeCheckInputs;
  checkPhase = ''
    runHook preCheck
    (cd microfetch
      ${checks.preCheck}
    )
    cargo test --frozen --release -p microfetch -p microfetch-lib
    runHook postCheck
  '';
})
