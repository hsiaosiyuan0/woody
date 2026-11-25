import AppKit
import Foundation

guard CommandLine.arguments.count>1 else {fputs("usage: create-icon.swift output.icns [source.png]\n",stderr);exit(64)}
let destination=URL(fileURLWithPath:CommandLine.arguments[1])
let sourceURL=CommandLine.arguments.count>2 ? URL(fileURLWithPath:CommandLine.arguments[2]):URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Assets/AppIcon/woody-cowboy.png")
guard let source=NSImage(contentsOf:sourceURL) else {fputs("Could not load the app icon at \(sourceURL.path)\n",stderr);exit(66)}
let iconset=destination.deletingLastPathComponent().appendingPathComponent("Woody.iconset")
try FileManager.default.createDirectory(at:iconset,withIntermediateDirectories:true)
for points in [16,32,128,256,512] {
    for scale in [1,2] {
        let pixels=points*scale
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        source.draw(in:NSRect(x:0,y:0,width:pixels,height:pixels),from:.zero,operation:.copy,fraction:1)
        NSGraphicsContext.restoreGraphicsState()
        let name="icon_\(points)x\(points)"+(scale==2 ? "@2x":"")+".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:iconset.appendingPathComponent(name))
    }
}
let process=Process();process.executableURL=URL(fileURLWithPath:"/usr/bin/iconutil");process.arguments=["-c","icns",iconset.path,"-o",destination.path];try process.run();process.waitUntilExit();if process.terminationStatus != 0 {exit(process.terminationStatus)}
