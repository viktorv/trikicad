import Foundation

/// Readings as the sensor gave them in the recording of 31 December: ax, ay, az, |gyro|, button.
private func readings(_ rows:String)->[Sample] {
    rows.split(separator:"/").map { row in
        let v = row.split(separator:" "), n = v.prefix(4).map { Double($0)! }
        return Sample(gyro:V(n[3],0,0),acceleration:V(n[0],n[1],n[2]),held:v.count > 4)
    }
}

func tapTests() throws {
    let tap = readings("-0.070 -0.170 1.041 4/0.069 0.108 1.031 17/0.004 0.135 1.030 9/-0.028 -0.085 1.033 7/-0.002 -0.058 1.031 2/0.006 0.076 1.037 5/0.001 0.025 1.036 3/0.006 0.062 1.046 7/-0.019 -0.076 1.028 12/-0.021 -0.145 1.005 4/-0.005 0.044 1.052 9/0.024 0.096 1.043 3/-0.023 -0.048 1.031 6/-0.009 -0.066 1.024 0")
    let soft = readings("-0.037 -0.072 1.023 1/0.047 0.017 1.032 8/-0.024 0.064 1.045 5/-0.007 -0.006 1.033 2/0.000 -0.035 1.032 1")
    let knock = readings("-0.030 0.036 0.981 1/0.061 -0.006 1.110 1/-0.025 -0.084 1.031 2/-0.025 -0.017 1.025 2/0.003 0.041 1.030 2/-0.013 0.028 1.025 1")
    let click = readings("0.000 0.013 1.035 2 held/0.098 -0.007 1.163 7 held/-0.009 -0.005 1.042 8 held/0.002 0.011 1.032 1 held")
    let still = readings("-0.004 -0.005 1.034 1")[0]

    /// Each blow starts this many seconds after a calm first second; returns what was heard.
    func hear(_ blows:[(at:Double,what:[Sample])],under base:(Int)->Sample? = { _ in nil })->[Int] {
        var stream = [Sample](), heard = [Int](), taps = Taps()
        for i in 0..<520 { stream.append(base(i) ?? still) }
        for blow in blows {
            let start = 104+Int((blow.at*104).rounded())
            for (i,s) in blow.what.enumerated() { stream[start+i] = s }
        }
        for (i,s) in stream.enumerated() { if let n = taps.add(s,at:Double(i)/104) { heard.append(n) } }
        return heard
    }
    precondition(hear([(0,tap),(0.34,tap)]) == [2],"\(hear([(0,tap),(0.34,tap)]))")
    precondition(hear([(0,soft),(0.34,soft)]) == [2],"a soft pair")
    precondition(hear([(0,tap),(0.3,tap),(0.65,tap)]) == [3])
    precondition(hear([(0,tap)]) == [] && hear([(0,tap),(0.3,tap),(0.6,tap),(0.9,tap)]) == [],"one or four are nothing")
    precondition(hear([(0,tap),(0.9,tap)]) == [],"too far apart")
    // The ring of a tap, a second jolt a tenth of a second on, is not another tap.
    precondition(hear([(0,tap),(0.14,soft)]) == [] && hear([(0,tap),(0.14,soft),(0.35,tap),(0.49,soft)]) == [2])
    precondition(hear([(0,knock),(0.34,knock)]) == [],"a knock on the desk shakes the stone without turning it")
    precondition(hear([(0,click),(0.3,click)]) == [],"the button")
    precondition(hear([(0,tap),(0.34,tap),(0.55,click)]) == [],"a click after taps")
    // In a hand that turns it, and just after being moved.
    let turning:(Int)->Sample? = { _ in Sample(gyro:V(0,0,30),acceleration:V(0,0,1.03),held:false) }
    precondition(hear([(0,tap),(0.34,tap)],under:turning) == [])
    precondition(hear([(0,tap),(0.34,tap)],under:{ i in i > 80 && i < 103 ? turning(i) : nil }) == [],"not at rest before")
    // Set down on another side: the jolts were not taps.
    let leant = Sample(gyro:V(1,0,0),acceleration:V(0.18,0,1.01),held:false)
    precondition(hear([(0,tap),(0.34,tap)],under:{ i in i > 150 ? leant : nil }) == [],"it lies differently afterwards")
    // A hard spin spoils the group.
    precondition(hear([(0,tap),(0.34,tap),(0.5,[Sample(gyro:V(0,0,200),acceleration:V(0,0,1),held:false)])]) == [])
}
