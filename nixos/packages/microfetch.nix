{
  rustTool,
  nix,
  niri,
  iproute2,
  hwdata,
}:
let
  inherit (builtins.fromTOML (builtins.readFile ../assets/config/alacritty/alacritty.toml)) font;
in
rustTool {
  src = ./microfetch;
  nativeBuildInputs = [ ];
  description = "Personal system information card for NixOS workstations";
  mainProgram = "microfetch";
  extra = {
    MICROFETCH_ALACRITTY_FONT = "${font.normal.family} (${builtins.toJSON font.size}pt)";
    MICROFETCH_NIX_STORE = "${nix}/bin/nix-store";
    MICROFETCH_NIRI = "${niri}/bin/niri";
    MICROFETCH_IP = "${iproute2}/bin/ip";
    MICROFETCH_PCI_IDS = "${hwdata}/share/hwdata/pci.ids";
  };
}
