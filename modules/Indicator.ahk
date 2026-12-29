; ==============================================================================
; modules/Indicator.ahk - 右下角模式指示灯 (Life / Work) + 实时状态徽章
;
; GDI+ 绘制:
;   - 右端为模式主灯 (Life 椰树沙滩椅香蕉猫 / Work 书桌敲电脑圆头耄耋;
;     也可在 config.ahk 的 iconLife / iconWork 填入自定义 .ico/.png 替换)
;   - 内置 Work / Life 场景均将 4 项状态深度融入角色与场景，自定义主图标回退右侧竖排:
;       mic       🔇  麦克风已静音 (同步 Caps+q 与笔记本硬件 F4)
;       awake     ☕  防休眠已开启 (Caps+a)
;       shutdown  ⏰  定时关机倒计时进行中 (Caps+F4)
;       sms       💬  短信验证码监听中 (Caps+F9)
;     每个徽章均可在 config.ahk 的 Config.Indicator.badges[name].icon 中
;     配置任意本地 .ico / .png 图标, 留空或文件不存在时自动显示内置矢量图标。
;   - 支持整块隐藏/显示，以及输入/滑块/鼠标直接拖动贴着右下角整体缩放，自动持久化。
;
; 热键:
;   Ctrl+Alt+F11   切换 Life / Work
; ==============================================================================

class Indicator {
    static gui         := ""
    static layered     := ""
    static Mode           := "life"     ; "life" | "work" — 其他模块只读
    static ShutdownAction := "-s"       ; "-s" 关机(红点) | "-r" 重启(黄点)
    static Status         := Map("mic", false, "awake", false, "shutdown", false, "sms", false)
    static StatusOrder := ["mic", "awake", "shutdown", "sms"]
    static iconCache   := Map()         ; key -> GDI+ pBmp (0 表示无自定义图标)

    static visible     := true
    static size        := 84
    static minSize     := 36
    static maxSize     := 240

    static x := 0, y := 0
    static badgeStart    := Map()
    static offFromU      := Map()       ; 中途打断关闭时记录的精确进度 (0~1)，避免瞬移到终点消失
    static offFromToggle := Map()
    static animTimer  := ""
    static syncTimer  := ""
    static animStart  := -100000

    ; 尺寸调节面板 & 右下角直接拖动缩放框
    static resizeGui    := ""
    static resizeEd     := ""
    static resizeUd     := ""
    static resizeSlider := ""
    static resizeChk    := ""
    static resizeSyncUi := false

    static dragGui      := ""
    static dragLayer    := ""
    static dragHandlers := Map()
    static dragging     := false
    static dragStartX   := 0
    static dragStartY   := 0
    static dragStartSz  := 84
    static dragBoxW     := 1.62         ; 逻辑场景视觉宽系数 (贴着右下角)
    static dragBoxH     := 1.56         ; 逻辑场景视觉高系数 (贴着右下角)

    static Start() {
        Gdip.Startup()

        cfg := Config.Indicator
        this.LoadPrefs()

        dim := this.CalcCanvasSize(this.size)

        this.LoadIcons()
        IndicatorArt.LoadSprites()
        ; AddRemove = -1: 确保在 Gdip.Shutdown() 之前释放位图，避免退出/重载时 GDI+ 已关闭触发 0xC0000005
        OnExit((*) => (Indicator.CloseResizePanel(), Indicator.DisposeIcons(), IndicatorArt.DisposeSprites()), -1)

        this.UpdateDockPos(dim.w, dim.h)

        ; E0x20      = WS_EX_TRANSPARENT  鼠标穿透
        ; E0x80000   = WS_EX_LAYERED      分层窗口, UpdateLayeredWindow 必需
        ; E0x8000000 = WS_EX_NOACTIVATE   不参与激活竞争 (防止被 Win+D / 切窗口顶掉)
        this.gui := Gui("+AlwaysOnTop -Caption +ToolWindow +Disabled "
                      . "+E0x20 +E0x80000 +E0x8000000")
        this.layered   := Gdip.CreateLayered(dim.w, dim.h)
        this.animTimer := ObjBindMethod(this, "Tick")
        this.syncTimer := ObjBindMethod(this, "SyncExternal")

        ; 启动时先同步一次硬件麦克风静音状态
        this.SyncMic()
        if this.visible {
            this.gui.Show("NoActivate x0 y0 w0 h0")
            this.Tick()
        }

        Features.Bind("Indicator.Toggle", "^!F11", (*) => this.Toggle())
        this.WatchActivation()
        if (cfg.syncMs > 0)
            SetTimer this.syncTimer, cfg.syncMs
    }

    ; 切回已置顶的窗口时，Windows 会重新排列置顶层。
    static WatchActivation() {
        shellMsg := DllCall("RegisterWindowMessage", "Str", "SHELLHOOK", "UInt")
        if shellMsg && DllCall("RegisterShellHookWindow", "Ptr", A_ScriptHwnd) {
            OnMessage(shellMsg, ObjBindMethod(this, "OnShellEvent"))
            OnExit((*) => (DllCall("DeregisterShellHookWindow", "Ptr", A_ScriptHwnd), 0))
        }
    }

    static OnShellEvent(event, hwnd, *) {
        ; HSHELL_WINDOWACTIVATED / HSHELL_RUDEAPPACTIVATED
        if (event = 4 || event = 0x8004) && hwnd
            try {
                if WinGetExStyle(hwnd) & 0x8
                    Osd.RaiseOverlays()
            }
    }

    static LoadPrefs() {
        cfg := Config.Indicator
        visRaw := IniRead(Features.path, "Indicator", "Visible", "1")
        this.visible := (visRaw != "0")
        szRaw := IniRead(Features.path, "Indicator", "Size", String(cfg.size))
        this.size := this.ClampSize(IsNumber(szRaw) ? Round(Number(szRaw)) : cfg.size)
    }

    static ClampSize(sz) {
        return Max(this.minSize, Min(this.maxSize, Round(sz)))
    }

    static BadgeSize(sz := this.size) {
        baseSz := Max(1, Config.Indicator.size)
        return Max(18, Round(Config.Indicator.badgeSize * (sz / baseSz)))
    }

    static BadgeGap(sz := this.size) {
        baseSz := Max(1, Config.Indicator.size)
        return Max(2, Round(Config.Indicator.badgeGap * (sz / baseSz)))
    }

    static BadgeClearance(sz := this.size) => Max(8, Ceil(sz * 0.15))

    static CalcCanvasSize(sz := this.size) {
        bs := this.BadgeSize(sz)
        bg := this.BadgeGap(sz)
        badgeSpan := this.StatusOrder.Length * (bs + bg)
        ; 左侧留给过场与桌面/沙滩延展，上方留给高椰树树冠及自定义徽章竖排；画布右下角严格贴合工作区右下角。
        w := Max(Ceil(2.8 * sz), Ceil(1.4 * bs)) + 16
        h := Max(Ceil(1.72 * sz), sz + this.BadgeClearance(sz) + badgeSpan) + 12
        return { w: w, h: h }
    }

    static HasCustomIcons() {
        cfg := Config.Indicator
        if (cfg.iconLife != "" || cfg.iconWork != "")
            return true
        for name in this.StatusOrder {
            if (this.GetBadgeCfg(name).icon != "")
                return true
        }
        return false
    }

    static LoadIcons() {
        this.DisposeIcons()
        cfg := Config.Indicator
        icoDrawSz := Max(16, this.BadgeSize() - 4)

        for name in this.StatusOrder {
            b := this.GetBadgeCfg(name)
            pBmp := (b.icon != "") ? Gdip.LoadIconBitmap(b.icon, icoDrawSz) : 0
            this.iconCache[name] := pBmp
        }
        this.iconCache["life"] := (cfg.iconLife != "") ? Gdip.LoadIconBitmap(cfg.iconLife, this.size) : 0
        this.iconCache["work"] := (cfg.iconWork != "") ? Gdip.LoadIconBitmap(cfg.iconWork, this.size) : 0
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

    ; --- 整体显示 / 隐藏 ---
    static ToggleVisible(notify := true) {
        this.SetVisible(!this.visible, notify)
    }

    static SetVisible(show, notify := true) {
        show := !!show
        changed := (this.visible != show)
        this.visible := show
        try IniWrite(show ? "1" : "0", Features.path, "Indicator", "Visible")

        if IsObject(this.gui) {
            if show {
                if IsObject(this.layered)
                    this.UpdateDockPos(this.layered.w, this.layered.h)
                this.gui.Show("NoActivate")
                this.Tick()
            } else {
                if this.animTimer
                    SetTimer this.animTimer, 0
                this.gui.Hide()
            }
        }

        if IsObject(this.resizeGui) {
            this.SyncResizeControls()
            if show
                this.ShowDragOverlay()
            else
                this.HideDragOverlay()
        }

        if notify && changed
            ShowTip(show ? "已显示右下角状态" : "已隐藏右下角状态", 1400, show ? "0D9488" : "64748B")
    }

    ; --- 贴着右下角整体实时缩放 ---
    static SetSize(newSize, save := true) {
        if !IsNumber(newSize)
            return this.size
        sz := this.ClampSize(newSize)
        sizeChanged := (sz != this.size)
        this.size := sz

        if sizeChanged && IsObject(this.gui) {
            previous := A_IsCritical
            Critical
            try {
                dim := this.CalcCanvasSize(sz)
                if IsObject(this.layered)
                    Gdip.FreeLayered(this.layered)
                this.layered := Gdip.CreateLayered(dim.w, dim.h)
                this.UpdateDockPos(dim.w, dim.h)
                if this.HasCustomIcons()
                    this.LoadIcons()
                if this.visible
                    this.Tick()
            } finally Critical(previous)
        }

        if save
            try IniWrite(String(sz), Features.path, "Indicator", "Size")

        if IsObject(this.resizeGui) {
            this.SyncResizeControls()
            if this.visible
                this.UpdateDragOverlay()
        }
        return sz
    }

    static Toggle() {
        this.SetMode((this.Mode = "work") ? "life" : "work")
    }

    ; 切换模式时遵循布局恢复开关。
    static SetMode(targetMode, reselect := false) {
        changed := this.Mode != targetMode
        this.Mode := targetMode
        if changed || reselect {
            this.animStart := A_TickCount
            if this.visible
                this.Tick()
            if Config.Modules.Get("Layout", false) && Layout.restoreOnSwitch
                SetTimer () => Layout.OnModeChanged(targetMode), -1
        }
        if IsObject(this.dragGui) && this.visible
            this.UpdateDragOverlay()
        work := targetMode = "work"
        ShowTip(work ? "模式: Work" : "模式: Life", 1500
              , work ? Config.Indicator.colorWork : Config.Indicator.colorLife)
    }

    static SetStatus(name, active) {
        active := !!active
        if this.Status.Get(name, false) = active
            return
        now := A_TickCount
        prevStart := this.badgeStart.Get(name, -10000)
        this.Status[name] := active
        if !active {
            prevU := IndicatorArt.Clamp((now - prevStart) / 1350)
            prevFromToggle := (prevStart > this.animStart + 80)
            ; 尚未现身 (<=0.21) 就立刻关闭 -> 直接归零无残影；
            ; 中途未就位就被关闭 -> 记录精确打断进度 prevU，原路退回淡出，绝不瞬移到目标位置!
            if (prevFromToggle && prevU <= 0.21) {
                this.badgeStart[name] := -10000
                this.offFromU[name] := 0
                this.offFromToggle[name] := false
            } else {
                this.badgeStart[name] := now
                this.offFromU[name] := prevFromToggle ? prevU : 1.0
                this.offFromToggle[name] := prevFromToggle
            }
        } else {
            this.badgeStart[name] := now
            this.offFromU[name] := 1.0
            this.offFromToggle[name] := false
        }
        if IsObject(this.layered) && this.visible
            this.Tick()
    }

    static SyncExternal() {
        if !IsObject(this.layered)
            return
        moved := this.UpdateDockPos(this.layered.w, this.layered.h)
        this.SyncMic()
        if moved && this.visible
            this.Tick()
        if moved && IsObject(this.dragGui) && this.visible
            this.UpdateDragOverlay()
    }

    static SyncMic() {
        m := Nav.GetMicMuted()
        if m != -1
            this.SetStatus("mic", m = 1)
    }

    ; 使用同一时钟，最后一帧停表。重入切换直接替换起点，不排队播放。
    static Tick() {
        if !this.visible || !IsObject(this.gui) || !IsObject(this.layered) {
            if this.animTimer
                SetTimer this.animTimer, 0
            return
        }
        previous := A_IsCritical
        Critical
        try {
            running := this.Render(A_TickCount)
            Gdip.PushToWindow(this.gui.Hwnd, this.layered, this.x, this.y, Config.Indicator.alpha)
            SetTimer this.animTimer, running ? 16 : 0
        } finally Critical(previous)
    }

    static Render(now) {
        L := this.layered
        cfg := Config.Indicator
        sz := this.size
        Gdip.Clear(L)
        t := cfg.animMs > 0 ? IndicatorArt.Clamp((now - this.animStart) / cfg.animMs) : 1
        bmp := this.iconCache.Get(this.Mode, 0)
        integrated := !bmp
        isWork := this.Mode = "work"
        ; 切入 Life 时等香蕉猫躺上沙滩椅后再依次亮起已有状态; 切入 Work 时同步登场
        sceneTime := !integrated ? 1 : (isWork ? t : IndicatorArt.Clamp((t - 0.72) / 0.28))
        states := this.StatusFrames(now, sceneTime, &animating)
        ; 右下锚点: (64, 64) 永远落在 (L.w, L.h) = (waRight, waBottom)
        x := L.w - sz
        y := L.h - sz
        origin := IndicatorArt.Place(L, x, y, 0, sz / 64)
        if bmp
            Gdip.DrawImage(L, bmp, 0, 0, 64, 64)
        else if isWork
            IndicatorArt.Work(L, t, states)
        else
            IndicatorArt.Life(L, t, states)
        IndicatorArt.Back(L, origin)
        if !integrated
            this.DrawStatusColumn(L, states, y)
        return t < 1 || animating
    }

    ; 切入模式时已有状态依次登场；单独切换某个状态时只播放该状态的融入/退出联动动画。
    static StatusFrames(now, sceneTime, &animating) {
        frames := Map()
        animating := false
        for i, name in this.StatusOrder {
            active := this.Status[name]
            ms := active ? 1350 : 340
            startTs := this.badgeStart.Get(name, -10000)
            u := Config.Indicator.animMs > 0 ? IndicatorArt.Clamp((now - startTs) / ms) : 1
            if u < 1
                animating := true
            if active
                u := Min(u, IndicatorArt.Clamp((sceneTime - 0.055 * i) * 2.7))
            fraction := active ? IndicatorArt.Smooth(u * 3.4) : 1 - IndicatorArt.Smooth(u)
            pop := active ? Sin(12 * u) * Exp(-4 * u) * (1 - u) : 0
            ; 仅在当前模式内单独切换该状态时为 true；切换 Life/Work 过场带入的状态不用手掏动画
            fromToggle := active && (startTs > this.animStart + 80)
            interrupted := !active && this.offFromToggle.Get(name, false) && (this.offFromU.Get(name, 1.0) < 0.96)
            ; 若在道具尚未就位时被打断关闭，让 t 从精确打断帧平滑倒退回 0，绝不瞬移到目标位!
            effT := active ? u : (interrupted ? this.offFromU[name] * (1 - IndicatorArt.Smooth(u)) : 1)
            frames[name] := { active: active, visible: fraction, t: effT, offT: active ? 1 : u
                            , pop: pop, fromToggle: fromToggle, interrupted: interrupted
                            , action: (name = "shutdown") ? this.ShutdownAction : ""
                            , color: Gdip.Argb(this.BadgeColor(name)), bmp: this.iconCache.Get(name, 0) }
        }
        return frames
    }

    static DrawStatusColumn(L, states, y) {
        bs := this.BadgeSize()
        bg := this.BadgeGap()
        badgeX := L.w - bs/2 - Max(6, bs*0.14)
        cursor := y - this.BadgeClearance()
        for name in this.StatusOrder {
            frame := states[name]
            if frame.visible < 0.01
                continue
            IndicatorArt.DrawStatus(L, name, frame, badgeX-bs*0.15*frame.pop, cursor-bs*frame.visible/2, bs/32)
            cursor -= (bs + bg) * frame.visible
        }
    }

    ; ==========================================================================
    ; 右下角整体大小调节面板 (支持数值输入 + 滑块 + 鼠标直接拖动右下角虚线框缩放)
    ; ==========================================================================
    static OpenResizePanel() {
        if IsObject(this.resizeGui) {
            try WinActivate("ahk_id " this.resizeGui.Hwnd)
            return
        }
        ; 若当前处于隐藏态，打开调节面板时自动显示以便直观预览
        if !this.visible
            this.SetVisible(true, false)

        g := Gui("+AlwaysOnTop +ToolWindow", "右下角状态大小与显示")
        g.BackColor := "FAFAFA"
        g.MarginX := 16
        g.MarginY := 14
        g.SetFont("s10", "Microsoft YaHei")

        chk := g.Add("CheckBox", "xm ym Checked" (this.visible ? 1 : 0), "显示右下角所有状态")
        chk.OnEvent("Click", (*) => this.SetVisible(chk.Value = 1, false))

        g.SetFont("s9 c64748B", "Microsoft YaHei")
        g.Add("Text", "xm y+6 w286", "输入像素值、拖动滑块，或直接拖拽右下角虚线框↖↘（滚轮微调）")

        g.SetFont("s10 c18181B", "Microsoft YaHei")
        g.Add("Text", "xm y+12 Section", "整体大小:")
        ed := g.Add("Edit", "x+8 ys-3 w74 Number", String(this.size))
        ud := g.Add("UpDown", "Range" this.minSize "-" this.maxSize, this.size)
        g.Add("Text", "x+6 ys", "px   (" this.minSize "~" this.maxSize ")")

        sl := g.Add("Slider", "xm y+12 w286 Range" this.minSize "-" this.maxSize " AltSubmit NoTicks", this.size)

        btnMode := g.Add("Button", "xm y+12 w88 h28", "切换模式")
        btnDef  := g.Add("Button", "x+8 yp w102 h28", "恢复默认 (" Config.Indicator.size ")")
        btnDone := g.Add("Button", "x+8 yp w80 h28 Default", "完成")

        ed.OnEvent("Change", (*) => this.OnResizeEditChange())
        ed.OnEvent("LoseFocus", (*) => this.OnResizeEditCommit())
        sl.OnEvent("Change", (*) => this.OnResizeSliderChange())
        btnMode.OnEvent("Click", (*) => this.Toggle())
        btnDef.OnEvent("Click", (*) => this.SetSize(Config.Indicator.size, true))
        btnDone.OnEvent("Click", (*) => (this.OnResizeEditCommit(), this.CloseResizePanel()))
        g.OnEvent("Escape", (*) => this.CloseResizePanel())
        g.OnEvent("Close",  (*) => this.CloseResizePanel())

        this.resizeGui    := g
        this.resizeEd     := ed
        this.resizeUd     := ud
        this.resizeSlider := sl
        this.resizeChk    := chk

        ; 停靠在工作区右下角偏上方，避免遮挡右下角实景缩放预览
        g.Show("Hide")
        WinGetPos(, , &gw, &gh, g.Hwnd)
        MonitorGetWorkArea(, &waL, &waT, &waR, &waB)
        s := A_ScreenDPI / 96.0
        px := Max(waL + 16, waR - gw - Round(24 * s))
        py := Max(waT + 16, waB - gh - Max(Round(230 * s), Ceil(this.size * this.dragBoxH) + Round(28 * s)))
        g.Show("x" px " y" py)

        if this.visible
            this.ShowDragOverlay()
    }

    static CloseResizePanel(*) {
        this.HideDragOverlay()
        if IsObject(this.resizeGui) {
            try this.resizeGui.Destroy()
        }
        this.resizeGui    := ""
        this.resizeEd     := ""
        this.resizeUd     := ""
        this.resizeSlider := ""
        this.resizeChk    := ""
        this.resizeSyncUi := false
    }

    static SyncResizeControls() {
        if !IsObject(this.resizeGui) || this.resizeSyncUi
            return
        this.resizeSyncUi := true
        try {
            if IsObject(this.resizeSlider) && this.resizeSlider.Value != this.size
                this.resizeSlider.Value := this.size
            if IsObject(this.resizeEd) && Trim(this.resizeEd.Value) != String(this.size) {
                ; 若用户正在输入框里打字，仅在非聚焦时覆盖文本框
                try {
                    focused := ControlGetFocus(this.resizeGui.Hwnd)
                } catch {
                    focused := 0
                }
                if (focused != this.resizeEd.Hwnd)
                    this.resizeEd.Value := String(this.size)
            }
            if IsObject(this.resizeChk)
                this.resizeChk.Value := this.visible ? 1 : 0
        } finally {
            this.resizeSyncUi := false
        }
    }

    static OnResizeEditChange() {
        if this.resizeSyncUi || !IsObject(this.resizeEd)
            return
        raw := Trim(this.resizeEd.Value)
        if (raw = "" || !RegExMatch(raw, "^\d+$"))
            return
        val := Integer(raw)
        if (val >= this.minSize && val <= this.maxSize)
            this.SetSize(val, true)
    }

    static OnResizeEditCommit() {
        if !IsObject(this.resizeEd)
            return
        raw := Trim(this.resizeEd.Value)
        val := RegExMatch(raw, "^\d+$") ? this.ClampSize(Integer(raw)) : this.size
        this.SetSize(val, true)
        this.resizeSyncUi := true
        try this.resizeEd.Value := String(this.size)
        finally this.resizeSyncUi := false
    }

    static OnResizeSliderChange() {
        if this.resizeSyncUi || !IsObject(this.resizeSlider)
            return
        val := this.resizeSlider.Value
        this.SetSize(val, true)
        this.resizeSyncUi := true
        try {
            if IsObject(this.resizeEd)
                this.resizeEd.Value := String(this.size)
        } finally this.resizeSyncUi := false
    }

    ; --- 右下角实景直接拖拽缩放虚线框 (贴着右下角整体放大缩小) ---
    static ShowDragOverlay() {
        if IsObject(this.dragGui) {
            this.UpdateDragOverlay()
            return
        }
        Gdip.Startup()
        ; 不带 +E0x20 以接收鼠标点击/拖拽/滚轮，带 +E0x8000000 防止抢走调节框焦点
        dg := Gui("+AlwaysOnTop -Caption +ToolWindow -DPIScale +E0x80000 +E0x8000000")
        this.dragGui := dg
        this.dragging := false

        this.dragHandlers := Map(
            0x0020, ObjBindMethod(this, "OnDragSetCursor"),
            0x0201, ObjBindMethod(this, "OnDragLButtonDown"),
            0x0200, ObjBindMethod(this, "OnDragMouseMove"),
            0x0202, ObjBindMethod(this, "OnDragLButtonUp"),
            0x020A, ObjBindMethod(this, "OnDragMouseWheel"),
            0x0215, ObjBindMethod(this, "OnDragCaptureChanged")
        )
        for msg, fn in this.dragHandlers
            OnMessage(msg, fn)

        dg.Show("NoActivate x0 y0 w0 h0")
        this.UpdateDragOverlay()
    }

    static HideDragOverlay() {
        if this.dragging {
            this.dragging := false
            DllCall("user32\ReleaseCapture")
        }
        for msg, fn in this.dragHandlers
            OnMessage(msg, fn, 0)
        this.dragHandlers := Map()
        if IsObject(this.dragLayer) {
            Gdip.FreeLayered(this.dragLayer)
            this.dragLayer := ""
        }
        if IsObject(this.dragGui) {
            try this.dragGui.Destroy()
            this.dragGui := ""
        }
    }

    static UpdateDragOverlay() {
        if !IsObject(this.dragGui)
            return
        s := A_ScreenDPI / 96.0
        w := Max(Round(96 * s), Ceil(this.size * this.dragBoxW))
        h := Max(Round(92 * s), Ceil(this.size * this.dragBoxH))
        MonitorGetWorkArea(, , , &waR, &waB)
        dx := waR - w
        dy := waB - h

        if !IsObject(this.dragLayer) || this.dragLayer.w != w || this.dragLayer.h != h {
            if IsObject(this.dragLayer)
                Gdip.FreeLayered(this.dragLayer)
            this.dragLayer := Gdip.CreateLayered(w, h)
        }
        L := this.dragLayer
        Gdip.Clear(L)

        accentHex := (this.Mode = "work") ? Config.Indicator.colorWork : Config.Indicator.colorLife
        ; 极淡半透明填充 (alpha >= 10 确保整个框区域都可直接点住拖拽缩放)
        Gdip.FillRoundRect(L, Gdip.Argb(accentHex, this.dragging ? 32 : 16), 2, 2, w - 3, h - 3, 10)
        ; 虚线边框
        DllCall("gdiplus\GdipCreatePen1", "UInt", Gdip.Argb(accentHex, 225), "Float", Max(1.6, 1.8 * s), "Int", 2, "Ptr*", &pen := 0)
        DllCall("gdiplus\GdipSetPenDashStyle", "Ptr", pen, "Int", 1) ; DashStyleDash
        DllCall("gdiplus\GdipDrawRectangle", "Ptr", L.g, "Ptr", pen, "Float", 2, "Float", 2, "Float", w - 4, "Float", h - 4)
        DllCall("gdiplus\GdipDeletePen", "Ptr", pen)

        ; 左上角醒目拖拽手柄 (↖↘) + 实时尺寸角标
        hs := Max(20, Round(22 * s))
        Gdip.FillRoundRect(L, Gdip.Argb(accentHex, 240), 2, 2, hs, hs, 6)
        Gdip.DrawRoundRect(L, 0xEEFFFFFF, 1.2, 2.5, 2.5, hs - 1, hs - 1, 6)
        Gdip.DrawText(L, "⤢", 0xFFFFFFFF, 2, 1, hs, hs, "Segoe UI Symbol", 12 * s, 1, 1, 1)

        pillTxt := this.size " px"
        pm := Gdip.MeasureText(L, pillTxt, "Microsoft YaHei", 10.5 * s, 1, 0)
        pw := Ceil(pm.w + 12 * s)
        ph := Max(18, Round(20 * s))
        px := hs + 5
        py := 3
        if (px + pw < w - 4) {
            Gdip.FillRoundRect(L, 0xD818181B, px, py, pw, ph, 5)
            Gdip.DrawText(L, pillTxt, 0xFFFFFFFF, px, py, pw, ph, "Microsoft YaHei", 10.5 * s, 1, 1, 1)
        }

        Gdip.PushToWindow(this.dragGui.Hwnd, L, dx, dy, 255)
        ; 保持拖拽框始终在右下角指示灯之上以接收鼠标
        DllCall("user32\SetWindowPos", "Ptr", this.dragGui.Hwnd, "Ptr", -1
              , "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0013) ; SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE
    }

    static GetScreenCursor(&cx, &cy) {
        pt := Buffer(8, 0)
        DllCall("user32\GetCursorPos", "Ptr", pt)
        cx := NumGet(pt, 0, "Int")
        cy := NumGet(pt, 4, "Int")
    }

    static OnDragSetCursor(wParam, lParam, msg, hwnd) {
        if (IsObject(this.dragGui) && hwnd = this.dragGui.Hwnd) {
            ; IDC_SIZENWSE = 32642 (↖↘ 对角线缩放光标)
            hCur := DllCall("user32\LoadCursorW", "Ptr", 0, "UPtr", 32642, "Ptr")
            DllCall("user32\SetCursor", "Ptr", hCur)
            return 1
        }
    }

    static OnDragLButtonDown(wParam, lParam, msg, hwnd) {
        if (!IsObject(this.dragGui) || hwnd != this.dragGui.Hwnd)
            return
        this.GetScreenCursor(&cx, &cy)
        this.dragging    := true
        this.dragStartX  := cx
        this.dragStartY  := cy
        this.dragStartSz := this.size
        DllCall("user32\SetCapture", "Ptr", hwnd)
        this.UpdateDragOverlay()
        return 0
    }

    static OnDragMouseMove(wParam, lParam, msg, hwnd) {
        if (!this.dragging || !IsObject(this.dragGui) || hwnd != this.dragGui.Hwnd)
            return
        this.GetScreenCursor(&cx, &cy)
        ; 向左上拖 = 放大，向右下拖 = 缩小；沿右下锚点对角线 1:1 投影，丝滑无跳变
        dx := this.dragStartX - cx
        dy := this.dragStartY - cy
        kw := this.dragBoxW, kh := this.dragBoxH
        delta := (dx * kw + dy * kh) / (kw * kw + kh * kh)
        target := this.ClampSize(this.dragStartSz + delta)
        if (target != this.size) {
            this.SetSize(target, false)
            this.resizeSyncUi := true
            try {
                if IsObject(this.resizeEd)
                    this.resizeEd.Value := String(this.size)
            } finally this.resizeSyncUi := false
        }
        return 0
    }

    static OnDragLButtonUp(wParam, lParam, msg, hwnd) {
        if (!this.dragging || !IsObject(this.dragGui) || hwnd != this.dragGui.Hwnd)
            return
        this.dragging := false
        DllCall("user32\ReleaseCapture")
        try IniWrite(String(this.size), Features.path, "Indicator", "Size")
        this.UpdateDragOverlay()
        return 0
    }

    static OnDragCaptureChanged(wParam, lParam, msg, hwnd) {
        if (this.dragging && IsObject(this.dragGui) && hwnd = this.dragGui.Hwnd) {
            this.dragging := false
            try IniWrite(String(this.size), Features.path, "Indicator", "Size")
            this.UpdateDragOverlay()
        }
    }

    static OnDragMouseWheel(wParam, lParam, msg, hwnd) {
        if (!IsObject(this.dragGui) || hwnd != this.dragGui.Hwnd)
            return
        delta := (wParam >> 16) & 0xFFFF
        if (delta >= 0x8000)
            delta -= 0x10000
        step := (delta > 0) ? 4 : -4
        this.SetSize(this.size + step, true)
        this.resizeSyncUi := true
        try {
            if IsObject(this.resizeEd)
                this.resizeEd.Value := String(this.size)
        } finally this.resizeSyncUi := false
        return 0
    }
}
