import Foundation
import Network
import CryptoKit
import CoreGraphics

// The pad supplies the entry offset and length of the return axis on ACK.
// Integrate each physical step, including clamping at the opposite edge.
// A reversal cannot erase an earlier crossing from the cumulative packets.
struct ReturnTrace {
    let side:Side,length:Double
    private(set) var position:Double
    init?(side:Side,position:Double,length:Double){
        guard length.isFinite,length>=6,length<=1_000_000,
              position.isFinite,position>=0,position<=length-1 else{return nil}
        self.side=side;self.length=length;self.position=position
    }
    mutating func step(_ dx:Double,_ dy:Double)->(Double,Double,Bool){
        let old=position
        let raw=old+(side.vertical ? dy:dx)
        let crossed=side.sign>0 ? raw<0:raw>=length
        position=min(length-1,max(0,raw))
        return side.vertical ? (dx,position-old,crossed):(position-old,dy,crossed)
    }
}

// A cumulative displacement within one uninterrupted run of mouse movements.
// Button, key and wheel events advance the segment on the ordered channel.
struct Motion {
    var segment:UInt64=0, sequence:UInt64=0
    var x=0.0,y=0.0
    var trace:ReturnTrace?
    private(set) var crossed=false
    mutating func advance(){
        segment &+= 1;sequence=0;x=0;y=0;crossed=false
    }
    mutating func add(_ dx:Double,_ dy:Double)->Data{
        sequence &+= 1
        if let (a,b,hit)=trace?.step(dx,dy) {
            x+=a;y+=b;crossed = crossed || hit
        } else {x+=dx;y+=dy}
        let fields=[segment,sequence,x.bitPattern,y.bitPattern]
        return Data([crossed ? 16:11])+fields.withUnsafeBytes{Data($0)}
    }
    mutating func read(_ data:Data)->CGPoint?{
        guard data.count==33,data.first==11 || data.first==16 else{return nil}
        func get(_ i:Int)->UInt64{data.withUnsafeBytes{$0.loadUnaligned(fromByteOffset:1+i*8,as:UInt64.self)}}
        let n=get(1),a=Double(bitPattern:get(2)),b=Double(bitPattern:get(3))
        guard get(0)==segment,n>sequence,a.isFinite,b.isFinite,abs(a)<1e10,abs(b)<1e10 else{return nil}
        let delta=CGPoint(x:a-x,y:b-y)
        x=a;y=b;sequence=n;crossed=data.first==16
        return delta
    }
}

// Retransmit only the tail of a burst. Same sequence, so a receiver
// that got the original never applies a second movement or velocity update.
struct TailRepair {
    private var until=0.0
    private var snapshot:Data?
    mutating func observe(_ rtt:Double,at t:Double) {
        if rtt>=0.025 {until=t+2}
    }
    mutating func sent(_ frame:Data?,at t:Double) {
        snapshot=t<until ? frame:nil
    }
    mutating func take(at t:Double,idle:Double)->Data? {
        guard idle>=0.006 else{return nil}
        defer {snapshot=nil}
        return t<until && idle<0.020 ? snapshot:nil
    }
}

struct Datagram {
    let frame:Data, arrival:Double
}

// Authenticate off the UI thread. Deliver immediately on an empty queue.
// A burst that accumulates during a busy run loop needs only one wakeup.
final class MotionInbox {
    private let lock=NSLock()
    private var batch=[Datagram]()
    func append(_ d:Datagram)->Bool {
        lock.lock();defer{lock.unlock()}
        // The stream also carries cumulative checkpoints. Bound memory if
        // the UI is completely stalled instead of scheduling unlimited work.
        if batch.count==64 {batch.removeFirst()}
        batch.append(d)
        return batch.count==1
    }
    func take()->[Datagram] {
        lock.lock();defer{lock.unlock()}
        let frames=batch;batch=[]
        return frames
    }
}
private final class DatagramReader {
    private let queue=DispatchQueue(label:"studio.yunfei.motion.rx",qos:.userInteractive)
    private let inbox=MotionInbox()
    private let key:SymmetricKey, c:NWConnection
    private let deliver:([Datagram])->Void
    private let ended:()->Void
    init(_ c:NWConnection,_ key:SymmetricKey,deliver:@escaping ([Datagram])->Void,ended:@escaping ()->Void) {
        self.key=key;self.c=c;self.deliver=deliver;self.ended=ended
    }
    func start() {
        c.start(queue:queue)
        read()
    }
    func cancel(){c.cancel()}
    private func read(){
        c.receiveMessage{ [weak self] data,_,_,error in
            guard let self else{return}
            let t=ProcessInfo.processInfo.systemUptime
            guard error==nil,let data,data.count==70,
                  let box=try? ChaChaPoly.SealedBox(combined:data),
                  let plain=try? ChaChaPoly.open(box,using:self.key),
                  plain.first==10,plain[9]==11 || plain[9]==16 else{
                self.c.cancel()
                DispatchQueue.main.async {self.ended()}
                return
            }
            if self.inbox.append(Datagram(frame:plain,arrival:t)) {
                DispatchQueue.main.async {self.deliver(self.inbox.take())}
            }
            self.read()
        }
    }
}

// One fresh key per TLS connection. UDP only carries authenticated motion.
// The ordered transport remains usable without any datagram support.
final class MotionChannel {
    private var server:NWListener?, tx:NWConnection?, rx:DatagramReader?
    private var key=SymmetricKey(size:.bits256)
    private var txReady=false, closed=false
    var accepted:([Datagram])->Void={_ in}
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
            let reader=DatagramReader(c,self.key,deliver:{[weak self] batch in
                guard let self,!self.closed else{return}
                self.accepted(batch)
            },ended:{[weak self] in self?.rx=nil})
            self.rx=reader
            reader.start()
        }
        s.start(queue:.main)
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
