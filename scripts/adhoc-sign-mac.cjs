"use strict"

const { execFileSync } = require("node:child_process")
const path = require("node:path")

// Without a Developer ID certificate, electron-builder skips signing and leaves
// Electron's linker signature. Gatekeeper then reports the download as damaged,
// and Privacy & Security never offers Allow. An ad-hoc seal makes the bundle
// verify, so the first open is blocked once and can be allowed there.
// A later Developer ID sign replaces this, so skip when one is configured.
module.exports = async function adhocSignMac(context) {
  if (context.electronPlatformName !== "darwin") return
  if (process.env.CSC_LINK || process.env.CSC_NAME) return
  if (process.env.CSC_IDENTITY_AUTO_DISCOVERY !== "false") return

  const appPath = path.join(context.appOutDir, `${context.packager.appInfo.productFilename}.app`)
  execFileSync("codesign", ["--force", "--deep", "--sign", "-", appPath], { stdio: "inherit" })
  execFileSync("codesign", ["--verify", "--deep", "--strict", appPath], { stdio: "inherit" })
}
