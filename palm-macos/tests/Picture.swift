import Foundation
import simd

func pictureTests() throws {
    // The drawn stone is a closed solid with its faces outward.
    var edges = [String:Int](), volume = 0.0
    func key(_ a: V,_ b: V) -> String {
        [a,b].map { String(format:"%.2f,%.2f,%.2f",$0.x+0.0,$0.y+0.0,$0.z+0.0).replacingOccurrences(of:"-0.00",with:"0.00") }.sorted().joined(separator:" ")
    }
    for f in Stone3D.facets where !f.part.lies {
        for i in f.points.indices { edges[key(f.points[i],f.points[(i+1)%f.points.count]),default:0] += 1 }
        for i in 1..<f.points.count-1 { volume += simd_dot(f.points[0],simd_cross(f.points[i],f.points[i+1]))/6 }
    }
    let open = edges.values.filter { $0 != 2 }.count
    precondition(open == 0,"\(open) edges of the stone are not shared by two faces")
    precondition(volume > 100_000,"the stone's faces point inward: \(volume)")

    func turned(_ degrees: Double,_ axis: V) -> (V) -> V {
        let q = simd_quatd(angle:degrees*radians,axis:axis)
        return { q.act($0) }
    }
    func parts(_ shapes: [Stone3D.Shape]) -> Set<Stone3D.Part> { Set(shapes.map { $0.part }) }
    func centre(_ shapes: [Stone3D.Shape],_ part: Stone3D.Part) -> SIMD2<Double> {
        let points = shapes.filter { $0.part == part }.flatMap { $0.points }
        return points.reduce(SIMD2<Double>.zero,+)/Double(points.count)
    }
    // On the desk: the button and the mark at the front, not the sole.
    let rest = Stone3D.picture({ $0 })
    precondition(parts(rest).isSuperset(of:[.body,.base,.ring,.button,.mark]) && !parts(rest).contains(.sole),"at rest: \(parts(rest))")
    precondition(rest.last!.part == .button,"the button is not on top")
    precondition(centre(rest,.mark).y > centre(rest,.ring).y,"the front mark is not at the far side")
    // Top tipped away: the sole faces you and the button is out of sight.
    let under = Stone3D.picture(turned(-90,V(1,0,0)))
    precondition(parts(under).contains(.sole) && parts(under).isDisjoint(with:[.button,.ring,.mark]),"from below: \(parts(under))")
    // Turned counterclockwise: the front mark goes to the left.
    precondition(centre(Stone3D.picture(turned(90,V(0,0,1))),.mark).x < -5)
    // It fits the space it is given.
    for place in [turned(0,V(0,0,1)),turned(90,V(1,0,0)),turned(130,simd_normalize(V(1,1,1)))] {
        let far = Stone3D.picture(place).flatMap { $0.points }.map { simd_length($0) }.max()!
        precondition(far < Stone3D.reach,"drawn \(far) from the centre")
    }
    precondition(Stone3D.picture({ $0 }).allSatisfy { (0...1).contains($0.light) })
    print("PASS picture: closed stone, rest, sole, turn, size")
}
