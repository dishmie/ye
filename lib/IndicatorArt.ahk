; ==============================================================================
; lib/IndicatorArt.ahk - B站猫meme小剧场风 实拍拼贴动效 (西装圆头耄耋 Work / 香蕉猫 Life)
;
; 角色贴图 (assets\indicator\):
;   maodie_normal.png       西装圆头耄耋
;   banana_walk_strip.png   香蕉猫 16 帧真实 GIF 走路序列
;   banana_chill.png        香蕉猫 躺平姿态
; 实拍道具 & Emoji 手势 (assets\indicator\props\):
;   palm_tree.png           实拍热带椰子树
;   beach_chair.png         实拍木框红白条纹折叠沙滩椅
;   beach_chair_folded.png  实拍折叠态沙滩椅
;   sunglasses.png          实拍经典黑墨镜
;   earbuds.png             实拍单边白色有线苹果小耳机
;   wood_desk.png           实拍 3D 透视白色办公桌面
;   laptop.png              实拍银色 MacBook 笔记本
;   headset.png             实拍正面对称头戴耳机
;   coffee.png              实拍瑞幸冰美式小鹿杯
;   phone.png               实拍亮屏智能手机
;   hand_emoji.png          人类手势 Emoji 🤏 (拿取/放置道具手势)
;   hand_type.png           人类手势 Emoji 🤚 (手背朝外的打字手势)
; ==============================================================================
class IndicatorArt {
    static pi         := 3.14159265
    static sprites    := Map()
    static walkFrames := 16

    static Clamp(t) => Max(0, Min(1, t))
    static Smooth(t) {
        t := this.Clamp(t)
        return t * t * (3 - 2 * t)
    }
    static EaseOutBack(t) {
        t := this.Clamp(t)
        c := 1.70158
        u := t - 1
        return 1 + (c + 1) * u * u * u + c * u * u
    }
    static EaseOutBounce(t) {
        t := this.Clamp(t)
        if (t < 1 / 2.75)
            return 7.5625 * t * t
        else if (t < 2 / 2.75)
            return 7.5625 * (t -= 1.5 / 2.75) * t + 0.75
        else if (t < 2.5 / 2.75)
            return 7.5625 * (t -= 2.25 / 2.75) * t + 0.9375
        else
            return 7.5625 * (t -= 2.625 / 2.75) * t + 0.984375
    }
    static Pulse(u, a, b, fade := 0.12) {
        if (u <= a || u >= b)
            return 0
        return this.Smooth((u - a) / fade) * this.Smooth((b - u) / fade)
    }
    static Atan2(y, x) {
        if (x > 0)
            return ATan(y / x)
        if (x < 0)
            return ATan(y / x) + (y >= 0 ? this.pi : -this.pi)
        return (y > 0) ? (this.pi / 2) : (y < 0 ? (-this.pi / 2) : 0)
    }
    ; 计算让手掌根(+Y)始终指向目标肩部 (targetX, targetY) 的旋转角度 (度)
    static WristAngleTo(hx, hy, targetX, targetY) {
        return this.Atan2(-(targetX - hx), targetY - hy) * 180.0 / this.pi
    }

    ; --- 角色 & 实拍道具 PNG 素材加载与释放 ---
    static LoadSprites() {
        this.DisposeSprites()
        SplitPath(A_LineFile, , &libDir)
        baseDir := libDir "\..\assets\indicator\"
        if !DirExist(baseDir)
            baseDir := A_ScriptDir "\assets\indicator\"

        for name in ["maodie_normal", "banana_walk_strip", "banana_chill"] {
            path := baseDir name ".png"
            this.sprites[name] := FileExist(path) ? Gdip.LoadIconBitmap(path, 256) : 0
        }
        propDir := baseDir "props\"
        for name in ["palm_tree", "beach_chair", "beach_chair_folded", "sunglasses"
                   , "earbuds", "wood_desk", "laptop", "headset"
                   , "coffee", "phone", "hand_emoji", "hand_type", "coconut_emoji"] {
            path := propDir name ".png"
            this.sprites[name] := FileExist(path) ? Gdip.LoadIconBitmap(path, 256) : 0
        }
    }

    static DisposeSprites() {
        for _, pBmp in this.sprites
            if pBmp
                Gdip.DisposeImage(pBmp)
        this.sprites := Map()
    }

    static Sprite(name) => this.sprites.Get(name, 0)

    ; --- 坐标系与基础原语 ---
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

    static ShapeStyled(L, color, border, borderColor, x, y, segments*) {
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
            points := Buffer(16)
            NumPut("Float", color.x1, "Float", color.y1, "Float", color.x2, "Float", color.y2, points)
            DllCall("gdiplus\GdipCreateLineBrush", "Ptr", points, "Ptr", points.Ptr + 8
                  , "UInt", color.start, "UInt", color.finish, "Int", 3, "Ptr*", &brush := 0)
            if color.HasOwnProp("soft") && color.soft {
                stops := Buffer(20), weights := Buffer(20)
                NumPut("Float", 0, "Float", 0.35, "Float", 0.62, "Float", 0.84, "Float", 1, stops)
                NumPut("Float", 0, "Float", 0.04, "Float", 0.28, "Float", 0.72, "Float", 1, weights)
                DllCall("gdiplus\GdipSetLineBlend", "Ptr", brush, "Ptr", weights, "Ptr", stops, "Int", 5)
            }
        } else {
            DllCall("gdiplus\GdipCreateSolidFill", "UInt", color, "Ptr*", &brush := 0)
        }
        DllCall("gdiplus\GdipFillPath", "Ptr", L.g, "Ptr", brush, "Ptr", path)
        DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
        if border > 0 {
            DllCall("gdiplus\GdipCreatePen1", "UInt", borderColor, "Float", border, "Int", 2, "Ptr*", &pen := 0)
            DllCall("gdiplus\GdipSetPenLineJoin", "Ptr", pen, "Int", 2)
            DllCall("gdiplus\GdipDrawPath", "Ptr", L.g, "Ptr", pen, "Ptr", path)
            DllCall("gdiplus\GdipDeletePen", "Ptr", pen)
        }
        DllCall("gdiplus\GdipDeletePath", "Ptr", path)
    }

    static Dot(L, color, x, y, r, border := 0, borderColor := 0x551A222C) {
        Gdip.FillEllipse(L, color, x - r, y - r, 2 * r, 2 * r)
        if border > 0
            Gdip.DrawEllipse(L, borderColor, border, x - r, y - r, 2 * r, 2 * r)
    }

    static Shadow(L, cx, cy, rx, ry, alpha := 95) {
        Gdip.FillRadialEllipse(L, cx - rx, cy - ry, 2 * rx, 2 * ry
                             , (alpha << 24) | 0x10161E, 0x0010161E)
    }

    static GlintStar(L, x, y, r, alpha := 255) {
        if (r < 0.3 || alpha <= 4)
            return
        a := r * 0.18
        c := (alpha << 24) | 0xFFFFFF
        this.ShapeStyled(L, c, 0, 0, x, y - r, [x + a, y - a], [x + r, y], [x + a, y + a]
                       , [x, y + r], [x - a, y + a], [x - r, y], [x - a, y - a])
        Gdip.FillRadialEllipse(L, x - r * 0.7, y - r * 0.7, r * 1.4, r * 1.4
            , (Round(alpha * 0.65) << 24) | 0xFFF7CC, 0x00FFF7CC)
    }

    static VibWaves(L, cx, cy, spread, intensity, hex := "FFFFFF") {
        if (intensity <= 0.02)
            return
        a := Round(210 * intensity)
        c := Gdip.Argb(hex, a)
        for side in [-1, 1] {
            for k in [0, 1] {
                dx := side * (spread + k * 2.4)
                h := 3.6 + k * 1.8
                Gdip.DrawBezier(L, c, 1.0 - k * 0.2
                    , cx + dx, cy - h
                    , cx + dx + side * 2.0, cy - h * 0.45
                    , cx + dx + side * 2.0, cy + h * 0.45
                    , cx + dx, cy + h)
            }
        }
    }

    static StepDust(L, x, y, phase, alpha := 1.0) {
        for i in [0, 1, 2] {
            p := Mod(phase + i * 0.33, 1.0)
            dx := p * 12.0 + i * 2.5
            dy := -p * 4.5 - 1.0
            r  := (2.6 + p * 2.2) * (1 - 0.5 * p)
            a  := Round(115 * (1 - p) * alpha)
            if (a > 6)
                Gdip.FillRadialEllipse(L, x + dx - r, y + dy - r * 0.8, 2 * r, 1.6 * r
                    , Gdip.Argb("F5E6C8", a), 0x00F5E6C8)
        }
    }

    ; 绘制可旋转、可手势渐变切换 (🤚 <-> 🤏) 的 Emoji 手
    ; morph: 0 = 手背打字 🤚, 1 = 捏取道具 🤏
    static DrawMorphHand(L, x, y, angle, flipX, morph, size := 11.6, alpha := 1.0) {
        if (alpha <= 0.01)
            return
        backBmp  := this.Sprite("hand_type")
        pinchBmp := this.Sprite("hand_emoji")
        g := this.Place(L, x, y, angle, flipX, 1.0)
        if (morph < 0.99 && backBmp)
            Gdip.DrawImageAlpha(L, backBmp, -size * 0.46, -size * 0.56, size * 0.94, size * 1.12, alpha * (1 - morph))
        if (morph > 0.01 && pinchBmp)
            Gdip.DrawImageAlpha(L, pinchBmp, -size * 0.56, -size * 0.52, size * 1.15, size * 1.06, alpha * morph)
        this.Back(L, g)
    }

    ; --- 道具从起点移到终点的时间曲线 (支持中途打断时从精确位置倒退收回，绝不瞬移到目标位!) ---
    static PropTravel(fromX, fromY, toX, toY, frame) {
        vis := frame.visible
        useCurve := frame.fromToggle || (frame.HasOwnProp("interrupted") && frame.interrupted)
        if !useCurve {
            return { x: toX, y: toY, scale: vis, alpha: vis, p: 1.0 }
        }
        if (frame.t <= 0.21) {
            return { x: fromX, y: fromY, scale: 0.0, alpha: 0.0, p: 0.0 }
        }
        u := this.Clamp((frame.t - 0.22) / 0.34)
        e := this.EaseOutBack(u)
        arc := Sin(u * this.pi) * 6.5
        return {
            x: fromX + (toX - fromX) * e,
            y: fromY + (toY - fromY) * e - arc,
            scale: (0.25 + 0.75 * this.Smooth(u / 0.38)) * vis,
            alpha: this.Smooth((frame.t - 0.21) / 0.08) * vis,
            p: e
        }
    }

    ; ==========================================================================
    ; LIFE 模式: 实拍椰树厚沙滩 + 香蕉猫 GIF 走路拖椅稳躺 + 单边耳塞/贴身手机/小红杠
    ; ==========================================================================
    static Life(L, t, states := "") {
        if !IsObject(states)
            states := this.EmptyStates()
        awake := states["awake"]
        mic   := states["mic"]
        alarm := states["shutdown"]
        sms   := states["sms"]

        this.LifeBeach(L)
        this.LifePalmPhoto(L, t)

        ; 仅单独戴墨镜时微微仰头；耳机/手机小物件切换时香蕉猫保持淡定不弹动
        settle := this.Smooth((t - 0.86) / 0.14)
        catAng := 0.0
        if (awake.visible > 0.01 && awake.fromToggle && awake.t > 0.34 && awake.t < 0.70)
            catAng += 4.0 * this.Pulse(awake.t, 0.34, 0.70, 0.08)

        ; 4) 香蕉猫 16 帧 GIF 走路拖椅 -> 展开红白条纹沙滩椅 -> 准确躺到靠近椰树下的较小椅面上!
        ; 躺椅紧凑移至椰树下 (12.0, 61.5)，香蕉猫稳躺 (14.0, 39.2)
        if (t < 0.44) {
            u := this.Clamp((t - 0.02) / 0.42)
            gifFrame := Mod(Floor(u * 48), this.walkFrames)
            steps := 6.0
            stepPhase := u * steps
            stepFrac  := stepPhase - Floor(stepPhase)
            hop       := Sin(stepFrac * this.pi) * 3.5
            sign      := Mod(Floor(stepPhase), 2) = 0 ? 1 : -1
            waddle    := sign * (8.0 * Sin(stepFrac * this.pi) + 2.0)

            catX := 74 - 62 * u               ; 74 -> 12 (椰树下!)
            catY := 60.5 - hop

            this.StepDust(L, catX + 5, 60.5, stepPhase * 0.5, 0.85)
            this.Shadow(L, catX + 4, 61.5, 11.5, 2.4, 75)
            this.DrawChairPhotoFolded(L, catX + 10, catY - 10 + hop * 0.2, -26 + waddle * 0.7)
            this.DrawBananaGifWalk(L, catX, catY, waddle, gifFrame, 1.0)
        } else if (t < 0.68) {
            u := this.Clamp((t - 0.44) / 0.24)
            brake := this.Pulse(u, 0.0, 0.24, 0.06)
            retreat := this.Smooth((u - 0.10) / 0.54)
            gifFrame := Mod(Floor(u * 26), this.walkFrames)

            catX := 12 - 16 * retreat         ; 12 -> -4
            hop  := Abs(Sin(retreat * 2.0 * this.pi)) * 3.2 * (1 - retreat)
            lean := -12 * brake + 14 * this.Pulse(u, 0.20, 0.65, 0.12)

            this.Shadow(L, catX, 61.5, 8.0, 2.2, 65)
            this.DrawBananaGifWalk(L, catX, 60.5 - hop, lean, gifFrame, 1.0
                                 , 1 + 0.06 * brake, 1 - 0.05 * brake)

            drop := this.EaseOutBounce(Min(1, u / 0.34))
            fold := this.EaseOutBack(this.Clamp((u - 0.22) / 0.74))
            chairX := 20 - 8 * drop           ; 20 -> 12
            chairY := 48 + 13.5 * drop        ; 48 -> 61.5
            this.Shadow(L, chairX, 61.8, 8.5 + 11 * Min(1.1, fold), 2.8, Round(60 + 35 * Min(1, fold)))
            if (u > 0.22 && u < 0.72) {
                puff := this.Pulse(u, 0.22, 0.72, 0.16)
                Gdip.FillRadialEllipse(L, chairX - 18, 57.0, 34, 7.5
                    , Gdip.Argb("F2DFC0", Round(90 * puff)), 0x00F2DFC0)
            }
            this.DrawChairPhotoOpen(L, chairX, chairY, Max(0.28, fold))
        } else {
            lie := this.Clamp((t - 0.68) / 0.24)
            landT := this.Clamp((t - 0.84) / 0.16)
            bounce := (t > 0.84) ? Sin(landT * 5.2 * this.pi) * Exp(-3.8 * landT) * (1 - landT) : 0
            dip := 0.8 * this.Smooth((lie - 0.60) / 0.38) + 2.2 * bounce
            landSquash := 0.07 * bounce

            this.Shadow(L, 12, 61.8, 19.5, 2.8, 95)
            this.DrawChairPhotoOpen(L, 12, 61.5 + dip * 0.4, 1.0, 1.0 - 0.03 * bounce)

            targetCatX := 14.0
            targetCatY := 39.2 + dip
            if (lie < 0.999) {
                e := this.Smooth(lie)
                arcX := -4 + (targetCatX + 4) * e
                arcY := 51 - 13 * 4 * e * (1 - e) + (targetCatY - 51) * e
                if (e < 0.46)
                    this.DrawBananaGifWalk(L, arcX, arcY + 10 * (1 - e * 0.5), 42 * e, 3, 1.0, 0.92, 1.10)
                else
                    this.DrawBananaChill(L, arcX, arcY, (1 - e) * 16, 1.0, awake, mic, sms, 0
                                       , 1 + landSquash, 1 - landSquash)
            } else {
                this.DrawBananaChill(L, targetCatX, targetCatY, catAng * settle, 1.0
                                   , awake, mic, sms, settle, 1 + landSquash, 1 - landSquash)
            }
        }

        ; Life 定时关机: 小巧 Emoji 椰子 🥥 放在椰子树干脚下沙地上 (关机=普通椰子，重启=带柔和黄点光晕!)
        if (alarm.visible > 0.01 && settle > 0.01) {
            v := alarm.visible * settle
            s := v * (1 + 0.14 * alarm.pop)
            isReboot := (alarm.HasOwnProp("action") && alarm.action = "-r")
            cx := 44.5
            dropY := alarm.fromToggle ? (1 - this.EaseOutBounce(Min(1, alarm.t * 2.2))) * -38.0 : 0.0
            cy := 56.5 + dropY
            shScale := s * (1 - Min(0.6, Abs(dropY) / 48.0))
            this.Shadow(L, cx, 61.0, 4.5 * shScale, 1.3 * shScale, Round(78 * v))
            if isReboot
                Gdip.FillRadialEllipse(L, cx - 6.8 * s, cy - 6.8 * s, 13.6 * s, 13.6 * s
                    , Gdip.Argb("FFD000", Round(120 * v)), 0x00FFD000)
            if (coBmp := this.Sprite("coconut_emoji")) {
                sz := 9.4 * s
                Gdip.DrawImageAlpha(L, coBmp, cx - sz * 0.5, cy - sz * 0.5, sz, sz, v)
            }
            if isReboot
                this.Dot(L, Gdip.Argb("FFCC00", Round(245 * v)), cx + 3.8 * s, cy - 3.4 * s, 1.35 * s)
        }
    }

    static LifeBeach(L) {
        ; 沙滩左边收紧至 x≈-18，紧凑饱满不占桌面左侧
        left := -16
        Gdip.FillRadialEllipse(L, left - 20, 45, 58, 20, Gdip.Argb("38B2CE", 120), 0x0038B2CE)
        Gdip.DrawBezier(L, Gdip.Argb("E8FBFF", 135), 1.05
            , left - 12, 53.0, left + 2, 47.5, 16, 46.5, 30, 47.2)
        this.ShapeStyled(L, {x1: 0, y1: 44, x2: 0, y2: 66, start: 0xFFECD2A2, finish: 0xFFB88C54}, 0, 0
            , left - 8, 66
            , [left + 2, 54, left + 14, 46.5, 10, 45.0]
            , [30, 44.0, 50, 44.5, 67, 47.0]
            , [67, 66])
        this.ShapeStyled(L, {x1: 0, y1: 46, x2: 0, y2: 56, start: 0x55FFF6DC, finish: 0x00FFF6DC}, 0, 0
            , left + 4, 56, [left + 16, 48.5, 18, 46.0, 44, 46.8], [66, 48.8], [66, 56])
        Gdip.DrawBezier(L, Gdip.Argb("9A6E3B", 55), 1.1
            , left + 4, 59.5, 12, 57.0, 34, 57.8, 60, 59.2)
    }

    static LifePalmPhoto(L, t) {
        bmp := this.Sprite("palm_tree")
        if !bmp
            return
        phase := 12.5 * t
        sway := -15 * Exp(-0.62 * phase) * (Cos(phase) + 0.55 * Sin(phase)) * (1 - t * t)
        breeze := Sin(t * 8) * 1.1 * (1 - t)
        ; 椰子树加高 (h=94)，树冠高高架在香蕉猫和沙滩椅上方，绝不碰到!
        tree := this.Place(L, 51, 63, sway + breeze - 5.0)
        this.Shadow(L, 0, 1.0, 14, 3.0, 88)
        w := 62.0, h := 94.0
        Gdip.DrawImage(L, bmp, -w * 0.52, -h + 2, w, h)
        this.Back(L, tree)
    }

    static DrawChairPhotoFolded(L, x, y, angle) {
        bmp := this.Sprite("beach_chair_folded")
        if !bmp
            return
        g := this.Place(L, x, y, angle)
        w := 9.8, h := 31.0
        Gdip.DrawImage(L, bmp, -w * 0.5, -h * 0.5, w, h)
        this.Back(L, g)
    }

    static DrawChairPhotoOpen(L, x, y, foldX := 1.0, sy := 1.0) {
        bmp := this.Sprite("beach_chair")
        if !bmp
            return
        g := this.Place(L, x, y, 0, foldX, sy)
        w := 31.5, h := 38.0
        Gdip.DrawImage(L, bmp, -w * 0.50, -h + 2.0, w, h)
        this.Back(L, g)
    }

    static DrawBananaGifWalk(L, x, y, angle, frameIdx, alpha := 1.0, sx := 1.0, sy := 1.0) {
        strip := this.Sprite("banana_walk_strip")
        g := this.Place(L, x, y, angle, sx, sy)
        w := 15.5, h := 36.5
        if strip
            Gdip.DrawImageFrame(L, strip, frameIdx, this.walkFrames, -w * 0.5, -h + 1.8, w, h, alpha)
        this.Back(L, g)
    }

    static DrawBananaChill(L, x, y, angle, alpha, awake, mic, sms, settle, sx := 1.0, sy := 1.0) {
        bmp := this.Sprite("banana_chill")
        if !bmp
            return
        g := this.Place(L, x, y, angle, sx, sy)
        w := 26.0, h := 35.0
        left := -w * 0.50, top := -h * 0.52
        Gdip.DrawImageAlpha(L, bmp, left, top, w, h, alpha)

        if (mic.visible > 0.01 && settle > 0.01)
            this.BananaSingleEarbud(L, left, top, w, h, mic, settle)

        if (sms.visible > 0.01 && settle > 0.01)
            this.BananaPocketPhone(L, left, top, w, h, sms, settle)

        if (awake.visible > 0.01 && settle > 0.01)
            this.BananaHandSunglasses(L, left, top, w, h, awake, settle)

        this.Back(L, g)
    }

    ; 香蕉猫戴墨镜: 直接从脑袋水平侧向穿入贴脸上 (无头顶上方带下弧线!)，小手 🤏 捏鼻梁正中!
    static BananaHandSunglasses(L, left, top, w, h, awake, settle) {
        v := awake.visible * settle
        sgBmp := this.Sprite("sunglasses")
        toX := left + w * 0.52, toY := top + h * 0.45
        fromX := left + w * 0.16, fromY := toY + 0.5

        isInt := awake.HasOwnProp("interrupted") && awake.interrupted
        useAnim := awake.fromToggle || isInt
        if !useAnim {
            sx := toX, sy := toY, sc := v, sa := v, p := 1.0
        } else if (awake.t <= 0.18) {
            sx := fromX, sy := fromY, sc := 0.0, sa := 0.0, p := 0.0
        } else {
            u := this.Clamp((awake.t - 0.18) / 0.34)
            p := this.EaseOutBack(u)
            ; 纯直线水平侧向穿入脑袋，绝不往上画抛物线!
            sx := fromX + (toX - fromX) * p
            sy := fromY + (toY - fromY) * p
            sc := (0.45 + 0.55 * this.Smooth(u / 0.35)) * (isInt ? 1.0 : v)
            sa := this.Smooth((awake.t - 0.18) / 0.07) * v
        }

        if (sgBmp && sa > 0.01) {
            sgAng := 18.0 - 10.0 * (1 - p)
            sg := this.Place(L, sx, sy, sgAng, sc * settle)
            sw := 16.5, sh := 6.4
            Gdip.DrawImageAlpha(L, sgBmp, -sw * 0.5, -sh * 0.5, sw, sh, sa * settle)
            if (awake.fromToggle && awake.t > 0.48 && awake.t < 0.84) {
                gPulse := this.Pulse(awake.t, 0.48, 0.84, 0.10)
                this.GlintStar(L, 3.8, -1.2, 3.8 * gPulse, Round(255 * gPulse * v))
            }
            this.Back(L, sg)
        }

        ; 小手 🤏 捏墨镜鼻梁正中，水平穿入贴上后原路收回
        if (useAnim && awake.t > 0.04 && awake.t < 0.90) {
            u := awake.t
            pinchOffX := -3.5, pinchOffY := -0.3
            if (u < 0.58) {
                hx := sx + pinchOffX, hy := sy + pinchOffY
                hAng := 8 + 10 * p
                hAlpha := v * this.Smooth((u - 0.10) / 0.10)
            } else {
                ret := this.Smooth((u - 0.58) / 0.30)
                hx := (toX + pinchOffX) + (fromX - (toX + pinchOffX)) * ret
                hy := (toY + pinchOffY) + (fromY - (toY + pinchOffY)) * ret
                hAng := 18 - 14 * ret
                hAlpha := v * (1 - this.Smooth((u - 0.68) / 0.22))
            }
            this.DrawMorphHand(L, hx, hy, hAng, 1, 1.0, 6.4, hAlpha * settle)
        }
    }

    static BananaSingleEarbud(L, left, top, w, h, mic, settle) {
        v := mic.visible * settle
        ebBmp := this.Sprite("earbuds")
        if !ebBmp
            return
        slide := mic.fromToggle ? (1 - this.EaseOutBack(Min(1, mic.t * 2.6))) * 3.8 : 0
        ex := left + w * 0.79
        ey := top  + h * 0.57 + slide
        g := this.Place(L, ex, ey, 18.0, v)
        ew := 3.5, eh := 21.0
        Gdip.DrawImageAlpha(L, ebBmp, -ew * 0.5, -1.3, ew, eh, v)
        this.Back(L, g)
    }

    static BananaPocketPhone(L, left, top, w, h, sms, settle) {
        v := sms.visible * settle
        pBmp := this.Sprite("phone")
        if !pBmp
            return
        slide := sms.fromToggle ? (1 - this.EaseOutBack(Min(1, sms.t * 2.6))) * 4.2 : 0
        ring  := sms.fromToggle ? this.Pulse(sms.t, 0.10, 0.80, 0.10) : 0
        vibX  := Sin(sms.t * 58) * 0.9 * ring
        px    := left + w * 0.24 + vibX
        py    := top  + h * 0.66 + slide

        g := this.Place(L, px, py, -16.0 + vibX * 3.0, v)
        pw := 6.4, ph := 12.2
        Gdip.DrawImageAlpha(L, pBmp, -pw * 0.5, -ph * 0.5, pw, ph, v)
        if (ring > 0.02)
            this.VibWaves(L, 0, 0, 4.8, ring, "7DD3FC")
        this.Back(L, g)
    }

    ; ==========================================================================
    ; WORK 模式: 白色 3D 办公桌 + 耳机在猫后 + 猫在桌上方 + 真正双手切换手势/旋转 (绝不出现三只手!)
    ; ==========================================================================
    static Work(L, t, states := "") {
        if !IsObject(states)
            states := this.EmptyStates()
        scene := this.Place(L, 0, -7)

        mic   := states["mic"]
        sms   := states["sms"]
        awake := states["awake"]
        alarm := states["shutdown"]

        pop := this.EaseOutBack(this.Clamp(t / 0.14))
        pauseMid := this.Pulse(t, 0.50, 0.65, 0.03)
        typing := this.Smooth((t - 0.12) / 0.06) * this.Smooth((0.94 - t) / 0.10) * (1 - pauseMid)
        beat := t * 24 * this.pi
        light := awake.visible * (0.86 + 0.14 * Cos(awake.t * 6 * this.pi))

        ; 左手负责瑞幸咖啡 (awake) 与头戴耳机 (mic)；右手负责从底部掏手机 (sms)!
        ; 中途打断收回时 (interrupted) 手也跟着把道具收回键盘，绝不脱节!
        leftTask := ""
        bestL := 0.96
        for taskName in ["awake", "mic"] {
            fr := states[taskName]
            busy := (fr.fromToggle && fr.t < bestL) || (fr.HasOwnProp("interrupted") && fr.interrupted && fr.offT < 1)
            if (fr.visible > 0.01 && busy) {
                bestL := fr.t
                leftTask := taskName
            }
        }
        smsBusy := (sms.fromToggle && sms.t < 0.96) || (sms.HasOwnProp("interrupted") && sms.interrupted && sms.offT < 1)
        rightTask := (sms.visible > 0.01 && smsBusy) ? "sms" : ""

        catDx := 0.0, catDy := 0.0, catAng := 0.0
        catSx := 1.0, catSy := 1.0
        pausePaws := pauseMid

        if (pauseMid > 0.01) {
            catSx  += 0.05 * pauseMid
            catSy  += 0.05 * pauseMid
            catAng += 3.0 * pauseMid
        }
        if (mic.visible > 0.01 && mic.fromToggle) {
            hit := this.Pulse(mic.t, 0.40, 0.80, 0.07)
            squash := this.Pulse(mic.t, 0.40, 0.60, 0.05)
            catDy  += 2.6 * squash
            catSx  += 0.07 * squash
            catSy  -= 0.07 * squash
            catAng += Sin(mic.t * 36) * Exp(-2.6 * Max(0, mic.t - 0.35)) * 7.0 * hit
        } else if (!mic.active && mic.offT < 1) {
            catDy -= 2.2 * Sin(mic.offT * this.pi)
        }
        if (awake.visible > 0.01 && awake.fromToggle) {
            jolt := this.Pulse(awake.t, 0.40, 0.60, 0.05)
            rush := this.Pulse(awake.t, 0.62, 0.98, 0.08)
            catDx  -= 1.8 * jolt
            catAng -= 5.5 * jolt
            if (rush > 0.01) {
                typing := Max(typing, rush * 1.15)
                beat   := awake.t * 28 * this.pi
            }
        }
        if (sms.visible > 0.01 && sms.fromToggle) {
            look := this.Pulse(sms.t, 0.34, 0.82, 0.08)
            catDy  += 1.4 * look
            catAng += 4.5 * look
        }

        effTyping := typing * (1 - 0.85 * pausePaws)
        nod := effTyping * (Cos(beat * 2) * 1.8 - 0.6)
        typeTilt := 4.4 * effTyping * Sin(beat)

        baseY := 46 * (1 - pop)
        catPivotX := 25.0 + catDx
        catPivotY := 30.5 + baseY + nod + catDy
        headTilt  := typeTilt + catAng

        ; 层级 1: 白色 3D 透视办公桌面 (底层背景!)
        this.WorkWhiteOfficeDesk(L)

        ; 层级 2: 耳机在猫之后 + 缩小后的西装圆头耄耋在桌面上方
        cat := this.Place(L, catPivotX, catPivotY, headTilt, catSx, catSy)
        if (mic.visible > 0.01)
            this.WorkHeadsetBehind(L, mic)
        this.DrawMaodie(L, light)
        this.Back(L, cat)

        ; 层级 3: 桌面道具 — 瑞幸冰美式 + 银色 MacBook (红点关机/黄点重启!) + 键盘小手机
        coffeePose := this.CoffeePose(awake)
        phoneTr    := this.PropTravel(42.0, 66.0, 35.5, 50.5, sms)
        if (awake.visible > 0.01)
            this.WorkLuckinCoffee(L, awake, coffeePose)
        this.WorkLaptopAndPhone(L, light, alarm, sms, phoneTr)

        ; 层级 4: 统一使用手背电脑手 🤚 — 左手刚性带出瑞幸/头顶戴耳机，右手掏手机!
        this.WorkTwoEmojiHands(L, pop, effTyping, beat, pausePaws, leftTask, rightTask, states, coffeePose, phoneTr, catPivotX, catPivotY)

        this.Back(L, scene)
    }

    static WorkWhiteOfficeDesk(L) {
        ; 白色工作桌面随小尺寸耄耋微收紧凑 (-22..66)
        if (wd := this.Sprite("wood_desk"))
            Gdip.DrawImage(L, wd, -22.0, 39.0, 88.0, 34.5)
    }

    static DrawMaodie(L, light) {
        bmpNorm := this.Sprite("maodie_normal")
        w := 37.0, h := 37.0
        x := -w * 0.50, y := -h * 0.56
        if bmpNorm
            Gdip.DrawImage(L, bmpNorm, x, y, w, h)
        if (light > 0.01) {
            Gdip.FillRadialEllipse(L, x + w * 0.25, y + h * 0.08, w * 0.72, h * 0.70
                , Gdip.Argb("7CEEFF", Round(95 * light)), 0x007CEEFF, 0.78, 0.55)
        }
    }

    ; 瑞幸咖啡随左手从桌下兜里抓起 -> 高弧线拎出 -> 放到白桌 (-1.5, 49.0)
    static CoffeePose(awake) {
        v := awake.visible
        isInt := awake.HasOwnProp("interrupted") && awake.interrupted
        if (!awake.active && !isInt) {
            return { x: -1.5, y: 49.0, rot: 0.0, scale: v, alpha: v
                   , gripX: 4.0, gripY: 50.8, p: 1.0 }
        }
        if (!awake.fromToggle && !isInt) {
            return { x: -1.5, y: 49.0, rot: 0.0, scale: v, alpha: v
                   , gripX: 4.0, gripY: 50.8, p: 1.0 }
        }
        u := awake.t
        if (u <= 0.21) {
            return { x: 13.0, y: 63.0, rot: -26.0, scale: 0.0, alpha: 0.0
                   , gripX: 15.0, gripY: 62.0, p: 0.0 }
        }
        s := this.Clamp((u - 0.22) / 0.36)
        e := this.Smooth(s)
        eb := this.EaseOutBack(s)
        x := 13.0 + (-1.5 - 13.0) * e
        y := 63.0 + (49.0 - 63.0) * e - 16.5 * Sin(e * this.pi)
        rot := -26.0 * (1 - eb)
        scale := (0.35 + 0.65 * this.Smooth(s / 0.32)) * (isInt ? 1.0 : v)
        alpha := this.Smooth((u - 0.21) / 0.07) * v
        rad := rot * this.pi / 180.0
        lx := 5.8 * scale, ly := 1.8 * scale
        gripX := x + lx * Cos(rad) - ly * Sin(rad)
        gripY := y + lx * Sin(rad) + ly * Cos(rad)
        return { x: x, y: y, rot: rot, scale: scale, alpha: alpha
               , gripX: gripX, gripY: gripY, p: eb }
    }

    ; 耳机等比缩小贴合小号耄耋，绕到头顶正上方 (0, -28) 再垂直稳稳戴下 (0, -8.5)!
    static HeadsetPose(mic) {
        v := mic.visible
        isInt := mic.HasOwnProp("interrupted") && mic.interrupted
        if (!mic.active && !isInt) {
            lift := this.Smooth(mic.offT) * 12.0
            return { x: 0.0, y: -8.5 - lift, rot: 0.0, scale: 1.0, alpha: v
                   , gripX: -15.2, gripY: -2.7 - lift, p: 1.0 }
        }
        if (!mic.fromToggle && !isInt) {
            return { x: 0.0, y: -8.5, rot: 0.0, scale: v, alpha: v
                   , gripX: -15.2 * v, gripY: -8.5 + 5.8 * v, p: 1.0 }
        }
        u := mic.t
        if (u <= 0.21) {
            return { x: -13.0, y: 20.0, rot: -110.0, scale: 0.0, alpha: 0.0
                   , gripX: -13.0, gripY: 20.0, p: 0.0 }
        }
        s := this.Clamp((u - 0.22) / 0.42)
        if (s < 0.65) {
            p := this.Smooth(s / 0.65)
            x := -13.0 + 13.0 * p - 13.5 * Sin(p * this.pi)
            y := 20.0 + (-28.0 - 20.0) * p - 5.0 * Sin(p * this.pi)
            rot := -110.0 * (1 - p)
        } else {
            p := this.EaseOutBack((s - 0.65) / 0.35)
            x := 0.0
            y := -28.0 + (-8.5 - (-28.0)) * p
            rot := 0.0
        }
        scale := (0.35 + 0.65 * this.Smooth(s / 0.32)) * (isInt ? 1.0 : v)
        alpha := this.Smooth((u - 0.21) / 0.07) * v
        rad := rot * this.pi / 180.0
        lx := -15.2 * scale, ly := 5.8 * scale
        gripX := x + lx * Cos(rad) - ly * Sin(rad)
        gripY := y + lx * Sin(rad) + ly * Cos(rad)
        return { x: x, y: y, rot: rot, scale: scale, alpha: alpha
               , gripX: gripX, gripY: gripY, p: s }
    }

    static WorkHeadsetBehind(L, mic) {
        bmp := this.Sprite("headset")
        if !bmp
            return
        hp := this.HeadsetPose(mic)
        if (hp.alpha <= 0.01)
            return
        g := this.Place(L, hp.x, hp.y, hp.rot, hp.scale)
        w := 39.5, h := 34.5
        Gdip.DrawImageAlpha(L, bmp, -w * 0.5, -h * 0.5, w, h, hp.alpha)
        this.Back(L, g)
    }

    static WorkLuckinCoffee(L, awake, cp) {
        if (cp.alpha <= 0.01)
            return
        shA := Round(80 * cp.alpha * this.Clamp(1 - Max(0, 49.0 - cp.y) / 22.0))
        if (shA > 4)
            this.Shadow(L, cp.x, 59.5, 8.0 * cp.scale, 2.2 * cp.scale, shA)
        if (cBmp := this.Sprite("coffee")) {
            DllCall("gdiplus\GdipGetImageDimension", "Ptr", cBmp, "Float*", &bw := 0, "Float*", &bh := 0)
            ch := 21.5 * cp.scale
            cw := (bh > 0) ? ch * (bw / bh) : 15.2 * cp.scale
            cg := this.Place(L, cp.x, cp.y, cp.rot)
            Gdip.DrawImageAlpha(L, cBmp, -cw * 0.5, -ch * 0.5, cw, ch, cp.alpha)
            this.Back(L, cg)
        }
    }

    static WorkLaptopAndPhone(L, light, alarm, sms, phoneTr) {
        this.Shadow(L, 39, 60.5, 22, 3.4, 82)

        if (light > 0.01) {
            this.ShapeStyled(L, {x1: 9, y1: 27, x2: 42, y2: 40, start: 0x006CEBFF
                               , finish: Gdip.Argb("7CEFFF", Round(115 * light)), soft: true}, 0, 0
                , 43, 30, [20, 14], [9, 25], [13, 51], [37, 53])
        }

        if (lapBmp := this.Sprite("laptop")) {
            lw := 43.0, lh := 34.0
            Gdip.DrawImage(L, lapBmp, 19.5, 27.5, lw, lh)
        }

        ; Work 定时关机/重启: 严格落在 MacBook 屏幕右下黑边框内的小巧指示灯 (红点=关机 -s, 黄点=重启 -r!)
        if (alarm.visible > 0.01) {
            v := alarm.visible
            pulse := 0.80 + 0.20 * Sin(alarm.t * 8 * this.pi)
            isReboot := (alarm.HasOwnProp("action") && alarm.action = "-r")
            dotHex  := isReboot ? "FFCC00" : "FF3B30"
            coreHex := isReboot ? "FFF9CC" : "FFD6D4"
            rx := 54.8, ry := 45.9
            Gdip.FillRadialEllipse(L, rx - 2.6, ry - 2.6, 5.2, 5.2
                , Gdip.Argb(dotHex, Round(135 * v * pulse)), Gdip.Argb(dotHex, 0))
            this.Dot(L, Gdip.Argb(dotHex, Round(250 * v)), rx, ry, 1.05 * v * (1 + 0.18 * alarm.pop))
            this.Dot(L, Gdip.Argb(coreHex, Round(225 * v)), rx - 0.3, ry - 0.3, 0.38 * v)
        }

        ; Work 短信: 等右手伸到底部后再把小手机掏出来放到电脑键盘上
        if (sms.visible > 0.01 && phoneTr.alpha > 0.01) {
            ring := sms.fromToggle ? this.Pulse(sms.t, 0.56, 0.96, 0.10) : 0
            vibX := Sin(sms.t * 58) * 1.0 * ring
            this.Shadow(L, phoneTr.x, phoneTr.y + 6.5, 4.6 * phoneTr.scale, 1.4 * phoneTr.scale, Round(75 * phoneTr.alpha * phoneTr.p))
            g := this.Place(L, phoneTr.x + vibX, phoneTr.y, -14.0 + vibX * 3.5, phoneTr.scale)
            if (pBmp := this.Sprite("phone")) {
                pw := 7.6, ph := 14.6
                Gdip.DrawImageAlpha(L, pBmp, -pw * 0.5, -ph * 0.5, pw, ph, phoneTr.alpha)
            }
            if (ring > 0.02)
                this.VibWaves(L, 0, 0, 5.5, ring, "7DD3FC")
            this.Back(L, g)
        }
    }

    static WorkTwoEmojiHands(L, pop, typing, beat, pausePaws, leftTask, rightTask, states, coffeeTr, phoneTr, catX, catY) {
        homeLX := 23.5, homeLY := 51.5 + 44 * (1 - pop)
        homeRX := 36.5, homeRY := 51.5 + 44 * (1 - pop)
        shLX := catX - 5.8, shLY := catY + 9.5
        shRX := catX + 5.8, shRY := catY + 9.5

        if (rightTask = "") {
            liftR := typing * Max(0, Sin(beat)) * 1.2 + 0.32 * pausePaws
            ry := homeRY - 6.4 * liftR
            angR := this.WristAngleTo(homeRX, ry, shRX, shRY)
            this.Shadow(L, homeRX, 55.0, 3.6, 1.1, Round(52 * (1 - Min(1, liftR))))
            this.DrawMorphHand(L, homeRX, ry, angR, -1, 0.0, 9.8, 1.0)
        } else {
            fr := states["sms"]
            u  := fr.t
            grabX := 42.0, grabY := 65.0
            curX  := phoneTr.x + 3.2, curY := phoneTr.y + 3.2
            destX := 38.5, destY := 53.5
            if (u < 0.22) {
                p := this.Smooth(u / 0.22)
                hx := homeRX + (grabX - homeRX) * p
                hy := homeRY + (grabY - homeRY) * p
            } else if (u < 0.56) {
                hx := curX, hy := curY
            } else if (u < 0.66) {
                p := this.Smooth((u - 0.56) / 0.10)
                hx := destX + 1.8 * p, hy := destY - 1.8 * p
            } else {
                p := this.Smooth((u - 0.66) / 0.30)
                hx := (destX + 1.8) + (homeRX - (destX + 1.8)) * p
                hy := (destY - 1.8) + (homeRY - (destY - 1.8)) * p - Sin(p * this.pi) * 4.5
            }
            angR := this.WristAngleTo(hx, hy, shRX, shRY)
            this.DrawMorphHand(L, hx, hy, angR, -1, 0.0, 9.8, 1.0)
        }

        if (leftTask = "") {
            liftL := typing * Max(0, -Sin(beat)) * 1.2 + 0.32 * pausePaws
            ly := homeLY - 6.4 * liftL
            angL := this.WristAngleTo(homeLX, ly, shLX, shLY)
            this.Shadow(L, homeLX, 55.0, 3.6, 1.1, Round(52 * (1 - Min(1, liftL))))
            this.DrawMorphHand(L, homeLX, ly, angL, 1, 0.0, 9.8, 1.0)
            return
        }

        fr := states[leftTask]
        u  := fr.t
        if (leftTask = "awake") {
            grabX := 15.0, grabY := 62.0
            curX  := coffeeTr.gripX, curY := coffeeTr.gripY
            destX := 4.0, destY := 50.8
            carryEnd := 0.58
        } else {
            hp := this.HeadsetPose(fr)
            grabX := catX - 13.0, grabY := catY + 20.0
            curX  := catX + hp.gripX
            curY  := catY + hp.gripY
            destX := catX - 15.2, destY := catY - 2.7
            carryEnd := 0.64
        }

        if (u < 0.22) {
            p := this.Smooth(u / 0.22)
            hx := homeLX + (grabX - homeLX) * p
            hy := homeLY + (grabY - homeLY) * p - Sin(p * this.pi) * 3.5
        } else if (u < carryEnd) {
            hx := curX, hy := curY
        } else if (u < carryEnd + 0.08) {
            p := this.Smooth((u - carryEnd) / 0.08)
            hx := destX - 2.2 * p, hy := destY - 1.8 * p
        } else {
            p := this.Smooth((u - (carryEnd + 0.08)) / (0.96 - (carryEnd + 0.08)))
            hx := (destX - 2.2) + (homeLX - (destX - 2.2)) * p
            hy := (destY - 1.8) + (homeLY - (destY - 1.8)) * p - Sin(p * this.pi) * 5.0
        }
        angL := this.WristAngleTo(hx, hy, shLX, shLY)
        this.DrawMorphHand(L, hx, hy, angL, 1, 0.0, 9.8, 1.0)
    }

    ; ==========================================================================
    ; 通用状态道具 (仅自定义主图标降级列用)
    ; ==========================================================================
    static DrawStatus(L, name, frame, x, y, scale, base := 0) {
        if frame.visible < 0.01
            return
        s := scale * frame.visible * (1 + 0.16 * frame.pop)
        origin := this.Place(L, x, y - base * s, 0, s)
        if frame.bmp
            Gdip.DrawImage(L, frame.bmp, -12, -12, 24, 24)
        else {
            switch name {
                case "awake":
                    if (b := this.Sprite("coffee"))
                        Gdip.DrawImage(L, b, -9, -12, 18, 24)
                case "sms":
                    if (b := this.Sprite("phone"))
                        Gdip.DrawImage(L, b, -6.5, -12, 13, 24)
                case "mic":
                    if (b := this.Sprite("headset"))
                        Gdip.DrawImage(L, b, -11, -12, 22, 24)
                case "shutdown":
                    if (b := this.Sprite("coconut_emoji"))
                        Gdip.DrawImage(L, b, -9, -9, 18, 18)
            }
        }
        this.Back(L, origin)
    }

    static EmptyStates() {
        m := Map()
        for name in ["mic", "awake", "shutdown", "sms"]
            m[name] := { active: false, visible: 0, t: 1, offT: 1, pop: 0, fromToggle: false
                       , interrupted: false, action: "", color: 0xFFFFFFFF, bmp: 0 }
        return m
    }
}
