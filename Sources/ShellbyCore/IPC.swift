import Foundation

/// Evento que `shellbyctl` (hooks y HUD) envía a la app por el socket datagram.
public struct ShellbyEvent: Codable, Equatable {
    public enum Kind: String, Codable {
        case sessionStart = "session-start"
        case prompt                       // UserPromptSubmit → trabajando
        case tool                         // PostToolUse → sigue trabajando (tras aprobar un permiso)
        case permission                   // PermissionRequest → esperando permiso
        case notification                 // Notification (idle o permiso)
        case stop                         // Stop → turno terminado
        case sessionEnd = "session-end"
        case hud                          // statusLine: contexto, modelo, coste
    }

    public var tab: String
    public var kind: Kind
    public var sessionId: String?
    public var cwd: String?
    public var message: String?
    public var notificationType: String?
    public var contextPercent: Double?
    public var model: String?
    public var costUSD: Double?

    public init(tab: String, kind: Kind, sessionId: String? = nil, cwd: String? = nil, message: String? = nil,
                notificationType: String? = nil, contextPercent: Double? = nil, model: String? = nil, costUSD: Double? = nil) {
        self.tab = tab
        self.kind = kind
        self.sessionId = sessionId
        self.cwd = cwd
        self.message = message
        self.notificationType = notificationType
        self.contextPercent = contextPercent
        self.model = model
        self.costUSD = costUSD
    }
}

public enum IPC {
    /// Máximo seguro para datagramas AF_UNIX en macOS (net.local.dgram.maxdgram = 2048).
    public static let maxDatagram = 2000

    private static func makeAddress(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return addr
    }

    /// Envío "dispara y olvida": si la app no está abierta, no pasa nada.
    @discardableResult
    public static func send(_ event: ShellbyEvent, to path: String = Paths.socketPath) -> Bool {
        var event = event
        if let m = event.message, m.utf8.count > 600 { event.message = String(m.prefix(300)) + "…" }
        guard let data = try? JSONEncoder().encode(event), data.count <= maxDatagram,
              var addr = makeAddress(path) else { return false }
        let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let sent = data.withUnsafeBytes { buf in
            withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, buf.baseAddress, buf.count, 0, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
        }
        return sent == data.count
    }

    /// Servidor: llama a `handler` en `queue` por cada evento recibido.
    public final class Listener {
        private let fd: Int32
        private let source: DispatchSourceRead
        public let path: String

        public init?(path: String = Paths.socketPath, queue: DispatchQueue = .main, handler: @escaping (ShellbyEvent) -> Void) {
            Paths.ensureDir((path as NSString).deletingLastPathComponent)
            unlink(path)
            guard var addr = IPC.makeAddress(path) else { return nil }
            let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
            guard fd >= 0 else { return nil }
            let ok = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
                }
            }
            guard ok else { close(fd); return nil }
            chmod(path, 0o600)
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

            self.fd = fd
            self.path = path
            self.source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setEventHandler {
                var buf = [UInt8](repeating: 0, count: 4096)
                while true {
                    let n = recv(fd, &buf, buf.count, 0)
                    if n <= 0 { break }
                    if let ev = try? JSONDecoder().decode(ShellbyEvent.self, from: Data(buf[0..<n])) {
                        handler(ev)
                    }
                }
            }
            source.setCancelHandler { close(fd); unlink(path) }
            source.resume()
        }

        deinit { source.cancel() }
    }
}
