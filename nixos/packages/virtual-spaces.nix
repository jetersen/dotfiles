{
  bash,
  coreutils,
  imagemagick,
  lib,
  libx11,
  makeWrapper,
  openbox,
  openssl,
  python3,
  stdenvNoCC,
  systemd,
  tigervnc,
  xdotool,
  xdpyinfo,
  xmodmap,
  xprop,
  xwininfo,
}:
let
  runtimePath = lib.makeBinPath [
    bash
    coreutils
    imagemagick
    openbox
    systemd
    tigervnc
    xdotool
    xdpyinfo
    xmodmap
    xprop
    xwininfo
  ];
in
stdenvNoCC.mkDerivation {
  pname = "virtual-spaces";
  version = "0.1.0";
  src = ./virtual-spaces;

  nativeBuildInputs = [
    makeWrapper
    python3
  ];

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bin" "$out/lib/virtual-spaces" "$out/share/virtual-spaces"
    install -Dm755 virtual_space.py "$out/lib/virtual-spaces/virtual_space.py"
    install -Dm755 desktop_mcp.py "$out/lib/virtual-spaces/desktop_mcp.py"
    install -Dm644 wait_button.py "$out/lib/virtual-spaces/wait_button.py"
    install -Dm644 agent-shell.sh "$out/lib/virtual-spaces/agent-shell.sh"
    install -Dm644 openbox-rc.xml "$out/share/virtual-spaces/openbox-rc.xml"

    makeWrapper ${lib.getExe python3} "$out/bin/virtual-space" \
      --add-flags "$out/lib/virtual-spaces/virtual_space.py" \
      --prefix PATH : "${runtimePath}" \
      --set-default VIRTUAL_SPACES_LIBCRYPTO "${openssl.out}/lib/libcrypto.so.3" \
      --set-default VIRTUAL_SPACES_OPENBOX_RC "$out/share/virtual-spaces/openbox-rc.xml"

    makeWrapper ${lib.getExe python3} "$out/bin/desktop-mcp" \
      --add-flags "$out/lib/virtual-spaces/desktop_mcp.py" \
      --prefix PATH : "${runtimePath}" \
      --set-default VIRTUAL_SPACES_LIBX11 "${libx11}/lib/libX11.so.6"
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
        runHook preInstallCheck
        ${lib.getExe python3} -m py_compile \
          "$out/lib/virtual-spaces/virtual_space.py" \
          "$out/lib/virtual-spaces/desktop_mcp.py" \
          "$out/lib/virtual-spaces/wait_button.py"
        ${lib.getExe bash} -n "$out/lib/virtual-spaces/agent-shell.sh"
        # Verify agent-shell.sh unsets an outer agent's screen for a nested subagent.
        nested_display=$(
          VIRTUAL_SPACES_AGENT=claude \
          CLAUDE_CODE_SESSION_ID=inner-session \
          VIRTUAL_SPACES_SCREEN="outer-session :101" \
          DISPLAY=:101 \
          BASH_ENV="$out/lib/virtual-spaces/agent-shell.sh" \
          ${lib.getExe bash} -c 'printf "%s" "''${DISPLAY:-}"' </dev/null
        )
        test -z "$nested_display"
        # Verify explicit VIRTUAL_SPACES_DISPLAY overrides inherited desktop DISPLAY/WAYLAND_DISPLAY.
        explicit_display=$(
          VIRTUAL_SPACES_AGENT=codex \
          CODEX_THREAD_ID=codex-session \
          DISPLAY=:0 \
          WAYLAND_DISPLAY=wayland-1 \
          VIRTUAL_SPACES_DISPLAY=:105 \
          BASH_ENV="$out/lib/virtual-spaces/agent-shell.sh" \
          ${lib.getExe bash} -c 'printf "%s|%s" "''${DISPLAY:-}" "''${WAYLAND_DISPLAY:-}"' </dev/null
        )
        test "$explicit_display" = ":105|"
        "$out/bin/virtual-space" --help >/dev/null
        printf '%s\n%s\n' \
          '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
          '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
          | "$out/bin/desktop-mcp" \
          | ${lib.getExe python3} -c '
    import json, sys
    msgs = [json.loads(line) for line in sys.stdin if line.strip()]
    assert len(msgs) == 2 and msgs[0]["id"] == 1 and msgs[1]["id"] == 2
    names = {t["name"] for t in msgs[1]["result"]["tools"]}
    assert {"screen_info", "screenshot", "click", "type_text", "open_url", "launch"}.issubset(names)
    '
        runHook postInstallCheck
  '';

  meta.description = "Per-agent isolated Xvnc virtual displays and desktop MCP server";
}
