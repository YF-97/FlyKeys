import CoreGraphics
import Foundation
import CryptoKit
import Network

let serviceType="_flykeys._tcp"
let prefs=UserDefaults.standard
let secretURL=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("FlyKeys/peer")
func readSecret()->String? {
    guard let d=try? Data(contentsOf:secretURL),d.count==32 else{return nil}
    return d.base64EncodedString()
}
func saveSecret(_ d:Data)throws{
    try FileManager.default.createDirectory(at:secretURL.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
    try d.write(to:secretURL,options:.atomic)
    try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:secretURL.path)
}
func serviceName(_ key:String?)->String {
    if let key{return "Fly-"+SHA256.hash(data:Data(key.utf8)).prefix(10).map{String(format:"%02x",$0)}.joined()}
    return "Pair-"+String((Host.current().localizedName ?? "Mac").prefix(15))
}
struct Exchange{
    let local=Curve25519.KeyAgreement.PrivateKey()
    var publicData:Data {local.publicKey.rawRepresentation}
    func agree(_ peer:Data)throws->(Data,String){
        let pub=try Curve25519.KeyAgreement.PublicKey(rawRepresentation:peer)
        let shared=try local.sharedSecretFromKeyAgreement(with:pub)
        let context=publicData.lexicographicallyPrecedes(peer) ? publicData+peer:peer+publicData
        let key=shared.hkdfDerivedSymmetricKey(using:SHA256.self,salt:Data("FlyKeys2".utf8),sharedInfo:context,outputByteCount:32)
        let d=key.withUnsafeBytes{Data($0)}
        return (d,SHA256.hash(data:d).prefix(4).map{String(format:"%02X",$0)}.joined())
    }
}
func edge(_ p:CGPoint,_ dx:Double,_ screens:[CGRect],_ right:Bool)->CGRect? {
    guard right ? dx>0:dx<0 else{return nil}
    return screens.first { b in
        let x=right ? b.maxX:b.minX
        guard p.y>=b.minY,p.y<b.maxY,abs(p.x-x)<=3 else{return false}
        return !screens.contains{$0.contains(CGPoint(x:x+(right ? 1:-1),y:p.y))}
    }
}
