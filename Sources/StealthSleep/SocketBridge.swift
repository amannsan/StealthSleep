import Foundation
import Darwin

/// Local Unix domain socket IPC (0600, current user only) allowing CLI commands
/// and emergency SSH unlock to communicate with the running menu bar app.
final class SocketBridge {
    static let socketPath: String = "/tmp/stealth-sleep-\(getuid()).sock"

    private var serverFD: Int32 = -1
    private var acceptQueue = DispatchQueue(label: "io.github.amannsan.StealthSleep.socket", qos: .utility)
    private var isRunning = false
    private var onCommand: ((String) -> String)?

    deinit {
        stopServer()
    }

    static func isAnotherInstanceRunning() -> Bool {
        return sendCommand("ping") == "pong"
    }

    func startServer(handler: @escaping (String) -> String) -> Bool {
        stopServer()
        self.onCommand = handler

        unlink(Self.socketPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }

        var nosigpipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(Self.socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            close(fd)
            return false
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dest in
                for i in 0..<pathBytes.count {
                    dest[i] = pathBytes[i]
                }
            }
        }

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindRes == 0 else {
            close(fd)
            return false
        }

        chmod(Self.socketPath, 0o600)

        guard listen(fd, 8) == 0 else {
            close(fd)
            unlink(Self.socketPath)
            return false
        }

        serverFD = fd
        isRunning = true

        acceptQueue.async { [weak self] in
            self?.acceptLoop()
        }
        return true
    }

    func stopServer() {
        isRunning = false
        if serverFD >= 0 {
            close(serverFD)
            serverFD = -1
        }
        unlink(Self.socketPath)
    }

    private func acceptLoop() {
        while isRunning && serverFD >= 0 {
            let clientFD = accept(serverFD, nil, nil)
            if clientFD < 0 {
                if !isRunning { break }
                continue
            }
            handleClient(clientFD)
        }
    }

    private func handleClient(_ clientFD: Int32) {
        defer { close(clientFD) }

        var nosigpipe: Int32 = 1
        setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))

        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var buf = [UInt8](repeating: 0, count: 1024)
        let n = read(clientFD, &buf, buf.count - 1)
        guard n > 0 else { return }

        let raw = String(bytes: buf[0..<n], encoding: .utf8) ?? ""
        let cmd = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        let response: String
        if cmd == "ping" {
            response = "pong"
        } else if let handler = onCommand {
            response = DispatchQueue.main.sync {
                handler(cmd)
            }
        } else {
            response = "error:no_handler"
        }

        let out = Array((response + "\n").utf8)
        out.withUnsafeBytes { rawBuf in
            if let base = rawBuf.baseAddress {
                _ = write(clientFD, base, rawBuf.count)
            }
        }
    }

    // MARK: - Client

    static func sendCommand(_ command: String, timeoutSeconds: Int = 2) -> String? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var nosigpipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))

        var tv = timeval(tv_sec: timeoutSeconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else { return nil }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dest in
                for i in 0..<pathBytes.count {
                    dest[i] = pathBytes[i]
                }
            }
        }

        let connRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connRes == 0 else { return nil }

        let payload = Array((command + "\n").utf8)
        let written = payload.withUnsafeBytes { rawBuf -> Int in
            guard let base = rawBuf.baseAddress else { return -1 }
            return write(fd, base, rawBuf.count)
        }
        guard written > 0 else { return nil }

        var responseData = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            responseData.append(contentsOf: buf[0..<n])
            if responseData.contains(0x0A) { break }
        }

        guard let text = String(data: responseData, encoding: .utf8) else { return nil }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
