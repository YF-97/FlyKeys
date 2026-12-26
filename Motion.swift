import Foundation
import Network
import CryptoKit
import CoreGraphics

// A cumulative displacement within one uninterrupted run of mouse movements.
// Button, key and wheel events advance the segment on the ordered channel.
struct Motion {
    var segment:UInt64=0, sequence:UInt64=0
    var x=0.0,y=0.0
    mutating func advance(){self=Motion(segment:segment &+ 1)}
    mutating func add(_ dx:Double,_ dy:Double)->Data{
        sequence &+= 1
        x+=dx;y+=dy
        let fields=[segment,sequence,x.bitPattern,y.bitPattern]
        return Data([11])+fields.withUnsafeBytes{Data($0)}
    }
    mutating func read(_ data:Data)->CGPoint?{
        guard data.count==33,data.first==11 else{return nil}
        func get(_ i:Int)->UInt64{data.withUnsafeBytes{$0.loadUnaligned(fromByteOffset:1+i*8,as:UInt64.self)}}
        let n=get(1),a=Double(bitPattern:get(2)),b=Double(bitPattern:get(3))
        guard get(0)==segment,n>sequence,a.isFinite,b.isFinite,abs(a)<1e10,abs(b)<1e10 else{return nil}
        let delta=CGPoint(x:a-x,y:b-y)
        x=a;y=b;sequence=n
        return delta
    }
}

// One fresh key per TLS connection. UDP only carries authenticated motion.
// The ordered transport remains usable without any datagram support.
final class MotionChannel {
    private var server:NWListener?, tx:NWConnection?, rx:NWConnection?
    private var key=SymmetricKey(size:.bits256)
    private var txReady=false, closed=false
    var accepted:(Data)->Void={_ in}
    var sendOffer:(Data)->Void={_ in}
    var negotiated=false, lastAck = -10.0
    private var params:NWParameters {
        let p=NWParameters.udp
        p.serviceClass = .responsiveData
        return p
    }
    func listen(){
        guard let s=try? NWListener(using:params) else{return}
        server=s
        s.stateUpdateHandler={ [weak self,weak s] state in
            guard let self,!self.closed,case .ready=state,let port=s?.port?.rawValue else{return}
            self.sendOffer(Data([12,UInt8(port>>8),UInt8(port & 255)])+self.key.withUnsafeBytes{Data($0)})
        }
        s.newConnectionHandler={ [weak self] c in
            guard let self,!self.closed,self.rx==nil else{c.cancel();return}
            self.rx=c
            c.start(queue:.main)
            self.read(c)
        }
        s.start(queue:.main)
    }
    private func read(_ c:NWConnection){
        c.receiveMessage{[weak self,weak c] data,_,_,error in
            guard let self,!self.closed,let c,self.rx===c else{return}
            guard error==nil,let data,data.count==70,
                  let box=try? ChaChaPoly.SealedBox(combined:data),
                  let plain=try? ChaChaPoly.open(box,using:self.key),
                  plain.first==10,plain[9]==11 else{
                c.cancel();self.rx=nil;return
            }
            self.accepted(plain)
            if !self.closed {self.read(c)}
        }
    }
    func connect(_ offer:Data,_ endpoint:NWEndpoint?){
        guard !closed,tx==nil,offer.count==35,case let .hostPort(h,_)=endpoint,
              let port=NWEndpoint.Port(rawValue:UInt16(offer[1])<<8 | UInt16(offer[2])),port.rawValue>1023 else{return}
        key=SymmetricKey(data:Data(offer.dropFirst(3)))
        let c=NWConnection(host:h,port:port,using:params)
        tx=c
        c.stateUpdateHandler={ [weak self] state in
            guard let self,!self.closed else{return}
            if case .ready=state {self.txReady=true}else{self.txReady=false}
        }
        c.start(queue:.main)
        negotiated=true
    }
    func send(_ frame:Data)->Bool{
        guard txReady,let tx,let sealed=try? ChaChaPoly.seal(frame,using:key) else{return false}
        tx.send(content:sealed.combined,completion:.idempotent)
        return true
    }
    func close(){
        closed=true;server?.cancel();tx?.cancel();rx?.cancel()
        txReady=false;negotiated=false
    }
    deinit{close()}
}
