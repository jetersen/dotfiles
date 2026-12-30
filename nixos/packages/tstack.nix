{
  lib,
  stdenvNoCC,
  bash,
  jq,
  python3,
  src,
}:
let
  overrides = [
    "babysit-pr"
    "full-send"
    "full-stop"
    "sol-loop"
  ];
  skillNames = overrides ++ [
    "catch-up"
    "council"
    "file-pr"
    "leaving-pr-comments"
    "modernize"
    "takeover"
  ];
in
stdenvNoCC.mkDerivation {
  name = "tstack-skills";
  inherit src;
  passthru = { inherit skillNames; };
  patches = [
    ../patches/tstack/catch-up.patch
    ../patches/tstack/file-pr.patch
    ../patches/tstack/modernize.patch
    ../patches/tstack/pr-wait.patch
    ../patches/tstack/takeover.patch
  ];
  patchFlags = [
    "-p1"
    "--fuzz=0"
    "--forward"
    "--no-backup-if-mismatch"
  ];

  buildInputs = [ python3 ];
  nativeInstallCheckInputs = [ jq ];
  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    for name in ${lib.escapeShellArgs skillNames}; do
      test -s "skills/$name/SKILL.md"
      cp -r "skills/$name" "$out/$name"
      cp LICENSE "$out/$name/"
    done
    ${lib.concatMapStringsSep "\n" (name: ''
      cp ${../assets/skills/${name}/SKILL.md} "$out/${name}/SKILL.md"
    '') overrides}
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    cd "$out"
    babysit-pr/scripts/pr-wait --help > /dev/null
    ${bash}/bin/bash ${../tests/pr-wait.sh}
    runHook postInstallCheck
  '';
}
