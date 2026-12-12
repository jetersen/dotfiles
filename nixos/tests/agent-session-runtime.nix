{ pkgs, packages }:
pkgs.runCommand "agent-session-runtime-check"
  {
    nativeBuildInputs = [
      pkgs.curl
      pkgs.jq
    ];
  }
  ''
    mkdir -m 700 "$TMPDIR/embeddings"
    ln -s ${packages.nomic-embed-text}/nomic-embed-text-v1.5 "$TMPDIR/embeddings/nomic-embed-text-v1.5"
    ${packages.kennembed}/bin/kennembed -data-dir "$TMPDIR/embeddings" -listen 127.0.0.1:18122 > "$TMPDIR/runtime.log" 2>&1 &
    runtime_pid=$!
    trap 'kill "$runtime_pid" 2>/dev/null || true' EXIT
    api=http://127.0.0.1:18122/v1
    for attempt in {1..100}; do
      if curl -fs --max-time 2 "$api/models" > models; then break; fi
      kill -0 "$runtime_pid" || { cat "$TMPDIR/runtime.log"; exit 1; }
      sleep 0.1
    done
    jq -e '.models | index("nomic-embed-text") != null' models
    curl -fsS --max-time 120 --json '{"model":"nomic-embed-text","input":["search_query: configure agent services"]}' "$api/embeddings" > result
    jq -e '.data[0].embedding | length == 768 and all(.[]; type == "number" and isfinite and (isnan | not)) and any(.[]; . != 0)' result
    ${packages.agentsview}/bin/agentsview --version
    touch "$out"
  ''
