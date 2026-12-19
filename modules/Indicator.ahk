; ==============================================================================
; modules/Indicator.ahk - 右下角模式指示灯 (Life / Work) + 实时状态徽章
;
; GDI+ 绘制:
;   - 右端为模式主灯 (Life 椰子树与跃鱼 / Work 小猫敲电脑;
;     也可在 config.ahk 的 iconLife / iconWork 填入自定义 .ico/.png 替换)
;   - Work 将状态融进猫咪书桌，Life 和自定义主图标使用右侧竖排:
;       mic       🔇  麦克风已静音 (同步 Caps+q 与笔记本硬件 F4)
;       awake     ☕  防休眠已开启 (Caps+a)
;       shutdown  ⏰  定时关机倒计时进行中 (Caps+F4)
;       sms       💬  短信验证码监听中 (Ctrl+Shift+F9)
;     每个徽章均可在 config.ahk 的 Config.Indicator.badges[name].icon 中
;     配置任意本地 .ico / .png 图标, 留空或文件不存在时自动显示内置矢量图标。
;
; 热键:
;   Ctrl+Alt+F11   切换 Life / Work
; ==============================================================================

class Indicator {
    static gui         := ""
    static layered     := ""
    static Mode        := "life"        ; "life" | "work" — 其他模块只读
    static Status      := Map("mic", false, "awake", false, "shutdown", false, "sms", false)
    static StatusOrder := ["mic", "awake", "shutdown", "sms"]
    static iconCache   := Map()         ; key -> GDI+ pBmp (0 表示无自定义图标)

    static x := 0, y := 0
    static badgeStart := Map()
    static animTimer  := ""
    static syncTimer  := ""
    static animStart  := -100000

    static Start() {
        Gdip.Startup()

        cfg       := Config.Indicator
        size      := cfg.size
        badgeSize := cfg.badgeSize
        badgeSpan := this.StatusOrder.Length * (badgeSize + cfg.badgeGap)
        ; 左侧留给鱼跃，上方留给徽章及树冠回弹。画布下沿与工作区下沿重合。
        canvasW   := Max(Ceil(3.9 * size), Ceil(1.4 * badgeSize)) + 10
        canvasH   := size + this.BadgeClearance() + badgeSpan + 10

        this.LoadIcons()
        OnExit((*) => Indicator.DisposeIcons())

        this.UpdateDockPos(canvasW, canvasH)

        ; E0x20      = WS_EX_TRANSPARENT  鼠标穿透
        ; E0x80000   = WS_EX_LAYERED      分层窗口, UpdateLayeredWindow 必需
        ; E0x8000000 = WS_EX_NOACTIVATE   不参与激活竞争 (防止被 Win+D / 切窗口顶掉)
        this.gui := Gui("+AlwaysOnTop -Caption +ToolWindow +Disabled "
                      . "+E0x20 +E0x80000 +E0x8000000")
        this.gui.Show("NoActivate x0 y0 w0 h0")

        this.layered   := Gdip.CreateLayered(canvasW, canvasH)
        this.animTimer := ObjBindMethod(this, "Tick")
        this.syncTimer := ObjBindMethod(this, "SyncExternal")

        ; 启动时先同步一次硬件麦克风静音状态
        this.SyncMic()
        this.Tick()

        Features.Bind("Indicator.Toggle", "^!F11", (*) => this.Toggle())
        if (cfg.syncMs > 0)
            SetTimer this.syncTimer, cfg.syncMs
    }

    static LoadIcons() {
        this.DisposeIcons()
        cfg := Config.Indicator
        icoDrawSz := Max(16, cfg.badgeSize - 4)

        for name in this.StatusOrder {
            b := this.GetBadgeCfg(name)
            pBmp := (b.icon != "") ? Gdip.LoadIconBitmap(b.icon, icoDrawSz) : 0
            this.iconCache[name] := pBmp
        }
        this.iconCache["life"] := (cfg.iconLife != "") ? Gdip.LoadIconBitmap(cfg.iconLife, cfg.size) : 0
        this.iconCache["work"] := (cfg.iconWork != "") ? Gdip.LoadIconBitmap(cfg.iconWork, cfg.size) : 0
    }

    static DisposeIcons() {
        for _, pBmp in this.iconCache
            if pBmp
                Gdip.DisposeImage(pBmp)
        this.iconCache := Map()
    }

    static GetBadgeCfg(name) {
        if Config.Indicator.badges.Has(name)
            return Config.Indicator.badges[name]
        return { icon: "", emoji: "•", color: "FFFFFF" }
    }

    static BadgeColor(name) {
        return this.GetBadgeCfg(name).color
    }

    static BadgeEmoji(name) {
        return this.GetBadgeCfg(name).emoji
    }

    static UpdateDockPos(canvasW, canvasH) {
        MonitorGetWorkArea(, , , &waRight, &waBottom)
        newX := waRight  - canvasW
        newY := waBottom - canvasH
        changed := (newX != this.x || newY != this.y)
        this.x := newX
        this.y := newY
        return changed
    }

    static Toggle() {
        this.SetMode((this.Mode = "work") ? "life" : "work")
    }

    ; wk / lf 可以重选当前模式，所有入口都遵循同一个布局开关。
    static SetMode(targetMode, reselect := false) {
        changed := this.Mode != targetMode
        this.Mode := targetMode
        if changed || reselect {
            this.animStart := A_TickCount
            this.Tick()
            if Config.Modules.Get("Layout", false) && Layout.restoreOnSwitch
                SetTimer () => Layout.OnModeChanged(targetMode), -1
        }
        work := targetMode = "work"
        ShowTip(work ? "模式: Work" : "模式: Life", 1500
              , work ? Config.Indicator.colorWork : Config.Indicator.colorLife)
    }

    static SetStatus(name, active) {
        if this.Status.Get(name, false) = !!active
            return
        this.Status[name] := !!active
        this.badgeStart[name] := A_TickCount
        if IsObject(this.layered)
            this.Tick()
    }

    static SyncExternal() {
        moved := this.UpdateDockPos(this.layered.w, this.layered.h)
        this.SyncMic()
        if moved
            this.Tick()
    }

    static SyncMic() {
        m := Nav.GetMicMuted()
        if m != -1
            this.SetStatus("mic", m = 1)
    }

    ; 使用同一时钟，最后一帧停表。重入切换直接替换起点，不排队播放。
    static Tick() {
        previous := A_IsCritical
        Critical
        try {
            running := this.Render(A_TickCount)
            Gdip.PushToWindow(this.gui.Hwnd, this.layered, this.x, this.y, Config.Indicator.alpha)
            SetTimer this.animTimer, running ? 16 : 0
        } finally Critical(previous)
    }

    static BadgeClearance() => Max(10, Ceil(Config.Indicator.size * 0.15))

    static Render(now) {
        L := this.layered
        cfg := Config.Indicator
        Gdip.Clear(L)
        t := cfg.animMs > 0 ? IndicatorArt.Clamp((now-this.animStart)/cfg.animMs) : 1
        bmp := this.iconCache.Get(this.Mode, 0)
        desk := this.Mode = "work" && !bmp
        states := this.StatusFrames(now, desk ? t : 1, &animating)
        x := L.w - cfg.size
        y := L.h - cfg.size
        origin := IndicatorArt.Place(L, x,y, 0, cfg.size/64)
        if bmp
            Gdip.DrawImage(L, bmp, 0,0,64,64)
        else if desk
            IndicatorArt.Work(L, t, states)
        else
            IndicatorArt.Life(L, t)
        IndicatorArt.Back(L, origin)
        if !desk
            this.DrawStatusColumn(L, states, y)
        return t < 1 || animating
    }

    ; 切入 Work 时已有状态依次登场。单独切换某个状态时只播放它的动画。
    static StatusFrames(now, sceneTime, &animating) {
        frames := Map()
        animating := false
        for i, name in this.StatusOrder {
            active := this.Status[name]
            ms := active ? 1100 : 260
            u := Config.Indicator.animMs > 0 ? IndicatorArt.Clamp((now-this.badgeStart.Get(name,-10000))/ms) : 1
            if u < 1
                animating := true
            if active
                u := Min(u, IndicatorArt.Clamp((sceneTime-0.055*i)*2.7))
            fraction := active ? IndicatorArt.Smooth(u*3.4) : 1-IndicatorArt.Smooth(u)
            pop := active ? Sin(12*u)*Exp(-4*u)*(1-u) : 0
            frames[name] := {visible: fraction, t: active ? u : 1, pop: pop
                          , color: Gdip.Argb(this.BadgeColor(name)), bmp: this.iconCache.Get(name,0)}
        }
        return frames
    }

    static DrawStatusColumn(L, states, y) {
        cfg := Config.Indicator
        bs := cfg.badgeSize
        badgeX := L.w - bs/2 - Max(6, bs*0.14)
        cursor := y - this.BadgeClearance()
        for name in this.StatusOrder {
            frame := states[name]
            if frame.visible < 0.01
                continue
            IndicatorArt.DrawStatus(L, name, frame, badgeX-bs*0.15*frame.pop, cursor-bs*frame.visible/2, bs/32)
            cursor -= (bs+cfg.badgeGap)*frame.visible
        }
    }
}
