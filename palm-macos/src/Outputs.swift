import AppKit
import Network
import ApplicationServices

enum Mode: String, CaseIterable {
    case automatic = "Авто"
    case cad = "SolidCraft"
    case sculpt = "SculptForge"
    case edit = "Монтаж"
    case chat = "AI-чат"
    case monitor = "Монитор"
    static func forApp(_ id: String) -> Mode {
        let key = id.lowercased()
        if key == "io.tangencylabs.solidcraft" { return .cad }
        if key == "org.sculptforge.sculptforge" { return .sculpt }
        if ["com.lemon.lvoverseas","com.apple.finalcut","com.blackmagic-design.davinciresolve","com.blackmagic-design.davinciresolvelite"].contains(key) || key.hasPrefix("com.adobe.premierepro") { return .edit }
        if ["com.openai.codex","com.openai.chat","com.anthropic.claudefordesktop","com.openai.chatgpt"].contains(key) { return .chat }
        return .monitor
    }
    var explanation: String {
        switch self {
        case .automatic: return "Профиль следует за активным приложением."
        case .cad: return "Наклон — орбита · поворот — зум · клик — панорама · удержание 0,8 с — вписать"
        case .sculpt: return "Курсор над моделью. Наклон — правая протяжка · поворот — зум."
        case .edit: return "Выдели таймлайн. Поворот — ← / → · клик — пробел · наклон вбок — перемотка."
        case .chat: return "Поворот или наклон — прокрутка · клик — начать или закончить диктовку Handy."
        case .monitor: return "Проверка движений без отправки команд."
        }
    }
}

final class Bridge {
    private var listener: NWListener?
    private var clients = [ObjectIdentifier:NWConnection]()
    private var ready = Set<ObjectIdentifier>()
    private(set) var status = "Ожидаю SolidCraft"
    var pan = false
    func start() {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:8765)
        do {
            let server = try NWListener(using:parameters)
            listener = server
            server.stateUpdateHandler = { [weak self] state in
                if case .failed = state { self?.status = "Порт 8765 занят. Останови старый драйвер." }
            }
            server.newConnectionHandler = { [weak self] client in
                guard let self else { return }
                let id = ObjectIdentifier(client)
                self.clients[id] = client
                client.start(queue:.main)
                self.receive(client, Data())
                DispatchQueue.main.asyncAfter(deadline:.now()+4) { [weak self] in
                    if self?.ready.contains(id) != true { self?.drop(client) }
                }
            }
            server.start(queue:.main)
        } catch { status = error.localizedDescription }
    }
    private func drop(_ client:NWConnection) {
        let id = ObjectIdentifier(client)
        clients[id] = nil
        ready.remove(id)
        client.cancel()
        if ready.isEmpty { status = "Ожидаю SolidCraft · 8765" }
    }
    private func receive(_ client:NWConnection,_ pending:Data) {
        client.receive(minimumIncompleteLength:1,maximumLength:4096) { [weak self] data,_,end,error in
            guard let self else { return }
            guard !end, error == nil, let data else { self.drop(client); return }
            let id = ObjectIdentifier(client)
            if !self.ready.contains(id) {
                let buffer = pending+data
                if buffer.count > 4096 { self.drop(client); return }
                guard let lf = buffer.firstIndex(of:10) else { self.receive(client,buffer); return }
                guard let hello = try? JSONSerialization.jsonObject(with:buffer.prefix(upTo:lf)) as? [String:Any],
                      hello["t"] as? String == "hello", hello["app"] as? String == "solidcraft" else {
                    self.drop(client); return
                }
                self.ready.insert(id)
                self.status = "SolidCraft подключён"
                self.write(["t":"hello","server":"TrikiCAD","device":"Triki"],to:client)
                self.write(["t":"mode","mode":"pan","on":self.pan],to:client)
            }
            self.receive(client,Data())
        }
    }
    private func write(_ message:[String:Any],to client:NWConnection) {
        guard var packet = try? JSONSerialization.data(withJSONObject:message) else { return }
        packet.append(10)
        client.send(content:packet,completion:.contentProcessed { [weak self] error in
            if error != nil { self?.drop(client) }
        })
    }
    func send(_ message:[String:Any]) {
        for id in ready { if let client = clients[id] { write(message,to:client) } }
    }
}

final class Outputs {
    let bridge = Bridge()
    var jog = Jog()
    var wheel = 0.0
    var remainder = SIMD2<Double>.zero
    var lastVoice = -10.0
    var lastTurn = -10.0
    func reset() { pointer = Pointer(); jog = Jog(); wheel = 0; remainder = .zero; lastTurn = -10 }
    func dictate() -> String {
        let now = ProcessInfo.processInfo.systemUptime
        guard now-lastVoice > 0.55 else { return "Подожди полсекунды" }
        lastVoice = now
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier:"com.pais.handy").first,
              let url = app.executableURL else { return "Запусти Handy и выбери поле ввода" }
        let task = Process()
        task.executableURL = url
        task.arguments = ["--toggle-transcription"]
        do { try task.run(); return "Команда диктовки передана Handy" }
        catch { return "Handy · "+error.localizedDescription }
    }
    private func key(_ code:CGKeyCode, pid:pid_t, flags:CGEventFlags = []) {
        for down in [true,false] {
            let event = CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)
            event?.flags = flags
            event?.postToPid(pid)
        }
    }
    private func scroll(_ value:Double) {
        wheel += value
        let amount = Int32(wheel)
        if amount == 0 { return }
        wheel -= Double(amount)
        // Scrolling and dragging go through the window server, as a mouse's do:
        // posted to a process they are often lost.
        let event = CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,wheel1:amount,wheel2:0,wheel3:0)
        if let point = CGEvent(source:nil)?.location { event?.location = point }
        event?.post(tap:.cgSessionEventTap)
    }
    private func drag(_ delta:SIMD2<Double>) {
        remainder += delta
        let dx = Int64(remainder.x), dy = Int64(remainder.y)
        guard dx != 0 || dy != 0, let start = CGEvent(source:nil)?.location else { return }
        remainder -= SIMD2(Double(dx),Double(dy))
        let end = CGPoint(x:start.x+Double(dx),y:start.y+Double(dy))
        func mouse(_ type:CGEventType,_ point:CGPoint,_ x:Int64=0,_ y:Int64=0) {
            let event = CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:point,mouseButton:.right)
            event?.flags = []
            event?.setIntegerValueField(.mouseEventDeltaX,value:x)
            event?.setIntegerValueField(.mouseEventDeltaY,value:y)
            event?.setIntegerValueField(.mouseEventClickState,value:1)
            event?.post(tap:.cgSessionEventTap)
        }
        mouse(.rightMouseDown,start)
        let length = hypot(Double(dx),Double(dy))
        if length < 6 {
            let x = Int64((Double(dx)*7/length).rounded()), y = Int64((Double(dy)*7/length).rounded())
            mouse(.rightMouseDragged,CGPoint(x:start.x+Double(x),y:start.y+Double(y)),x,y)
            mouse(.rightMouseDragged,end,dx-x,dy-y)
        } else { mouse(.rightMouseDragged,end,dx,dy) }
        mouse(.rightMouseUp,end)
        mouse(.mouseMoved,start)
    }
    var pointer = Pointer()
    func setPan(_ pan:Bool) {
        if bridge.pan != pan {
            bridge.pan = pan
            bridge.send(["t":"mode","mode":"pan","on":pan])
        }
    }
    /// The view a stone in the hand starts from.
    func front() { bridge.send(["t":"view","name":"front"]) }
    /// Turns the view by so many points, as the stone in the hand turns: orbit right and down, roll clockwise.
    func orbit(_ points:SIMD3<Double>,context:Context) {
        let drag = SIMD2(points.x,points.y)
        if context == .sculpt { self.drag(drag); return }
        setPan(false)
        if drag != .zero { bridge.send(["t":"axis","x":points.x,"y":points.y]) }
        if points.z != 0 { bridge.send(["t":"roll","d":points.z]) }
    }
    func action(_ action:Action,pid:pid_t)->String {
        switch action {
        case .none:break
        case .click:
            guard let pt = CGEvent(source:nil)?.location else {return "Нет позиции курсора"}
            for type in [CGEventType.leftMouseDown,.leftMouseUp] {
                let e = CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:pt,mouseButton:.left)
                e?.flags = []; e?.setIntegerValueField(.mouseEventClickState,value:1)
                e?.post(tap:.cghidEventTap)
            }
        case .fit:bridge.send(["t":"view","name":"fit"])
        case .dictate:return dictate()
        case .play:key(49,pid:pid)
        case .cut:key(40,pid:pid,flags:.maskCommand)
        case .next:key(124,pid:pid)
        case .back:key(123,pid:pid)
        }
        return action.rawValue
    }
    func move(_ tool:Tool,context:Context,pid:pid_t,axes:SIMD2<Double>,turn:Double,dt:Double,gain:Double,time:Double) {
        let delta = SIMD2(axes.x,-axes.y)*(460*dt*gain)
        let zoom = turn*dt*gain*12/45*max(0.5,min(2,abs(turn)/45))
        switch tool {
        case .pointer:
            let step = pointer.move(axes,dt:dt,gain:gain)
            guard step != .zero, let pt = CGEvent(source:nil)?.location else {return}
            let p = CGPoint(x:pt.x+step.x,y:pt.y+step.y)
            CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:p,mouseButton:.left)?.post(tap:.cghidEventTap)
        case .orbit,.pan:
            setPan(tool == .pan)
            // More than SolidCraft orbits in a second would queue there and turn on after the stone is level.
            let points = tool == .orbit ? Air.within(delta,dt:dt) : delta
            if points != .zero {bridge.send(["t":"axis","x":points.x,"y":points.y])}
            if zoom != 0 && tool.zoomsOnTurn {bridge.send(["t":"zoom","d":zoom])}
        case .zoom:
            let d = axes.y*dt*gain*14
            if context == .cad {
                setPan(false)
                if d != 0 {bridge.send(["t":"zoom","d":d])}
            } else {scroll(d*10)}
        case .sculpt:
            if delta != .zero {drag(delta)}
            scroll(zoom*10)
        case .scroll:scroll((axes.y*820-turn*3)*dt*gain)
        case .timeline,.frame:
            if turn != 0 {lastTurn = time}
            let shuttle = tool == .timeline && abs(axes.x)>0.22 && time-lastTurn>0.25 ? axes.x*108 : 0
            let count = jog.frames(rate:turn+shuttle,dt:dt,sensitivity:gain)
            for _ in 0..<abs(count) {key(count>0 ? 124:123,pid:pid)}
        }
    }
}
