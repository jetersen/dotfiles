mod displays;
mod extra;

fn main() -> Result<(), microfetch_lib::Error> {
  if std::env::args_os()
    .nth(1)
    .is_some_and(|arg| arg == "--version")
  {
    println!("Microfetch {}", env!("CARGO_PKG_VERSION"));
    return Ok(());
  }
  unsafe extern "C" {
    static environ: *const *const u8;
  }
  // SAFETY: libc provides a null-terminated environment. This single-threaded
  // program never modifies its environment after initialization.
  unsafe { microfetch_lib::init_env(environ) };
  extra::render()
}
