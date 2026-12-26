import Foundation
import Network
import Security

func parameters(_ code:String) -> NWParameters {
    let tls = NWProtocolTLS.Options()
    let opt = tls.securityProtocolOptions
    func bytes(_ string:String) -> DispatchData {
        Data(string.utf8).withUnsafeBytes { DispatchData(bytes:$0) }
    }
    sec_protocol_options_add_pre_shared_key(opt, bytes(code) as dispatch_data_t, bytes("FlyKeys") as dispatch_data_t)
    sec_protocol_options_set_max_tls_protocol_version(opt, .TLSv12)
    sec_protocol_options_append_tls_ciphersuite(opt, tls_ciphersuite_t(rawValue: 0x00a8)!)
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    let p = NWParameters(tls:tls,tcp:tcp)
    p.prohibitedInterfaceTypes = [.cellular]
    return p
}
final class Link {
    let c:NWConnection
    var ready=false, last=ProcessInfo.processInfo.systemUptime
    var input=Data()
    var receive:(Data)->Void = {_ in}
    var change:(Bool)->Void = {_ in}
    init(_ connection:NWConnection){ c=connection }
    func start(){
        c.stateUpdateHandler = { [weak self] state in
            guard let self else{return}
            switch state {
            case .ready:
                self.ready=true
                self.last=ProcessInfo.processInfo.systemUptime
                self.change(true)
                self.read()
            case .failed, .cancelled: self.close()
            default: break
            }
        }
        c.start(queue:.main)
    }
    func close(){
        c.stateUpdateHandler=nil
        c.forceCancel()
        ready=false
        let f=change
        change={_ in}
        f(false)
    }
    func send(_ data:Data){
        guard ready, data.count<65536 else{return}
        var n=UInt16(data.count).bigEndian
        let packet=Data(bytes:&n,count:2)+data
        c.send(content:packet,completion:.idempotent)
    }
    func read(){
        c.receive(minimumIncompleteLength:1,maximumLength:65536){ [weak self] data,_,done,error in
            guard let self,self.ready else{return}
            if let data {
                self.input.append(data)
                while self.input.count>=2 {
                    let n=self.input.prefix(2).reduce(0){$0*256+Int($1)}
                    if n==0 {self.close();return}
                    if self.input.count<n+2 {break}
                    self.last=ProcessInfo.processInfo.systemUptime
                    self.receive(Data(self.input.dropFirst(2).prefix(n)))
                    if !self.ready{return}
                    self.input.removeFirst(n+2)
                }
            }
            if done || error != nil {self.close()} else {self.read()}
        }
    }
}
