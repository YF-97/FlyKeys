import Foundation
import Network
@main struct Test {
    static var links=[Link]()
    static var server:NWListener!
    static func main() throws {
        let key="XXXXXXXXXXXXXXXX"
        server=try NWListener(using:parameters(key))
        server.newConnectionHandler={ c in
            let b=Link(c);links.append(b)
            b.receive={b.send($0)}
            b.start()
        }
        server.stateUpdateHandler={ s in
            guard case .ready=s else{return}
            let a=Link(NWConnection(host:"127.0.0.1",port:server.port!,using:parameters(key)))
            links.append(a)
            var count=0
            a.change={ ok in
                if !ok {print("failed");exit(2)}
                for i in 1...1000 {a.send(Data(repeating:UInt8(i%255),count:i))}
            }
            a.receive={ d in
                count+=1
                precondition(d==Data(repeating:UInt8(count%255),count:count))
                if count==1000 {print("1000 frames passed");exit(0)}
            }
            a.start()
        }
        server.start(queue:.main)
        DispatchQueue.main.asyncAfter(deadline:.now()+6){exit(3)}
        dispatchMain()
    }
}
