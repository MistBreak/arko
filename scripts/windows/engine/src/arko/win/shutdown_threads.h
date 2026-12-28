#ifndef ARKO_WIN_SHUTDOWN_THREADS_H_
#define ARKO_WIN_SHUTDOWN_THREADS_H_

namespace arko_win {

void RaiseLowThreadsForShutdown();

void RaiseLowThreadsUntilNoneIsLeft();

void KeepThreadsRaisedWhileQuitting(void* process);

void RaiseHelpersIfTheIoThreadIsStuck(bool waiting);

}

#endif
