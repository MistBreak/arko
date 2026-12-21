#ifndef ARKO_WIN_RENDERER_WIN_PAGE_AGENT_H_
#define ARKO_WIN_RENDERER_WIN_PAGE_AGENT_H_

namespace content {
class RenderFrame;
}

namespace arko_win {

void CreateWinPageAgent(content::RenderFrame* frame);
void RunWinPageAgentAtDocumentStart(content::RenderFrame* frame);

}

#endif
