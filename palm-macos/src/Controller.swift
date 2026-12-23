import SwiftUI
import CoreBluetooth
import simd
import ApplicationServices

final class Controller: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var editing = false; @Published var index = 0; @Published var choice = Context.desktop
    @Published var link = "Нет подключения"
    @Published var active = false
    @Published var live = false
    @Published var ready = false
    @Published var status = "Подключи Triki и оставь шайбу в покое на секунду."
    @Published var detail = ""
    @Published var target = ""
    @Published var paused = false { didSet { pid = -1; disarm() } }
    @Published var mode = Mode.automatic { didSet { pid = -1; disarm() } }
    @Published var grip = Grip(rawValue:UserDefaults.standard.string(forKey:"grip") ?? "") ?? .left {
        didSet {UserDefaults.standard.set(grip.rawValue,forKey:"grip"); load(); zero()}
    }
    @Published var prefs = (try? JSONDecoder().decode(Preferences.self,from:UserDefaults.standard.data(forKey:"preferences") ?? Data())) ?? Preferences() {
        didSet {UserDefaults.standard.set(try? JSONEncoder().encode(prefs),forKey:"preferences"); selected.removeAll(); pid = -1; disarm()}
    }
    @Published var currentTool = "Ожидание"
    private var selected = [Context:Tool]()
    private let hud = HUD()
    func pulse(_ event:Feedback, test:Bool = false) {
        guard test || prefs.haptics else {return}
        NSHapticFeedbackManager.defaultPerformer.perform(event == .mode ? .alignment : .levelChange, performanceTime:.now)
    }
    func preview(_ title:String,_ text:String,_ icon:String) { hud.show(title,text,icon,prefs.dwell) }
    private func toast(_ title:String,_ text:String,_ icon:String) {
        if prefs.hud {preview(title,text,icon)}
    }
    @Published var gain = 1.0 { didSet { UserDefaults.standard.set(gain,forKey:"gain") } }
    @Published var mount = UserDefaults.standard.string(forKey:"mount") ?? "One" {
        didSet { UserDefaults.standard.set(mount,forKey:"mount"); air = nil; heading = Heading(); load(); zero() }
    }
    /// PALM D turns and rocks as a whole, unlike the puck enclosures.
    var stone: Bool { mount == "PALM D" }
    var thing: String { stone ? "камень" : "шайбу" }
    /// Clockwise degrees the stone has been turned since its nose faced the screen.
    @Published var nose = 0.0
    @Published var profile: Alignment?
    @Published var wizard: Wizard?
    @Published var hint = ""
    @Published var progress: Double?
    @Published var axes = SIMD2<Double>.zero
    @Published var degrees = 0.0
    @Published var spin = 0.0
    @Published var held = false
    /// The view follows the stone in the hand.
    @Published var flying = false
    @Published var trusted = AXIsProcessTrusted()
    @Published var bridgeStatus = ""
    private let outputs = Outputs()
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var rx: CBCharacteristic?
    private let service = CBUUID(string:"6e400001-b5a3-f393-e0a9-e50e24dcca9e")
    private let input = CBUUID(string:"6e400003-b5a3-f393-e0a9-e50e24dcca9e")
    private let output = CBUUID(string:"6e400002-b5a3-f393-e0a9-e50e24dcca9e")
    private var started = 0.0, last = 0.0, lastUI = 0.0
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var motion = Motion()
    private var decoder = Decoder()
    private var buffer = [Reading]()
    private var begin = 0.0
    private var arming = Arming()
    private var heading = Heading()
    private var clutch = Clutch()
    private var clock = SampleClock()
    private var period = 1.0/104
    private var pid: pid_t = -1
    private var air: Air?
    private var flightApp: pid_t = -1
    private var flightContext = Context.cad
    private var timer: Timer?
    // The stone is mirror-symmetric, so both hands share one calibration.
    private var key: String { "calibration."+(peripheral?.identifier.uuidString ?? "-")+"."+mount+(stone ? "" : "."+grip.rawValue) }
    override init() {
        super.init()
        let saved = UserDefaults.standard.double(forKey:"gain")
        if (0.25...2.0).contains(saved) { gain = saved }
        status = "Подключи Triki и оставь "+thing+" в покое на секунду."
        outputs.bridge.start()
        timer = Timer.scheduledTimer(withTimeInterval:0.5,repeats:true) { [weak self] _ in self?.tick() }
    }
    func load() {
        if let data = UserDefaults.standard.data(forKey:key),
           let a = try? JSONDecoder().decode(Alignment.self,from:data), a.valid() { profile = a }
        else { profile = nil }
        disarm()
    }
    func disarm() { arming = Arming(); outputs.reset() }
    func zero() {
        // Landing, a reset or a break in the stream ends a flight; the turn followed so far counts.
        if let flight = air { heading = flight.heading }
        air = nil; flying = false
        pid = -1; disarm()
        detail = ""
        motion = Motion(); clutch = Clutch()
        // On a stone the calibrated flat stays neutral, even if a palm is leaning it right now.
        if stone, wizard == nil, let p = profile { motion.flat = p.normal; motion.reach = p.reach }
        ready = false; axes = .zero; spin = 0; degrees = 0; held = false
        if wizard != nil { wizard = Wizard(stone:stone); heading = Heading() }
        if heading.turned == 0 { nose = 0 }
        progress = nil; hint = ""; buffer.removeAll()
        status = stone && heading.turned == 0 ? "Поверни камень носом к экрану и отпусти на секунду." : "Отпусти "+thing+" на секунду для установки нуля."
    }
    /// The user's own zero, with the stone's nose toward the screen. A zero after a lost packet keeps the heading.
    func recenter() { air = nil; heading = Heading(); zero() }
    func calibrate() { wizard = Wizard(stone:stone); zero() }
    func cancel() { wizard = nil; progress = nil; hint = ""; disarm() }
    func record() {
        guard ready, wizard != nil, progress == nil else { return }
        hint = ""; buffer.removeAll(); begin = now; progress = 0
    }
    private func collect(_ sample: Reading,_ n: V,_ t:Double) {
        guard var w = wizard, progress != nil else { return }
        buffer.append(sample)
        let duration = w.step == 3 ? 1.65 : 1.0
        progress = min(1,(t-begin)/duration)
        guard t-begin >= duration else { return }
        progress = nil
        do {
            try w.record(buffer,normal:n,heading:heading)
            if w.done {
                guard w.draft.valid() else { throw CalError("Повтори калибровку.") }
                let data = try JSONEncoder().encode(w.draft)
                UserDefaults.standard.set(data,forKey:key)
                profile = w.draft; wizard = nil; disarm()
                detail = "Калибровка сохранена · "+mount
                status = "Верни "+thing+" в исходное положение."
            } else { wizard = w }
        } catch { hint = error.localizedDescription }
    }
    func connect() {
        active = true; started = now; link = "Проверка Bluetooth…"
        if let manager = central { centralManagerDidUpdateState(manager) }
        else { central = CBCentralManager(delegate:self,queue:.main) }
    }
    func stop(_ message: String = "Нет подключения") {
        active = false; central?.stopScan()
        if let p = peripheral { p.delegate = nil; central?.cancelPeripheralConnection(p) }
        peripheral = nil; rx = nil; profile = nil
        decoder = Decoder(); last = 0; live = false; cancel(); recenter()
        link = message; detail = ""; target = ""; status = "Подключи Triki и оставь "+thing+" в покое на секунду."
    }
    private func tick() {
        let check = AXIsProcessTrusted()
        if trusted != check { trusted = check; disarm() }
        if bridgeStatus != outputs.bridge.status { bridgeStatus = outputs.bridge.status }
        guard active else { return }
        if last == 0 && now-started > 18 { stop("Нет данных. Проверь заряд и закрой другие драйверы."); return }
        if last > 0 && now-last > 5 { stop("Потеряна связь. Подключи Triki ещё раз."); return }
        if live && now-last > 0.35 { live = false; zero(); link = "Поток остановлен" }
    }
    func centralManagerDidUpdateState(_ central:CBCentralManager) {
        guard active else { return }
        switch central.state {
        case .poweredOn:
            guard peripheral == nil else { return }
            started = now; link = "Ищу Triki…"
            central.scanForPeripherals(withServices:nil)
        case .poweredOff: stop("Включи Bluetooth на Mac")
        case .unauthorized: stop("Разреши Bluetooth в настройках конфиденциальности")
        case .unsupported: stop("Bluetooth LE недоступен")
        default: link = "Ожидаю Bluetooth…"
        }
    }
    func centralManager(_ central:CBCentralManager,didDiscover p:CBPeripheral,advertisementData data:[String:Any],rssi RSSI:NSNumber) {
        guard active, peripheral == nil, [p.name,data[CBAdvertisementDataLocalNameKey] as? String].compactMap({$0}).contains(where:{$0.lowercased().hasPrefix("triki")}) else { return }
        central.stopScan(); peripheral = p; p.delegate = self
        load(); started = now; link = "Подключаюсь…"; central.connect(p)
    }
    func centralManager(_ central:CBCentralManager,didConnect p:CBPeripheral) {
        if p === peripheral { p.discoverServices([service]) }
    }
    func centralManager(_ central:CBCentralManager,didFailToConnect p:CBPeripheral,error:Error?) {
        if p === peripheral { stop("Не удалось подключиться") }
    }
    func centralManager(_ central:CBCentralManager,didDisconnectPeripheral p:CBPeripheral,error:Error?) {
        if p === peripheral { stop("Triki отключён") }
    }
    func peripheral(_ p:CBPeripheral,didDiscoverServices error:Error?) {
        guard p === peripheral else { return }
        guard let s = p.services?.first(where:{$0.uuid == service}) else { stop("Сервис Triki не найден"); return }
        p.discoverCharacteristics([input,output],for:s)
    }
    func peripheral(_ p:CBPeripheral,didDiscoverCharacteristicsFor s:CBService,error:Error?) {
        guard p === peripheral else { return }
        rx = s.characteristics?.first(where:{$0.uuid == output})
        guard rx != nil, let tx = s.characteristics?.first(where:{$0.uuid == input}) else { stop("Не найдены каналы датчика"); return }
        p.setNotifyValue(true,for:tx)
    }
    func peripheral(_ p:CBPeripheral,didUpdateNotificationStateFor c:CBCharacteristic,error:Error?) {
        guard p === peripheral else { return }
        guard c.isNotifying, let rx else { stop("Нет уведомлений Bluetooth"); return }
        p.writeValue(Data([0x20,0x10,0,0xD0,7,0x68,0,3]),for:rx,type:rx.properties.contains(.write) ? .withResponse : .withoutResponse)
    }
    func peripheral(_ p:CBPeripheral,didWriteValueFor c:CBCharacteristic,error:Error?) {
        if p === peripheral && error != nil { stop("Ошибка запуска датчика") }
    }
    func peripheral(_ p:CBPeripheral,didUpdateValueFor c:CBCharacteristic,error:Error?) {
        guard p === peripheral, c.uuid == input, let data = c.value, error == nil else { return }
        let frames = decoder.feed(data)
        guard !frames.isEmpty else { return }
        let t = now
        if last == 0 || t-last > 0.3 { zero(); clock = SampleClock() }
        period = clock.period(adding:frames.count,at:t)
        if !live { live = true; link = p.name ?? "Triki" }
        let step = min(0.02,max(0,t-last)/Double(frames.count))
        last = t
        for (i,s) in frames.enumerated() {
            process(s,t-step*Double(frames.count-i-1))
        }
    }
    /// Commands go to this app: it has a profile and the chosen mode allows it.
    private func allows(_ id:String) -> Bool { mode == .automatic || (mode != .monitor && mode == Mode.forApp(id)) }
    private func lifts(_ context:Context) -> Bool { stone && context.spatial && (trusted || context == .cad) }
    private func lift(_ a:Alignment,context:Context,app:pid_t) {
        air = Air(a,heading:heading,bias:motion.bias)
        flightApp = app; flightContext = context; flying = true
        disarm(); pulse(.mode)
        axes = .zero; degrees = 0; spin = 0
        currentTool = "В руке"
        status = "Камень в руке · клик, чтобы вернуть на стол."
        toast("Камень в руке","Модель поворачивается вместе с ним","hand.raised")
    }
    /// A press that was not spent on lifting: the profile's own action or its next tool.
    private func act(_ press:Press,tool:Tool,context:Context,app:pid_t) {
        let m = prefs.map(context)
        if press == .cycle {
            let next = m.next(tool)
            if next != tool {pulse(.mode)}
            selected[context] = next; if !flying {currentTool = next.rawValue}
            toast(next.rawValue,context.rawValue+" · "+next.hint,next.icon)
        } else if m.action != .none {
            let allowed = trusted || m.action == .dictate || m.action == .fit
            let result = allowed ? outputs.action(m.action,pid:app) : "Нужен универсальный доступ"
            if allowed && (result == m.action.rawValue || result == "Команда диктовки передана Handy") {pulse(.action)}
            detail = result
            toast(result,context.rawValue+" · "+tool.rawValue,tool.icon)
        }
    }
    /// Samples of a lifted stone. It may be tipped any way, so they bypass the desk's motion filter.
    private func fly(_ s:Sample,_ t:Double) {
        guard var flight = air else { return }
        let app = NSWorkspace.shared.frontmostApplication
        let stays = !paused && app?.processIdentifier == flightApp && allows(app?.bundleIdentifier ?? "")
        let event = flight.update(s,period:period,at:t)
        if !stays { flight.land() } // after the update, so a click elsewhere cannot lift it again
        air = flight
        if flying != !flight.landing {
            flying = !flight.landing
            currentTool = flying ? "В руке" : "Посадка"
            status = flying ? "Камень в руке · клик, чтобы вернуть на стол." : "Положи камень на стол и отпусти."
            toast(flying ? "Камень в руке" : "Положи камень на стол",flying ? "Модель поворачивается вместе с ним" : "Потом снова управление наклоном",flying ? "hand.raised" : "arrow.down.to.line")
        }
        if t-lastUI > 0.04 || held != s.held {
            lastUI = t; held = s.held
            nose = flight.heading.turned*(profile?.clockwise ?? -1)
        }
        let context = flightContext, m = prefs.map(context)
        switch event {
        case .none: break
        case .drag(let points):
            if stays { outputs.orbit(points*(gain*m.speed),context:context,pid:flightApp) }
        case .hold(let duration):
            if stays { act(m.press(duration,lifts:true),tool:selected[context] ?? m.tools[0],context:context,app:flightApp) }
        case .down: zero()
        }
    }
    private func process(_ s:Sample,_ t:Double) {
        if air != nil { fly(s,t); return }
        guard let reading = motion.update(s,at:t), let n = motion.normal else {
            disarm()
            if ready { ready = false; held = false; axes = .zero; spin = 0; degrees = 0; status = "Нет устойчивого сигнала. Верни "+thing+" в центр." }
            if progress != nil { progress = nil; hint = "Поток прерван. Повтори запись." }
            return
        }
        if !ready { ready = true }
        let valid = profile.map { angle($0.normal,n) < 9 } ?? false
        // A turning stone carries its directions round with it, so the turn is added up,
        // also while commands are off, and taken back out of the tilt.
        let noise = wizard?.draft.noise ?? profile?.noise ?? 2
        let step = stone ? heading.add(rate:reading.yaw,period:period,noise:noise) : 0
        let setStraight = clutch.swallows(held:reading.held,turned:step,click:reading.click != nil)
        var vector = SIMD2<Double>.zero
        var turn = reading.twist
        if let a = profile, valid {
            let level = heading.straighten(reading.tilt,around:n,sense:a.clockwise)
            let tilt = simd_quatd(from:n,to:a.normal).act(level)
            vector = a.axes(tilt,dead:max(a.rest,prefs.dead))
            turn *= a.clockwise*max(0,min(1,(abs(turn)-a.noise)/a.noise))
        }
        if t-lastUI > 0.04 || held != reading.held {
            lastUI = t
            axes = vector; degrees = magnitude(reading.tilt); spin = turn; held = reading.held
            nose = heading.turned*(wizard == nil ? profile?.clockwise ?? -1 : -1)
        }
        if wizard != nil {
            if status != "Калибровка · команды отключены" { status = "Калибровка · команды отключены" }
            collect(reading,n,t); return
        }
        func wait(_ message:String) {
            if status != message { status = message }
            disarm()
        }
        guard valid else { wait(profile == nil ? "Нужна калибровка для этого корпуса." : "Датчик переустановлен. Проверь ноль или повтори калибровку."); return }
        guard !paused else { wait("Пауза · команды отключены"); return }
        let app = NSWorkspace.shared.frontmostApplication
        let id = app?.bundleIdentifier ?? ""
        guard let current = app?.processIdentifier,
              let context = prefs.context(id,own:Bundle.main.bundleIdentifier ?? "pl.servil.palm"),
              allows(id) else {
            pid = -1
            if currentTool != "Монитор" {currentTool = "Монитор"}
            wait(mode == .monitor ? "Монитор · команды отключены" : "Перейди в нужное приложение для управления."); return
        }
        let m = prefs.map(context)
        let tool = selected[context] ?? m.tools[0]
        if pid != current {
            disarm(); pid = current; currentTool = tool.rawValue
            toast(tool.rawValue,context.rawValue+" · "+tool.hint,tool.icon)
        }
        if !arming.armed {
            let neutral = vector == .zero && turn == 0 && !reading.held && reading.click == nil
            if arming.update(neutral:neutral,at:t) {
                let advice = "Отпусти кнопку и верни "+thing+" в центр."
                status = "Жду ровного положения. "+advice
                toast("Жду ровного положения",advice,"scope")
            }
            if !arming.armed {return}
            status = "Управление включено."
        }
        guard !reading.held else {return}
        if let duration = reading.click {
            defer {disarm()}
            if setStraight {
                detail = "Камень довёрнут, команда не отправлена."
                toast("Камень довёрнут","Команда не отправлена","arrow.clockwise")
            } else {
                let press = m.press(duration,lifts:lifts(context))
                if press == .lift, let a = profile { lift(a,context:context,app:current) }
                else { act(press,tool:tool,context:context,app:current) }
            }
            return
        }
        let native = context == .cad && tool != .pointer
        guard trusted || native else {return}
        outputs.move(tool,context:context,pid:current,axes:vector,turn:turn,dt:reading.dt,gain:gain*m.speed,time:t)
    }
}
