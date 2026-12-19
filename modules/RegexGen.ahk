; ==============================================================================
; modules/RegexGen.ahk - 正则生成器
;
; 把一堆词转成 AND (前瞻) 或 OR (交替) 正则, 结果直接进剪贴板。
;
; 热键:
;   Alt+Shift+R    打开窗口
;   Ctrl+Enter     窗口内生成 (等同点按钮)
; ==============================================================================

class RegexGen {
    static gui := ""

    static Start() {
        Features.Bind("RegexGen.Open", "!+r", (*) => this.Open())
    }

    static Open() {
        this.Close()    ; 已开着就先关, 避免堆叠

        g := Gui("+AlwaysOnTop -MinimizeBox -MaximizeBox", "正则生成器")
        g.SetFont("s10", "Microsoft YaHei")
        g.Add("Text", , "请粘贴内容 (空格/逗号/换行分隔):")
        g.Add("Edit", "vUserInput w400 r5")
        g.Add("Radio", "vLogicType Checked", "逻辑：同时包含 (AND) -> (?=.*A)(?=.*B)")
        g.Add("Radio", , "逻辑：任意匹配 (OR)  -> (A|B|C)")
        g.Add("Button", "w160 Default", "生成  (Ctrl+Enter)").OnEvent("Click", (*) => this.Submit())
        g.OnEvent("Escape", (*) => this.Close())
        g.OnEvent("Close",  (*) => this.Close())
        g.Show()

        this.gui := g

        ; Ctrl+Enter 只在本窗口激活时生效
        HotIfWinActive("ahk_id " g.Hwnd)
        Hotkey "^Enter", (*) => this.Submit(), "On"
        HotIf()
    }

    static Submit() {
        if !IsObject(this.gui)
            return

        saved := this.gui.Submit(false)
        if (saved.UserInput = "")
            return

        ; 各种分隔符统一成空格
        s := saved.UserInput
        for , sep in ["`r`n", "`n", "`r", A_Tab, ","]
            s := StrReplace(s, sep, " ")
        s := Trim(RegExReplace(s, "\s+", " "))
        if (s = "")
            return

        if (saved.LogicType = 1) {
            ; AND: 用零宽前瞻串联, 顺序无关
            out := "^"
            Loop Parse s, A_Space
                if (A_LoopField != "")
                    out .= "(?=.*" A_LoopField ")"
            out .= ".+$"
        } else {
            ; OR: 简单交替
            out := "(" StrReplace(s, " ", "|") ")"
        }

        A_Clipboard := out
        ShowTip("正则已生成并复制!`n------------------`n" out, 2000)
        this.Close()
    }

    static Close(*) {
        if !IsObject(this.gui)
            return

        HotIfWinActive("ahk_id " this.gui.Hwnd)
        try Hotkey "^Enter", "Off"
        HotIf()

        try this.gui.Destroy()
        this.gui := ""
    }
}
