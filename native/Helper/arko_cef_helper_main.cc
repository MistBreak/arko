// Copyright 2026 MistBreak.
// Official CEF Chromium M156 Subprocess Helper (Renderer / GPU / Network / Utility / Plugin / Alerts)

#include <cstdlib>
#include <cstring>
#include <memory>

#include "include/cef_app.h"
#include "include/cef_sandbox_mac.h"
#include "include/wrapper/cef_library_loader.h"
#include "include/wrapper/cef_message_router.h"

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

class ArkoRendererApp : public CefApp, public CefRenderProcessHandler {
 public:
  ArkoRendererApp() {
    CefMessageRouterConfig config;
    config.js_query_function = "arkoCefQuery";
    config.js_cancel_function = "arkoCefQueryCancel";
    router_ = CefMessageRouterRendererSide::Create(config);
  }

  CefRefPtr<CefRenderProcessHandler> GetRenderProcessHandler() override {
    return this;
  }

  void OnContextCreated(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame> frame,
                        CefRefPtr<CefV8Context> context) override {
    if (router_) {
      router_->OnContextCreated(browser, frame, context);
    }
  }

  void OnContextReleased(CefRefPtr<CefBrowser> browser,
                          CefRefPtr<CefFrame> frame,
                          CefRefPtr<CefV8Context> context) override {
    if (router_) {
      router_->OnContextReleased(browser, frame, context);
    }
  }

  bool OnProcessMessageReceived(CefRefPtr<CefBrowser> browser,
                                CefRefPtr<CefFrame> frame,
                                CefProcessId source_process,
                                CefRefPtr<CefProcessMessage> message) override {
    if (router_ &&
        router_->OnProcessMessageReceived(browser, frame, source_process, message)) {
      return true;
    }
    return false;
  }

 private:
  CefRefPtr<CefMessageRouterRendererSide> router_;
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
