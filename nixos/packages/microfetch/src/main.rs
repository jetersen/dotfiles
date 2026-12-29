mod displays;
mod extra;
mod sys;

fn main() -> std::io::Result<()> {
  if std::env::args_os()
    .nth(1)
    .is_some_and(|arg| arg == "--version")
  {
    println!("Microfetch {}", env!("CARGO_PKG_VERSION"));
    return Ok(());
  }
  extra::render()
}
