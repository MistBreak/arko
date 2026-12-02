import type { AppLanguage } from '@shared/types'

export function isCalmErrorPageTitle(title?: string | null): boolean {
  return title === 'Unable to Open Page' || title === '无法打开页面'
}

export function escapeCalmErrorHtml(raw: string): string {
  return raw
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;')
}

export function buildCalmErrorHtml(
  failedUrl: string,
  errorDesc: string,
  lang?: AppLanguage
): string {
  const safeUrl = escapeCalmErrorHtml(failedUrl)
  const safeErr = escapeCalmErrorHtml(errorDesc)
  // Safely encode URL for script context without allowing `</script>` or quote breakouts
  const safeJsUrlLiteral = JSON.stringify(failedUrl)
    .replace(/</g, '\\u003c')
    .replace(/>/g, '\\u003e')
    .replace(/&/g, '\\u0026')
    .replace(/\u2028/g, '\\u2028')
    .replace(/\u2029/g, '\\u2029')
  const isZh = lang === 'zh-CN'

  return `<!DOCTYPE html>
<html lang="${isZh ? 'zh-CN' : 'en'}">
<head>
<meta charset="utf-8" />
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline';" />
<title>${isZh ? '无法打开页面' : 'Unable to Open Page'}</title>
<style>
  body {
    margin: 0; height: 100vh; display: flex; align-items: center; justify-content: center;
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Inter", "PingFang SC", sans-serif;
    background: #FAFAFC; color: #18181B; -webkit-font-smoothing: antialiased;
  }
  @media (prefers-color-scheme: dark) {
    body { background: #1B1B20; color: #F4F4F5; }
    .card { background: #23232A !important; border-color: rgba(255,255,255,0.08) !important; }
    .url { background: rgba(255,255,255,0.05) !important; }
  }
  .card {
    max-width: 440px; width: 90%; padding: 28px; border-radius: 20px;
    background: #FFFFFF; border: 1px solid rgba(0,0,0,0.07);
    box-shadow: 0 8px 30px rgba(0,0,0,0.04); text-align: center;
  }
  .badge {
    width: 40px; height: 40px; border-radius: 12px; margin: 0 auto 14px;
    background: rgba(79,70,229,0.1); color: #4F46E5;
    display: flex; align-items: center; justify-content: center; font-size: 18px;
  }
  h1 { font-size: 16px; font-weight: 600; margin: 0 0 8px; }
  p { font-size: 12.5px; opacity: 0.62; margin: 0 0 14px; line-height: 1.6; }
  .url {
    font-family: "SF Mono", Menlo, monospace; font-size: 11px; opacity: 0.7;
    padding: 8px 10px; border-radius: 10px; background: #F4F4F6;
    word-break: break-all; margin-bottom: 18px;
  }
  button {
    appearance: none; border: 0; border-radius: 999px; padding: 8px 20px;
    background: #4F46E5; color: #FFF; font-size: 12.5px; font-weight: 500;
    cursor: pointer;
  }
  button:hover { background: #4338CA; }
</style>
</head>
<body>
  <div class="card">
    <div class="badge">✦</div>
    <h1>${isZh ? '暂时无法连接此页面' : 'Can’t Reach This Page'}</h1>
    <p>${
      isZh
        ? `网络连接中断、域名无法解析或本地服务尚未启动（${safeErr}）。`
        : `Check your network connection, DNS, or whether the local server is running (${safeErr}).`
    }</p>
    <div class="url">${safeUrl}</div>
    <button id="arko-reload-btn" type="button">${isZh ? '重新加载' : 'Reload Page'}</button>
  </div>
  <script>
    document.getElementById('arko-reload-btn')?.addEventListener('click', function () {
      var target = ${safeJsUrlLiteral};
      if (/^https?:\\/\\//i.test(target) || /^file:\\/\\//i.test(target)) {
        location.replace(target);
      }
    });
  </script>
</body>
</html>`
}
