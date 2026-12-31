import Foundation

/// Ticks as the app does, twenty times a second, and collects what comes out.
private func run(_ talk:inout Talk,from:Double,to:Double,clipboard:Int) -> [(step:Talk.Step,at:Double)] {
    stride(from:from,to:to,by:0.05).compactMap { time in talk.tick(clipboard:clipboard,at:time).map { ($0,time) } }
}

func talkTests() throws {
    // Holding to talk is off until chosen, and then only for chat apps.
    var prefs = Preferences()
    precondition(!prefs.talks(.chat))
    let saved = try JSONEncoder().encode(prefs)
    precondition(!String(data:saved,encoding:.utf8)!.contains("talk"))
    let loaded = try JSONDecoder().decode(Preferences.self,from:saved)
    precondition(loaded.talk == nil,"preferences from before still load")
    prefs.talk = true
    precondition(Context.allCases.filter(prefs.talks) == [.chat])
    prefs.voice = .claude
    precondition(prefs.talks(.chat),"an app's own key is held and let go just the same")
    prefs.voice = .claudeCode
    precondition(!prefs.talks(.chat))

    // With it on, a hold talks and a click opens the menu, which keeps "Voice input".
    let chat = Context.chat.defaults
    precondition(chat.press(0.2,lifts:false,talks:true) == .menu)
    precondition(chat.press(Talk.hold,lifts:false,talks:true) == .talk && chat.press(2,lifts:false,talks:true) == .talk)
    precondition(chat.press(0.2,lifts:false) == .act && chat.press(0.7,lifts:false) == .menu,"without it the button is as before")
    precondition(Choice.list(chat,lifts:false,talks:true).contains(.action(.dictate)))
    precondition(!Choice.list(chat,lifts:false).contains(.action(.dictate)))

    // Hold, talk, let go: Handy starts and stops, and Return follows its paste.
    var talk = Talk()
    precondition(talk.begin(at:10) == [.toggle] && talk.recording && talk.listening && !talk.pending)
    precondition(!talk.released(down:true,at:11))
    precondition(!talk.released(down:false,at:12) && !talk.released(down:true,at:12.01) && talk.recording,"a bounce ended the talk")
    precondition(!talk.released(down:false,at:13) && talk.released(down:false,at:13.04) && !talk.recording)
    precondition(talk.listening && talk.busy(at:13.05),"Handy has not been told to stop yet")
    precondition(run(&talk,from:13.05,to:14,clipboard:7).map(\.step) == [.toggle],"Handy is told to stop, once")
    precondition(!talk.listening && talk.busy(at:14) && !talk.busy(at:30),"Handy is writing")
    precondition(run(&talk,from:14,to:16,clipboard:7).isEmpty && talk.pending,"sent before anything was pasted")
    var steps = run(&talk,from:16,to:16.2,clipboard:8) // Handy puts the text on the clipboard,
    steps += run(&talk,from:16.2,to:17.5,clipboard:9) // then puts back what was there
    precondition(steps.map(\.step) == [.send] && steps[0].at >= 16.6-1e-6,"Return came while the clipboard was still changing: \(steps)")
    precondition(!talk.pending && run(&talk,from:18,to:60,clipboard:12).isEmpty)

    // A short hold: Handy gets time to start before it is told to stop.
    talk = Talk()
    _ = talk.begin(at:0)
    _ = talk.released(down:false,at:0.01)
    precondition(talk.released(down:false,at:0.05))
    steps = run(&talk,from:0.05,to:1,clipboard:1)
    precondition(steps.map(\.step) == [.toggle] && steps[0].at >= 0.5-1e-6)

    // Nothing heard, nothing sent.
    precondition(run(&talk,from:1,to:29,clipboard:1).isEmpty)
    precondition(run(&talk,from:29,to:32,clipboard:1).map(\.step) == [.nothing] && !talk.pending)
    precondition(run(&talk,from:32,to:40,clipboard:2).isEmpty,"sent after giving up")

    // Cut off while talking: Handy stops and the words stay in the field.
    talk = Talk()
    _ = talk.begin(at:0)
    talk.end(send:false,at:3)
    precondition(!talk.recording)
    precondition(run(&talk,from:3,to:4,clipboard:1).map(\.step) == [.toggle])
    precondition(run(&talk,from:4,to:6,clipboard:2).isEmpty && !talk.pending)
    // A send that is waiting can be dropped, before or after Handy is told to stop.
    _ = talk.begin(at:10); talk.end(send:true,at:12); talk.end(send:false,at:12)
    precondition(run(&talk,from:12,to:13,clipboard:1).map(\.step) == [.toggle] && !talk.pending)
    _ = talk.begin(at:20); talk.end(send:true,at:22)
    precondition(run(&talk,from:22,to:23,clipboard:1).map(\.step) == [.toggle])
    talk.end(send:false,at:23)
    precondition(run(&talk,from:23,to:25,clipboard:2).isEmpty && !talk.pending)

    // While Handy is still writing, a new hold waits. If nothing came for long, it may start again.
    talk = Talk()
    _ = talk.begin(at:0); talk.end(send:true,at:2)
    precondition(talk.begin(at:2.2) == nil && !talk.recording,"Handy had not even been told to stop")
    _ = run(&talk,from:2.2,to:3,clipboard:1)
    precondition(talk.begin(at:3) == nil && !talk.recording)
    precondition(talk.begin(at:11) == [.toggle] && talk.recording)

    // A dictation started from the menu: holding goes on with it and letting go sends it.
    talk = Talk()
    talk.clicked(at:0)
    precondition(talk.begin(at:5) == [] && talk.recording,"a second start would have stopped Handy")
    talk.end(send:true,at:7)
    precondition(run(&talk,from:7,to:8,clipboard:1).map(\.step) == [.toggle])
    precondition(run(&talk,from:8,to:9,clipboard:2).map(\.step) == [.send])
    talk.clicked(at:20); talk.clicked(at:22)
    precondition(talk.begin(at:23) == [.toggle],"started and stopped by clicks")
    talk.end(send:false,at:24); _ = run(&talk,from:24,to:25,clipboard:1)
    talk.clicked(at:30)
    precondition(talk.begin(at:200) == [.toggle],"a click long ago")

    // A dictation that was not held: once it is told to stop, Return waits for the words to arrive,
    // in Handy's clipboard or in the app's own text field.
    talk = Talk()
    precondition(!talk.clicked(at:0) && talk.clicked(at:5),"the second click ends it")
    talk.ended(clipboard:1,field:20,at:5)
    precondition(talk.pending && talk.busy(at:5.1))
    func watch(_ talk:inout Talk,from:Double,to:Double,field:Int?) -> [(step:Talk.Step,at:Double)] {
        stride(from:from,to:to,by:0.05).compactMap { time in talk.tick(clipboard:1,field:field,at:time).map { ($0,time) } }
    }
    precondition(watch(&talk,from:5,to:7,field:20).isEmpty,"nothing has arrived")
    precondition(watch(&talk,from:7,to:7.1,field:0).isEmpty,"a placeholder went away, which is not text arriving")
    precondition(watch(&talk,from:7.1,to:7.5,field:30).isEmpty && watch(&talk,from:7.5,to:8,field:44).isEmpty,"the words are still coming")
    let sent = watch(&talk,from:8,to:10,field:44)
    precondition(sent.map(\.step) == [.send] && sent[0].at > 8.2 && !talk.pending,"\(sent)")
    // An app that does not say what is typed: nothing is sent on a guess.
    talk.ended(clipboard:1,field:nil,at:20)
    precondition(watch(&talk,from:20,to:49,field:nil).isEmpty && watch(&talk,from:50,to:51,field:nil).map(\.step) == [.nothing])
    // A field first read late is only a starting point.
    talk.ended(clipboard:1,field:nil,at:60)
    precondition(watch(&talk,from:60,to:63,field:12).isEmpty && talk.pending)
}
