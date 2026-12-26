import Foundation
import Network
@main struct MotionTests {
    static let server=MotionChannel(),client=MotionChannel()
    static func main(){
        var t=Motion(),r=Motion()
        let first=t.add(4,2)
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
        let frame=Data([10])+Data(repeating:0,count:8)+after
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
