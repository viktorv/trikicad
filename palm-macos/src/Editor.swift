import SwiftUI
import AppKit
struct Editor:View {
    @ObservedObject var c:Controller
    /// Catches the keys while a shortcut is being recorded.
    @State private var monitor:Any? = nil
    var choice:Context { c.choice }
    var m:Mapping { c.prefs.map(choice) }
    func update(_ change:(inout Mapping)->Void) {
        var next = m; change(&next)
        if next.valid(choice) {c.prefs.maps[choice] = next; c.index = 0}
    }
    var body:some View {
        HStack(alignment:.top,spacing:22) {
            ScrollView { VStack(alignment:.leading,spacing:5) {
                Text("APPS").font(.caption.bold()).tracking(1).foregroundStyle(.secondary).padding(.bottom,5)
                ForEach(Context.allCases,id:\.self) { item in
                    Button {c.choice = item; c.index = 0} label:{
                        HStack {
                            Image(systemName:c.prefs.map(item).tools[0].icon).frame(width:22)
                            Text(item.title)
                            Spacer()
                        }.padding(6).background(choice == item ? sea.opacity(0.18):.clear,in:RoundedRectangle(cornerRadius:10))
                    }.buttonStyle(.plain)
                }
                Divider()
                Toggle("Hints on screen",isOn:$c.prefs.hud)
                HStack {Slider(value:$c.prefs.dwell,in:0.6...3,step:0.1);Text(String(format:"%.1f s",c.prefs.dwell))}
                Text("Dead zone · "+String(format:"%.1f°",c.prefs.dead)).font(.callout)
                Slider(value:$c.prefs.dead,in:0.5...4,step:0.25)
                if c.stone {
                    Text("Full speed tilting away · "+String(format:"%.1f°",c.prefs.pushFull)).font(.callout)
                    Slider(value:Binding(get:{c.prefs.pushFull},set:{c.prefs.push = $0}),in:3...12,step:0.5)
                    Text("At most the calibrated tilt.").font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                Toggle("Trackpad tap",isOn:$c.prefs.haptics)
                HStack {
                    Button("Mode") {c.pulse(.mode,test:true)}
                    Button("Action") {c.pulse(.action,test:true)}
                }.controlSize(.small)
                Text("Felt only while a finger is on the trackpad.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Toggle("Sound",isOn:Binding(get:{c.prefs.sound == true},set:{c.prefs.sound = $0}))
            }.frame(width:181) }.frame(width:181)
            Divider()
            // Each column scrolls: what is longer than the window must not spill over the header.
            ScrollView { VStack(alignment:.leading,spacing:11) {
                HStack {
                    Text(choice.title).font(.title2.bold());Spacer()
                    Button("Reset") { c.prefs.maps[choice] = nil; c.index = 0 }
                }
                if choice == .builds {
                    Text("For a model in 3D Builds, in Claude or a browser. Hold the button there and pick 3D Builds in the menu; Leave 3D goes back. Keep the pointer on the model.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                if choice == .desktop {
                    Toggle("Use in all other apps too",isOn:$c.prefs.desktop)
                }
                Text("Menu items").font(.headline)
                Text("Checked items go round the menu, from the top. The first is on when you enter the app.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                ForEach(m.tools+choice.tools.filter{!m.tools.contains($0)},id:\.self) { t in
                    HStack {
                        Toggle("",isOn:Binding(get:{m.tools.contains(t)},set:{ on in
                            update {v in if on {v.tools.append(t)} else {v.tools.removeAll{$0 == t}}}
                        })).labelsHidden().disabled(m.tools == [t])
                        Label(t.title,systemImage:t.icon)
                        Spacer()
                        if let i = m.tools.firstIndex(of:t) {
                            Text(String(i+1)).foregroundStyle(.secondary)
                            Button {update { $0.tools.swapAt(i,i-1) }} label:{Image(systemName:"arrow.up")}.disabled(i == 0)
                            Button {update { $0.tools.swapAt(i,i+1) }} label:{Image(systemName:"arrow.down")}.disabled(i == m.tools.count-1)
                        }
                    }.frame(height:23)
                }
                Divider()
                if choice == .chat && c.prefs.voiceInput != .claudeCode {
                    Toggle("Send when dictation ends",isOn:Binding(get:{c.prefs.autoSend != false},set:{c.prefs.autoSend = $0}))
                    Toggle("Hold to talk, let go to send",isOn:Binding(get:{c.prefs.talk == true},set:{c.prefs.talk = $0}))
                }
                if c.stone && choice.spatial {
                    Text("PALM D: a click lifts the stone into your hand, a hold opens the menu. The action below is in that menu, on the desk and in the hand.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                } else if c.prefs.talks(choice) {
                    Text("Hold the button while you speak; PALM presses Return once the words are in. A click opens the menu, and the action below is in it. With Handy, leave its own Auto Submit off.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                } else {
                    Picker("Menu opens on",selection:Binding(get:{m.tapCycles},set:{v in update{$0.tapCycles = v}})) {
                        Text("Click").tag(true); Text("Hold 0.6 s").tag(false)
                    }.pickerStyle(.segmented)
                }
                Picker(c.prefs.talks(choice) || c.stone && choice.spatial ? "Action" : m.tapCycles ? "Hold does" : "Click does",selection:Binding(get:{m.action},set:{v in update{$0.action = v}})) {
                    ForEach(choice.actions,id:\.self){ a in Text(a.title).tag(a) }
                }
                if choice.actions.contains(.dictate) {
                    Picker("Voice input",selection:Binding(get:{c.prefs.voiceInput},set:{c.prefs.voice = $0})) {
                        ForEach(VoiceInput.allCases,id:\.self) { v in Text(v.title).tag(v) }
                    }
                    Text(c.prefs.voiceInput.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    if c.prefs.voiceInput == .own {
                        HStack {
                            Button(monitor == nil ? "Record shortcut" : "Press the keys…") { listenForShortcut() }
                            Text(c.prefs.ownKey?.name ?? "none yet").font(.body.monospaced())
                        }
                        Toggle("Held down while I speak",isOn:Binding(get:{c.prefs.ownKey?.hold ?? true},set:{c.prefs.ownKey?.hold = $0})).disabled(c.prefs.ownKey == nil)
                    }
                }
                HStack {
                    Text("Speed"); Slider(value:Binding(get:{m.speed},set:{v in update{$0.speed = v}}),in:0.25...2,step:0.05)
                    Text(String(format:"%.2f ×",m.speed)).monospacedDigit()
                }
                Spacer(minLength:0)
                Button { c.previewRing(choice) } label:{Label("Show menu",systemImage:"circle.grid.cross")}
                    .buttonStyle(.borderedProminent).tint(sea).controlSize(.large)
                Text("Try it without Triki: the menu shows at the cursor for three seconds.").font(.callout).foregroundStyle(.secondary)
            }.frame(width:430) }.frame(width:430)
        }.frame(height:580).tint(sea).onDisappear { stopListening() }
    }
    /// The next keys pressed in this window become the dictation shortcut; Escape keeps the old one.
    private func listenForShortcut() {
        stopListening()
        monitor = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { event in
            if event.keyCode != 53 {
                var flags:UInt64 = 0
                for (modifier,flag) in [(NSEvent.ModifierFlags.control,KeyStroke.control),(.option,KeyStroke.option),(.shift,KeyStroke.shift),(.command,KeyStroke.command)] where event.modifierFlags.contains(modifier) { flags |= flag }
                let signs = Shortcut.modifiers.filter { flags & $0.flag != 0 }.map(\.sign).joined()
                let named:[UInt16:String] = [49:"Space",36:"Return",48:"Tab",51:"Delete",122:"F1",120:"F2",99:"F3",118:"F4",96:"F5",97:"F6",98:"F7",100:"F8",101:"F9",109:"F10",103:"F11",111:"F12"]
                let key = named[event.keyCode] ?? (event.charactersIgnoringModifiers ?? "?").uppercased()
                c.prefs.ownKey = Shortcut(code:event.keyCode,flags:flags,hold:c.prefs.ownKey?.hold ?? true,name:signs+key)
            }
            stopListening()
            return nil
        }
    }
    private func stopListening() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
struct Tray: View {
    @ObservedObject var c:Controller
    @Environment(\.openWindow) var openWindow
    var body:some View {
        Text(c.link)
        if let level = c.battery { Text("Battery \(level) %") }
        if c.recording { Button("Stop recording") { c.endRecording() } }
        else { Button("Record taps") { c.recordTaps() }.disabled(!c.live) }
        Text(c.paused ? "Paused" : c.live ? c.currentTool : "PALM")
        Button("Open PALM") {openWindow(id:"main"); NSApp.activate(ignoringOtherApps:true)}
        Button(c.paused ? "Resume":"Pause") {c.paused.toggle()}
        Button(c.active && !c.asleep ? (c.live ? "Disconnect":"Stop looking"):"Connect") {if c.active && !c.asleep {c.stop()} else {c.connect()}}
        Divider()
        Button("Quit PALM") {c.stop(); NSApp.terminate(nil)}
    }
}
