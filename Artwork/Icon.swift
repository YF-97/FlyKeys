import AppKit
let dir="Artwork/FlyKeys.iconset"
try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
func color(_ rgb:Int)->NSColor {
    NSColor(srgbRed:CGFloat(rgb>>16)/255,green:CGFloat(rgb>>8 & 255)/255,blue:CGFloat(rgb & 255)/255,alpha:1)
}
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let n=size*scale
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bitmap)
        let ctx=NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        let tile=NSBezierPath(roundedRect:NSRect(x:100,y:100,width:824,height:824),xRadius:192,yRadius:192)
        ctx.saveGState()
        ctx.setShadow(offset:CGSize(width:0,height:-12),blur:24,color:color(0x062242).withAlphaComponent(0.28).cgColor)
        color(0x1452B0).setFill();tile.fill()
        ctx.restoreGState()
        NSGradient(colors:[color(0x2542AB),color(0x087DC9),color(0x08CEAE)])!.draw(in:tile,angle:58)
        func screen(_ rect:NSRect,_ opacity:CGFloat){
            let p=NSBezierPath(roundedRect:rect,xRadius:42,yRadius:42)
            NSColor.white.withAlphaComponent(opacity).setFill();p.fill()
            p.lineWidth=n<=32 ? 46:34;NSColor.white.withAlphaComponent(0.96).setStroke();p.stroke()
        }
        screen(NSRect(x:218,y:398,width:354,height:286),0.14)
        screen(NSRect(x:654,y:350,width:152,height:384),0.3)
        let arrow=NSBezierPath()
        let points=[CGPoint(x:360,y:576),CGPoint(x:672,y:440),CGPoint(x:546,y:403),CGPoint(x:631,y:284),CGPoint(x:563,y:236),CGPoint(x:478,y:358),CGPoint(x:408,y:253)]
        arrow.move(to:points[0]);for pt in points.dropFirst(){arrow.line(to:pt)};arrow.close()
        arrow.lineJoinStyle = .round;arrow.lineWidth=48;color(0x0B62B6).setStroke();arrow.stroke()
        NSColor.white.setFill();NSColor.white.setStroke();arrow.lineWidth=10;arrow.stroke();arrow.fill()
        NSGraphicsContext.restoreGraphicsState()
        let filename="icon_\(size)x\(size)"+(scale==2 ? "@2x":"")+".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:dir+"/"+filename))
    }
}
