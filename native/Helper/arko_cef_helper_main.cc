// Copyright 2026 MistBreak.
// Official CEF Chromium M156 Subprocess Helper (Renderer / GPU / Network / Utility / Plugin / Alerts)

#include <cstdlib>
#include <cstring>
#include <memory>

#include "include/cef_app.h"
#include "include/cef_sandbox_mac.h"
#include "include/wrapper/cef_library_loader.h"

namespace {

bool ShouldEnableHelperSandbox() {
  if (const char* disable_env = std::getenv("ARKO_DISABLE_SANDBOX")) {
    if (std::strcmp(disable_env, "1") == 0 ||
        std::strcmp(disable_env, "true") == 0) {
      return false;
    }
  }
#if defined(ARKO_ENABLE_CEF_SANDBOX)
  return true;
#else
  if (const char* enable_env = std::getenv("ARKO_ENABLE_CEF_SANDBOX")) {
    return std::strcmp(enable_env, "1") == 0 ||
           std::strcmp(enable_env, "true") == 0;
  }
  return false;
#endif
}

// Lightweight CefApp for helper subprocesses. All host<->page communication runs
// exclusively inside CDP's `arko_isolated` world (`Runtime.addBinding`), keeping
// Main-World V8 context creation 100% hook-free and zero-footprint.
class ArkoRendererApp : public CefApp {
 public:
  ArkoRendererApp() = default;

 private:
  IMPLEMENT_REFCOUNTING(ArkoRendererApp);
};

}  // namespace

int main(int argc, char* argv[]) {
  // Initialize macOS Seatbelt subprocess sandbox BEFORE loading libcef (`libcef_sandbox.dylib`)
  // when built with Developer ID / `ARKO_ENABLE_CEF_SANDBOX=1`.
  std::unique_ptr<CefScopedSandboxContext> sandbox_context;
  if (ShouldEnableHelperSandbox()) {
    sandbox_context = std::make_unique<CefScopedSandboxContext>();
    if (!sandbox_context->Initialize(argc, argv)) {
      return 1;
    }
  }

  CefScopedLibraryLoader library_loader;
  if (!library_loader.LoadInHelper()) {
    return 1;
  }

  CefMainArgs main_args(argc, argv);
  CefRefPtr<CefApp> app(new ArkoRendererApp());
  return CefExecuteProcess(main_args, app, nullptr);
}
