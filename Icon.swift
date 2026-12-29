import AppKit
let scanner = CommandLine.arguments.contains("--scan")
try FileManager.default.createDirectory(atPath:"AppIcon.iconset",withIntermediateDirectories:true)
for base in [16,32,128,256,512] {
 for scale in [1,2] {
  let n = CGFloat(base*scale)
  let image = NSImage(size:NSSize(width:n,height:n))
  image.lockFocus()
  NSGraphicsContext.current!.cgContext.scaleBy(x:n/100,y:n/100)
  func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat)->NSBezierPath {
   NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r)
  }
  NSGradient(starting:NSColor.systemCyan,ending:scanner ? NSColor.systemTeal : NSColor.systemBlue)!.draw(in:box(9,9,82,82,19),angle:-75)
  NSColor.white.setFill()
  if scanner {
   box(29,21,42,58,5).fill()
   NSColor.systemTeal.setFill()
   box(37,66,26,3,1.5).fill()
   box(37,58,17,3,1.5).fill()
   box(37,34,26,3,1.5).fill()
   box(37,42,20,3,1.5).fill()
   box(25,47,50,7,3.5).fill()
   NSColor.white.setFill()
   box(19,49,62,3,1.5).fill()
  } else {
  box(32,56,36,20,3).fill()
  box(22,34,56,26,6).fill()
  NSColor.systemBlue.setFill()
  box(29,33,42,12,3).fill()
  box(66,51,5,4,2).fill()
  NSColor.white.setFill()
  box(33,23,34,18,2).fill()
  NSColor.systemBlue.setFill()
  box(39,34,22,2,1).fill()
  box(39,29,15,2,1).fill()
  }
  image.unlockFocus()
  let png = NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!
  try png.write(to:URL(fileURLWithPath:"AppIcon.iconset/icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"))
 }
}
