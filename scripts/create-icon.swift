import AppKit
import Foundation

let destination=URL(fileURLWithPath:CommandLine.arguments[1])
let iconset=destination.deletingLastPathComponent().appendingPathComponent("Woody.iconset")
try FileManager.default.createDirectory(at:iconset,withIntermediateDirectories:true)
let source=NSImage(size:NSSize(width:1024,height:1024))
source.lockFocus()
NSColor.clear.setFill();NSRect(x:0,y:0,width:1024,height:1024).fill()
let background=NSBezierPath(roundedRect:NSRect(x:88,y:88,width:848,height:848),xRadius:182,yRadius:182)
NSColor(srgbRed:40/255,green:44/255,blue:52/255,alpha:1).setFill();background.fill()
let path=NSBezierPath();path.move(to:NSPoint(x:265,y:690));path.line(to:NSPoint(x:365,y:340));path.line(to:NSPoint(x:512,y:555));path.line(to:NSPoint(x:659,y:340));path.line(to:NSPoint(x:759,y:690));path.lineWidth=67;path.lineCapStyle = .round;path.lineJoinStyle = .round
NSColor(srgbRed:97/255,green:175/255,blue:239/255,alpha:1).setStroke();path.stroke()
let leaf=NSBezierPath();leaf.move(to:NSPoint(x:702,y:752));leaf.curve(to:NSPoint(x:804,y:815),controlPoint1:NSPoint(x:723,y:822),controlPoint2:NSPoint(x:766,y:831));leaf.curve(to:NSPoint(x:702,y:752),controlPoint1:NSPoint(x:795,y:765),controlPoint2:NSPoint(x:753,y:738));NSColor(srgbRed:152/255,green:195/255,blue:121/255,alpha:1).setFill();leaf.fill()
source.unlockFocus()
for points in [16,32,128,256,512] {
    for scale in [1,2] {
        let pixels=points*scale
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bitmap)
        source.draw(in:NSRect(x:0,y:0,width:pixels,height:pixels),from:.zero,operation:.copy,fraction:1)
        NSGraphicsContext.restoreGraphicsState()
        let name="icon_\(points)x\(points)"+(scale==2 ? "@2x":"")+".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:iconset.appendingPathComponent(name))
    }
}
let process=Process();process.executableURL=URL(fileURLWithPath:"/usr/bin/iconutil");process.arguments=["-c","icns",iconset.path,"-o",destination.path];try process.run();process.waitUntilExit();if process.terminationStatus != 0 {exit(process.terminationStatus)}
