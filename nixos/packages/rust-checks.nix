{
  clippy,
  rustfmt,
  cargo-machete,
}:
{
  nativeCheckInputs = [
    clippy
    rustfmt
    cargo-machete
  ];
  preCheck = ''
    cargo fmt --check -- --config-path ${./rustfmt.toml}
    cargo clippy --frozen --release --all-targets --no-deps -- -D warnings
    cargo machete
  '';
}
