import Foundation
@main struct EdgeTests {
    static func main() throws {
        func m(_ id:String,_ x:Double,_ y:Double,_ w:Double,_ h:Double)->Monitor {
            Monitor(id:id,name:id,box:CGRect(x:x,y:y,width:w,height:h))
        }
        let main=m("BenQ",0,0,2304,1296),left=m("internal",-1512,1025,1512,982),right=m("vertical",2304,-241,1080,1920)
        let trio=[main,left,right]
        let lower=m("below",700,1296,700,900)
        let split=[main,lower]
        let down=Route(screen:"BenQ",side:2)
        let sections=Portal.build(split,down,protectCorners:true)
        precondition(sections.map{$0.span} == [460.8..<700,1400..<1843.2])
        precondition(!sections.contains{$0.hit(CGPoint(x:800,y:1295),0,9)})
        precondition(sections.first!.hit(CGPoint(x:680,y:1295),0,4))
        precondition(!sections.first!.hit(CGPoint(x:680,y:1295),0,-4))
        precondition(Portal.build(trio,down,protectCorners:true).map{$0.span} == [460.8..<1843.2])
        precondition(Portal.build([left,right],down,protectCorners:true).isEmpty)
        precondition(Portal.build(trio,Route(screen:"BenQ",side:1),protectCorners:true).isEmpty)
        precondition(layoutID(trio)==layoutID(trio.reversed()) && layoutID(split) != layoutID(trio))
        let saved=try JSONEncoder().encode(down)
        let loaded=try JSONDecoder().decode(Route.self,from:saved)
        precondition(loaded.screen=="BenQ" && loaded.direction == .bottom)
        precondition(Side(wire:Double.nan)==nil && Side(wire:4)==nil)
        let full=Route(side:1,lower:0,upper:100)
        precondition(Portal.build([main],full,protectCorners:true)[0].span == 24..<1272)
        precondition(Portal.build([main],full,protectCorners:false)[0].span == 0..<1296)
        var n=0
        for layout in [trio,split,[main],[main,right],[main,left],[main,m("above",0,-1000,2304,1000)],
                       [main,m("low",-100,1296,1000,900),m("low2",1250,1296,980,400)],
                       [main,m("rotated",2304,0,1920,1080)], [main,m("tall",-900,-500,900,2050),lower]] {
            for side in Side.allCases {
                let rule=Route(side:side.rawValue,lower:0,upper:100)
                let portals=Portal.build(layout,rule,protectCorners:false)
                for screen in layout {
                    let b=screen.box
                    for i in 0..<Int(side.length(b)) {
                        let along=side.start(b)+Double(i)
                        let probe=side.point(b,along,inset:-0.5)
                        let exposed = !layout.contains{$0.box.contains(probe)}
                        let hit=portals.contains{$0.display.id==screen.id && $0.hit(side.point(b,along,inset:1),side.sign,side.sign)}
                        precondition(hit==exposed)
                        n+=1
                    }
                    let entry=side.entry(b,0.5)
                    precondition(b.contains(entry) && !side.returns(entry,b))
                    precondition(side.returns(side.opposite.point(b,side.along(entry),inset:-1),b))
                    precondition(!side.returns(side.point(b,side.along(entry),inset:-1),b))
                    precondition(!side.armedInside(b,side.point(b,side.along(entry),inset:2)))
                    precondition(side.armedInside(b,side.point(b,side.along(entry),inset:24)))
                }
            }
        }
        print("9 layouts / 4 directions / \(n) boundary points, rearm, return and disconnected screen passed")
    }
}
