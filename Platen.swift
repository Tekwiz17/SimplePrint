import SwiftUI

// A flatbed drawn at display resolution. The light tracks activity, never percentage.
struct Platen:View {
    let active:Bool
    let color:Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/30,paused:!active || reduceMotion)) { time in
            Canvas { context,size in
                let scale = min(size.width/360,size.height/334)
                context.translateBy(x:(size.width-360*scale)/2,y:(size.height-334*scale)/2)
                context.scaleBy(x:scale,y:scale)
                func shape(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat) -> Path {
                    Path(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerRadius:r)
                }
                func metal(_ path:Path,_ colors:[Color],_ top:CGFloat,_ bottom:CGFloat) {
                    context.fill(path,with:.linearGradient(Gradient(colors:colors),startPoint:CGPoint(x:180,y:top),endPoint:CGPoint(x:180,y:bottom)))
                }
                let frame = shape(44,16,272,288,32)
                var shadow = context
                shadow.addFilter(.shadow(color:.black.opacity(0.25),radius:17,x:0,y:15))
                shadow.fill(frame,with:.color(.black.opacity(0.45)))
                metal(shape(44,25,272,288,32),[.gray,.white,.gray],280,313)
                metal(frame,[Color(white:0.99),Color(white:0.77),Color(white:0.93)],16,304)
                context.stroke(frame,with:.color(.white.opacity(0.82)),lineWidth:1.2)
                let bezel = shape(56,28,248,240,22)
                metal(bezel,[Color(white:0.09),Color(white:0.24)],28,268)
                let bed = shape(65,37,230,222,14)
                metal(bed,[Color(red:0.15,green:0.28,blue:0.32),Color(red:0.36,green:0.56,blue:0.57)],37,259)
                context.stroke(bed,with:.color(.white.opacity(0.33)),lineWidth:1)
                for i in 0..<26 {
                    context.fill(shape(70,CGFloat(48+i*8),i%5 == 0 ? 9 : 4,1,0),with:.color(.white.opacity(0.55)))
                }
                let page = shape(104,48,152,200,2)
                metal(page,[.white,Color(white:0.95)],48,248)
                let ink:Color = color ? Color(red:0.02,green:0.49,blue:0.53) : .gray
                context.fill(shape(119,65,48,5,2),with:.color(ink))
                context.fill(shape(119,79,99,3,1.5),with:.color(.gray.opacity(0.5)))
                let image = shape(119,95,122,72,4)
                var art = context
                art.clip(to:image)
                art.fill(image,with:.linearGradient(Gradient(colors:[ink.opacity(0.52),ink.opacity(0.07)]),startPoint:CGPoint(x:120,y:95),endPoint:CGPoint(x:160,y:160)))
                art.fill(Path(ellipseIn:CGRect(x:197,y:105,width:24,height:24)),with:.color(color ? Color(red:1,green:0.78,blue:0.40) : .white))
                for i in 0..<3 {
                    var ridge = Path()
                    let y = CGFloat(121+i*13)
                    ridge.move(to:CGPoint(x:113,y:168))
                    ridge.addLine(to:CGPoint(x:113,y:y))
                    ridge.addCurve(to:CGPoint(x:248,y:y-3),control1:CGPoint(x:155,y:y-36+CGFloat(i*14)),control2:CGPoint(x:178,y:y+42))
                    ridge.addLine(to:CGPoint(x:248,y:168))
                    art.fill(ridge,with:.color(ink.opacity(0.43+Double(i)*0.21)))
                }
                for i in 0..<6 {
                    context.fill(shape(119,CGFloat(177+i*9),i == 5 ? 77 : 122,3,1.5),with:.color(.gray.opacity(0.38)))
                }
                let phase = active && !reduceMotion ? 0.5+0.49*sin(time.date.timeIntervalSinceReferenceDate*2.1) : 0.61
                let y = 43+CGFloat(phase)*208
                var light = context
                light.clip(to:bed)
                light.addFilter(.shadow(color:.cyan,radius:6))
                light.fill(shape(65,y-2,230,4,2),with:.color(.cyan))
                light.fill(shape(65,y-1,230,2,1),with:.color(.white))
                context.fill(shape(150,284,60,4,2),with:.color(.black.opacity(0.22)))
                context.fill(shape(274,282,9,9,4.5),with:.color(active ? .cyan : .teal))
            }
        }.aspectRatio(360/334,contentMode:.fit).accessibilityHidden(true)
    }
}
