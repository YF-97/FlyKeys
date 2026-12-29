import Foundation
import CoreGraphics

// All geometry uses global Quartz points (positive Y is down), never backing pixels.
enum Side:Int, CaseIterable {
    case right=1, left = -1, bottom=2, top = -2
    // Enter this far inside the receiving display. A hand settling at the
    // edge or a mouse micro-reversal must not immediately send control back.
    static let entryInset=24.0
    init?(wire:Double) {
        guard let side=Self.allCases.first(where:{Double($0.rawValue)==wire}) else{return nil}
        self=side
    }
    var title:String {
        switch self {case .right:return "右侧";case .left:return "左侧";case .bottom:return "下方";case .top:return "上方"}
    }
    var vertical:Bool {abs(rawValue)==2}
    var sign:Double {rawValue>0 ? 1 : -1}
    var opposite:Side {Side(rawValue:-rawValue)!}
    func along(_ p:CGPoint)->Double {vertical ? p.x:p.y}
    func axis(_ p:CGPoint)->Double {vertical ? p.y:p.x}
    func start(_ b:CGRect)->Double {along(b.origin)}
    func length(_ b:CGRect)->Double {vertical ? b.width:b.height}
    func edge(_ b:CGRect)->Double {
        switch self {case .right:return b.maxX;case .left:return b.minX;case .bottom:return b.maxY;case .top:return b.minY}
    }
    func point(_ b:CGRect,_ offset:Double,inset:Double)->CGPoint {
        let a=edge(b)-sign*inset
        return vertical ? CGPoint(x:offset,y:a):CGPoint(x:a,y:offset)
    }
    // Keep both lock positions beside the exit, even on negative-origin displays.
    func hostLock(_ b:CGRect,_ p:CGPoint,nudge:Bool=false)->CGPoint {
        let offset=min(start(b)+length(b)-2,max(start(b)+2,floor(along(p))))
        // Nudge parallel to the edge so edge events stay within lock tolerance.
        let step=offset<start(b)+length(b)/2 ? 1.0 : -1.0
        return point(b,offset+(nudge ? step:0),inset:2)
    }
    func entry(_ b:CGRect,_ fraction:Double)->CGPoint {
        opposite.point(b,start(b)+min(1,max(0,fraction))*(length(b)-1),inset:Self.entryInset)
    }
    func returns(_ p:CGPoint,_ b:CGRect)->Bool {
        sign>0 ? axis(p)<opposite.edge(b):axis(p)>=opposite.edge(b)
    }
    func armedInside(_ b:CGRect,_ p:CGPoint)->Bool {
        b.contains(p) && (edge(b)-axis(p))*sign>=12
    }
}
struct Monitor {
    let id:String, name:String, box:CGRect
}
struct Route:Codable {
    var screen:String?=nil
    var side=Side.right.rawValue
    var lower=20,upper=80
    var direction:Side {Side(rawValue:side) ?? .right}
    var valid:Bool {Side(rawValue:side) != nil && lower>=0 && upper<=100 && upper>lower}
}
struct Portal {
    let display:Monitor, side:Side, span:Range<Double>
    func hit(_ p:CGPoint,_ dx:Double,_ dy:Double)->Bool {
        let delta=side.vertical ? dy:dx
        let depth=(side.edge(display.box)-side.axis(p))*side.sign
        return delta*side.sign>0 && depth>=0 && depth<=3 && span.contains(side.along(p))
    }
    func stripe(_ thickness:Double)->CGRect {
        let a=side.point(display.box,span.lowerBound,inset:0)
        let b=side.point(display.box,span.upperBound,inset:thickness)
        return CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y))
    }
    static func build(_ screens:[Monitor],_ route:Route,protectCorners:Bool)->[Portal] {
        guard route.valid else{return []}
        let s=route.direction, margin=protectCorners ? 24.0:0
        var result=[Portal]()
        for display in screens where route.screen==nil || route.screen==display.id {
            let b=display.box, origin=s.start(b), size=s.length(b)
            let low=origin+max(margin,size*Double(route.lower)/100)
            let high=origin+min(size-margin,size*Double(route.upper)/100)
            guard high>low else{continue}
            var spans=[low..<high]
            for other in screens where other.id != display.id {
                let c=other.box
                let outside=s.edge(b)+s.sign*0.5
                guard outside>=min(s.edge(c),s.opposite.edge(c)),outside<max(s.edge(c),s.opposite.edge(c)) else{continue}
                let a=s.start(c),z=a+s.length(c)
                spans=spans.flatMap { r -> [Range<Double>] in
                    if a>=r.upperBound || z<=r.lowerBound {return [r]}
                    var parts=[Range<Double>]()
                    if r.lowerBound<a {parts.append(r.lowerBound..<a)}
                    if r.upperBound>z {parts.append(z..<r.upperBound)}
                    return parts
                }
            }
            result += spans.map{Portal(display:display,side:s,span:$0)}
        }
        return result
    }
}

func layoutID(_ screens:[Monitor])->String {
    "layout."+screens.map { d in
        let b=d.box
        return "\(d.id)_\(Int(b.minX))_\(Int(b.minY))_\(Int(b.width))_\(Int(b.height))"
    }.sorted().joined(separator:"+")
}
