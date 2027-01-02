{
  lib,
  writeShellApplication,
  coreutils,
  curl,
  wallpapers ? import ../home/wallpapers.nix,
}:
let
  check =
    name: source:
    let
      hash = builtins.convertHash {
        inherit (source) hash;
        toHashFormat = "base16";
      };
    in
    "check ${
      lib.escapeShellArgs [
        name
        source.url
        hash
      ]
    }";
in
writeShellApplication {
  name = "check-wallpapers";
  runtimeInputs = [
    coreutils
    curl
  ];
  text = ''
    image=$(mktemp)
    trap 'rm -f "$image"' EXIT
    failures=0
    check() {
      local name=$1 url=$2 hash=$3
      if ! curl --disable --fail --silent --show-error --location --proto '=https' \
        --connect-timeout 10 --max-time 60 --retry 2 --output "$image" "$url"; then
        echo "Download failed for $name ($url)" >&2
      elif ! printf '%s  %s\n' "$hash" "$image" | sha256sum --check --status; then
        echo "SHA-256 mismatch for $name ($url)" >&2
      else
        return 0
      fi
      failures=$((failures + 1))
    }

    ${lib.concatLines (lib.mapAttrsToList check wallpapers)}
    echo "Checked ${toString (builtins.length (builtins.attrNames wallpapers))} wallpapers, $failures failed"
    test "$failures" -eq 0
  '';
}
