import AppKit
import Foundation

guard CommandLine.arguments.count > 1 else {
    fputs("usage: create-icon.swift output.icns [source-image]\n", stderr)
    exit(64)
}
let destination=URL(fileURLWithPath:CommandLine.arguments[1])
let projectRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
func loadArtwork(_ url: URL) -> NSImage {
    guard let image = NSImage(contentsOf: url) else {
        fputs("Could not load the app icon at \(url.path)\n", stderr)
        exit(66)
    }
    return image
}

let artwork: NSImage
let smallArtwork: NSImage
if let path = CommandLine.arguments.dropFirst(2).first {
    artwork = loadArtwork(URL(fileURLWithPath: path))
    smallArtwork = artwork
} else {
    let assets = projectRoot.appendingPathComponent("Assets/AppIcon")
    artwork = loadArtwork(assets.appendingPathComponent("artwork.png"))
    smallArtwork = loadArtwork(assets.appendingPathComponent("small.svg"))
}
let iconset=destination.deletingLastPathComponent().appendingPathComponent("Woody.iconset")
try FileManager.default.createDirectory(at:iconset,withIntermediateDirectories:true)
for points in [16,32,128,256,512] {
    for scale in [1,2] {
        let pixels=points*scale
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bitmap)
        NSGraphicsContext.current?.imageInterpolation = .high
        NSColor.clear.setFill();NSRect(x:0,y:0,width:pixels,height:pixels).fill(using:.copy)
        let side = (CGFloat(pixels) * (824.0 / 1024.0)).rounded()
        let inset = (CGFloat(pixels) - side) / 2
        let usesSmallArtwork = pixels <= 32
        var tile = NSRect(x: inset, y: inset, width: side, height: side)
        if usesSmallArtwork {
            // Keep the edges of the small drawing on whole pixels.
            tile.origin = NSPoint(x: floor(inset), y: ceil(inset))
        }
        NSBezierPath(roundedRect:tile,xRadius:tile.width*0.22,yRadius:tile.height*0.22).addClip()
        let source = usesSmallArtwork ? smallArtwork : artwork
        source.draw(in:tile,from:.zero,operation:.copy,fraction:1)
        NSGraphicsContext.restoreGraphicsState()
        let name="icon_\(points)x\(points)"+(scale==2 ? "@2x":"")+".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:iconset.appendingPathComponent(name))
    }
}
let process=Process();process.executableURL=URL(fileURLWithPath:"/usr/bin/iconutil");process.arguments=["-c","icns",iconset.path,"-o",destination.path];try process.run();process.waitUntilExit();if process.terminationStatus != 0 {exit(process.terminationStatus)}
