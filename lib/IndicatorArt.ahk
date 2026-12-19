; 右下角动效。以 64×64 为主图标坐标系，通过 GDI+ 仿射变换绘制各个关节。
class IndicatorArt {
    static ink := 0xFF132E43
    static white := 0xFFFFFEF2
    static pi := 3.14159265

    static Clamp(t) => Max(0, Min(1, t))
    static Smooth(t) {
        t := this.Clamp(t)
        return t*t*(3-2*t)
    }

    ; 保存父坐标系，局部缩放、旋转后再平移到锚点。
    static Place(L, x, y, angle := 0, sx := 1, sy := unset) {
        DllCall("gdiplus\GdipSaveGraphics", "Ptr", L.g, "UInt*", &state := 0)
        DllCall("gdiplus\GdipTranslateWorldTransform", "Ptr", L.g, "Float", x, "Float", y, "Int", 0)
        if angle
            DllCall("gdiplus\GdipRotateWorldTransform", "Ptr", L.g, "Float", angle, "Int", 0)
        if (sx != 1 || IsSet(sy))
            DllCall("gdiplus\GdipScaleWorldTransform", "Ptr", L.g, "Float", sx, "Float", sy ?? sx, "Int", 0)
        return state
    }

    static Back(L, state) => DllCall("gdiplus\GdipRestoreGraphics", "Ptr", L.g, "UInt", state)

    ; 闭合轮廓：两坐标为线段终点，六坐标为三次贝塞尔的两个控制点及终点。
    static Shape(L, color, border, x, y, segments*) {
        DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path := 0)
        for v in segments {
            if (v.Length = 2)
                DllCall("gdiplus\GdipAddPathLine", "Ptr", path, "Float", x, "Float", y, "Float", v[1], "Float", v[2])
            else
                DllCall("gdiplus\GdipAddPathBezier", "Ptr", path, "Float", x, "Float", y
                      , "Float", v[1], "Float", v[2], "Float", v[3], "Float", v[4], "Float", v[5], "Float", v[6])
            x := v[-2], y := v[-1]
        }
        DllCall("gdiplus\GdipClosePathFigure", "Ptr", path)
        if IsObject(color) {
            ; 局部渐变用于屏幕反光，起止点与脸部一起运动。
            points := Buffer(16)
            NumPut("Float",color.x1,"Float",color.y1,"Float",color.x2,"Float",color.y2,points)
            DllCall("gdiplus\GdipCreateLineBrush", "Ptr", points, "Ptr", points.Ptr+8
                  , "UInt", color.start, "UInt", color.finish, "Int", 3, "Ptr*", &brush := 0)
            ; 暗端保持透明，向屏幕方向逐渐加亮，避免出现硬边色块。
            stops := Buffer(20), weights := Buffer(20)
            NumPut("Float",0,"Float",0.42,"Float",0.62,"Float",0.82,"Float",1,stops)
            NumPut("Float",0,"Float",0,"Float",0.14,"Float",0.65,"Float",1,weights)
            DllCall("gdiplus\GdipSetLineBlend", "Ptr", brush, "Ptr", weights, "Ptr", stops, "Int", 5)
        } else
            DllCall("gdiplus\GdipCreateSolidFill", "UInt", color, "Ptr*", &brush := 0)
        DllCall("gdiplus\GdipFillPath", "Ptr", L.g, "Ptr", brush, "Ptr", path)
        DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
        if border {
            DllCall("gdiplus\GdipCreatePen1", "UInt", this.ink, "Float", border, "Int", 2, "Ptr*", &pen := 0)
            DllCall("gdiplus\GdipSetPenLineJoin", "Ptr", pen, "Int", 2)
            DllCall("gdiplus\GdipDrawPath", "Ptr", L.g, "Ptr", pen, "Ptr", path)
            DllCall("gdiplus\GdipDeletePen", "Ptr", pen)
        }
        DllCall("gdiplus\GdipDeletePath", "Ptr", path)
    }

    static Dot(L, color, x, y, r, border := 0) {
        Gdip.FillEllipse(L, color, x-r, y-r, 2*r, 2*r)
        if border
            Gdip.DrawEllipse(L, this.ink, border, x-r, y-r, 2*r, 2*r)
    }

    static Star(L, x, y, r, color := 0xFFFFD452) {
        if r < 0.2
            return
        a := r*0.25
        this.Shape(L, color, Min(1, r/4), x, y-r, [x+a,y-a], [x+r,y], [x+a,y+a]
                 , [x,y+r], [x-a,y+a], [x-r,y], [x-a,y-a])
    }

    ; 画布在工作区底边自然裁切，树和鱼共用这条水平线。
    static horizon := 64

    static Life(L, t) {
        this.Palm(L, t)
        if t < 0.34 {
            ; 树冠先破水，沿树干到根部依次带出较小的水花。
            this.PalmSplash(L, (t-0.025)/0.29,  6, 1)
            this.PalmSplash(L, (t-0.042)/0.21, 32, 0.65)
            this.PalmSplash(L, (t-0.055)/0.19, 55, 0.48)
        }
        if t < 1 {
            this.Leap(L, (t-0.09)/0.38, -142, -57, 30, 1, 0xFFFF914A)
            this.Leap(L, (t-0.34)/0.32, -123, -69, 17, 0.66, 0xFF52E0E1)
            this.Leap(L, (t-0.56)/0.29, -71, -8, 23, 0.83, 0xFFFFAD49)
        }
    }

    ; 树干的局部向量为 (-41,-41)，转到 -45° 时与底边平行。
    ; 从水平线下方起摆，阻尼回弹后停在原来的斜角。
    static PalmAngle(t) {
        phase := 19.2*t
        return -66*Exp(-0.68*phase)*(Cos(phase)+0.68*Sin(phase))*(1-t*t)
    }

    static Palm(L, t) {
        angle := this.PalmAngle(t)
        tree := this.Place(L, 64, this.horizon, angle)
        this.Shape(L, 0xFFB9663D, 1.9, -7,5, [-12,-15,-23,-29,-43,-39], [-40,-44]
                 , [-19,-34,-5,-19,6,-3], [6,5])
        this.Shape(L, 0xFFFFB658, 0, -6,4, [-11,-16,-25,-30,-40,-39]
                 , [-20,-29,-6,-14,-2,4])
        for i, dx in [-5,-10,-16,-23,-32]
            Gdip.DrawLine(L, 0xFF834328, 1.5, dx-3,-7*i+1.6, dx+3,-7*i-2)
        ; 树冠比树干稍晚回弹，叶片在出水时展开。
        lag := this.PalmAngle(Max(0,t-0.026))-angle
        crown := this.Place(L, -41,-41, lag*0.75)
        spread := 0.57+0.43*this.Smooth((t-0.025)/0.15)
        ; 树冠横向展开到树干两侧，深色下垂叶托住上方的亮叶。
        for i, angle in [89, 138, 225, -48, 175, 8] {
            wave := (1-t)*Sin(t*17-i)*6
            length := i<=2 ? 1.05 : i<=4 ? 1.13 : 1.38
            leaf := this.Place(L, 0,0, angle+wave, spread*length, (i=2 || i=3 || i=5 ? -1.48 : 1.48)*spread)
            this.Shape(L, i<=2 ? 0xFF139786 : i<=4 ? 0xFF8CDE65 : 0xFF31CB90, 1.42
                , 0,0, [6,-12,22,-11,27,4], [18,-0.5], [15,-4], [15,-0.3], [10,-1]
                , [7,-3.5], [7,0], [0,2])
            this.Shape(L, 0x84DCFF99, 0, 2,-2, [7,-8,17,-8,23,-1], [14,-6,9,-5,2,-2])
            this.Back(L, leaf)
        }
        fruit := this.Place(L, 0,0,0,spread)
        this.Dot(L, 0xFF87422A, -3,2,4,1.6)
        this.Dot(L, 0xFFDE8643, 3,3,4.3,1.6)
        this.Dot(L, 0xFFFFDB8E, 2,1.6,1.35)
        this.Back(L, fruit)
        this.Back(L, crown)
        this.Back(L, tree)
    }

    static PalmSplash(L, u, x, size) {
        if (u <= 0 || u >= 1)
            return
        ; 贴着底边的浪尖先翻起再塌下，水珠继续沿各自的抛物线落回底边。
        crest := Sin(this.pi*this.Clamp(u/0.52))
        if crest > 0.01 {
            foam := this.Place(L, x,this.horizon, 0, size*(0.65+u), size*crest)
            this.Shape(L, 0xFF19B9DF, 1, -24,2, [-20,-3,-18,-4,-12,-2]
                     , [-14,-11,-24,-11,-22,-15], [-18,-18,-8,-11,-6,-6]
                     , [-5,-9,-8,-21,-4,-20], [1,-19,-3,-8,3,-6]
                     , [6,-10,10,-14,13,-11], [15,-8,7,-6,9,-2]
                     , [14,-5,20,-3,22,2])
            this.Shape(L, 0xFFABF9FF, 0, -17,2, [-9,-6,-8,1,-6,-1]
                     , [-6,-8,-2,-10,0,-3], [2,-5,6,-7,5,-2], [12,-1], [15,2])
            this.Back(L, foam)
        }
        for drop in [[-46,21,0.84,2.5],[-30,36,1,2],[-15,25,0.72,1.6],[9,29,0.9,2.2],[26,14,0.65,1.8]] {
            v := u/drop[3]
            if v >= 1
                continue
            dx := drop[1], h := drop[2]
            px := x+size*dx*v
            py := this.horizon-4*size*h*v*(1-v)
            r := size*drop[4]*(1-0.4*v)
            tilt := ATan((8*v-4)*h/dx)*180/this.pi
            bead := this.Place(L, px,py, tilt, r*(1+Abs(2*v-1)), r)
            this.Dot(L, 0xFF54DDF6, 0,0,1,0.32)
            this.Dot(L, 0xE9FFFFFF, -0.25,-0.3,0.36)
            this.Back(L, bead)
        }
    }

    ; 抛物线的切线决定鱼头朝向，尾鳍独立拍动，水花有各自的抛射速度。
    static Leap(L, u, left, right, height, size, tint) {
        if (u < 0 || u > 1.5)
            return
        ; 鱼保持原尺寸穿过底边，起跳和入水时各有一小簇水花。
        this.Splash(L, (u-0.04)*2.7, left+(right-left)*0.1, this.horizon)
        this.Splash(L, (u-0.84)*2.4, right-(right-left)*0.1, this.horizon)
        if u >= 1
            return
        depth := 19*size
        arc := height+depth
        angle := ATan((8*u-4)*arc/(right-left))*180/this.pi
        fish := this.Place(L, left+(right-left)*u, this.horizon+depth-4*u*(1-u)*arc, angle, size)
        tail := this.Place(L, -8,0, 24*Sin(17*u))
        this.Shape(L, tint, 1.7, 2,0, [-9,-7], [-7,0], [-9,7])
        this.Back(L, tail)
        this.Shape(L, tint, 1.4, -4,-4, [-6,-10], [0,-10,3,-7,4,-4])
        this.Shape(L, tint, 1.6, -10,0, [-5,-10,9,-9,12,0], [7,9,-4,9,-10,0])
        this.Shape(L, this.white, 0, -6,2, [0,4,6,3,10,0], [6,7,-2,7,-6,2])
        this.Shape(L, tint, 1.2, 0,0, [-5,2], [-6,6,-1,6,0,0])
        this.Dot(L, this.ink, 5,-2,1.8)
        this.Dot(L, this.white, 5.4,-2.4,0.55)
        this.Back(L, fish)
    }

    static Splash(L, u, x, y) {
        if (u <= 0 || u >= 1)
            return
        for i, v in [-19,-7,6,21]
            this.Dot(L, 0xFF59E5F9, x+v*u, y-(i=2 ? 46 : 30)*u*(1-u), 2.5*(1-u), 0.7*(1-u))
    }

    static Work(L, t, states) {
        scene := this.Place(L, 0,-7)
        mic := states["mic"], sms := states["sms"], awake := states["awake"]
        light := awake.visible*(0.86+0.14*Cos(awake.t*6*this.pi))
        ; 开启常亮时，屏幕的冷光渐亮，猫咪轻眨眼睛。
        wakeBlink := Max(0,1-Abs(awake.t-0.26)*15)*light
        ; 橘猫从桌下探头，敲键分两段，末尾收爪、眨眼。
        fur := 0xFFFFB357
        stripe := 0xFFDE6F35
        ink := this.ink
        cream := 0xFFFFF3D5
        pop := this.Smooth(t/0.14)
        typing := this.Smooth((t-0.12)/0.08)*this.Smooth((0.92-t)/0.12)
        beat := t*14*this.pi + 0.45*Sin(17*t)
        nod := typing*Cos(beat*2)
        ; 桌面固定在下沿，头和两只爪子各有自己的旋转支点。
        cat := this.Place(L, 0, 57*(1-pop)-4*Sin(t*27)*Exp(-6*t)*(1-t))
        tail := this.Place(L, 13,55, 15*(1-t)*Sin(16*t))
        this.Shape(L, fur, 2, 2,6, [-13,5,-18,-19,-10,-18], [-5,-18,-12,-4,5,-4])
        Gdip.DrawLine(L, stripe, 2.5, -11,-10,-7,-11)
        this.Back(L, tail)
        this.Shape(L, fur, 2, 6,61, [5,29,32,22,39,59])
        Gdip.FillEllipse(L, cream, 15,34,21,25)
        head := this.Place(L, 23,24+nod, 3*typing*Sin(beat)-4*(1-t)*Sin(9*t))
        ear := 2*Sin(42*t)*Max(0,1-Abs(t-0.64)*8)
        face := [-18,-6, [-19,-25+ear,-16,-25+ear,-6,-14], [0,-16,5,-15,8,-14]
                        , [18,-24,20,-24,19,-4], [29,20,-27,21,-18,-6]]
        this.Shape(L, fur, 2.1, face*)
        this.Shape(L, 0xFFFF8C83, 0, -15,-9, [-15,-17+ear], [-9,-12])
        this.Shape(L, 0xFFFF8C83, 0, 12,-12, [17,-17], [16,-8])
        for x in [-5,1,7]
            Gdip.FillRoundRect(L, stripe, x-1.4,-13,2.8,x=1 ? 6 : 4,1.4)
        this.Shape(L, cream, 0, -17,2, [-9,6,-5,-1,3,-1], [11,-1,11,5,18,2]
                 , [14,16,-11,17,-17,2])
        if light > 0 {
            reflection := {x1: -21, y1: -23, x2: 14, y2: 11, start: 0x006DE8FE
                         , finish: Gdip.Argb("72ECFF", Round(245*light))}
            this.Shape(L, reflection, 1.8, face*)
            this.Shape(L, Gdip.Argb("C9FFFF", Round(235*light)), 0
                     , -5,11, [7,12,19,5,18,-3], [22,6,12,12,-5,11])
        }
        blink := Max(wakeBlink,1-Abs(t-0.43)*30,1-Abs(t-0.9)*27)
        for side in [-1,1] {
            x := 2+side*8
            Gdip.FillEllipse(L, 0xFFFF9077, x-3,2,6,2.6)
            h := 3.3-2.7*blink
            Gdip.FillRoundRect(L, ink, x-2,-1-h,4.6,2*h,2.3)
            if blink < 0.5
                this.Dot(L, this.white, x+1,-2.4,0.85)
            if (light > 0 && blink < 0.4)
                Gdip.DrawLine(L, Gdip.Argb("72F5FF", Round(255*light)), 1.45, x,0.5,x+1.4,0.1)
            Gdip.DrawLine(L, ink, 1.2, side*14,1,side*22,-1)
            Gdip.DrawLine(L, ink, 1.2, side*14,4,side*21,6)
        }
        this.Shape(L, ink, 0, 0,1, [5,1], [2.5,4])
        this.Shape(L, ink, 0, -2,4, [-1,5,1,5,2.5,2.5], [4,5,6,5,7,4]
                  , [7,7,4,7,2.5,5], [1,7,-2,7,-2,4])
        if mic.visible > 0.01
            this.Headphones(L, mic)
        ; 气泡尖角固定在两耳中间，随点头一起移动，并为耳机头梁留出间距。
        this.DrawStatus(L, "sms", sms, 1,-27,1.28,12)
        this.Back(L, head)
        this.Back(L, cat)

        ; 笔记本键盘、前沿及显示屏。击键时只点亮当前爪子下方的按键。
        Gdip.FillRoundRect(L, ink, 11,54,50,10,3)
        Gdip.FillRoundRect(L, 0xFF9AB5CF, 13,56,46,6,2)
        this.Shape(L, 0xFFE3F4FF, 1.7, 12,57, [18,50], [52,50], [54,57])
        for x in [18,23,28,33,38,43]
            Gdip.DrawLine(L, 0xFF52738F, 1.6, x,55,x+2,52)
        for side in [1,-1] {
            lift := typing*Max(0,side*Sin(beat))
            x := 25+side*7
            y := 52-8*lift+55*(1-pop)
            this.Shape(L, cream, 1.8, x-6,y-1, [x-5,y-10,x+6,y-10,x+6,y-2]
                      , [x+6,y+3,x-6,y+4,x-6,y-1])
            Gdip.DrawLine(L, 0xFFC78C5A, 1.1, x,y-1,x,y+1)
            if (typing > 0.3 && lift < 0.1)
                Gdip.DrawLine(L, 0xFF18C7CC, 2, x-2,55,x+2,55)
        }
        if light > 0 {
            ; 屏幕发光的一面朝向猫，机盖保留暗色。
            this.Shape(L, {x1: 4, y1: 30, x2: 40, y2: 42, start: 0x006BEBFF
                        , finish: Gdip.Argb("74EDFF", Round(185*light))}, 0
                     , 42,32, [21,13], [7,24], [10,54], [36,56])
            Gdip.DrawLine(L, Gdip.Argb("78FAFF", Round(255*light)), 4.4, 41,33,35,54)
        }
        this.Shape(L, 0xFF47688D, 2, 35,57, [41,33], [42,31,43,31,45,31], [60,31]
                  , [63,31,64,32,63,35], [58,57])
        this.Shape(L, 0xFF81A6C9, 0, 42,35, [61,33], [60,39], [38,53])
        ; 闭麦只由耳机表示，笔记本背板始终保留爪印。
        this.Dot(L, this.white, 49,46,2.9)
        for i, dx in [-3,0,3]
            this.Dot(L, this.white, 50+dx, i=2 ? 40.5 : 42, 1.3)
        if (t>0.74 && t<0.99)
            this.Star(L, 54,21, 5*Sin((t-0.74)*4*this.pi))
        this.Desk(L, states)
        this.Back(L, scene)
    }

    ; 状态图形共用局部坐标。桌面物件以下沿为支点，独立图标从中心弹出。
    static DrawStatus(L, name, frame, x, y, scale, base := 0) {
        if frame.visible < 0.01
            return
        s := scale*frame.visible*(1+0.16*frame.pop)
        origin := this.Place(L, x,y-base*s, 0,s)
        if frame.bmp
            Gdip.DrawImage(L, frame.bmp, -12,-12,24,24)
        else {
            switch name {
                case "awake":    this.Coffee(L, frame.color, frame.t)
                case "sms":      this.Bubble(L, frame.color, frame.t, base > 0)
                case "mic":      this.Microphone(L, frame.color, frame.t)
                case "shutdown": this.Alarm(L, frame.color, frame.t)
            }
        }
        this.Back(L, origin)
    }

    static Coffee(L, color, t) {
        ; 陶瓷杯、咖啡液面、心形杯花和上升的蒸汽。
        Gdip.DrawEllipse(L, this.ink, 4.4, -13,0,8,8)
        Gdip.DrawEllipse(L, color, 1.7, -13,0,8,8)
        this.Shape(L,color,1.8, -9,-2, [11,-2], [11,7,9,11,4,11], [-3,11], [-8,11,-9,6,-9,-2])
        Gdip.FillEllipse(L, 0xFF784430, -9,-4,20,5)
        Gdip.DrawEllipse(L, this.ink, 1.5, -9,-4,20,5)
        Gdip.DrawLine(L, 0xFFFFF2C2, 1.2, -4,-2,2,-2.4)
        this.Shape(L, 0xFFB84B34, 0, 1,8, [-6,3,-1,1,1,4], [3,1,8,3,1,8])
        Gdip.DrawLine(L, this.ink, 3.1, -10,11,12,11)
        Gdip.DrawLine(L, this.white, 1.3, -9,11,11,11)
        for i, x in [-4,1,6] {
            wave := Sin(15*t-i)*(1-t)
            steam := this.Place(L, x,-5.5, wave*13, 1, (i=2 ? 1 : 0.76)*(1+0.28*wave))
            this.Shape(L, 0xFFD9FBFF, 0.85, 0,0, [-5,-3,2,-5,-1,-9]
                      , [5,-5,-1,-4,0,0])
            this.Back(L, steam)
        }
    }

    static Bubble(L, color, t, centered) {
        bob := 1.8*Sin(17*t)*(1-t)
        bubble := this.Place(L, 0,-bob)
        offset := centered ? 0 : 3
        this.Shape(L, color, 1.7, -7,-10, [7,-10], [15,-10,15,7,7,7]
                  , [offset+3,7], [centered ? 0 : 7, centered ? 12+bob : 12], [offset-3,7]
                  , [-7,7], [-15,7,-15,-10,-7,-10])
        Gdip.DrawLine(L, 0xB5EEFFFF, 1.3, -7,-7,1,-7)
        for i, x in [-5.5,0,5.5]
            this.Dot(L, this.ink, x,-1.2-3*Max(0,Sin(t*17-i))*(1-t), 1.65)
        this.Back(L, bubble)
    }

    static Microphone(L, color, t) {
        ink := this.ink
        Gdip.FillRoundRect(L, this.white, -4.5,-12,9,16,4.5)
        Gdip.DrawRoundRect(L, ink, 1.7, -4.5,-12,9,16,4.5)
        for stroke in [4.2,1.5] {
            c := stroke > 2 ? ink : this.white
            Gdip.DrawLine(L, c, stroke, 0,7,0,11)
            Gdip.DrawLine(L, c, stroke, -4,11,4,11)
        }
        this.Shape(L, this.white, 1.5, -10,-3, [-10,12,10,12,10,-3], [7,-3], [7,8,-7,8,-7,-3])
        end := -10+20*this.Smooth(t*2.5)
        Gdip.DrawLine(L, ink, 6, -10,-10,end,end)
        Gdip.DrawLine(L, color, 3.4, -10,-10,end,end)
    }

    static Alarm(L, color, t) {
        clockFace := this.Place(L, 0,0, 16*Sin(t*40)*(1-t))
        for x in [-7,7] {
            this.Dot(L, color, x,-7.5,4.7,1.7)
            Gdip.DrawLine(L, this.ink, 3, x*0.7,7,x,11)
        }
        this.Dot(L, color, 0,1,10.3,1.8)
        this.Dot(L, this.white, 0,1,7.8)
        angle := 2*this.pi*this.Smooth(t*1.7)
        Gdip.DrawLine(L, this.ink, 1.8, 0,1,5.4*Sin(angle),1-5.4*Cos(angle))
        Gdip.DrawLine(L, this.ink, 2, 0,1,4,3)
        this.Back(L, clockFace)
    }

    static Headphones(L, mic) {
        ; 两侧耳罩跟随头部晃动，麦杆朝嘴边放下。
        band := this.Place(L, 0,-26*(1-mic.visible),0, mic.visible)
        this.Shape(L, mic.color, 1.7, -21,-2, [-24,-29,24,-29,21,-2]
                 , [18,-2], [20,-24,-20,-24,-18,-2])
        for x in [-20,20] {
            Gdip.FillRoundRect(L, mic.color, x-4,-8,8,14,3.7)
            Gdip.DrawRoundRect(L, this.ink, 1.8, x-4,-8,8,14,3.7)
            Gdip.DrawLine(L, 0xFFFFD0BB, 1.3, x-1,-5,x-1,-1)
        }
        arm := this.Place(L, -20,1, -50*(1-this.Smooth(mic.t*2)))
        this.Shape(L, this.ink, 0, -1,0, [-2,7,4,9,11,8], [11,6], [5,7,1,5,1,0])
        Gdip.FillRoundRect(L, this.ink, 8,4.5,6,4.5,2)
        this.Back(L, arm)
        this.Back(L, band)
    }

    static Desk(L, states) {
        coffee := states["awake"], alarm := states["shutdown"]
        ; 木桌向左延长，物件收起后不留下空位。
        left := -8 - 34*coffee.visible - 31*alarm.visible
        Gdip.FillRoundRect(L, 0xFFD88D59, left,63,69-left,11,3)
        Gdip.DrawRoundRect(L, this.ink, 1.8, left,63,69-left,11,3)
        Gdip.DrawLine(L, 0xFFFFD993, 2, left+3,65,64,65)
        Gdip.DrawLine(L, 0xFFAA6144, 1.3, left+8,68,left+19,68)
        Gdip.DrawLine(L, 0xFFAA6144, 1.3, 27,68,50,68)
        this.DrawStatus(L,"awake",coffee,-8-15*coffee.visible,63,1.1,12)
        this.DrawStatus(L,"shutdown",alarm,-8-14*alarm.visible-34*coffee.visible,63,1.1,12)
    }
}
