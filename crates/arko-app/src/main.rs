#[cfg(debug_assertions)]
#[global_allocator]
static ALLOCATIONS: arko_profile::strict::CountingAlloc = arko_profile::strict::CountingAlloc;

fn main() {
    arko_app::enter_pty_if_requested();
    arko_app::enter_content_rules_if_requested();
    let code = arko_app::run(std::env::args_os());
    arko_app::logging::flush();
    std::process::exit(code);
}
