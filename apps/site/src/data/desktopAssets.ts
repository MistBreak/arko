export type WindowsArch = "x64" | "arm64";

const isLegacyAssetRelease = (version: string) => {
  const [maj = 0, min = 0, pat = 0] = (version.split("-", 1)[0] ?? "").split(".").map(Number);
  return maj === 0 && (min < 7 || (min === 7 && pat === 0));
};

export const windowsInstaller = (version: string, arch: WindowsArch) =>
  isLegacyAssetRelease(version) ? `Arko-Setup-${version}-${arch}.exe` : `Arko-${version}-windows-${arch}-setup.exe`;

export const linuxTarball = (version: string) =>
  isLegacyAssetRelease(version) ? `Arko-${version}-x86_64.AppImage` : `Arko-${version}-linux-x64.tar.xz`;

export const macDmg = (version: string, intel = false) =>
  isLegacyAssetRelease(version)
    ? `Arko-${version}-${intel ? "x64" : "arm64"}.dmg`
    : `Arko-${version}${intel ? "-x86_64" : ""}.dmg`;
