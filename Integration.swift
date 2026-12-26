import CoreGraphics
import Foundation
import Network
@main struct Check {
    static var listener:NWListener!
    static var browser:NWBrowser!
    static var a:Link?,b:Link?
    static var phase=0
    static var key:String?
    static let one=Exchange(), two=Exchange()
    static func main() throws{
        let rects=[CGRect(x:0,y:0,width:2304,height:1296),CGRect(x:-1512,y:1025,width:1512,height:982),CGRect(x:2304,y:-241,width:1080,height:1920)]
        let screens=rects.enumerated().map{Monitor(id:String($0.offset),name:"",box:$0.element)}
        func edge(_ p:CGPoint,_ dx:Double,_ boxes:[CGRect],_ right:Bool)->CGRect? {
            Portal.build(screens,Route(side:right ? 1:-1,lower:0,upper:100),protectCorners:true)
                .first{$0.hit(p,dx,0)}?.display.box
        }
        precondition(edge(CGPoint(x:2303,y:500),12,rects,true)==nil)
        precondition(edge(CGPoint(x:3382,y:500),12,rects,true)==rects[2])
        precondition(edge(CGPoint(x:-1512,y:1210),-5,rects,false)==rects[1])
        precondition(edge(CGPoint(x:0,y:1100),-3,rects,false)==nil)
        precondition(edge(CGPoint(x:0,y:210),-3,rects,false)==rects[0])
        print("5 edge checks passed")
        let r=try one.agree(two.publicData),s=try two.agree(one.publicData)
        precondition(r==s)
        key=r.0.base64EncodedString()
        run()
        DispatchQueue.main.asyncAfter(deadline:.now()+25){print("timeout",phase);exit(1)}
        dispatchMain()
    }
    static func run(){
        let id="FlyCheck-"+UUID().uuidString.prefix(6)
        let par=parameters(key!)
        par.allowLocalEndpointReuse=true
        listener=try! NWListener(using:par,on:48576)
        listener.service=NWListener.Service(name:String(id),type:serviceType)
        listener.newConnectionHandler={c in
            b=Link(c);b!.receive={d in b?.send(d)};b!.start()
        }
        listener.start(queue:.main)
        browser=NWBrowser(for:.bonjour(type:serviceType,domain:nil),using:.tcp)
        browser.browseResultsChangedHandler={ results,_ in
            guard a==nil else{return}
            for r in results {
                guard case let .service(n,_,_,_)=r.endpoint,n==id else{continue}
                a=Link(NWConnection(to:r.endpoint,using:parameters(key!)))
                a!.change={ok in if ok {a?.send(Data([5]))}}
                a!.receive={d in
                    precondition(d==Data([5]))
                    print("bonjour TLS OK",phase)
                    if phase==1{exit(0)}
                    phase+=1;browser.cancel();listener.cancel();a?.close();b?.close()
                    DispatchQueue.main.asyncAfter(deadline:.now()+1){a=nil;b=nil;run()}
                }
                a!.start();break
            }
        }
        browser.start(queue:.main)
    }
}
