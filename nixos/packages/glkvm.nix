{
  lib,
  makeWrapper,
  python3,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "glkvm";
  version = "0.1.0";
  src = ./glkvm;

  nativeBuildInputs = [
    makeWrapper
    python3
  ];

  installPhase = ''
    runHook preInstall
    install -Dm755 glkvm.py "$out/lib/glkvm/glkvm.py"
    makeWrapper ${lib.getExe python3} "$out/bin/glkvm" \
      --add-flags "$out/lib/glkvm/glkvm.py"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    ${lib.getExe python3} -m py_compile "$out/lib/glkvm/glkvm.py"
    "$out/bin/glkvm" --help >/dev/null
    "$out/bin/glkvm" msd --help >/dev/null
    ${lib.getExe python3} - "$out/lib/glkvm/glkvm.py" <<'PY'
    import importlib.util, sys
    spec = importlib.util.spec_from_file_location("glkvm", sys.argv[1])
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    assert mod.DEFAULT_SCHEMA == mod.Path.home() / "git" / "iac" / ".env.schema"
    assert mod.normalize_key("down") == "ArrowDown"
    assert mod.normalize_key("f7") == "F7"
    assert mod.normalize_key("del") == "Delete"
    assert mod.normalize_key("a") == "KeyA"
    assert mod.parse_combo("ctrl+alt+del") == ["ControlLeft", "AltLeft", "Delete"]
    assert mod.fmt_bytes(1536) == "1.5 KiB"
    PY
    runHook postInstallCheck
  '';

  meta = {
    description = "CLI for controlling GL.iNet Comet / PiKVM-compatible GLKVM devices";
    mainProgram = "glkvm";
    platforms = lib.platforms.linux;
  };
}
