{ pkgs }:
let
  # Keep fixture layout without making unrelated repository edits invalidate tests.
  sources = pkgs.linkFarm "tooling-test-sources" (
    map
      (path: {
        name = path;
        path = ../../. + "/${path}";
      })
      [
        "nixos/assets/skills/t3-completion-notifier/scripts"
        "tests/test_agent_backup.py"
        "tests/test_agent_search.py"
        "tests/test_agent_config.py"
        "nixos/hosts/rocket/agent-observability"
        "tests/test_dictation.py"
        "tests/test_emoji_expansion.py"
        "nixos/home/espanso-layout.py"
        "nixos/home/emoji-expansion-control.sh"
        "nixos/packages/emoji-shortcodes.jq"
        "nixos/assets/config/niri/cfg/input.kdl"
        "nixos/hosts/rocket/dictation.py"
        "tests/test_pc2mqtt_audio.py"
        "nixos/modules/pc2mqtt-audio.sh"
        "tests/test_argocd_remote_sso.py"
        "tests/test_kargo_remote_sso.py"
        "nixos/assets/scripts/argocd-remote-sso.py"
        "nixos/assets/scripts/kargo-remote-sso.py"
        "tests/test_ci_graph.py"
        "tests/test_cache_policy.py"
        "nixos/ci/cache-policy.py"
        "nixos/ci/build-graph.py"
        "tests/test_wayland_clipboard.py"
        "nixos/home/wayland-clipboard.sh"
      ]
  );
in
pkgs.runCommand "tooling-unit-checks"
  {
    nativeBuildInputs = [
      (pkgs.python3.withPackages (p: [
        p.tomlkit
        p.websocket-client
      ]))
      pkgs.openssl
      pkgs.bash
      pkgs.util-linux
      pkgs.sox
      pkgs.jq
      pkgs.yq-go
      pkgs.gawk
    ];
  }
  ''
    cp -rL ${sources} source
    chmod -R u+w source
    cd source
    python3 -m unittest discover -s tests -p 'test_*.py' -v
    python3 -B -m unittest discover -s nixos/assets/skills/t3-completion-notifier/scripts -p 'test_*.py' -v
    touch "$out"
  ''
