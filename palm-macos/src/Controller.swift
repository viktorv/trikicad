import SwiftUI
import CoreBluetooth
import simd
import ApplicationServices

final class Controller: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var editing = false; @Published var index = 0; @Published var choice = Context.desktop
    @Published var link = "Not connected"
    /// PALM has let Triki go to sleep and waits for it to be woken.
    @Published private(set) var asleep = false
    private var nap = Nap()
    /// Triki's battery in percent, if it says.
    @Published var battery:Int?
    /// The guided recording of the raw sensor, while it runs. No commands are sent meanwhile.
    @Published private(set) var recording = false
    private var recorder:Take?
    @Published var active = false
    @Published var live = false
    @Published var ready = false
    @Published var status = "Connect Triki and leave the puck still for a second."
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
    @Published var currentTool = "Waiting"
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
    var thing: String { stone ? "stone" : "puck" }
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
    private var taken = 0.0, last = 0.0, lastUI = 0.0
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
        var pointed:Int? // the item clicked with the trackpad or mouse, until the next sample takes it
    }
    private var radial:OpenRing?
    /// The menu has gone into a 3D Builds view, in Claude or a browser.
    private var view3D = false
    private var hold = Hold()
    private var taps = Taps()
    /// The taps the stone has just felt, for the card.
    @Published private(set) var felt = 0
    private var feltUntil = 0.0
    /// Holding the button to talk, and the send that follows.
    private var talk = Talk()
    private var talkApp: pid_t = -1
    /// The voice input the dictation being held or sent goes through.
    private var talkInput = VoiceInput.handy
    private var talkTimer: Timer?
    private let wheel = RingHUD()
    private var led:CBCharacteristic?
    // The standard battery service. Control works without it.
    private let power = CBUUID(string:"180F")
    private let powerLevel = CBUUID(string:"2A19")
    private var gauge:CBCharacteristic?
    private var asked = 0.0
    private var lit = false
    private var timer: Timer?
    // The stone is mirror-symmetric, so both hands share one calibration.
    private var key: String { "calibration."+(peripheral?.identifier.uuidString ?? "-")+"."+mount+(stone ? "" : "."+grip.rawValue) }
    override init() {
        super.init()
        let saved = UserDefaults.standard.double(forKey:"gain")
        if (0.25...2.0).contains(saved) { gain = saved }
        status = "Connect Triki and leave the "+thing+" still for a second."
        outputs.bridge.start()
        NotificationCenter.default.addObserver(forName:NSApplication.willTerminateNotification,object:nil,queue:.main) { [weak self] _ in
            self?.outputs.stopVoice()
            if let self, self.talk.listening { self.outputs.stopListening(self.talkInput,shortcut:self.prefs.ownKey) } // nothing must go on listening
        }
        wheel.over = { [weak self] item in self?.hover(item) }
        wheel.chosen = { [weak self] item in self?.point(item) }
        timer = Timer.scheduledTimer(withTimeInterval:0.5,repeats:true) { [weak self] _ in self?.tick() }
        connect() // PALM looks for Triki by itself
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
        outputs.stopVoice(); cutTalk()
        radial = nil; wheel.hide()
        announce = true; dropout = Dropout()
        pid = -1; disarm()
        detail = ""
        motion = Motion(); clutch = Clutch(); taps = Taps()
        // On a stone the calibrated flat stays neutral, even if a palm is leaning it right now.
        if stone, wizard == nil, let p = profile { motion.flat = p.normal; motion.reach = p.reach }
        ready = false; axes = .zero; spin = 0; degrees = 0; held = false
        if wizard != nil { wizard = Wizard(stone:stone); heading = Heading() }
        if heading.turned == 0 { nose = 0 }
        progress = nil; hint = ""; buffer.removeAll()
        status = stone && heading.turned == 0 ? "Point the stone's nose at the screen and let go for a second." : "Let go of the "+thing+" for a second to set zero."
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
                guard w.draft.valid() else { throw CalError("Calibrate again.") }
                let data = try JSONEncoder().encode(w.draft)
                UserDefaults.standard.set(data,forKey:key)
                profile = w.draft; wizard = nil; tracked = nil; disarm()
                detail = "Calibration saved · "+mount
                status = "Put the "+thing+" back as it was."
            } else { wizard = w }
        } catch { hint = error.localizedDescription }
    }
    /// Looks for Triki until Disconnect, however often the link drops.
    func connect() {
        active = true; link = "Checking Bluetooth…"; nap.wake(); asleep = false
        if let manager = central { centralManagerDidUpdateState(manager) }
        else { central = CBCentralManager(delegate:self,queue:.main) }
    }
    /// Walks through taps, clicks and knocks and saves what the sensor said, to tell them apart.
    func recordTaps() {
        guard live, recorder == nil, wizard == nil else { return }
        zero()
        recorder = Take(); recording = true
    }
    private func capture(_ s:Sample,_ t:Double) {
        guard let event = recorder?.add(s,at:t) else { return }
        switch event {
        case .ready(let i):
            let step = Take.steps[i]
            status = "Recording · next: "+step.title
            hud.show("Next: "+step.title,step.hint,"hourglass",Take.lead)
        case .go(let i):
            let step = Take.steps[i]
            status = "Recording · "+step.title
            NSSound(named:"Tink")?.play()
            hud.show(step.title,step.hint,"record.circle",step.seconds)
        case .done:
            NSSound(named:"Glass")?.play()
            endRecording(); zero()
        }
    }
    /// Also when stopped early: what was recorded is kept.
    func endRecording() {
        guard let take = recorder else { return }
        recorder = nil; recording = false
        let folder = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("PALM/recordings")
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd-HHmmss"
        let file = folder.appendingPathComponent("taps-"+stamp.string(from:Date())+".csv")
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            try take.csv.write(to:file,atomically:true,encoding:.utf8)
            detail = "Recording saved: "+file.lastPathComponent
            hud.show("Recording saved",take.done ? "That is all, thank you" : "Stopped early, what was recorded is kept","checkmark.circle",5)
        } catch {
            detail = "Recording not saved: "+error.localizedDescription
            hud.show("Recording not saved",error.localizedDescription,"exclamationmark.triangle",5)
        }
    }
    func stop(_ message: String = "Not connected") {
        active = false; central?.stopScan()
        nap.wake(); asleep = false
        release()
        link = message; status = "Connect Triki and leave the "+thing+" still for a second."
    }
    /// The link dropped: lets go of Triki and looks for it again.
    private func lose(_ message:String) {
        release()
        link = message+" · looking again…"; status = "Press the button if Triki is asleep."
        DispatchQueue.main.asyncAfter(deadline:.now()+2) { [weak self] in self?.search() }
    }
    private func search() {
        guard active, peripheral == nil, let central, central.state == .poweredOn else { return }
        // Asleep, every advertisement counts: a silence and then a call is Triki waking.
        central.scanForPeripherals(withServices:nil,options:nap.asleep ? [CBCentralManagerScanOptionAllowDuplicatesKey:true] : nil)
    }
    /// Lets Triki sleep, to spare its battery.
    private func doze() {
        release()
        nap.sleep(at:now); asleep = true
        link = "Triki asleep · press the button to wake it"; status = "Press the button on the "+thing+" to wake it."
        toast("Triki asleep","Press the button to wake it","moon.zzz")
        search()
    }
    private func release() {
        endRecording()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        if let p = peripheral { p.delegate = nil; central?.cancelPeripheralConnection(p) }
        peripheral = nil; rx = nil; led = nil; lit = false; profile = nil; shown = nil
        gauge = nil; battery = nil
        decoder = Decoder(); last = 0; live = false; cancel(); recenter(); view3D = false
        detail = ""; target = ""
    }
    private func tick() {
        let check = AXIsProcessTrusted()
        if trusted != check { trusted = check; disarm() }
        if bridgeStatus != outputs.bridge.status { bridgeStatus = outputs.bridge.status }
        outputs.expireVoice()
        if felt != 0 && now > feltUntil { felt = 0 }
        guard active else { return }
        if let why = Watchdog.lapse(held:peripheral != nil,taken:taken,last:last,now:now) { lose(why); return }
        if live && now-last > 0.35 { live = false; zero(); link = "Data stopped" }
        if live, let gauge, now-asked > 300 { asked = now; peripheral?.readValue(for:gauge) }
    }
    func centralManagerDidUpdateState(_ central:CBCentralManager) {
        guard active else { return }
        switch central.state {
        case .poweredOn:
            guard peripheral == nil else { return }
            link = "Looking for Triki…"; status = "Press the button if Triki is asleep."
            search()
        case .poweredOff: release(); link = "Turn on Bluetooth on the Mac" // the search resumes with Bluetooth
        case .unauthorized: stop("Allow Bluetooth in Privacy settings")
        case .unsupported: stop("Bluetooth LE is not available")
        default: link = "Waiting for Bluetooth…"
        }
    }
    func centralManager(_ central:CBCentralManager,didDiscover p:CBPeripheral,advertisementData data:[String:Any],rssi RSSI:NSNumber) {
        guard active, peripheral == nil, [p.name,data[CBAdvertisementDataLocalNameKey] as? String].compactMap({$0}).contains(where:{$0.lowercased().hasPrefix("triki")}) else { return }
        guard nap.advertised(at:now) else { return } // it was let go and has not slept yet
        asleep = false
        central.stopScan(); peripheral = p; p.delegate = self
        load(); taken = now; link = "Connecting…"; central.connect(p)
        // In the background macOS may nap an app, and a stalled stream resets the zero.
        if activity == nil { activity = ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep,reason:"Reading the Triki sensor") }
    }
    func centralManager(_ central:CBCentralManager,didConnect p:CBPeripheral) {
        if p === peripheral { p.discoverServices([service,power]) }
    }
    func centralManager(_ central:CBCentralManager,didFailToConnect p:CBPeripheral,error:Error?) {
        if p === peripheral { lose("Could not connect") }
    }
    func centralManager(_ central:CBCentralManager,didDisconnectPeripheral p:CBPeripheral,error:Error?) {
        if p === peripheral { lose("Triki disconnected") }
    }
    func peripheral(_ p:CBPeripheral,didDiscoverServices error:Error?) {
        guard p === peripheral else { return }
        guard let s = p.services?.first(where:{$0.uuid == service}) else { lose("Triki service not found"); return }
        p.discoverCharacteristics([input,output,lamp],for:s)
        if let battery = p.services?.first(where:{$0.uuid == power}) { p.discoverCharacteristics([powerLevel],for:battery) }
    }
    func peripheral(_ p:CBPeripheral,didDiscoverCharacteristicsFor s:CBService,error:Error?) {
        guard p === peripheral else { return }
        if s.uuid == power {
            gauge = s.characteristics?.first(where:{$0.uuid == powerLevel})
            guard let gauge else { return }
            asked = now; p.readValue(for:gauge)
            if gauge.properties.contains(.notify) { p.setNotifyValue(true,for:gauge) }
            return
        }
        rx = s.characteristics?.first(where:{$0.uuid == output})
        led = s.characteristics?.first(where:{$0.uuid == lamp}) // optional: control works without it
        guard rx != nil, let tx = s.characteristics?.first(where:{$0.uuid == input}) else { lose("Sensor channels not found"); return }
        p.setNotifyValue(true,for:tx)
    }
    func peripheral(_ p:CBPeripheral,didUpdateNotificationStateFor c:CBCharacteristic,error:Error?) {
        guard p === peripheral, c.uuid == input else { return } // the battery's refusal stops nothing
        guard c.isNotifying, let rx else { lose("No Bluetooth notifications"); return }
        p.writeValue(Data([0x20,0x10,0,0xD0,7,0x68,0,3]),for:rx,type:rx.properties.contains(.write) ? .withResponse : .withoutResponse)
    }
    func peripheral(_ p:CBPeripheral,didWriteValueFor c:CBCharacteristic,error:Error?) {
        if p === peripheral && c.uuid == output && error != nil { lose("The sensor did not start") }
    }
    func peripheral(_ p:CBPeripheral,didUpdateValueFor c:CBCharacteristic,error:Error?) {
        if p === peripheral && c.uuid == powerLevel {
            guard let data = c.value, error == nil else { return }
            battery = Battery.level(data)
            return
        }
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
            let at = t-step*Double(frames.count-i-1)
            if recorder != nil { capture(s,at); continue } // the sensor as it comes
            if nap.untouched(s,at:at) && prefs.sleeps != false && wizard == nil { doze(); return }
            process(s,at)
        }
    }
    /// Commands go to this app: it has a profile and the chosen mode allows it.
    private func allows(_ id:String) -> Bool { mode == .automatic || (mode != .monitor && mode == Mode.forApp(id)) }
    private func lifts(_ context:Context) -> Bool { stone && context.spatial && (trusted || context.bridged) }
    private var blenderMissing: Bool { !outputs.bridge.connected.contains("blender") }
    private static let addOnNeeded = "Blender is not connected. Enable the PALM add-on in Blender."
    /// Shows the add-on that ships in the app, to be dropped onto Blender's window.
    func showAddOn() {
        if let url = Bundle.main.url(forResource:"palm_blender",withExtension:"py") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        detail = "Drag palm_blender.py onto Blender's window, tick Enable on Install, then OK."
    }
    private func light(_ on:Bool) {
        lit = on
        guard let p = peripheral, let led else { return }
        p.writeValue(Data([on ? 1 : 0]),for:led,type:led.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse)
    }
    private func lift(_ a:Alignment,context:Context,app:pid_t) {
        if context == .blender && blenderMissing {
            detail = Self.addOnNeeded
            toast("Blender is not connected","Enable the PALM add-on in Blender","exclamationmark.triangle")
            return
        }
        // SolidCraft's and Blender's views can be set outright, so the model lies exactly as the stone does.
        let direct = context == .cad ? outputs.control.answers() : context == .blender
        air = Air(a,pose:tracked ?? Pose(a,heading:heading),bias:motion.bias,direct:direct,flips:context == .builds)
        flightApp = app; flightContext = context; flying = true
        disarm(); pulse(.mode)
        axes = .zero; degrees = 0; spin = 0
        currentTool = "In hand"
        status = Self.inHand
        if context == .cad && !direct {
            detail = "For an exact view, turn on Agents through MCP in SolidCraft: Preferences, Assistant."
            toast("In hand, approximate view","Turn on “Agents through MCP” in SolidCraft","exclamationmark.triangle")
        } else {
            toast("Stone in hand",context == .builds ? "Keep the pointer on the model" : "The model turns with it","hand.raised")
        }
    }
    private static let inHand = "Stone in hand · click, or set it down and tap twice, to put it back. Hold for the menu."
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
    /// Every reading goes to the tap detector, on the desk and in the hand.
    private func hear(_ s:Sample) -> Int? {
        let heard = taps.add(s,every:period)
        guard stone, prefs.taps != false else { return nil }
        if taps.felt > 0 {
            if felt != taps.felt { felt = taps.felt }
            feltUntil = now+2
        }
        return heard
    }
    private func startTalk(app:pid_t,at t:Double) {
        guard let steps = talk.begin(at:t) else {
            toast("Still sending","Hold again in a moment","hourglass")
            return
        }
        talkInput = prefs.voiceInput.resolved(in:bundle(app))
        if trusted { Outputs.askForText(app) }
        if !steps.isEmpty {
            let result = talkInput != .handy && !trusted ? "Accessibility permission needed" : outputs.toggle(talkInput,shortcut:prefs.ownKey)
            guard result.hasPrefix("Voice input") else {
                talk = Talk(); detail = result
                toast(result,"Hold to talk","exclamationmark.triangle")
                return
            }
        }
        talkApp = app; pulse(.action)
        status = "Listening · let go to send."
        toast("Listening","Let go to send","mic")
    }
    /// The button is up: Handy is told to stop, and Return waits for what it types.
    private func sendTalk() {
        announce = false; disarm() // the press was spent talking, so its release is no click
        pulse(.action)
        toast("Sending","When the words are in","paperplane")
        watchTalk()
    }
    /// Stops listening without sending: what was said stays in the text field.
    private func cutTalk() {
        guard talk.recording else { return }
        talk.end(send:false,at:now)
        toast("Not sent","The words stay, you send them","exclamationmark.triangle")
        watchTalk()
    }
    /// On its own clock, so a lost Triki cannot leave Handy listening or a message unsent.
    private func watchTalk() {
        guard talkTimer == nil else { return }
        talkTimer = Timer.scheduledTimer(withTimeInterval:0.05,repeats:true) { [weak self] _ in self?.tickTalk() }
    }
    private func tickTalk() {
        // Only counts are read: how often the clipboard changed and how long the text in the field is.
        let field = trusted && talk.pending ? Outputs.typed(talkApp) : nil
        switch talk.tick(clipboard:NSPasteboard.general.changeCount,field:field,at:now) {
        case .toggle: outputs.stopListening(talkInput,shortcut:prefs.ownKey)
        case .send:
            let problem:String? = !trusted ? "PALM needs Accessibility to press Return" :
                NSWorkspace.shared.frontmostApplication?.processIdentifier != talkApp ? "You switched apps" : nil
            if let problem {
                detail = "Not sent: "+problem
                toast("Not sent",problem,"exclamationmark.triangle")
            } else {
                outputs.enter(); pulse(.action)
                detail = "Dictation sent."
                toast("Sent","Voice input","paperplane.fill")
            }
        case .nothing:
            detail = "Not sent: PALM saw no words arrive."
            toast("Not sent","No words seen, press Return yourself","exclamationmark.triangle")
        case nil: break
        }
        if !talk.pending { talkTimer?.invalidate(); talkTimer = nil }
    }
    private func carryOut(_ action:Action,tool:Tool,context:Context,app:pid_t) {
        guard action != .none else { return }
        if action == .dictate && talk.busy(at:now) {
            toast("Still sending","Try again in a moment","hourglass")
            return
        }
        // Handy is told by command line; the other voice inputs need their keys pressed.
        let input = prefs.voiceInput.resolved(in:bundle(app))
        let allowed = trusted || action == .fit || (action == .dictate && input == .handy)
        // Claude Code sends by itself; elsewhere than in a chat, Return would do something else.
        let sends = action == .dictate && context == .chat && input != .claudeCode && prefs.autoSend != false && trusted
        if action == .dictate && trusted { Outputs.askForText(app) }
        // What is there before a dictation stops, to know its words when they arrive.
        let held = outputs.voice.listening, clipboard = NSPasteboard.general.changeCount
        let field = sends ? Outputs.typed(app) : nil
        let result = allowed ? outputs.action(action,context:context,pid:app,voice:input,shortcut:prefs.ownKey) : "Accessibility permission needed"
        if allowed && (result == action.title || result.hasPrefix("Voice input")) {pulse(.action)}
        // Did this press end a dictation? Handy does not say, so its clicks are counted; a hold after a
        // click also goes on with what Handy is already hearing.
        let ended = input == .handy ? result == "Voice input toggled" && talk.clicked(at:now) : held && result == "Voice input off"
        detail = result == action.title ? "Last command: "+result : result
        if sends && ended {
            talk.ended(clipboard:clipboard,field:field,at:now)
            talkApp = app; talkInput = input
            toast("Sending","When the words are in","paperplane")
            watchTalk()
        } else { toast(result,context.title+" · "+tool.title,tool.icon) }
    }
    private func openRing(_ tool:Tool,context:Context,app:pid_t,holding:Bool,at t:Double) {
        let view = Choice.view(in:context,app:bundle(app))
        let items = Choice.list(prefs.map(context),lifts:lifts(context),talks:prefs.talks(context),view:view)
        guard items.count > 1 else { return }
        let ring = Ring(count:items.count,current:items.firstIndex(of:.tool(tool)) ?? 0)
        radial = OpenRing(items:items,ring:ring,context:context,app:app,touched:t,released:!holding)
        pulse(.mode)
        status = "Menu · tilt or point to an item and click."
        wheel.show(items,pick:ring.pick)
    }
    private func bundle(_ app:pid_t) -> String { NSRunningApplication(processIdentifier:app)?.bundleIdentifier ?? "" }
    private func closeRing() {
        guard radial != nil else { return }
        radial = nil; wheel.hide(); disarm()
    }
    private func hover(_ item:Int) {
        guard var r = radial, item < r.items.count else { return }
        r.touched = now
        if r.ring.pick != item { r.ring = Ring(count:r.items.count,current:item); wheel.show(r.items,pick:item) }
        radial = r
    }
    private func point(_ item:Int) {
        if radial == nil { wheel.hide() } // the preview from the profile editor
        else { radial?.pointed = item }
    }
    private func take(_ item:Choice,from r:OpenRing) -> Choice {
        announce = false; closeRing()
        let tool = selected[r.context] ?? prefs.map(r.context).tools[0]
        switch item {
        case .tool(let next):
            if next != tool {pulse(.mode)}
            selected[r.context] = next; currentTool = next.title
            toast(next.title,r.context.title+" · "+next.hint,next.icon)
        case .action(let action): carryOut(action,tool:tool,context:r.context,app:r.app)
        case .enter3D, .leave3D:
            view3D = item == .enter3D
            if view3D { selected[.builds] = nil }
            if let next = prefs.context(bundle(r.app),own:Bundle.main.bundleIdentifier ?? "pl.servil.palm",view3D:view3D) {
                let tool = selected[next] ?? prefs.map(next).tools[0]
                currentTool = tool.title; pulse(.mode)
                if view3D { toast(next.title,"Point at the model, then tilt and turn",item.icon) }
                else { toast(tool.title,next.title+" · "+tool.hint,tool.icon) }
            }
        }
        return item
    }
    /// While the menu is open, tilting picks, a click takes the pick and another hold closes.
    /// Returns what was taken.
    @discardableResult
    private func steer(_ reading:Reading,_ axes:SIMD2<Double>,_ t:Double) -> Choice? {
        guard var r = radial else { return nil }
        if let i = r.pointed, i < r.items.count { return take(r.items[i],from:r) }
        // A press jolts the stone, so the pick holds still while the button is down.
        if reading.held { r.touched = t; radial = r; return nil }
        if !r.released { r.released = true; radial = r; return nil }
        if let duration = reading.click {
            if duration < 0.6 { return take(r.items[r.ring.pick],from:r) }
            announce = false; closeRing()
            return nil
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
        let view = Choice.view(in:context,app:"com.anthropic.claudefordesktop")
        wheel.show(Choice.list(prefs.map(context),lifts:stone && context.spatial,talks:prefs.talks(context),view:view),pick:0)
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
        // Set down and tapped twice, the stone goes back to the desk.
        let back = hear(s) == 2 && radial == nil && !flight.landing
        if back { flight.land() }
        if !stays { flight.land(); closeRing() } // after the update, so a click elsewhere cannot lift it again
        var picked:Choice?
        switch event {
        case .none, .click: break
        case .turn(let points): if stays { outputs.orbit(points,context:context) }
        case .look(let view): if stays { outputs.look(view,context:context) }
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
            // A tool works on the desk, so picking one sends the stone there. So does leaving 3D.
            if case .tool? = item { picked = item; flight.land() }
            if item == .leave3D { picked = item; flight.land() }
            // Fitting animates, and turning meanwhile would stop it halfway.
            if case .action(.fit)? = item { flight.wait(until:t+Air.viewSettles) }
        }
        if radial == nil {
            if flight.menu { flight.closeMenu(); status = Self.inHand }
        } else if !flight.menu { flight.openMenu() }
        air = flight
        if flying != !flight.landing {
            flying = !flight.landing
            // Put back with a click, the stone orbits again, whatever tool was in use before.
            if !flying && picked == nil && stays { selected[context] = nil }
            currentTool = flying ? "In hand" : "Landing"
            status = flying ? Self.inHand : "Put the stone on the desk and let go."
            if back { toast("Stone on the desk","Tilting controls again","arrow.down.to.line") }
            else if let picked { toast(picked.title,"Put the stone on the desk",picked.icon) }
            else { toast(flying ? "Stone in hand" : "Put the stone on the desk",flying ? "The model turns with it" : "Then tilting controls again",flying ? "hand.raised" : "arrow.down.to.line") }
        }
        show(flight.pose,t)
        if t-lastUI > 0.04 || held != s.held {
            lastUI = t; held = s.held
            nose = flight.heading.turned*(profile?.clockwise ?? -1)
        }
    }
    private func process(_ s:Sample,_ t:Double) {
        if air != nil { fly(s,t); return }
        if talk.released(down:s.held,at:t) { sendTalk() }
        // Heard on every reading; acted on further down, only where a command could be sent.
        let tapped = hear(s)
        follow(s,t)
        guard let reading = motion.update(s,at:t), let n = motion.normal else {
            // A single spoiled reading is skipped; control stops only when they keep coming.
            guard dropout.lasts(at:t) else { return }
            announce = true; disarm()
            if ready { ready = false; held = false; axes = .zero; spin = 0; degrees = 0; status = "No steady signal. Level the "+thing+"." }
            if progress != nil { progress = nil; hint = "Data was interrupted. Record again." }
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
        let own = Bundle.main.bundleIdentifier ?? "pl.servil.palm"
        let app = NSWorkspace.shared.frontmostApplication
        let id = app?.bundleIdentifier ?? ""
        let talks = prefs.context(id,own:own,view3D:view3D).map(prefs.talks) ?? false
        // Where holding talks, it takes the button itself to be down, so a press let go in time stays a click.
        let longPress = hold.reached(talks ? Talk.hold : 0.6,held:reading.held,turned:clutch.turned,at:t) && (s.held || !talks)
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
            if status != "Calibrating · commands off" { status = "Calibrating · commands off" }
            collect(reading,n,t); return
        }
        func wait(_ message:String) {
            if status != message { status = message }
            outputs.stopVoice(); cutTalk(); closeRing(); disarm()
            if longPress { toast(talks ? "Not listening" : "Menu did not open",message,"exclamationmark.triangle") } // a silent hold looks broken
        }
        guard valid else { wait(profile == nil ? "This enclosure needs calibration." : "The sensor has moved in its seat. Set zero or recalibrate."); return }
        guard !paused else { wait("Paused · commands off"); return }
        guard let current = app?.processIdentifier,
              let context = prefs.context(id,own:own,view3D:view3D),
              allows(id) else {
            pid = -1
            if currentTool != "Monitor" {currentTool = "Monitor"}
            let off = !prefs.desktop && !id.isEmpty && id != own && Context.match(id) == .desktop
            wait(mode == .monitor ? "Monitor only · commands off" : off ? "Control is off in this app. Turn it on under Apps, Desktop." : "Switch to an app you want to control."); return
        }
        let m = prefs.map(context)
        let tool = selected[context] ?? m.tools[0]
        if pid != current {
            outputs.stopVoice(); closeRing(); announce = true; disarm(); pid = current; currentTool = tool.title
            toast(tool.title,context.title+" · "+tool.hint,tool.icon)
            cutTalk() // last, so its note is the one that stays
        }
        if radial != nil {
            // Turning a held stone sets it straight, so it is not a menu gesture. Nor is talking.
            if setStraight || (reading.held && abs(clutch.turned) > 8) || (talks && longPress) { closeRing() }
            else { steer(reading,vector,t); return }
        }
        // The menu opens while the button is still down, so the wait can be seen. A hold is meant,
        // so it does not wait for a level stone as the tilt commands do.
        if longPress {
            switch m.press(talks ? Talk.hold : 0.6,lifts:lifts(context),talks:talks) {
            case .menu: openRing(tool,context:context,app:current,holding:true,at:t); return
            case .talk: startTalk(app:current,at:t); return
            default: break
            }
        }
        if talk.recording { return } // nothing else happens while it listens
        if !arming.armed {
            let neutral = Arming.neutral(vector,turn:turn) && !reading.held && reading.click == nil
            if arming.update(neutral:neutral,at:t) {
                let advice = "Release the button and level the "+thing+"."
                status = "Waiting for level. "+advice
                toast("Waiting for level",advice,"scope")
            }
            if !arming.armed {return}
            status = "Control is on."
        }
        if let tapped {
            announce = false
            // Two taps lift the stone into the hand, three start or stop voice input.
            if tapped == 3 { carryOut(.dictate,tool:tool,context:context,app:current) }
            else if lifts(context), let a = profile { lift(a,context:context,app:current) }
            disarm(); return
        }
        if reading.held { return }
        if let duration = reading.click {
            defer {announce = false; disarm()}
            if setStraight {
                detail = "Stone straightened, no command sent."
                toast("Stone straightened","No command sent","arrow.clockwise")
            } else {
                switch m.press(duration,lifts:lifts(context),talks:talks) {
                case .lift: if let a = profile { lift(a,context:context,app:current) }
                case .menu: openRing(tool,context:context,app:current,holding:false,at:t)
                case .act: carryOut(m.action,tool:tool,context:context,app:current)
                case .talk: break // held too long for a click, and not heard as a hold
                }
            }
            return
        }
        let native = context.bridged && tool != .pointer
        if native && context == .blender && blenderMissing {
            if status != Self.addOnNeeded {
                status = Self.addOnNeeded
                toast("Blender is not connected","Enable the PALM add-on in Blender","exclamationmark.triangle")
            }
            return
        }
        guard trusted || native else {
            let warning = "No Accessibility permission: cursor and scrolling don't work."
            if status != warning {
                status = warning
                toast("Accessibility needed","Cursor and scrolling don't work without it","exclamationmark.triangle")
            }
            return
        }
        outputs.move(tool,context:context,pid:current,axes:vector,turn:turn,dt:reading.dt,gain:gain*m.speed,time:t)
    }
}
