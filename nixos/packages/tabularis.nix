{
  lib,
  src,
  version,
  appimageTools,
}:
let
  pname = "tabularis";
  contents = appimageTools.extract { inherit pname version src; };
in
appimageTools.wrapType2 {
  inherit pname version src;
  extraInstallCommands = ''
    install -Dm444 ${contents}/tabularis.desktop "$out/share/applications/tabularis.desktop"
    cp -r ${contents}/usr/share/icons "$out/share/"
  '';
  meta = {
    description = "Lightweight, developer-focused database management tool";
    homepage = "https://tabularis.dev";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "tabularis";
  };
}
