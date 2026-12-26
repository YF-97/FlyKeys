import Foundation
@main struct TraceStressTests {
    static func main(){
        var seed:UInt64=421
        func rand(_ max:Int)->Int {
            seed=seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed>>32)%UInt64(max))
        }
        var count=0,lost=0,crossings=0
        for side in Side.allCases {
            for _ in 0..<5000 {
                let len=Double(rand(3000)+300)
                var pos=Double(rand(Int(len)))
                var expected=false
                var tx=Motion(),rx=Motion()
                tx.trace=ReturnTrace(side:side,position:pos,length:len)
                var readPos=pos
                for i in 0..<50 {
                    let d=Double(rand(1501)-750)/4
                    let target=pos+d
                    expected = expected || (side.sign>0 ? target<0:target>=len)
                    pos=max(0,min(len-1,target))
                    let frame=tx.add(side.vertical ? 0:d,side.vertical ? d:0)
                    count+=1
                    if i != 49 && rand(10)<7 {lost+=1;continue}
                    let v=rx.read(frame)!
                    readPos+=side.axis(v)
                    precondition(rx.crossed==expected && abs(readPos-pos)<0.000001)
                    precondition(rx.read(frame)==nil)
                }
                if expected {crossings+=1}
            }
        }
        print(count,"motion updates with",lost,"simulated drops and",crossings,"crossing paths verified")
    }
}
