export type WindowsArch = "x64" | "arm64";
export const windowsInstaller = (version: string, arch: WindowsArch) => `Arko-${version}-windows-${arch}-setup.exe`;
export const linuxTarball = (version: string) => `Arko-${version}-linux-x64.tar.xz`;
export const macDmg = (version: string, intel = false) => `Arko-${version}${intel ? "-x86_64" : ""}.dmg`;
