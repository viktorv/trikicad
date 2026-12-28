import Foundation
import simd

/// The PALM D stone as a small solid, for drawing it the way it lies.
/// Millimetres: x to its right, y toward its nose, z up from its sole.
enum Stone3D {
    enum Part: Hashable {
        case body, base, sole, ring, button, mark
        /// Parts that lie on the body instead of closing it.
        var lies: Bool { self == .ring || self == .button || self == .mark }
    }
    struct Facet { let points: [V]; let part: Part }
    /// A facet as the viewer sees it: x right, y up.
    struct Shape { let points: [SIMD2<Double>]; let part: Part; let light: Double }

    private static let count = 24
    private static let centre = V(0,0,28)
    /// Nothing of the stone is drawn further than this from the middle.
    static let reach = 68.0

    /// One cross section of the body, as the printed model has it: half width, reach to the front and
    /// to the tail, and how round, how pinched and how hollowed at the thumb it is.
    private static func outline(_ z: Double,_ w: Double,_ front: Double,_ back: Double, round e: Double = 1,
                                nose: Double = 0, tail: Double = 0, dent: Double = 0, spread: Double = 20, chute: Double = 0) -> [V] {
        (0..<count).map { k in
            let t = 2*Double.pi*Double(k)/Double(count), c = cos(t), s = sin(t)
            func shaped(_ v: Double) -> Double { abs(v) > 1e-9 ? (v < 0 ? -1 : 1)*pow(abs(v),e) : 0 }
            var x = w*shaped(c)*(1-nose*pow(max(0,s),2)-tail*pow(max(0,-s),2))
            var y = (s >= 0 ? front : -back)*shaped(s)
            if abs(x) > 1e-6 {
                let hollow = dent*exp(-pow(y/spread,2))*min(1,abs(x)/(0.5*w))
                x -= x < 0 ? -hollow : hollow
            }
            if s > 0 { y += chute*exp(-pow(x/12,2)) }
            return V(x,y,z)
        }
    }
    private static func circle(_ z: Double,_ r: Double, at y: Double = 0) -> [V] {
        (0..<count).map { k in
            let t = 2*Double.pi*Double(k)/Double(count)
            return V(r*cos(t),y+r*sin(t),z)
        }
    }
    private static func band(_ low: [V],_ high: [V],_ part: Part) -> [Facet] {
        low.indices.map { i in
            let j = (i+1)%low.count
            return Facet(points:[low[i],low[j],high[j],high[i]],part:part)
        }
    }
    static let facets: [Facet] = {
        let base = [circle(0,18),circle(0.7,28),circle(2.9,38),circle(6,44.5),
                    outline(10,47.5,47.5,-47.5)]
        let body = [base.last!,
                    outline(18,51,51,-56,round:0.92,nose:0.09,tail:0.02),
                    outline(26,50.5,50.5,-57,round:0.90,nose:0.12,tail:0.02,dent:3.5,spread:17),
                    outline(33.5,43.5,43.5,-51.5,round:0.90,nose:0.10,tail:0.02,dent:10,spread:16.5,chute:0.8),
                    outline(40,32.4,32.9,-39.2,round:0.96,nose:0.03,dent:3.5,spread:15,chute:4.6),
                    outline(45.5,24.2,24.6,-25.6,chute:7),
                    outline(50,21.6,21.6,-21.6,chute:5.6),
                    outline(52.6,21,21,-21,chute:2.6),
                    outline(53.6,19.9,19.9,-19.9,chute:1.5),
                    outline(54.6,17.6,17.6,-17.6,chute:0.4)]
        var facets = [Facet(points:base[0].reversed(),part:.sole)]
        for (low,high) in zip(base,base.dropFirst()) { facets += band(low,high,.base) }
        for (low,high) in zip(body,body.dropFirst()) { facets += band(low,high,.body) }
        facets.append(Facet(points:body.last!,part:.body))
        facets += band(circle(54.7,16.5),circle(54.7,12.5),.ring)
        let dome = [circle(54.7,10),circle(56.6,9),circle(57.8,6)]
        for (low,high) in zip(dome,dome.dropFirst()) { facets += band(low,high,.button) }
        facets.append(Facet(points:dome.last!,part:.button))
        facets.append(Facet(points:circle(57,3.4,at:15),part:.mark)) // drawn a little proud, so it shows from behind
        return facets
    }()

    /// What a viewer sitting a little above and behind sees of the stone, farthest first.
    /// `place` says where a point of the stone is now, on the desk's axes.
    static func picture(_ place: (V) -> V, elevation: Double = 30) -> [Shape] {
        let e = elevation*radians
        let toViewer = V(0,-cos(e),sin(e)), upward = V(0,sin(e),cos(e))
        let lamp = simd_normalize(V(-0.4,-0.5,0.75))
        let middle = place(centre)
        // Seen from below its top, the stone hides what lies on it.
        let topShows = simd_dot(place(V(0,0,1))-place(.zero),toViewer) > 0
        var under = [(Double,Shape)](), flat = [(Double,Shape)](), over = [(Double,Shape)]()
        for facet in facets where topShows || !facet.part.lies {
            let points = facet.points.map { place($0)-middle }
            // The area vector: it holds for any flat or nearly flat polygon.
            var normal = V.zero
            for i in 1..<points.count-1 { normal += simd_cross(points[i]-points[0],points[i+1]-points[0]) }
            guard magnitude(normal) > 1e-9 else { continue }
            normal = simd_normalize(normal)
            guard simd_dot(normal,toViewer) > 0 else { continue }
            let depth = points.reduce(0) { $0+simd_dot($1,toViewer) }/Double(points.count)
            let light = 0.45+0.55*max(0,simd_dot(normal,lamp))
            let shape = Shape(points:points.map { SIMD2($0.x,simd_dot($0,upward)) },part:facet.part,light:light)
            if !facet.part.lies { under.append((depth,shape)) }
            else if facet.part == .ring { flat.append((depth,shape)) }
            else { over.append((depth,shape)) }
        }
        // The ring, button and mark sit on the highest part, so whenever they face the viewer they are on
        // top of the body, and the button and mark on top of the flat ring.
        return [under,flat,over].flatMap { $0.sorted { $0.0 < $1.0 } }.map { $0.1 }
    }
}
