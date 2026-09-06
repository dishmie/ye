; ==============================================================================
; modules/Nav.ahk - F13 导航块 (原 CapsLock 逻辑)
;
; == 为什么不用 <!j 这种写法 ==
; 原版 <!j::Send "+{Down}" 在本机直接操作时正常, 但经 Barrier 从主机操作客户端时
; 匹配失败 -> 落到裸 j::Send "{Down}", 而此时 Alt 仍按着, Barrier 把 Alt 一并转发
; -> 客户端收到 Alt+Down, 表现为光标移动而非选中文本。
;
; == 为什么不能"放掉 Alt 再补回来" ==
; 试过 {LAlt up} -> 发送 -> {LAlt down}, 并用掩码键填补 Alt 空敲窗口:
;   无掩码       -> Alt 空敲激活 Windows 菜单栏
;   掩码 vk07    -> Barrier 不转发未定义虚拟键, 客户端侧空窗仍在, 照样跳菜单
;   掩码 LCtrl   -> Barrier 会转发, 但与按住的 Alt 组成 Ctrl+Alt, 串成方向键操作
; 只要 Alt 还在 OS 层被按着, 这个矛盾无解。
;
; == 当前方案: F13 期间吞掉 Alt ==
; #HotIf 块内 *LAlt:: 不带 ~, Alt 不放行给 OS
;   -> Barrier 学不到 Alt 状态, 不会同步给客户端
;   -> 用 Nav.altHeld 自行记账, 发送时只发干净的 +{Down}
;   -> 无需掩码, 无需重按, 无菜单栏, 无 Alt+方向键
; 代价: F13 按住期间 Alt 被吞, 此时 Alt+Tab 等系统组合键不可用;
;       松开 F13 后 Alt 一切如常。
;
; 热键 (均需按住 F13):
;   hjkl / 0 / 4 / g   导航    (叠加 Alt=选中, Ctrl=按词跳)
;   f / e              鼠标左 / 右键单击
;   v                  连点 (移动鼠标即停)
;   m                  设置连点间隔
;   r                  鼠标归中
;   . / i              插入日期 / 时间
;   y / p              复制 / 粘贴
; ==============================================================================

class Nav {
    static capsDown := false
    static altHeld  := false     ; F13 期间 Alt 的唯一真相来源 (OS 层已被吞掉)
    static ctrlHeld := false
    static clickInterval := 0
    static lastG := 0

    static Start() {
        this.clickInterval := Config.Nav.clickInterval

        ; --- F13 主键 ---
        Hotkey "*F13", (*) => this.HoldF13()

        ; --- F13 按住期间生效的热键 ---
        HotIf (*) => Nav.capsDown

        ; Alt 吞噬 (注意: 没有 ~, 这是整个方案的关键)
        Hotkey "*LAlt",    (*) => this.SetAlt(true)
        Hotkey "*LAlt up", (*) => this.SetAlt(false)
        Hotkey "*RAlt",    (*) => this.SetAlt(true)
        Hotkey "*RAlt up", (*) => this.SetAlt(false)

        ; 导航: 四种组合统一由 Move() 在运行时判定
        for key, dir in Map("k","Up", "j","Down", "h","Left", "l","Right"
                          , "0","Home", "4","End")
            Hotkey "*" key, this.MoveHandler(dir)
        Hotkey "*g", (*) => this.MoveG()

        ; 鼠标
        Hotkey "f", (*) => Click("Left")
        Hotkey "e", (*) => Click("Right")
        Hotkey "v", (*) => this.AutoClick()
        Hotkey "m", (*) => this.SetClickInterval()
        Hotkey "r", (*) => MouseMove(A_ScreenWidth / 2, A_ScreenHeight / 2)

        ; 文本
        Hotkey ".", (*) => SendInput(A_YYYY "/" A_MM "/" A_DD)
        Hotkey "i", (*) => SendInput(A_Hour ":" A_Min ":" A_Sec)
        Hotkey "y", (*) => Send("^c")
        Hotkey "p", (*) => Send("^v")

        HotIf()

        ; --- Ctrl 自跟踪 (Ctrl 无菜单副作用, 保持 ~ 放行) ---
        Hotkey "~*LCtrl",    (*) => this.ctrlHeld := true
        Hotkey "~*RCtrl",    (*) => this.ctrlHeld := true
        Hotkey "~*LCtrl up", (*) => this.SyncCtrl()
        Hotkey "~*RCtrl up", (*) => this.SyncCtrl()

        ; F13 之外误留的 Alt 状态兜底清理
        ; (例: 先按 Alt 再按 F13, 然后先松 F13 再松 Alt)
        Hotkey "~*LAlt up", (*) => this.ClearAltIfIdle()
        Hotkey "~*RAlt up", (*) => this.ClearAltIfIdle()
    }

    static HoldF13() {
        this.capsDown := true
        KeyWait "F13"
        this.capsDown := false
        this.altHeld  := false        ; 松开 F13 时清账, 避免状态残留
        if (A_PriorKey = "F13")
            SetCapsLockState(GetKeyState("CapsLock", "T") ? "Off" : "On")
    }

    static SetAlt(down) {
        this.altHeld := down
    }

    static SyncCtrl() {
        this.ctrlHeld := GetKeyState("LCtrl") || GetKeyState("RCtrl")
    }

    static ClearAltIfIdle() {
        if !this.capsDown
            this.altHeld := false
    }

    ; 闭包工厂: 避免在 for 循环里直接捕获变量导致全部指向最后一项
    static MoveHandler(dir) {
        return (*) => this.Move(dir)
    }

    static Move(key) {
        ; Alt 已被吞, OS 层读不到, altHeld 就是唯一依据。
        ; Ctrl 是放行的, 直接读实时状态最准 (ctrlHeld 仅作兜底)。
        alt  := this.altHeld
        ctrl := GetKeyState("LCtrl") || GetKeyState("RCtrl")

        ; 裸键={Down}  Alt=+{Down}  Ctrl=^{Down}  Ctrl+Alt=^+{Down}
        mods := (ctrl ? "^" : "") (alt ? "+" : "")
        SendInput mods "{" key "}"
    }

    ; g = 到文末, gg (双击) = 到文首; 配合 Alt 则为选中
    static MoveG() {
        alt := this.altHeld
        dbl := (A_TickCount - this.lastG < Config.Nav.doubleTapMs)
        this.lastG := A_TickCount
        SendInput (alt ? "+" : "") (dbl ? "^{Home}" : "^{End}")
    }

    ; 连点: 鼠标移动超过阈值即停
    static AutoClick() {
        MouseGetPos &x0, &y0
        Loop {
            Click
            MouseGetPos &x1, &y1
            if (Distance(x0, y0, x1, y1) > Config.Nav.clickEscape)
                break
            Sleep this.clickInterval
        }
    }

    static SetClickInterval() {
        res := InputBox("", "鼠标点击间隔(ms)", "w210 h120", this.clickInterval)
        if (res.Result = "OK" && IsNumber(res.Value) && res.Value > 9)
            this.clickInterval := res.Value + 0
    }
}
