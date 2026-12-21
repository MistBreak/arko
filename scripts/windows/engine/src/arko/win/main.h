#ifndef ARKO_WIN_MAIN_H_
#define ARKO_WIN_MAIN_H_

#include <string>

namespace arko_win {

bool IsBackgroundLaunch();

void NoteForTest(const std::string& line);

void BeforeChromeMain();

void AfterChromeMain(int exit_code);

void QuitApp();

void QuitAppWithExitCode(int exit_code);

const char* TestGateDecision();

bool KeepAliveActive();

}

#endif
