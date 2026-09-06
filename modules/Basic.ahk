; ==============================================================================
; modules/Basic.ahk - 零散基础热键 (不依赖任何模式状态)
;
; 热键:
;   Alt+滚轮        横向滚动
;   Alt+Backspace   撤销      Alt+y  重做
;   Alt+;  Alt+'    点击固定坐标
;   Alt+u           Win+X 菜单
;   Alt+4           关闭窗口 (Alt+F4)
;   Ctrl+Shift+N    新建 Hugo 博文
;   Ctrl+Shift+F8   重置网卡
;   Ctrl+Alt+F7     修复剪贴板里的嵌套代码块
; ==============================================================================

class Basic {
    static Start() {
        ; --- 滚轮 / 编辑 ---
        Hotkey "!WheelUp",    (*) => Send("{WheelLeft}")
        Hotkey "!WheelDown",  (*) => Send("{WheelRight}")
        Hotkey "!Backspace",  (*) => Send("^z")
        Hotkey "!y",          (*) => Send("^y")

        ; --- 杂项 ---
        Hotkey "!;", (*) => Click(2850, 904)
        Hotkey "!'", (*) => Click(2850, 904)
        Hotkey "!u", (*) => Send("#x")
        Hotkey "!4", (*) => Send("!{F4}")

        ; --- 业务 ---
        Hotkey "^+n",  (*) => this.NewHugoPost()
        Hotkey "^+F8", (*) => this.FixWifi()
        Hotkey "^!F7", (*) => this.FixCodeBlock()
    }

    static NewHugoPost() {
        res := InputBox("请输入 posts 下的子文件夹名称：", "新建 Hugo 博文")
        if (res.Result != "OK" || res.Value = "")
            return
        Run 'cmd.exe /c "hugo new posts/' res.Value '/index.md && pause"'
          , Config.Paths.hugoBlog
    }

    static FixWifi() {
        try {
            Run '*RunAs "' Config.Paths.fixWifi '"', , "Hide"
            TrayTip("正在尝试重置 AX211 网卡...", "网络修复", 1)
        } catch as e {
            ShowTip("网络修复启动失败: " e.Message, 3000)
        }
    }

    ; 抓取选中文本, 把外层多余的表格/引用包装剥掉, 只留内层代码块
    static FixCodeBlock() {
        saved := ClipboardAll()
        A_Clipboard := ""
        Send "^c"
        if !ClipWait(2) {
            A_Clipboard := saved
            return
        }

        txt    := A_Clipboard
        needle := "s)(?:\>\s*)?\|``{3,}[^|]*\|-+\|[\s\S]+?``{3,}\|(\w+)[ \t\r\n\>]*(``{3,}\1[\s\S]+?``{3,})\|"
        fixed  := RegExReplace(txt, needle, "$2")

        if (fixed != txt) {
            A_Clipboard := fixed
            Send "^v"
            Sleep 150
        }
        A_Clipboard := saved
    }
}
