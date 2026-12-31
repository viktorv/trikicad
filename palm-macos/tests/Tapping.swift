import Foundation

/// Readings as the sensor gave them in the recording of 31 December: ax, ay, az, |gyro|, button.
private func readings(_ rows:String)->[Sample] {
    rows.split(whereSeparator:{ $0 == "/" || $0 == "\n" }).map { row in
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

    // Three taps whose second one rings for a quarter of a second, as recorded.
    let ringing = readings("""
    -0.003 -0.008 1.033 1/-0.080 -0.194 1.080 3/0.083 0.124 0.991 18/-0.001 0.085 1.031 13/-0.023 -0.024 1.036 5/0.003 -0.039 1.030 1/-0.006 -0.007 1.036 4/0.008 0.045 1.033 3
    -0.003 0.008 1.035 2/-0.003 -0.034 1.034 2/0.002 0.032 1.036 2/-0.007 0.088 1.044 4/-0.005 0.016 1.055 13/-0.030 -0.161 0.995 11/-0.007 -0.089 1.028 7/0.004 0.106 1.047 10
    0.010 0.073 1.048 3/-0.021 -0.109 1.017 8/-0.005 -0.041 1.031 3/0.013 0.069 1.044 5/-0.010 -0.024 1.034 3/-0.006 -0.047 1.027 1/-0.001 0.032 1.040 3/-0.006 -0.021 1.031 1
    -0.006 -0.012 1.032 1/-0.006 0.007 1.036 1/-0.006 -0.015 1.032 1/-0.007 0.000 1.037 1/-0.009 -0.009 1.035 1/-0.007 -0.004 1.036 1/-0.005 -0.005 1.034 1/-0.003 -0.007 1.035 1
    -0.002 -0.008 1.034 1/-0.003 -0.009 1.034 1/-0.048 -0.127 1.045 1/0.054 0.053 1.000 19/0.071 0.117 1.038 17/-0.103 -0.066 1.051 9/0.003 0.057 1.041 3/0.021 0.044 1.040 6
    -0.022 -0.034 1.040 10/0.006 0.004 1.038 8/0.028 -0.012 1.029 8/0.009 -0.106 1.007 9/-0.123 -0.171 0.996 11/0.051 0.011 1.069 24/-0.008 0.241 1.049 17/0.021 0.120 1.055 9
    -0.026 -0.112 1.027 18/-0.024 -0.205 0.990 8/-0.006 -0.019 1.050 14/0.015 0.138 1.048 12/0.003 0.086 1.050 7/-0.013 -0.104 1.014 10/-0.008 -0.102 1.020 5/-0.002 0.072 1.049 8
    0.004 0.048 1.042 1/-0.011 -0.074 1.020 4/-0.009 -0.016 1.034 2/-0.003 0.040 1.040 3/-0.008 -0.022 1.031 2/-0.009 -0.019 1.031 1/-0.004 0.015 1.038 2/-0.004 -0.013 1.033 1
    -0.004 -0.010 1.034 1/-0.002 -0.002 1.036 1/-0.003 -0.014 1.035 1/-0.003 -0.008 1.035 1/-0.003 -0.010 1.035 1/-0.003 -0.008 1.034 1/-0.175 -0.413 1.040 7/0.092 0.354 1.046 39
    0.290 0.193 0.955 17/-0.377 -0.100 1.118 17/0.165 -0.002 1.003 28/-0.006 0.022 1.040 11/-0.016 -0.018 1.037 6/-0.001 -0.047 1.026 4/-0.007 -0.048 1.025 1/-0.002 -0.017 1.036 5
    -0.016 0.002 1.041 7/-0.017 0.123 1.044 5/0.035 -0.022 1.035 8/-0.043 -0.118 1.014 5/0.001 0.003 1.039 6/0.009 0.071 1.043 4/-0.019 -0.035 1.033 3/0.002 -0.043 1.027 1
    """)

    /// Each blow starts this many seconds after a calm first second; returns what was heard.
    func hear(_ blows:[(at:Double,what:[Sample])],under base:(Int)->Sample? = { _ in nil })->[Int] {
        var stream = [Sample](), heard = [Int](), taps = Taps()
        for i in 0..<520 { stream.append(base(i) ?? still) }
        for blow in blows {
            let start = 104+Int((blow.at*104).rounded())
            for (i,s) in blow.what.enumerated() { stream[start+i] = s }
        }
        for s in stream { if let n = taps.add(s) { heard.append(n) } }
        return heard
    }
    // The card counts each tap as it is taken for one; a knock is never counted.
    func felt(_ blows:[[Sample]])->[Int] {
        var taps = Taps(), seen = [Int](), last = 0
        for s in Array(repeating:still,count:104)+blows.flatMap({ $0+Array(repeating:still,count:30-$0.count) })+Array(repeating:still,count:104) {
            _ = taps.add(s)
            if taps.felt != last && taps.felt > 0 { seen.append(taps.felt) }
            last = taps.felt
        }
        return seen
    }
    precondition(felt([tap]) == [1] && felt([tap,tap,tap]) == [1,2,3],"\(felt([tap,tap,tap]))")
    precondition(felt([knock]) == [])
    precondition(hear([(0,ringing)]) == [3],"a long ring is not a fourth tap: \(hear([(0,ringing)]))")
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
