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
        if prefs.sound == true { NSSound(named:event == .mode ? "Tink" : "Pop")?.play() }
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
    /// How the stone lies, for drawing it.
    @Published var shown: Pose?
    @Published var trusted = AXIsProcessTrusted()
    @Published var bridgeStatus = ""
    private let outputs = Outputs()
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var rx: CBCharacteristic?
    private let service = CBUUID(string:"6e400001-b5a3-f393-e0a9-e50e24dcca9e")
    private let input = CBUUID(string:"6e400003-b5a3-f393-e0a9-e50e24dcca9e")
    private let output = CBUUID(string:"6e400002-b5a3-f393-e0a9-e50e24dcca9e")
    // Triki's green light. It stays dark while streaming unless the host switches it.
    private let lamp = CBUUID(string:"6e400004-b5a3-f393-e0a9-e50e24dcca9e")
    private var started = 0.0, last = 0.0, lastUI = 0.0
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var motion = Motion()
    private var decoder = Decoder()
    private var buffer = [Reading]()
    private var begin = 0.0
    private var arming = Arming()
    private var announce = true // false after the user's own click
    private var dropout = Dropout()
    private var activity:NSObjectProtocol?
    private var heading = Heading()
    private var clutch = Clutch()
    private var clock = SampleClock()
    private var period = 1.0/104
    private var pid: pid_t = -1
    private var air: Air?
    /// The stone followed on the desk, however it is picked up and turned.
    private var tracked: Pose?
    private var drawn = 0.0
    private var flightApp: pid_t = -1
    private var flightContext = Context.cad
    /// The menu around the cursor, while it is open.
    private struct OpenRing {
        let items:[Choice]; var ring:Ring; let context:Context, app:pid_t
        var touched:Double
        var released:Bool // false while the press that opened it is still down
    }
    private var radial:OpenRing?
    private var hold = Hold()
    private let wheel = RingHUD()
    private var led:CBCharacteristic?
    private var lit = false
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
    func disarm() { arming = Arming(announces:announce); outputs.reset() }
    func zero() {
        // Landing, a reset or a break in the stream ends a flight; the turn followed so far counts.
        if let flight = air { heading = flight.heading }
        air = nil; flying = false; tracked = nil
        radial = nil; wheel.hide()
        announce = true; dropout = Dropout()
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
                profile = w.draft; wizard = nil; tracked = nil; disarm()
                detail = "Калибровка сохранена · "+mount
                status = "Верни "+thing+" в исходное положение."
            } else { wizard = w }
        } catch { hint = error.localizedDescription }
    }
    func connect() {
        active = true; started = now; link = "Проверка Bluetooth…"
        // In the background macOS may nap an app, and a stalled stream resets the zero.
        if activity == nil { activity = ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep,reason:"Чтение датчика Triki") }
        if let manager = central { centralManagerDidUpdateState(manager) }
        else { central = CBCentralManager(delegate:self,queue:.main) }
    }
    func stop(_ message: String = "Нет подключения") {
        active = false; central?.stopScan()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        if let p = peripheral { p.delegate = nil; central?.cancelPeripheralConnection(p) }
        peripheral = nil; rx = nil; led = nil; lit = false; profile = nil; shown = nil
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
        p.discoverCharacteristics([input,output,lamp],for:s)
    }
    func peripheral(_ p:CBPeripheral,didDiscoverCharacteristicsFor s:CBService,error:Error?) {
        guard p === peripheral else { return }
        rx = s.characteristics?.first(where:{$0.uuid == output})
        led = s.characteristics?.first(where:{$0.uuid == lamp}) // optional: control works without it
        guard rx != nil, let tx = s.characteristics?.first(where:{$0.uuid == input}) else { stop("Не найдены каналы датчика"); return }
        p.setNotifyValue(true,for:tx)
    }
    func peripheral(_ p:CBPeripheral,didUpdateNotificationStateFor c:CBCharacteristic,error:Error?) {
        guard p === peripheral else { return }
        guard c.isNotifying, let rx else { stop("Нет уведомлений Bluetooth"); return }
        p.writeValue(Data([0x20,0x10,0,0xD0,7,0x68,0,3]),for:rx,type:rx.properties.contains(.write) ? .withResponse : .withoutResponse)
    }
    func peripheral(_ p:CBPeripheral,didWriteValueFor c:CBCharacteristic,error:Error?) {
        if p === peripheral && c.uuid == output && error != nil { stop("Ошибка запуска датчика") }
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
            if s.held != lit { light(s.held) }
            process(s,t-step*Double(frames.count-i-1))
        }
    }
    /// Commands go to this app: it has a profile and the chosen mode allows it.
    private func allows(_ id:String) -> Bool { mode == .automatic || (mode != .monitor && mode == Mode.forApp(id)) }
    private func lifts(_ context:Context) -> Bool { stone && context.spatial && (trusted || context == .cad) }
    private func light(_ on:Bool) {
        lit = on
        guard let p = peripheral, let led else { return }
        p.writeValue(Data([on ? 1 : 0]),for:led,type:led.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse)
    }
    private func lift(_ a:Alignment,context:Context,app:pid_t) {
        // SolidCraft's view can be set outright, so the model there lies exactly as the stone does.
        let direct = context == .cad && outputs.control.answers()
        air = Air(a,pose:tracked ?? Pose(a,heading:heading),bias:motion.bias,direct:direct)
        flightApp = app; flightContext = context; flying = true
        disarm(); pulse(.mode)
        axes = .zero; degrees = 0; spin = 0
        currentTool = "В руке"
        status = Self.inHand
        if context == .cad && !direct {
            detail = "Для точного вида включи в SolidCraft: Preferences, Assistant, Agents through MCP."
            toast("Камень в руке, вид примерный","Включи в SolidCraft «Agents through MCP»","exclamationmark.triangle")
        } else {
            toast("Камень в руке","Модель поворачивается вместе с ним","hand.raised")
        }
    }
    private static let inHand = "Камень в руке · клик вернёт на стол, удержание откроет меню."
    private func show(_ pose:Pose,_ t:Double) {
        if t-drawn > 0.04 { drawn = t; shown = pose }
    }
    private func follow(_ s:Sample,_ t:Double) {
        guard stone, let a = profile, motion.normal != nil else { return }
        var pose = tracked ?? Pose(a,heading:heading)
        pose.update(s,bias:motion.bias,period:period)
        tracked = pose
        // Adding up the turn on the desk misses whatever happens while the stone is lifted or
        // tipped far, so each time it rests the followed pose says where the nose points.
        if wizard == nil, let nose = pose.resting(within:a.reach) { heading = nose }
        show(pose,t)
    }
    private func carryOut(_ action:Action,tool:Tool,context:Context,app:pid_t) {
        guard action != .none else { return }
        let allowed = trusted || action == .dictate || action == .fit
        let result = allowed ? outputs.action(action,pid:app) : "Нужен универсальный доступ"
        if allowed && (result == action.rawValue || result == "Команда диктовки передана Handy") {pulse(.action)}
        detail = result
        toast(result,context.rawValue+" · "+tool.rawValue,tool.icon)
    }
    private func openRing(_ tool:Tool,context:Context,app:pid_t,holding:Bool,at t:Double) {
        let items = Choice.list(prefs.map(context),lifts:lifts(context))
        guard items.count > 1 else { return }
        let ring = Ring(count:items.count,current:items.firstIndex(of:.tool(tool)) ?? 0)
        radial = OpenRing(items:items,ring:ring,context:context,app:app,touched:t,released:!holding)
        pulse(.mode)
        status = "Меню · наклони к пункту и кликни."
        wheel.show(items,pick:ring.pick)
    }
    private func closeRing() {
        guard radial != nil else { return }
        radial = nil; wheel.hide(); disarm()
    }
    /// While the menu is open, tilting picks, a click takes the pick and another hold closes.
    /// Returns what was taken.
    @discardableResult
    private func steer(_ reading:Reading,_ axes:SIMD2<Double>,_ t:Double) -> Choice? {
        guard var r = radial else { return nil }
        // A press jolts the stone, so the pick holds still while the button is down.
        if reading.held { r.touched = t; radial = r; return nil }
        if !r.released { r.released = true; radial = r; return nil }
        if let duration = reading.click {
            let item = r.items[r.ring.pick]
            announce = false; closeRing()
            guard duration < 0.6 else { return nil }
            let tool = selected[r.context] ?? prefs.map(r.context).tools[0]
            switch item {
            case .tool(let next):
                if next != tool {pulse(.mode)}
                selected[r.context] = next; currentTool = next.rawValue
                toast(next.rawValue,r.context.rawValue+" · "+next.hint,next.icon)
            case .action(let action): carryOut(action,tool:tool,context:r.context,app:r.app)
            }
            return item
        }
        let before = r.ring.pick
        r.ring.tilt(axes)
        if simd_length(axes) > 0.15 { r.touched = t }
        radial = r
        if r.ring.pick != before { wheel.show(r.items,pick:r.ring.pick); pulse(.mode) }
        if t-r.touched > 8 { closeRing() }
        return nil
    }
    /// The menu without a Triki, to look at from the profile editor.
    func previewRing(_ context:Context) {
        guard radial == nil else { return }
        wheel.show(Choice.list(prefs.map(context),lifts:stone && context.spatial),pick:0)
        DispatchQueue.main.asyncAfter(deadline:.now()+3) { [weak self] in
            if self?.radial == nil { self?.wheel.hide() }
        }
    }
    /// Samples of a lifted stone. It may be tipped any way, so they bypass the desk's motion filter.
    private func fly(_ s:Sample,_ t:Double) {
        guard var flight = air else { return }
        let app = NSWorkspace.shared.frontmostApplication
        let stays = !paused && app?.processIdentifier == flightApp && allows(app?.bundleIdentifier ?? "")
        let context = flightContext, m = prefs.map(context)
        let tool = selected[context] ?? m.tools[0]
        let event = flight.update(s,period:period,at:t,speed:gain*m.speed)
        if !stays { flight.land(); closeRing() } // after the update, so a click elsewhere cannot lift it again
        var picked:Choice?
        switch event {
        case .none, .click: break
        case .turn(let points): if stays { outputs.orbit(points,context:context) }
        case .look(let view): if stays { outputs.look(view) }
        case .hold:
            // A hold means the menu, in the hand as on the desk.
            if radial != nil { closeRing() }
            else if stays { openRing(tool,context:context,app:flightApp,holding:true,at:t) }
        case .down: air = flight; zero(); return
        }
        if radial != nil, event != .hold {
            var click:Double?
            if case .click(let duration) = event { click = duration }
            let item = steer(Reading(held:flight.down,click:click),flight.tilt,t)
            // A tool works on the desk, so picking one sends the stone there.
            if case .tool? = item { picked = item; flight.land() }
            // Fitting animates, and turning meanwhile would stop it halfway.
            if case .action(.fit)? = item { flight.wait(until:t+Air.viewSettles) }
        }
        if radial == nil {
            if flight.menu { flight.closeMenu(); status = Self.inHand }
        } else if !flight.menu { flight.openMenu() }
        air = flight
        if flying != !flight.landing {
            flying = !flight.landing
            currentTool = flying ? "В руке" : "Посадка"
            status = flying ? Self.inHand : "Положи камень на стол и отпусти."
            if let picked { toast(picked.title,"Положи камень на стол",picked.icon) }
            else { toast(flying ? "Камень в руке" : "Положи камень на стол",flying ? "Модель поворачивается вместе с ним" : "Потом снова управление наклоном",flying ? "hand.raised" : "arrow.down.to.line") }
        }
        show(flight.pose,t)
        if t-lastUI > 0.04 || held != s.held {
            lastUI = t; held = s.held
            nose = flight.heading.turned*(profile?.clockwise ?? -1)
        }
    }
    private func process(_ s:Sample,_ t:Double) {
        if air != nil { fly(s,t); return }
        follow(s,t)
        guard let reading = motion.update(s,at:t), let n = motion.normal else {
            // A single spoiled reading is skipped; control stops only when they keep coming.
            guard dropout.lasts(at:t) else { return }
            announce = true; disarm()
            if ready { ready = false; held = false; axes = .zero; spin = 0; degrees = 0; status = "Нет устойчивого сигнала. Верни "+thing+" в центр." }
            if progress != nil { progress = nil; hint = "Поток прерван. Повтори запись." }
            return
        }
        dropout.seen(at:t)
        if !ready { ready = true }
        let valid = profile.map { angle($0.normal,n) < 9 } ?? false
        // A turning stone carries its directions round with it, so the turn is added up,
        // also while commands are off, and taken back out of the tilt.
        let noise = wizard?.draft.noise ?? profile?.noise ?? 2
        let step = stone ? heading.add(rate:reading.yaw,period:period,noise:noise) : 0
        let setStraight = clutch.swallows(held:reading.held,turned:step,click:reading.click != nil)
        let longPress = hold.reached(0.6,held:reading.held,turned:clutch.turned,at:t)
        var vector = SIMD2<Double>.zero
        var turn = reading.twist
        if let a = profile, valid {
            let level = heading.straighten(reading.tilt,around:n,sense:a.clockwise)
            let tilt = simd_quatd(from:n,to:a.normal).act(level)
            vector = a.axes(tilt,dead:max(a.rest,prefs.dead),push:stone ? prefs.pushFull : nil)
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
            closeRing(); disarm()
            if longPress { toast("Меню не открылось",message,"exclamationmark.triangle") } // a silent hold looks broken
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
            let off = !prefs.desktop && !id.isEmpty && id != Bundle.main.bundleIdentifier && Context.match(id) == .desktop
            wait(mode == .monitor ? "Монитор · команды отключены" : off ? "В этой программе управление выключено: «Профили», «Рабочий стол»." : "Перейди в нужное приложение для управления."); return
        }
        let m = prefs.map(context)
        let tool = selected[context] ?? m.tools[0]
        if pid != current {
            closeRing(); announce = true; disarm(); pid = current; currentTool = tool.rawValue
            toast(tool.rawValue,context.rawValue+" · "+tool.hint,tool.icon)
        }
        if radial != nil {
            // Turning a held stone sets it straight, so it is not a menu gesture.
            if setStraight || (reading.held && abs(clutch.turned) > 8) { closeRing() }
            else { steer(reading,vector,t); return }
        }
        // The menu opens while the button is still down, so the wait can be seen. A hold is meant,
        // so it does not wait for a level stone as the tilt commands do.
        if longPress && m.press(0.6,lifts:lifts(context)) == .menu {
            openRing(tool,context:context,app:current,holding:true,at:t); return
        }
        if !arming.armed {
            let neutral = Arming.neutral(vector,turn:turn) && !reading.held && reading.click == nil
            if arming.update(neutral:neutral,at:t) {
                let advice = "Отпусти кнопку и верни "+thing+" в центр."
                status = "Жду ровного положения. "+advice
                toast("Жду ровного положения",advice,"scope")
            }
            if !arming.armed {return}
            status = "Управление включено."
        }
        if reading.held { return }
        if let duration = reading.click {
            defer {announce = false; disarm()}
            if setStraight {
                detail = "Камень довёрнут, команда не отправлена."
                toast("Камень довёрнут","Команда не отправлена","arrow.clockwise")
            } else {
                switch m.press(duration,lifts:lifts(context)) {
                case .lift: if let a = profile { lift(a,context:context,app:current) }
                case .menu: openRing(tool,context:context,app:current,holding:false,at:t)
                case .act: carryOut(m.action,tool:tool,context:context,app:current)
                }
            }
            return
        }
        let native = context == .cad && tool != .pointer
        guard trusted || native else {
            let warning = "Нет «Универсального доступа»: курсор и прокрутка не работают."
            if status != warning {
                status = warning
                toast("Нужен «Универсальный доступ»","Без него курсор и прокрутка не работают","exclamationmark.triangle")
            }
            return
        }
        outputs.move(tool,context:context,pid:current,axes:vector,turn:turn,dt:reading.dt,gain:gain*m.speed,time:t)
    }
}
