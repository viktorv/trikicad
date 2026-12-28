import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Sets SolidCraft's view over its control channel, the one its agent tools use. SolidCraft takes
/// a camera there at once, however fast it changes. The channel is SolidCraft's setting
/// "Agents through MCP". Its token opens all of SolidCraft, so it is read only to talk to
/// 127.0.0.1, never kept elsewhere or shown, and only the view is asked for.
final class SolidControl {
    private let directory: URL
    private let queue = DispatchQueue(label:"palm.solidcraft.control")
    private let lock = NSLock()
    // Guarded by the lock.
    private var latest: [String:Double]?
    private var sending = false
    private var refusal: String?
    // Used on the queue only.
    private var line: Int32 = -1
    private var token = ""
    private var number = 0
    private var rest = Date.distantPast
    /// Seconds between attempts to connect.
    var pause = 1.0
    /// What SolidCraft said when it last refused.
    var problem: String? { lock.lock(); defer { lock.unlock() }; return refusal }

    init(directory: URL = URL(fileURLWithPath:NSHomeDirectory()).appendingPathComponent("Library/Application Support/SolidCraft/control")) {
        self.directory = directory
    }
    /// Whether SolidCraft takes requests now. Asks for the view, which moves nothing.
    func answers() -> Bool {
        queue.sync { rest = .distantPast; return request([:]) }
    }
    /// Sets the view: radians of yaw, pitch and roll. While SolidCraft is busy only the latest waits.
    func look(yaw: Double, pitch: Double, roll: Double) {
        let most = Double.pi/2-1e-6 // it refuses a pitch past straight down
        lock.lock(); defer { lock.unlock() }
        latest = ["yaw":yaw,"pitch":max(-most,min(most,pitch)),"roll":roll]
        guard !sending else { return }
        sending = true
        queue.async { [weak self] in self?.drain() }
    }
    /// Waits for what has been asked to be sent.
    func settle() { queue.sync {} }

    private func drain() {
        while true {
            lock.lock()
            let view = latest
            latest = nil
            if view == nil { sending = false }
            lock.unlock()
            guard let view else { return }
            _ = request(view)
        }
    }
    private func request(_ params: [String:Double]) -> Bool {
        // A line left from before may be dead, for instance after SolidCraft was restarted.
        let old = line >= 0
        if let ok = exchange(params) { return ok }
        if old, let ok = exchange(params) { return ok }
        return false
    }
    /// Nil if the line was dead, so asking once more may help. A SolidCraft too busy to answer
    /// is not asked twice.
    private func exchange(_ params: [String:Double]) -> Bool? {
        if line < 0 && !connectLine() { return nil }
        number += 1
        let message: [String:Any] = ["id":number,"method":"ui.camera","params":params,"token":token]
        guard var packet = try? JSONSerialization.data(withJSONObject:message) else { return nil }
        packet.append(10)
        #if canImport(Darwin)
        let flags: Int32 = 0
        #else
        let flags = Int32(MSG_NOSIGNAL)
        #endif
        let sent = packet.withUnsafeBytes { send(line,$0.baseAddress,$0.count,flags) }
        var reply = [UInt8](), chunk = [UInt8](repeating:0,count:4096), late = false
        while sent == packet.count && !reply.contains(10) && reply.count < 1<<20 {
            let count = recv(line,&chunk,chunk.count,0)
            if count <= 0 { late = count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK); break }
            reply += chunk[0..<count]
        }
        guard let end = reply.firstIndex(of:10),
              let answer = (try? JSONSerialization.jsonObject(with:Data(reply[..<end]))) as? [String:Any] else {
            hangUp(); return late ? false : nil
        }
        let ok = answer["ok"] as? Bool == true
        let said = answer["error"] as? String ?? (answer["error"] as? [String:Any])?["message"] as? String
        lock.lock(); refusal = ok ? nil : said ?? "refused"; lock.unlock()
        if !ok { hangUp() } // the port and token are read again next time
        return ok
    }
    private func connectLine() -> Bool {
        guard Date() >= rest else { return false }
        rest = Date().addingTimeInterval(pause)
        func read(_ name: String) -> String? {
            (try? String(contentsOf:directory.appendingPathComponent(name),encoding:.utf8))?.trimmingCharacters(in:.whitespacesAndNewlines)
        }
        guard let port = read("current.port").flatMap({ UInt16($0) }), let secret = read("\(port).token") else { return false }
        #if canImport(Darwin)
        let fd = socket(AF_INET,SOCK_STREAM,0)
        #else
        let fd = socket(AF_INET,Int32(SOCK_STREAM.rawValue),0)
        #endif
        guard fd >= 0 else { return false }
        var patience = timeval(tv_sec:0,tv_usec:500_000)
        setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&patience,socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&patience,socklen_t(MemoryLayout<timeval>.size))
        #if canImport(Darwin)
        var quiet: Int32 = 1 // a closed line is an error, not a signal that ends the app
        setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&quiet,socklen_t(MemoryLayout<Int32>.size))
        #endif
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let joined = withUnsafePointer(to:&address) { $0.withMemoryRebound(to:sockaddr.self,capacity:1) {
            connect(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size))
        } }
        guard joined == 0 else { close(fd); return false }
        line = fd; token = secret; rest = .distantPast
        return true
    }
    private func hangUp() {
        if line >= 0 { close(line) }
        line = -1; token = ""
    }
}
