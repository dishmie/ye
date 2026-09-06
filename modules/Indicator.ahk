; ==============================================================================
; modules/Indicator.ahk - 右下角模式指示灯 (Life / Work)
;
; GDI+ 绘制: 抗锯齿边缘 + per-pixel alpha, 切换模式时颜色平滑过渡。
; 同时承担 "当前模式" 的状态源, AppSwitch 模块通过 Indicator.Mode 读取。
;
; 热键:
;   Ctrl+Alt+F11   切换 Life / Work
; ==============================================================================

class Indicator {
    static gui     := ""
    static layered := ""
    static Mode    := "life"        ; "life" | "work" — 其他模块只读
    static x := 0, y := 0
    static animTimer := ""
    static animFrom := 0, animTo := 0, animStart := 0

    static Start() {
        Gdip.Startup()

        cfg  := Config.Indicator
        size := cfg.size

        ; 用工作区(不含任务栏)的边界定位, 灯正好嵌在任务栏上方的右下角。
        ; 读系统值而非硬编码任务栏高度, 可自适应 DPI / 任务栏尺寸 / 任务栏位置。
        MonitorGetWorkArea(, , , &waRight, &waBottom)
        this.x := waRight  - size
        this.y := waBottom - size

        ; E0x20      = WS_EX_TRANSPARENT  鼠标穿透
        ; E0x80000   = WS_EX_LAYERED      分层窗口, UpdateLayeredWindow 必需
        ; E0x8000000 = WS_EX_NOACTIVATE   不参与激活竞争 (防止被 Win+D / 切窗口顶掉)
        this.gui := Gui("+AlwaysOnTop -Caption +ToolWindow +Disabled "
                      . "+E0x20 +E0x80000 +E0x8000000")
        ; 不用 Gui.Show 定尺寸: AHK 会按 DPI 缩放它, 而 UpdateLayeredWindow
        ; 用的是物理像素, 两者不一致会导致画布尺寸和窗口尺寸对不上(画面全空)。
        ; 这里只把窗口显示出来, 真正的位置和大小交给 UpdateLayeredWindow 决定。
        this.gui.Show("NoActivate x0 y0 w0 h0")

        this.layered := Gdip.CreateLayered(size, size)
        this.animTimer := ObjBindMethod(this, "Tick")

        this.Draw(Gdip.Argb(cfg.colorLife))
        Hotkey "^!F11", (*) => this.Toggle()
    }

    static Toggle() {
        cfg := Config.Indicator
        if (this.Mode = "work") {
            this.Mode := "life"
            this.AnimateTo(Gdip.Argb(cfg.colorWork), Gdip.Argb(cfg.colorLife))
            ShowTip("模式: Life  ", 1500)
        } else {
            this.Mode := "work"
            this.AnimateTo(Gdip.Argb(cfg.colorLife), Gdip.Argb(cfg.colorWork))
            ShowTip("模式: Work  ", 1500)
        }
    }

    ; --- 颜色过渡 ---
    static AnimateTo(from, to) {
        this.animFrom  := from
        this.animTo    := to
        this.animStart := A_TickCount
        SetTimer this.animTimer, 16      ; ~60fps
    }

    static Tick() {
        dur := Config.Indicator.animMs
        t   := (A_TickCount - this.animStart) / dur

        if (t >= 1) {
            SetTimer this.animTimer, 0
            this.Draw(this.animTo)
            return
        }

        ; ease-out cubic: 起步快, 收尾缓, 视觉上比线性自然
        e := 1 - (1 - t) ** 3
        this.Draw(this.Lerp(this.animFrom, this.animTo, e))
    }

    ; 按通道插值两个 ARGB
    static Lerp(c1, c2, t) {
        out := 0
        loop 4 {
            shift := (A_Index - 1) * 8
            a := (c1 >> shift) & 0xFF
            b := (c2 >> shift) & 0xFF
            out |= Round(a + (b - a) * t) << shift
        }
        return out
    }

    ; --- 绘制: 左上四分之一圆 ---
    static Draw(argb) {
        L    := this.layered
        size := Config.Indicator.size

        ; 清空画布 (全透明), 否则上一帧会残留
        Gdip.Clear(L)

        ; FillPie 的 x/y/w/h 是弧所在整圆的外接矩形。
        ; 取 (0,0) 到 (2*size,2*size) —— 即圆心落在窗口右下角 (size,size)、半径 size。
        ; 180° 指向左, 顺时针扫 90° 到正上方, 与窗口矩形相交后剩下左上那一象限:
        ; 实心部分在右下角(顶住屏幕右下), 圆弧朝左上方凸出。
        Gdip.FillPie(L, argb, 0, 0, size * 2, size * 2, 180, 90)

        Gdip.PushToWindow(this.gui.Hwnd, L, this.x, this.y, Config.Indicator.alpha)
    }
}
