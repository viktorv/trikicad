import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Stands in for SolidCraft's control channel: takes lines and answers each one.
final class Server {
    private let listener: Int32
    let port: UInt16
    private let lock = NSLock()
    private var received = [[String:Any]]()
    private var client: Int32 = -1
    var delay = 0.0
    var answer = "{\"ok\":true,\"result\":{}}"
    init() {
        #if canImport(Darwin)
        let stream = SOCK_STREAM
        #else
        let stream = Int32(SOCK_STREAM.rawValue)
        #endif
        let fd = socket(AF_INET,stream,0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to:&address) { $0.withMemoryRebound(to:sockaddr.self,capacity:1) {
            precondition(bind(fd,$0,length) == 0 && listen(fd,4) == 0)
            precondition(getsockname(fd,$0,&length) == 0)
        } }
        listener = fd
        port = UInt16(bigEndian:address.sin_port)
        Thread.detachNewThread { self.serve() }
    }
    private func serve() {
        while true {
            let fd = accept(listener,nil,nil)
            if fd < 0 { return }
            lock.lock(); client = fd; lock.unlock()
            var buffer = [UInt8](), chunk = [UInt8](repeating:0,count:4096)
            while true {
                let count = read(fd,&chunk,chunk.count)
                if count <= 0 { break }
                buffer += chunk[0..<count]
                while let end = buffer.firstIndex(of:10) {
                    let line = Data(buffer[..<end]); buffer.removeSubrange(...end)
                    let request = (try? JSONSerialization.jsonObject(with:line)) as? [String:Any] ?? [:]
                    lock.lock(); received.append(request); lock.unlock()
                    if delay > 0 { Thread.sleep(forTimeInterval:delay) }
                    let reply = Array((answer+"\n").utf8)
                    #if canImport(Darwin)
                    var quiet: Int32 = 1
                    setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&quiet,socklen_t(MemoryLayout<Int32>.size))
                    let flags: Int32 = 0
                    #else
                    let flags = Int32(MSG_NOSIGNAL)
                    #endif
                    _ = reply.withUnsafeBytes { send(fd,$0.baseAddress,$0.count,flags) }
                }
            }
            close(fd)
        }
    }
    var requests: [[String:Any]] { lock.lock(); defer { lock.unlock() }; return received }
    func hangUp() { lock.lock(); shutdown(client,2); lock.unlock() }
}

func channelTests() throws {
    let directory = URL(fileURLWithPath:NSTemporaryDirectory()).appendingPathComponent("palm-control-"+UUID().uuidString)
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    let control = SolidControl(directory:directory)
    precondition(!control.answers(),"an answer with no SolidCraft")
    control.look(yaw:1,pitch:0,roll:0) // nothing to talk to: must not hang or crash
    control.settle()

    let server = Server()
    try "\(server.port)\n".write(to:directory.appendingPathComponent("current.port"),atomically:true,encoding:.utf8)
    try "0123abcd\n".write(to:directory.appendingPathComponent("\(server.port).token"),atomically:true,encoding:.utf8)
    control.pause = 0 // no waiting between attempts in the test
    precondition(control.answers(),"no answer: \(control.problem ?? "")")
    precondition((server.requests[0]["params"] as? [String:Any])?.isEmpty == true,"asking must not move the view")
    func wait(_ what: String,_ done: () -> Bool) {
        let start = Date()
        while !done() { precondition(Date().timeIntervalSince(start) < 3,"never "+what); Thread.sleep(forTimeInterval:0.005) }
    }
    func angles(_ r: [String:Any]) -> [Double] {
        let p = r["params"] as? [String:Any] ?? [:]
        return ["yaw","pitch","roll"].map { (p[$0] as? NSNumber)?.doubleValue ?? .nan }
    }
    control.look(yaw:0.5,pitch:2,roll:-0.25)
    wait("sent the view") { server.requests.count == 2 }
    let first = server.requests[1]
    precondition(first["method"] as? String == "ui.camera" && first["token"] as? String == "0123abcd" && first["id"] != nil,"\(first)")
    precondition(angles(first)[0] == 0.5 && angles(first)[2] == -0.25 && abs(angles(first)[1] - .pi/2) < 1e-6 && angles(first)[1] <= .pi/2,
                 "SolidCraft refuses a tilt past straight down: \(angles(first))")

    // While SolidCraft is busy only the latest view waits.
    server.delay = 0.05
    for i in 1...40 { control.look(yaw:Double(i)/100,pitch:0,roll:0); Thread.sleep(forTimeInterval:0.002) }
    wait("sent the last view") { angles(server.requests.last!)[0] == 0.4 }
    precondition(server.requests.count < 13,"queued \(server.requests.count) views behind a busy SolidCraft")
    server.delay = 0
    control.settle()

    // A SolidCraft too busy to answer does not hold the app up.
    server.delay = 1
    let asked = Date()
    precondition(!control.answers() && Date().timeIntervalSince(asked) < 1,"waited \(Date().timeIntervalSince(asked)) s")
    server.delay = 0
    Thread.sleep(forTimeInterval:1.1)
    precondition(control.answers())

    // It connects again after the line drops.
    server.hangUp()
    Thread.sleep(forTimeInterval:0.05)
    let before = server.requests.count
    control.look(yaw:0.7,pitch:0,roll:0); control.settle()
    control.look(yaw:0.8,pitch:0,roll:0)
    wait("reconnected") { server.requests.count > before && angles(server.requests.last!)[0] == 0.8 }
    control.settle()

    // A refusal is told.
    server.answer = "{\"ok\":false,\"error\":\"unauthorized: no\"}"
    control.look(yaw:0.9,pitch:0,roll:0); control.settle()
    precondition(control.problem == "unauthorized: no","\(control.problem ?? "nothing")")
    precondition(!control.answers(),"a refusal taken for an answer")
    server.answer = "{\"ok\":false,\"error\":{\"code\":\"busy\",\"message\":\"later\"}}"
    control.look(yaw:0.9,pitch:0,roll:0); control.settle()
    precondition(control.problem == "later","\(control.problem ?? "nothing")")
    server.answer = "{\"ok\":true,\"result\":{}}"
    control.look(yaw:1,pitch:0,roll:0); control.settle()
    precondition(control.problem == nil)
    #if canImport(Network)
    // What is meant for one app's view does not move the other's.
    try bridgeTests()
    #endif

    // Files left behind by a SolidCraft that has quit.
    try "1\n".write(to:directory.appendingPathComponent("current.port"),atomically:true,encoding:.utf8)
    try "0123abcd\n".write(to:directory.appendingPathComponent("1.token"),atomically:true,encoding:.utf8)
    precondition(!SolidControl(directory:directory).answers())
    print("PASS channel: token, view, tilt limit, latest wins, reconnect, refusal")
}

#if canImport(Network)
/// Connects as SolidCraft and as the Blender add-on do, and collects what each is told.
func bridgeTests() throws {
    let port: UInt16 = 18765
    let bridge = Bridge(port:port)
    bridge.start()
    func spin(_ seconds: Double) { RunLoop.main.run(until:Date().addingTimeInterval(seconds)) }
    func client(_ app: String) -> Int32 {
        let fd = socket(AF_INET,SOCK_STREAM,0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let joined = withUnsafePointer(to:&address) { $0.withMemoryRebound(to:sockaddr.self,capacity:1) {
            connect(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size))
        } }
        precondition(joined == 0,"no bridge")
        let hello = "{\"t\":\"hello\",\"app\":\"\(app)\"}\n"
        _ = hello.withCString { send(fd,$0,strlen($0),0) }
        var patience = timeval(tv_sec:0,tv_usec:100_000)
        setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&patience,socklen_t(MemoryLayout<timeval>.size))
        return fd
    }
    func heard(_ fd: Int32) -> String {
        var all = [UInt8](), chunk = [UInt8](repeating:0,count:4096)
        while case let count = recv(fd,&chunk,chunk.count,0), count > 0 { all += chunk[0..<count] }
        return String(decoding:all,as:UTF8.self)
    }
    spin(0.3)
    let solid = client("solidcraft"), blender = client("blender")
    spin(0.3)
    precondition(bridge.connected == ["solidcraft","blender"],"\(bridge.connected) \(bridge.status)")
    _ = heard(solid); _ = heard(blender)
    bridge.send(["t":"zoom","d":1],to:"blender")
    bridge.send(["t":"zoom","d":2],to:"solidcraft")
    spin(0.3)
    let s = heard(solid), b = heard(blender)
    precondition(b.contains("\"d\":1") && !b.contains("\"d\":2") && s.contains("\"d\":2") && !s.contains("\"d\":1"),"solid \(s) blender \(b)")
    close(blender); spin(0.3)
    precondition(bridge.connected == ["solidcraft"] && bridge.status == "SolidCraft connected",bridge.status)
    close(solid); spin(0.3)
    print("PASS bridge: two apps, each told its own")
}
#endif
