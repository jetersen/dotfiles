{
  pkgs,
  inputs,
  configurations,
}:
let
  sdk = inputs.self.packages.x86_64-linux.dotnet-sdk;
  sdk11Version = pkgs.dotnetCorePackages.sdk_11_0-bin.version;
  deployHosts = builtins.sort builtins.lessThan (
    builtins.filter (name: name != "installer") (builtins.attrNames configurations)
  );
in
assert builtins.all (
  host:
  let
    cfg = configurations.${host}.config;
  in
  builtins.elem sdk cfg.environment.systemPackages
  && cfg.environment.variables.DOTNET_ROOT == "${sdk}/share/dotnet"
) deployHosts;
pkgs.runCommand "dotnet-sdk-smoke" { nativeBuildInputs = [ sdk ]; } ''
  export HOME="$TMPDIR/home"
  export DOTNET_ROOT=${sdk}/share/dotnet
  export DOTNET_CLI_TELEMETRY_OPTOUT=1
  export DOTNET_NOLOGO=1
  mkdir -p "$HOME"
  test "$(dotnet --version)" = ${sdk11Version}
  dotnet --list-sdks | grep '^10\.'
  dotnet --list-runtimes | grep '^Microsoft.AspNetCore.App 11\.0\.'
  for version in ${sdk11Version} ${pkgs.dotnetCorePackages.sdk_10_0-bin.version}; do
    mkdir "$version"
    (
      cd "$version"
      printf '{"sdk":{"version":"%s","rollForward":"disable"}}' "$version" > global.json
      test "$(dotnet --version)" = "$version"
      dotnet new console --no-restore
      dotnet restore --source "$TMPDIR/empty-feed" -p:NuGetAudit=false
      dotnet run --no-restore > result
      grep -Fx 'Hello, World!' result
    )
  done
  touch "$out"
''
