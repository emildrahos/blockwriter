import Foundation

/// The Unix socket between the helper (which Claude Desktop starts) and the sandboxed app.
/// It lives in the app's container; only the same user gets in. One line of JSON each way
/// per connection.
public enum LinkSocket {
    static let maximumMessage = 16 << 20

    /// The socket's path for the helper, which runs outside the sandbox. (`HOME` may be set to anything.)
    public static func path(bundleID: String) -> String {
        let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir }.map { String(cString: $0) } ?? NSHomeDirectory()
        return home + "/Library/Containers/\(bundleID)/Data/" + fileName
    }

    public static let fileName = "claude.sock"

    static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }   // 104 on macOS
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    static func with<T>(_ address: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    static func configure(_ fd: Int32, timeout seconds: Int) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var time = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
    }

    static func connect(_ path: String, timeout: Int) -> Int32? {
        guard let address = address(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        configure(fd, timeout: timeout)
        guard with(address, { Darwin.connect(fd, $0, $1) }) == 0 else { close(fd); return nil }
        return fd
    }

    /// Everything up to a newline; `nil` on error, timeout, an early end or an oversized message.
    static func readLine(_ fd: Int32) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 << 10)
        while data.count <= maximumMessage {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            if let end = buffer[0..<count].firstIndex(of: 0x0A) {
                data.append(contentsOf: buffer[0..<end])
                return data
            }
            data.append(contentsOf: buffer[0..<count])
        }
        return nil
    }

    @discardableResult
    static func writeLine(_ data: Data, to fd: Int32) -> Bool {
        let line = [UInt8](data) + [0x0A]
        var sent = 0
        while sent < line.count {
            let count = line[sent...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return false }
            sent += count
        }
        return true
    }

    /// Sends a call to the app and waits for the answer. `nil` = the app isn't running,
    /// access is off, or it didn't answer.
    public static func send(_ call: ToolCall, to path: String, timeout: Int = 20) -> ToolReply? {
        guard let line = try? JSONEncoder().encode(call), let fd = connect(path, timeout: timeout) else { return nil }
        defer { close(fd) }
        guard writeLine(line, to: fd), let answer = readLine(fd) else { return nil }
        return try? JSONDecoder().decode(ToolReply.self, from: answer)
    }
}

/// The app's end of the socket.
public final class LinkListener: @unchecked Sendable {          // `source` is only set in init
    public enum Failure: Error, Equatable {
        /// Another running copy of the app already listens there.
        case inUse
        case pathTooLong
        case system(Int32)
    }

    private let source: any DispatchSourceRead
    private let queue = DispatchQueue(label: "blockwriter.claude-link", attributes: .concurrent)

    public init(path: String, handler: @escaping @Sendable (ToolCall) async -> ToolReply) throws(Failure) {
        guard let address = LinkSocket.address(path) else { throw .pathTooLong }
        if let other = LinkSocket.connect(path, timeout: 1) { close(other); throw .inUse }
        unlink(path)                                            // left behind by a crash
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw .system(errno) }
        guard LinkSocket.with(address, { bind(fd, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else {
            let code = errno
            close(fd)
            throw .system(code)
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)

        let queue = queue
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler {
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            var user = uid_t(), group = gid_t()
            guard getpeereid(client, &user, &group) == 0, user == getuid() else { close(client); return }
            _ = fcntl(client, F_SETFL, 0)
            LinkSocket.configure(client, timeout: 5)
            queue.async {                                       // a slow client must not hold up others
                guard let line = LinkSocket.readLine(client),
                      let call = try? JSONDecoder().decode(ToolCall.self, from: line) else { close(client); return }
                Task {
                    let reply = await handler(call)
                    if let data = try? JSONEncoder().encode(reply) { LinkSocket.writeLine(data, to: client) }
                    close(client)
                }
            }
        }
        source.setCancelHandler { close(fd) }
        self.path = path
        source.resume()
    }

    private let path: String

    public func stop() {
        guard !source.isCancelled else { return }
        unlink(path)
        source.cancel()
    }

    deinit { stop() }
}
