{ pkgs, configurations }:
let
  riderFor =
    host:
    builtins.head (
      builtins.filter (
        p: (p.pname or "") == "rider"
      ) configurations.${host}.config.home-manager.users.joseph.home.packages
    );
  rider = riderFor "rocket";
in
assert rider.version == "2026.3.0.2";
assert rider.buildNumber == "263.7307.355";
assert (riderFor "framework").drvPath == rider.drvPath;
pkgs.runCommand "rider-smoke" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  test -x ${rider}/bin/rider
  test -f ${rider}/share/applications/rider.desktop
  python3 - <<'PY'
  import ctypes
  import json
  import os
  import subprocess
  from pathlib import Path

  root = Path("${rider}/rider")
  product = json.loads((root / "product-info.json").read_text())
  assert product["version"] == "${rider.version}"
  assert product["buildNumber"] == "${rider.buildNumber}"
  # Resolve all imports now, including the WebKit/libsoup compatibility fix.
  for relative in ("linux-x64", "runtimes/linux-x64/native"):
      ctypes.CDLL(str(root / "lib/ReSharperHost" / relative / "libmsalruntime.so"), mode=os.RTLD_NOW)

  # The ReSharper backend must have the .NET 10 Brotli fix for CVE-2026-111497.
  dotnet = root / "lib/ReSharperHost/linux-x64/dotnet/dotnet"
  runtimes = subprocess.check_output([dotnet, "--list-runtimes"], text=True)
  patches = [
      int(line.split()[1].split(".")[2])
      for line in runtimes.splitlines()
      if line.startswith("Microsoft.NETCore.App 10.0.")
  ]
  assert patches and min(patches) >= 14, runtimes
  PY
  touch "$out"
''
