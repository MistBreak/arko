// Minimal deterministic Electron API stub for Node-based unit tests
export const safeStorage = {
  isEncryptionAvailable: () => true,
  encryptString: (plain: string) => Buffer.from(`mock-keychain:${plain}`, 'utf-8'),
  decryptString: (buf: Buffer) => {
    const str = buf.toString('utf-8')
    if (!str.startsWith('mock-keychain:')) {
      throw new Error('Invalid mock ciphertext')
    }
    return str.slice('mock-keychain:'.length)
  }
}

export const nativeImage = {
  createFromBuffer: () => ({
    isEmpty: () => true,
    getSize: () => ({ width: 0, height: 0 }),
    resize: () => ({ toPNG: () => Buffer.alloc(0) }),
    toPNG: () => Buffer.alloc(0)
  }),
  createFromPath: () => ({
    isEmpty: () => true
  })
}

let mockUserDataDir = '/tmp/arko-test-userData'
export function __setMockUserDataDir(dir: string): void {
  mockUserDataDir = dir
}

export const app = {
  getVersion: () => '0.3.1',
  getPath: (name: string) => (name === 'userData' ? mockUserDataDir : `/tmp/arko-test-${name}`),
  isPackaged: false,
  isDefaultProtocolClient: () => false,
  setAsDefaultProtocolClient: () => true
}

export const dialog = {
  showMessageBox: async () => ({ response: 2 })
}

export const shell = {
  openExternal: async () => {},
  showItemInFolder: () => {},
  openPath: async () => ''
}

export class BrowserWindow {}

export const net = {
  fetch: async () => {
    throw new Error('net.fetch is not available in unit tests')
  }
}
