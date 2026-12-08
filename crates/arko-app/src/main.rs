#[cfg(debug_assertions)]
#[global_allocator]
static ALLOCATIONS: arko_profile::strict::CountingAlloc = arko_profile::strict::CountingAlloc;

fn main() {
    std::process::exit(arko_app::run(std::env::args_os()));
}
