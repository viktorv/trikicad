import AppKit
import Network
import ApplicationServices

enum Mode: String, CaseIterable {
    case automatic = "Auto"
    case cad = "SolidCraft"
    case sculpt = "SculptForge"
    case blender = "Blender"
    case edit = "Video editing"
    case chat = "AI chat"
    case monitor = "Monitor"
    static func forApp(_ id: String) -> Mode {
        let key = id.lowercased()
        if key == "io.tangencylabs.solidcraft" { return .cad }
        if key == "org.sculptforge.sculptforge" { return .sculpt }
        if key == "org.blenderfoundation.blender" { return .blender }
        if ["com.lemon.lvoverseas","com.apple.finalcut","com.blackmagic-design.davinciresolve","com.blackmagic-design.davinciresolvelite"].contains(key) || key.hasPrefix("com.adobe.premierepro") { return .edit }
        if ["com.openai.codex","com.openai.chat","com.anthropic.claudefordesktop","com.openai.chatgpt"].contains(key) { return .chat }
        return .monitor
    }
    var explanation: String {
        switch self {
        case .automatic: return "The profile follows the active app."
        case .cad: return "Tilt orbits · turn zooms · click pans · hold fits"
        case .sculpt: return "Pointer over the model. Tilt right-drags, turn zooms."
        case .blender: return "Tilt orbits, turn zooms. Needs the PALM add-on."
        case .edit: return "Select the timeline. Turn steps frames, click is Space, sideways tilt shuttles."
        case .chat: return "Turn or tilt scrolls, click starts or stops voice input."
        case .monitor: return "Check movements without sending commands."
        }
    }
}

/// The line that SolidCraft's 3D mouse support and the PALM add-on for Blender connect to.
final class Bridge {
    private var listener: NWListener?
    private var clients = [ObjectIdentifier:NWConnection]()
    private var apps = [ObjectIdentifier:String]() // who each client said it is
    private static let names = ["solidcraft":"SolidCraft","blender":"Blender"]
    private static let waiting = "Waiting for SolidCraft or Blender · 8765"
    private(set) var status = Bridge.waiting
    var connected: Set<String> { Set(apps.values) }
    var pan = false
    private let port: UInt16
    init(port: UInt16 = 8765) { self.port = port }
    private func report() {
        let here = connected.compactMap { Self.names[$0] }.sorted()
        status = here.isEmpty ? Self.waiting : here.joined(separator:" and ")+" connected"
    }
    func start() {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:NWEndpoint.Port(rawValue:port)!)
        do {
            let server = try NWListener(using:parameters)
            listener = server
            server.stateUpdateHandler = { [weak self] state in
                if case .failed = state { self?.status = "Port 8765 is busy. Stop the old driver." } // the app's own port
            }
            server.newConnectionHandler = { [weak self] client in
                guard let self else { return }
                let id = ObjectIdentifier(client)
                self.clients[id] = client
                client.start(queue:.main)
                self.receive(client, Data())
                DispatchQueue.main.asyncAfter(deadline:.now()+4) { [weak self] in
                    if self?.apps[id] == nil { self?.drop(client) }
                }
            }
            server.start(queue:.main)
        } catch { status = error.localizedDescription }
    }
    private func drop(_ client:NWConnection) {
        let id = ObjectIdentifier(client)
        clients[id] = nil
        apps[id] = nil
        client.cancel()
        report()
    }
    private func receive(_ client:NWConnection,_ pending:Data) {
        client.receive(minimumIncompleteLength:1,maximumLength:4096) { [weak self] data,_,end,error in
            guard let self else { return }
            guard !end, error == nil, let data else { self.drop(client); return }
            let id = ObjectIdentifier(client)
            if self.apps[id] == nil {
                let buffer = pending+data
                if buffer.count > 4096 { self.drop(client); return }
                guard let lf = buffer.firstIndex(of:10) else { self.receive(client,buffer); return }
                guard let hello = try? JSONSerialization.jsonObject(with:buffer.prefix(upTo:lf)) as? [String:Any],
                      hello["t"] as? String == "hello", let app = hello["app"] as? String, Self.names[app] != nil else {
                    self.drop(client); return
                }
                self.apps[id] = app
                self.report()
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
    /// To one app's clients, or to all.
    func send(_ message:[String:Any],to app:String? = nil) {
        for (id,name) in apps where app == nil || app == name { if let client = clients[id] { write(message,to:client) } }
    }
}

final class Outputs {
    let bridge = Bridge()
    let control = SolidControl()
    var jog = Jog()
    var wheel = 0.0
    var remainder = SIMD2<Double>.zero
    var lastVoice = -10.0
    var voice = Voice()
    var lastTurn = -10.0
    var viewScroll = ViewScroll()
    func reset() { pointer = Pointer(); jog = Jog(); wheel = 0; remainder = .zero; lastTurn = -10; viewScroll = ViewScroll() }
    /// Starts or stops the chosen voice input.
    func dictate(_ input:VoiceInput,shortcut:Shortcut?) -> String {
        let now = ProcessInfo.processInfo.systemUptime
        guard now-lastVoice > 0.55 else { return "Wait half a second" }
        lastVoice = now
        return toggle(input,shortcut:shortcut)
    }
    /// Without the guard against a double click, for holding to talk, which keeps its own time.
    func toggle(_ input:VoiceInput,shortcut:Shortcut?) -> String {
        if input == .own && shortcut == nil { return "Record your shortcut under Apps" }
        press(voice.toggle(input,key:shortcut,at:ProcessInfo.processInfo.systemUptime))
        if input == .handy { return handy() }
        return input == .claudeCode ? "Voice input toggled" : voice.listening ? "Voice input on" : "Voice input off"
    }
    /// Tells the app that was held to talk to stop. A key already let go is not pressed again.
    func stopListening(_ input:VoiceInput,shortcut:Shortcut?) {
        if input == .handy { _ = handy() }
        else if voice.listening { _ = toggle(input,shortcut:shortcut) }
    }
    /// How much is typed in the app's text field, where the app says. Only the length is kept.
    static func typed(_ pid:pid_t) -> Int? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.2)
        var element:CFTypeRef?
        guard AXUIElementCopyAttributeValue(app,kAXFocusedUIElementAttribute as CFString,&element) == .success,
              let element, CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        var value:CFTypeRef?
        guard AXUIElementCopyAttributeValue(element as! AXUIElement,kAXValueAttribute as CFString,&value) == .success else { return nil }
        return (value as? String)?.utf16.count
    }
    /// Electron apps, as Codex and Claude are, tell what is in their fields only once asked.
    static func askForText(_ pid:pid_t) {
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid),"AXManualAccessibility" as CFString,kCFBooleanTrue)
    }
    /// Lets go of a key still held for voice input.
    func stopVoice() { press(voice.release()) }
    func expireVoice() { press(voice.expired(at:ProcessInfo.processInfo.systemUptime)) }
    private func press(_ keys:[KeyStroke]) {
        for key in keys {
            let event = CGEvent(keyboardEventSource:nil,virtualKey:key.code,keyDown:key.down)
            event?.flags = CGEventFlags(rawValue:key.flags)
            event?.post(tap:.cghidEventTap)
        }
    }
    /// Starts or stops Handy.
    func handy() -> String {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier:"com.pais.handy").first,
              let url = app.executableURL else { return "Start Handy and pick a text field" }
        let task = Process()
        task.executableURL = url
        task.arguments = ["--toggle-transcription"]
        do { try task.run(); return "Voice input toggled" }
        catch { return "Handy · "+error.localizedDescription }
    }
    /// Return, as from the keyboard, to the app in front, without what the hand happens to hold.
    func enter() {
        for down in [true,false] {
            let event = CGEvent(keyboardEventSource:nil,virtualKey:36,keyDown:down)
            event?.flags = []
            event?.post(tap:.cghidEventTap)
        }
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
        event?.flags = [] // not a zoom while voice input holds a key down
        if let point = CGEvent(source:nil)?.location { event?.location = point }
        event?.post(tap:.cgSessionEventTap)
    }
    /// The event macOS delivers for a camera scroll. Its keys are set outright, so one held for
    /// voice input does not turn an orbit into a zoom.
    static func scrollEvent(_ scroll:ViewScroll.Event) -> CGEvent? {
        let event = CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:2,wheel1:scroll.y,wheel2:scroll.x,wheel3:0)
        event?.flags = CGEventFlags(rawValue:scroll.flags)
        return event
    }
    private func send(_ scroll:ViewScroll.Event?) {
        guard let scroll, let event = Self.scrollEvent(scroll) else { return }
        if let point = CGEvent(source:nil)?.location { event.location = point }
        event.post(tap:.cgSessionEventTap)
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
    /// Which of the bridge's apps a profile is for.
    private func app(_ context:Context) -> String { context == .blender ? "blender" : "solidcraft" }
    /// Sets the app's view outright: radians of yaw, pitch and roll.
    func look(_ view:V,context:Context) {
        if context == .blender { bridge.send(["t":"look","yaw":view.x,"pitch":view.y,"roll":view.z],to:app(context)) }
        else { control.look(yaw:view.x,pitch:view.y,roll:view.z) }
    }
    /// Drags the view by so many points, right and down, as the stone in the hand turns.
    func orbit(_ points:SIMD2<Double>,context:Context) {
        if context == .sculpt { drag(points); return }
        if context == .builds { send(viewScroll.orbit(points)); return }
        setPan(false)
        bridge.send(["t":"axis","x":points.x,"y":points.y],to:app(context))
    }
    func action(_ action:Action,context:Context,pid:pid_t,voice input:VoiceInput,shortcut:Shortcut?)->String {
        switch action {
        case .none:break
        case .click:
            guard let pt = CGEvent(source:nil)?.location else {return "No cursor position"}
            for type in [CGEventType.leftMouseDown,.leftMouseUp] {
                let e = CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:pt,mouseButton:.left)
                e?.flags = []; e?.setIntegerValueField(.mouseEventClickState,value:1)
                e?.post(tap:.cghidEventTap)
            }
        case .fit:bridge.send(["t":"view","name":"fit"],to:app(context))
        case .dictate:return dictate(input,shortcut:shortcut)
        case .play:key(49,pid:pid)
        case .cut:key(40,pid:pid,flags:.maskCommand)
        case .next:key(124,pid:pid)
        case .back:key(123,pid:pid)
        }
        return action.title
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
            if context == .builds {
                send(tool == .pan ? viewScroll.pan(delta) : viewScroll.orbit(delta))
                send(viewScroll.zoom(zoom))
                return
            }
            setPan(tool == .pan)
            // More than SolidCraft orbits in a second would queue there and turn on after the stone is level.
            let points = tool == .orbit && context == .cad ? Air.within(delta,dt:dt) : delta
            if points != .zero {bridge.send(["t":"axis","x":points.x,"y":points.y],to:app(context))}
            if zoom != 0 && tool.zoomsOnTurn {bridge.send(["t":"zoom","d":zoom],to:app(context))}
        case .zoom:
            let d = axes.y*dt*gain*14
            if context == .builds { send(viewScroll.zoom(d)) }
            else if context.bridged {
                setPan(false)
                if d != 0 {bridge.send(["t":"zoom","d":d],to:app(context))}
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
