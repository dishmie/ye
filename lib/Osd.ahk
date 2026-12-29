; ==============================================================================
; lib/Osd.ahk - 现代 GDI+ 悬浮提示与进度条 OSD
;
; 替代原生黄色 ToolTip:
;   Osd.ShowText(text, duration, accentHex)          纯文字圆角浮层 (单/多行自适应)
;   Osd.ShowMeter(label, pct, accentHex, duration)   带圆角进度条的现代 HUD (亮度/音量/透明度)
;
; 特性:
;   - 32 位预乘 Alpha 抗锯齿圆角 + 1px 微亮描边 + 主题色点缀
;   - 鼠标完全穿透、不抢焦点、不进 Alt+Tab
;   - 居中固定在主屏工作区底部上方, 结束后平滑淡出
; ==============================================================================

class Osd {
    static gui        := ""
    static scratch    := ""      ; 1x1 常驻测量画布, 避免反复分配
    static layered    := ""
    static x := 0, y := 0
    static holdTimer  := ""
    static fadeTimer  := ""
    static fadeStart  := 0
    static baseAlpha  := 235

    static EnsureInit() {
        Gdip.Startup()
        if !IsObject(this.scratch)
            this.scratch := Gdip.CreateLayered(1, 1)
        if !IsObject(this.gui) {
            this.gui := Gui("+AlwaysOnTop -Caption +ToolWindow +Disabled "
                          . "+E0x20 +E0x80000 +E0x8000000")
            this.holdTimer := ObjBindMethod(this, "StartFade")
            this.fadeTimer := ObjBindMethod(this, "TickFade")
        }
    }

    static DefaultAccent() {
        try {
            return (Indicator.Mode = "work") ? Config.Indicator.colorWork : Config.Indicator.colorLife
        }
        return "39C5BB"
    }

    static ShowText(text, duration := 2000, accentHex := "") {
        this.EnsureInit()
        accent := (accentHex != "") ? accentHex : this.DefaultAccent()

        fontName := "Microsoft YaHei"
        fontPx   := 13.5
        padX     := 18
        padY     := 11
        barW     := 3.5
        barGap   := 10
        maxTextW := 480

        m := Gdip.MeasureText(this.scratch, text, fontName, fontPx, 0, maxTextW)
        textW := Ceil(Max(m.w, 60))
        textH := Ceil(Max(m.h, 20))

        w := Min(540, Max(140, Ceil(padX + barW + barGap + textW + padX)))
        h := Min(260, Max(40,  Ceil(padY + textH + padY)))

        L := this.AllocCanvas(w, h)
        Gdip.Clear(L)

        ; 卡片底色 + 细腻描边 + 左侧主题色竖条
        Gdip.FillRoundRect(L, 0xE61B1F27, 0.5, 0.5, w - 1, h - 1, 11)
        Gdip.DrawRoundRect(L, 0x30FFFFFF, 1.0, 0.5, 0.5, w - 1, h - 1, 11)
        Gdip.FillRoundRect(L, Gdip.Argb(accent, 245), 11, 10, barW, h - 20, 2)

        textX := 11 + barW + barGap
        Gdip.DrawText(L, text, 0xFFF3F6FA, textX, padY - 1, w - textX - padX + 4, h - padY * 2 + 2
                    , fontName, fontPx, 0, 0, 1)

        this.Present(duration)
    }

    static ShowMeter(label, pct, accentHex := "", duration := 1100) {
        this.EnsureInit()
        accent := (accentHex != "") ? accentHex : this.DefaultAccent()
        pct := Min(100, Max(0, Round(pct)))

        w := 264
        h := 58
        L := this.AllocCanvas(w, h)
        Gdip.Clear(L)

        ; 卡片底色 + 细腻描边
        Gdip.FillRoundRect(L, 0xE61B1F27, 0.5, 0.5, w - 1, h - 1, 12)
        Gdip.DrawRoundRect(L, 0x30FFFFFF, 1.0, 0.5, 0.5, w - 1, h - 1, 12)

        ; 上排: 标签 + 百分比
        Gdip.DrawText(L, label,    0xFFE8EEF5, 16, 10, w - 82, 22, "Microsoft YaHei", 13.0, 1, 0, 1)
        Gdip.DrawText(L, pct "%",  Gdip.Argb(accent, 255), w - 72, 10, 56, 22, "Microsoft YaHei", 13.0, 1, 2, 1)

        ; 下排: 圆角进度条轨道 + 填充条
        barX := 16, barY := 38, barW := w - 32, barH := 7
        Gdip.FillRoundRect(L, 0x2CFFFFFF, barX, barY, barW, barH, 3.5)
        if (pct > 0) {
            fillW := Max(barH, barW * pct / 100.0)
            Gdip.FillRoundRect(L, Gdip.Argb(accent, 255), barX, barY, fillW, barH, 3.5)
        }

        this.Present(duration)
    }

    static AllocCanvas(w, h) {
        ; 用原始尺寸排版，在放大的画布上直接绘制矢量图形与文字。
        scale := Config.Osd.scale
        w := Ceil(w * scale)
        h := Ceil(h * scale)
        if IsObject(this.layered) {
            if (this.layered.w = w && this.layered.h = h)
                return this.layered
            Gdip.FreeLayered(this.layered)
            this.layered := ""
        }
        this.layered := Gdip.CreateLayered(w, h)
        DllCall("gdiplus\GdipScaleWorldTransform", "Ptr", this.layered.g
              , "Float", scale, "Float", scale, "Int", 0)
        return this.layered
    }

    static Present(duration) {
        SetTimer this.holdTimer, 0
        SetTimer this.fadeTimer, 0

        MonitorGetWorkArea(, &waLeft, &waTop, &waRight, &waBottom)
        offset := Config.Osd.bottomOffset
        this.x := waLeft + ((waRight - waLeft - this.layered.w) // 2)
        this.y := waBottom - this.layered.h - offset
        this.baseAlpha := Config.Osd.alpha

        this.gui.Show("NoActivate x0 y0 w0 h0")
        Gdip.PushToWindow(this.gui.Hwnd, this.layered, this.x, this.y, this.baseAlpha)
        this.RaiseOverlays()
        SetTimer this.holdTimer, -Max(200, duration)
    }

    ; 同为 TOPMOST 时仍有前后顺序。先抬状态栏，再抬提示，不激活或显示隐藏窗口。
    static RaiseOverlays() {
        for overlay in [Indicator.gui, this.gui] {
            if IsObject(overlay) && DllCall("IsWindowVisible", "Ptr", overlay.Hwnd)
                DllCall("SetWindowPos", "Ptr", overlay.Hwnd, "Ptr", -1
                      , "Int", 0, "Int", 0, "Int", 0, "Int", 0
                      , "UInt", 0x13) ; NOSIZE | NOMOVE | NOACTIVATE
        }
    }

    static StartFade() {
        fadeMs := Config.Osd.fadeMs
        if (fadeMs <= 16) {
            this.Hide()
            return
        }
        this.fadeStart := A_TickCount
        SetTimer this.fadeTimer, 16
    }

    static TickFade() {
        t := (A_TickCount - this.fadeStart) / Config.Osd.fadeMs
        if (t >= 1) {
            SetTimer this.fadeTimer, 0
            this.Hide()
            return
        }
        alpha := Round(this.baseAlpha * (1 - t))
        Gdip.PushToWindow(this.gui.Hwnd, this.layered, this.x, this.y, Max(0, alpha))
    }

    static Hide() {
        SetTimer this.holdTimer, 0
        SetTimer this.fadeTimer, 0
        if IsObject(this.gui)
            try this.gui.Hide()
    }
}
