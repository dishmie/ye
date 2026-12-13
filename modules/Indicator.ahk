; ==============================================================================
; modules/Indicator.ahk - 右下角模式指示灯 (Life / Work) + 实时状态徽章
;
; GDI+ 绘制:
;   - 右端为模式主灯 (默认抗锯齿四分之一圆弧: Life 苍绿 / Work 琥珀橙;
;     也可在 config.ahk 的 iconLife / iconWork 填入自定义 .ico/.png 替换)
;   - 仅当以下状态激活时, 在主灯左侧沿任务栏上沿亮起状态徽章:
;       mic       🔇  麦克风已静音 (同步 Caps+q 与笔记本硬件 F4)
;       awake     ☕  防休眠已开启 (Caps+a)
;       shutdown  ⏰  定时关机倒计时进行中 (Caps+F4)
;       sms       💬  短信验证码监听中 (Ctrl+Shift+F9)
;     每个徽章均可在 config.ahk 的 Config.Indicator.badges[name].icon 中
;     配置任意本地 .ico / .png 图标, 留空或文件不存在时自动显示默认 emoji。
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
    static curArgb    := 0
    static animTimer  := ""
    static syncTimer  := ""
    static animFrom   := 0, animTo := 0, animStart := 0

    static Start() {
        Gdip.Startup()

        cfg       := Config.Indicator
        size      := cfg.size
        badgeSize := cfg.badgeSize
        badgeSpan := this.StatusOrder.Length * (badgeSize + cfg.badgeGap) + 12
        canvasW   := size + badgeSpan
        canvasH   := Max(size, badgeSize + 4)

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
        this.curArgb   := Gdip.Argb(cfg.colorLife)

        ; 启动时先同步一次硬件麦克风静音状态
        this.SyncMic(false)
        this.Draw(this.curArgb)

        Hotkey "^!F11", (*) => this.Toggle()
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

    ; 直接切换到指定模式 ("life" | "work"); 若已是该模式也会在存在同名布局时重新归位
    static SetMode(targetMode, forceRestore := false) {
        cfg := Config.Indicator
        changed := (this.Mode != targetMode)
        if (targetMode = "life") {
            if changed {
                this.Mode := "life"
                this.AnimateTo(Gdip.Argb(cfg.colorWork), Gdip.Argb(cfg.colorLife))
            }
            ShowTip("模式: Life", 1500, cfg.colorLife)
        } else {
            if changed {
                this.Mode := "work"
                this.AnimateTo(Gdip.Argb(cfg.colorLife), Gdip.Argb(cfg.colorWork))
            }
            ShowTip("模式: Work", 1500, cfg.colorWork)
        }
        if Config.Modules.Get("Layout", false) {
            if (forceRestore && Layout.HasLayout(targetMode))
                SetTimer () => Layout.Restore(targetMode, Config.Layout.minimizeOthersOnSwitch), -1
            else if changed
                SetTimer () => Layout.OnModeChanged(targetMode), -1
        }
    }

    ; 供各模块通知状态变化: Indicator.SetStatus("awake", true)
    static SetStatus(name, active) {
        val := active ? true : false
        prev := this.Status.Get(name, false)
        this.Status[name] := val
        if (prev != val && IsObject(this.gui) && IsObject(this.layered))
            this.Draw(this.curArgb)
    }

    ; 定期轻量同步: 1) 硬件 F4 改麦克风静音; 2) 分辨率/任务栏变化后自动重新贴边
    static SyncExternal() {
        if !IsObject(this.gui) || !IsObject(this.layered)
            return
        moved := this.UpdateDockPos(this.layered.w, this.layered.h)
        micChanged := this.SyncMic(false)
        if (moved || micChanged)
            this.Draw(this.curArgb)
    }

    static SyncMic(redraw := true) {
        try {
            m := Nav.GetMicMuted()
            if (m != -1) {
                val := (m != 0)
                if (this.Status["mic"] != val) {
                    this.Status["mic"] := val
                    if (redraw && IsObject(this.gui) && IsObject(this.layered))
                        this.Draw(this.curArgb)
                    return true
                }
            }
        }
        return false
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
            this.curArgb := this.animTo
            this.Draw(this.curArgb)
            return
        }

        ; ease-out cubic: 起步快, 收尾缓, 视觉上比线性自然
        e := 1 - (1 - t) ** 3
        this.curArgb := this.Lerp(this.animFrom, this.animTo, e)
        this.Draw(this.curArgb)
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

    ; --- 绘制: 右端模式主灯 + 左侧活跃状态徽章 (.ico/.png 或 emoji) ---
    static Draw(argb) {
        L    := this.layered
        cfg  := Config.Indicator
        size := cfg.size

        Gdip.Clear(L)

        ; 1. 模式主灯: 若配置了 iconLife / iconWork 则绘图标, 否则绘原版四分之一圆弧
        pieX := L.w - size
        pieY := L.h - size
        modeBmp := this.iconCache.Get(this.Mode, 0)
        if modeBmp {
            Gdip.DrawImage(L, modeBmp, pieX, pieY, size, size)
        } else {
            Gdip.FillPie(L, argb, pieX, pieY, size * 2, size * 2, 180, 90)
        }

        ; 2. 活跃状态徽章: 从主灯左侧往左排开, 无活跃状态时完全透明
        bs     := cfg.badgeSize
        gap    := cfg.badgeGap
        badgeY := L.h - bs - 2
        cursor := pieX - 6 - bs

        for name in this.StatusOrder {
            if !this.Status.Get(name, false)
                continue

            b    := this.GetBadgeCfg(name)
            pBmp := this.iconCache.Get(name, 0)

            ; 深色圆角底衬 + 主题色细描边, 无论壁纸或窗口明暗都清晰可辨
            Gdip.FillRoundRect(L, 0xD4161A22, cursor, badgeY, bs, bs, 6)
            Gdip.DrawRoundRect(L, Gdip.Argb(b.color, 195), 1.1, cursor + 0.5, badgeY + 0.5, bs - 1, bs - 1, 5.5)

            if pBmp {
                pad := 2
                Gdip.DrawImage(L, pBmp, cursor + pad, badgeY + pad, bs - pad * 2, bs - pad * 2)
            } else {
                fontPx := Round(bs * 0.56, 1)
                Gdip.DrawText(L, b.emoji, Gdip.Argb(b.color, 255)
                            , cursor, badgeY + 0.5, bs, bs
                            , "Segoe UI Emoji", fontPx, 0, 1, 1)
            }
            cursor -= (bs + gap)
        }

        Gdip.PushToWindow(this.gui.Hwnd, L, this.x, this.y, cfg.alpha)
    }
}
