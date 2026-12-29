import Foundation
import Network
@main struct MotionTests {
    static let server=MotionChannel(),client=MotionChannel()
    static func main(){
        let portrait=CGRect(x:-1080,y:-420,width:1080,height:1920)
        for side in Side.allCases {
            for i in 0..<Int(side.length(portrait)) {
                let p=side.point(portrait,side.start(portrait)+Double(i),inset:0)
                for retry in [false,true] {
                    let q=side.hostLock(portrait,p,nudge:retry)
                    precondition(abs(side.axis(q)-side.edge(portrait))==2)
                    precondition(portrait.contains(q) && abs(q.x-p.x)<=3 && abs(q.y-p.y)<=3)
                }
            }
        }
        print("12000 portrait lock positions passed")
        var t=Motion(),r=Motion()
        var repair=TailRepair()
        let first=t.add(4,2)
        repair.sent(first,at:1)
        precondition(repair.take(at:1.01,idle:0.01)==nil)
        repair.observe(0.08,at:1.1)
        repair.sent(first,at:1.12)
        precondition(repair.take(at:1.121,idle:0.001)==nil)
        precondition(repair.take(at:1.13,idle:0.01)==first)
        precondition(repair.take(at:1.14,idle:0.01)==nil)
        repair.sent(first,at:3.2)
        precondition(repair.take(at:3.21,idle:0.01)==nil)
        print("adaptive tail repair passed")
        _=t.add(8,-4)
        let third=t.add(10,6)
        precondition(r.read(third)==CGPoint(x:22,y:4))
        precondition(r.read(first)==nil && r.read(third)==nil)
        t.advance()
        let after=t.add(9,2)
        precondition(r.read(after)==nil)
        r.advance()
        precondition(r.read(third)==nil && r.read(after)==CGPoint(x:9,y:2))
        for i in 1...10000{
            let d=t.add(1.25,-0.5)
            if i%5==0 {precondition(r.read(d)==CGPoint(x:6.25,y:-2.5))}
        }
        print("motion loss, duplicate, ordering, click boundary passed")
        var newest=after
        for side in Side.allCases {
            var sender=Motion(),peer=Motion()
            let start=side.sign>0 ? 5.0:994.0
            sender.trace=ReturnTrace(side:side,position:start,length:1000)!
            func step(_ amount:Double)->Data {
                let d=amount*side.sign
                return sender.add(side.vertical ? 0:d,side.vertical ? d:0)
            }
            let crossing=step(-9)
            let reversal=step(9)
            precondition(crossing.first==16 && reversal.first==16)
            precondition(peer.read(reversal) != nil && peer.crossed)
            precondition(peer.read(crossing)==nil && peer.read(reversal)==nil)
            sender.advance();peer.advance()
            let away=step(2000)
            precondition(peer.read(away) != nil && !peer.crossed)
            precondition(peer.read(reversal)==nil && !peer.crossed)
            let near=step(-998)
            precondition(peer.read(near) != nil && !peer.crossed)
            _=step(-4)
            newest=step(10)
            precondition(peer.read(newest) != nil && peer.crossed)
            precondition(ReturnTrace(side:side,position:Double.nan,length:1000)==nil)
            precondition(ReturnTrace(side:side,position:0,length:0)==nil)
        }
        print("four-way reversal after loss, reordering, far-edge clamp and event barrier passed")
        for side in Side.allCases {
            let screen=CGRect(x:0,y:0,width:1000,height:800)
            let entry=side.entry(screen,0.5)
            let start=side.axis(entry)-side.axis(screen.origin)
            let returnLength=side.vertical ? screen.height:screen.width
            let expected=side.sign>0 ? Side.entryInset:returnLength-Side.entryInset
            precondition(abs(start-expected)<0.000001)
            func reverse(_ amount:Double)->(dx:Double,dy:Double){
                let signed=side.sign*(-amount)
                return side.vertical ? (0,signed):(signed,0)
            }
            var sender=Motion(),receiver=Motion()
            sender.trace=ReturnTrace(side:side,position:start,length:returnLength)!
            let settle=reverse(Side.entryInset-1)
            let first=sender.add(settle.dx,settle.dy)
            precondition(receiver.read(first) != nil && !receiver.crossed)
            let leave=reverse(2)
            let last=sender.add(leave.dx,leave.dy)
            precondition(receiver.read(last) != nil && receiver.crossed)
        }
        print("four-way entry hysteresis: 23-point settling ignored, deliberate 25-point return accepted")
        let frame=Data([10])+Data(repeating:0,count:8)+newest
        server.sendOffer={d in
            client.connect(d,.hostPort(host:"127.0.0.1",port:48576))
            send(frame)
        }
        let box=MotionInbox()
        for i in 0..<1000 {
            precondition(box.append(Datagram(frame:frame,arrival:Double(i))) == (i==0))
        }
        let bunch=box.take()
        precondition(bunch.map{$0.arrival}==(936..<1000).map(Double.init) && box.take().isEmpty)
        precondition(box.append(Datagram(frame:frame,arrival:1001)))
        server.accepted={batch in
            precondition(batch.count==1 && batch[0].frame==frame)
            print("encrypted UDP loopback passed")
            client.close();server.close();exit(0)
        }
        server.listen()
        DispatchQueue.main.asyncAfter(deadline:.now()+5){print("UDP timeout");exit(1)}
        dispatchMain()
    }
    static func send(_ frame:Data){
        if !client.send(frame){DispatchQueue.main.asyncAfter(deadline:.now()+0.03){send(frame)}}
    }
}
