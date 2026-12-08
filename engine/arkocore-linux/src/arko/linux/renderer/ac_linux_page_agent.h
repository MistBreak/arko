#ifndef ARKO_LINUX_RENDERER_AC_LINUX_PAGE_AGENT_H_
#define ARKO_LINUX_RENDERER_AC_LINUX_PAGE_AGENT_H_

namespace content {
class RenderFrame;
}

namespace arko {

void CreateLinuxPageAgent(content::RenderFrame* frame);
void RunLinuxPageAgentAtDocumentStart(content::RenderFrame* frame);

}

#endif
