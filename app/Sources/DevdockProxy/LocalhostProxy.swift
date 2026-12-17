import Foundation
import NIOCore
import NIOPosix

/// A small reverse proxy for `http://<name>.localhost`.
///
/// Browsers resolve every `*.localhost` name to the loopback address on
/// their own (RFC 6761), so a request for `http://api.localhost` reaches this
/// proxy on 127.0.0.1 (or ::1). The proxy reads the request head, takes the
/// name from the `Host` header, looks up the current port in `RouteTable`
/// and from then on pipes raw bytes both ways. Because it works on bytes
/// after the first request, keep-alive, streaming responses, server-sent
/// events and WebSocket upgrades (hot reload) all pass through unchanged.
///
/// The proxy only listens on loopback addresses, so it is never reachable
/// from other machines.
public final class LocalhostProxy: @unchecked Sendable {
    public let routes: RouteTable

    private let group: MultiThreadedEventLoopGroup
    private let lock = NSLock()
    private var serverChannels: [Channel] = []
    public private(set) var port: Int?

    public enum ProxyError: Error, LocalizedError {
        case bindFailed(port: Int, underlying: String)

        public var errorDescription: String? {
            switch self {
            case let .bindFailed(port, underlying):
                return "The proxy couldn't listen on port \(port): \(underlying)"
            }
        }
    }

    public init(routes: RouteTable) {
        self.routes = routes
        self.group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    }

    deinit {
        stop()
        try? group.syncShutdownGracefully()
    }

    public var isRunning: Bool { lock.locked { !serverChannels.isEmpty } }

    /// Binds 127.0.0.1 (required) and ::1 (best effort). Blocking; call
    /// off the main thread. Restarts if already running.
    public func start(port: Int) throws {
        stop()
        let routes = self.routes
        let listenPort = port
        let bootstrap = ServerBootstrap(group: group)
            .serverChannelOption(ChannelOptions.backlog, value: 256)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(ChannelOptions.allowRemoteHalfClosure, value: true)
            .childChannelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandler(
                        RoutingHandler(routes: routes, proxyPort: listenPort))
                }
            }

        var bound: [Channel] = []
        do {
            bound.append(try bootstrap.bind(host: "127.0.0.1", port: port).wait())
        } catch {
            throw ProxyError.bindFailed(port: port, underlying: String(describing: error))
        }
        // Browsers may try ::1 first for *.localhost; missing IPv6 is not fatal.
        if let v6 = try? bootstrap.bind(host: "::1", port: port).wait() {
            bound.append(v6)
        }
        lock.locked {
            serverChannels = bound
            self.port = port
        }
    }

    public func stop() {
        let channels: [Channel] = lock.locked {
            let current = serverChannels
            serverChannels = []
            port = nil
            return current
        }
        for channel in channels {
            try? channel.close().wait()
        }
    }
}

/// Reads the first request head, picks the backend and joins the channels.
final class RoutingHandler: ChannelInboundHandler, RemovableChannelHandler {
    typealias InboundIn = ByteBuffer
    typealias OutboundOut = ByteBuffer

    /// Request heads larger than this are refused.
    static let maxHeadBytes = 32 * 1024

    private enum State {
        case readingHead
        case connecting
        case forwarding
        case failed
    }

    private let routes: RouteTable
    private let proxyPort: Int
    private var state = State.readingHead
    private var buffered: [UInt8] = []

    init(routes: RouteTable, proxyPort: Int) {
        self.routes = routes
        self.proxyPort = proxyPort
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var buffer = unwrapInboundIn(data)
        let bytes = buffer.readBytes(length: buffer.readableBytes) ?? []

        switch state {
        case .readingHead:
            buffered.append(contentsOf: bytes)
            if let end = HostRouting.endOfHead(in: buffered) {
                route(context: context, head: Array(buffered[..<end]))
            } else if buffered.count > Self.maxHeadBytes {
                respond(context: context, status: "431 Request Header Fields Too Large",
                        body: Self.page(title: "Request too large", message: "The request head is too large."))
            }
        case .connecting:
            // Bytes that arrive while we connect are sent after the head.
            buffered.append(contentsOf: bytes)
        case .forwarding, .failed:
            break
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }

    private func route(context: ChannelHandlerContext, head: [UInt8]) {
        let host = HostRouting.host(inHead: head)
        let snapshot = routes.snapshot
        guard let host, let name = HostRouting.routeName(forHost: host) else {
            respond(context: context, status: "200 OK", body: Self.indexPage(routes: snapshot, proxyPort: proxyPort))
            return
        }
        guard let port = snapshot[name] else {
            respond(context: context, status: "404 Not Found",
                    body: Self.page(title: "No server named \(name)",
                                    message: "Nothing in Devdock is named “\(name)”. Name a port in the Devdock menu bar app first.",
                                    routes: snapshot, proxyPort: proxyPort))
            return
        }
        state = .connecting
        connect(context: context, name: name, port: port, hosts: ["127.0.0.1", "::1"])
    }

    /// Tries each loopback address in turn: some dev servers (Node 17+
    /// resolving "localhost") listen on ::1 only.
    private func connect(context: ChannelHandlerContext, name: String, port: Int, hosts: [String]) {
        guard let host = hosts.first else {
            respond(context: context, status: "502 Bad Gateway",
                    body: Self.page(title: "\(name) isn't answering",
                                    message: "Devdock routes \(name).localhost to port \(port), but nothing accepted the connection. Is the dev server running?",
                                    routes: routes.snapshot, proxyPort: proxyPort))
            return
        }
        let loop = context.eventLoop
        ClientBootstrap(group: loop)
            .channelOption(ChannelOptions.allowRemoteHalfClosure, value: true)
            .connectTimeout(.seconds(3))
            .connect(host: host, port: port)
            .hop(to: loop)
            .whenComplete { result in
                switch result {
                case .success(let backend):
                    self.join(context: context, backend: backend)
                case .failure:
                    self.connect(context: context, name: name, port: port, hosts: Array(hosts.dropFirst()))
                }
            }
    }

    private func join(context: ChannelHandlerContext, backend: Channel) {
        guard context.channel.isActive else {
            backend.close(promise: nil)
            return
        }
        let (clientSide, backendSide) = GlueHandler.matchedPair()
        do {
            // Same event loop for both channels, so sync operations are safe.
            try backend.pipeline.syncOperations.addHandler(backendSide)
            // Added last, i.e. after this handler, which removes itself below.
            try context.pipeline.syncOperations.addHandler(clientSide)
        } catch {
            backend.close(promise: nil)
            context.close(promise: nil)
            return
        }
        var head = backend.allocator.buffer(capacity: buffered.count)
        head.writeBytes(buffered)
        buffered = []
        backend.writeAndFlush(head, promise: nil)
        state = .forwarding
        context.pipeline.removeHandler(self, promise: nil)
    }

    private func respond(context: ChannelHandlerContext, status: String, body: String) {
        state = .failed
        let bodyBytes = Array(body.utf8)
        let head = "HTTP/1.1 \(status)\r\n"
            + "Content-Type: text/html; charset=utf-8\r\n"
            + "Content-Length: \(bodyBytes.count)\r\n"
            + "Cache-Control: no-store\r\n"
            + "Connection: close\r\n\r\n"
        var out = context.channel.allocator.buffer(capacity: head.utf8.count + bodyBytes.count)
        out.writeString(head)
        out.writeBytes(bodyBytes)
        context.writeAndFlush(wrapOutboundOut(out)).whenComplete { _ in
            context.close(promise: nil)
        }
    }

    // MARK: Pages

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func indexPage(routes: [String: Int], proxyPort: Int) -> String {
        page(title: "Devdock proxy", message: "Named local servers on this Mac:", routes: routes, proxyPort: proxyPort)
    }

    static func page(title: String, message: String, routes: [String: Int]? = nil, proxyPort: Int = 80) -> String {
        let suffix = proxyPort == 80 ? "" : ":\(proxyPort)"
        var list = ""
        if let routes {
            if routes.isEmpty {
                list = "<p>No names yet.</p>"
            } else {
                list = "<ul>" + routes.sorted { $0.key < $1.key }.map { name, port in
                    let n = escape(name)
                    return "<li><a href=\"http://\(n).localhost\(suffix)/\">\(n).localhost</a> &rarr; port \(port)</li>"
                }.joined() + "</ul>"
            }
        }
        return """
        <!doctype html><html><head><meta charset="utf-8"><title>\(escape(title))</title>
        <style>body{font:15px -apple-system,system-ui,sans-serif;max-width:560px;margin:15vh auto;padding:0 20px;color:#1c1c1e}
        @media(prefers-color-scheme:dark){body{background:#111;color:#eee}a{color:#7cc4ff}}h1{font-size:20px}</style>
        </head><body><h1>\(escape(title))</h1><p>\(escape(message))</p>\(list)</body></html>
        """
    }
}

extension NSLock {
    fileprivate func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
