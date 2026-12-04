import AppKit
import CryptoKit
import Foundation
import WebKit
import ArkoBrowserCore

/// Flipped NSView so Chromium / BrowserManager top-left `{x, y, width, height}` coordinates map 1:1.
final class FlippedCompositorView: NSView {
    override var isFlipped: Bool { true }
}

/// Deterministic UUID v5-style generator mapping Arko profile partition strings (`persist:profile-work`)
/// to isolated macOS `WKWebsiteDataStore(forIdentifier:)` instances.
enum PartitionStoreIdentifier {
    static func uuid(for partition: String) -> UUID {
        let digest = SHA256.hash(data: Data(("arko-partition:" + partition).utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let tuple: uuid_t = (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        )
        return UUID(uuid: tuple)
    }

    @MainActor
    static func dataStore(for partition: String) -> WKWebsiteDataStore {
        let lower = partition.lowercased()
        if lower.contains("incognito") || lower.contains("ephemeral") || (!lower.starts(with: "persist:") && lower != "default") {
            return .nonPersistent()
        }
        return WKWebsiteDataStore(forIdentifier: uuid(for: partition))
    }
}

/// Manages the stdio JSON-RPC pipe between Swift 6 AppKit Compositor and `arko-engine-daemon.cjs`.
@MainActor
final class EngineDaemonProcess: NSObject {
    private static let rpcPrefix = "@@ARKO_RPC@@"

    private var process: Process?
    private var stdinHandle: FileHandle?
    private var readBuffer = Data()
    private var nextInvokeReqId: Int = 1
    private var pendingInvokes: [Int: (Result<Any?, Error>) -> Void] = [:]

    var onDaemonCommand: (([String: Any]) -> Void)?

    func launch(
        nodeBinaryPath: String,
        daemonScriptPath: String,
        appRootPath: String,
        appVersion: String,
        isPackaged: Bool,
        isDefaultHttp: Bool,
        isDefaultHttps: Bool
    ) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: nodeBinaryPath)
        proc.arguments = [daemonScriptPath]
        proc.currentDirectoryURL = URL(fileURLWithPath: appRootPath)

        var env = ProcessInfo.processInfo.environment
        env["ARKO_APP_ROOT"] = appRootPath
        env["ARKO_APP_VERSION"] = appVersion
        env["ARKO_NATIVE_PACKAGED"] = isPackaged ? "1" : "0"
        env["ARKO_DEFAULT_HTTP"] = isDefaultHttp ? "1" : "0"
        env["ARKO_DEFAULT_HTTPS"] = isDefaultHttps ? "1" : "0"
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        self.stdinHandle = inPipe.fileHandleForWriting
        self.process = proc

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            Task { @MainActor [weak self] in
                self?.consumeStdoutChunk(chunk)
            }
        }

        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty, let text = String(data: chunk, encoding: .utf8) else { return }
            fputs(text, stderr)
        }

        proc.terminationHandler = { _ in
            Task { @MainActor in
                NSApplication.shared.terminate(nil)
            }
        }

        try proc.run()
    }

    func terminate() {
        if let proc = process, proc.isRunning {
            sendFrame(["type": "window-closed", "wcId": 1])
            proc.terminate()
        }
        process = nil
    }

    func sendFrame(_ dict: [String: Any]) {
        guard let stdinHandle,
              let data = try? JSONSerialization.data(withJSONObject: dict)
        else { return }
        var line = data
        line.append(0x0A)
        try? stdinHandle.write(contentsOf: line)
    }

    func invokeIpc(wcId: Int, channel: String, args: [Any], completion: @escaping (Result<Any?, Error>) -> Void) {
        let reqId = nextInvokeReqId
        nextInvokeReqId += 1
        pendingInvokes[reqId] = completion
        sendFrame([
            "type": "ipc-invoke",
            "reqId": reqId,
            "wcId": wcId,
            "channel": channel,
            "args": args
        ])
    }

    private func consumeStdoutChunk(_ chunk: Data) {
        readBuffer.append(chunk)
        while let newlineIdx = readBuffer.firstIndex(of: 0x0A) {
            let lineData = readBuffer.subdata(in: 0..<newlineIdx)
            readBuffer.removeSubrange(0...newlineIdx)
            guard let lineStr = String(data: lineData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  lineStr.hasPrefix(Self.rpcPrefix)
            else { continue }

            let jsonSlice = String(lineStr.dropFirst(Self.rpcPrefix.count))
            guard let jsonData = jsonSlice.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any]
            else { continue }

            if (obj["type"] as? String) == "ipc-reply", let reqId = obj["reqId"] as? Int {
                if let cb = pendingInvokes.removeValue(forKey: reqId) {
                    if (obj["ok"] as? Bool) == false {
                        let msg = (obj["error"] as? String) ?? "IPC invoke error"
                        cb(.failure(NSError(domain: "ArkoIPC", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])))
                    } else {
                        cb(.success(obj["result"]))
                    }
                }
                continue
            }

            onDaemonCommand?(obj)
        }
    }
}
