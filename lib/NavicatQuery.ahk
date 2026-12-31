#Requires AutoHotkey v2
; 只用 Navicat Premium 的“设计查询”收藏快捷键，不读取或执行 SQL。
class NavicatQuery {
    static root := "HKCU\Software\PremiumSoft\NavicatPremium\Favorites2"

    static Caption(title) {
        if RegExMatch(title, "^(.+ @.+ \(.+\) - (?:查询|Query)) - Navicat Premium$", &m)
            return m[1]
        return ""
    }

    static Favorite(key) {
        if RegRead(key, "FormType", "") != "QueryView"
            || RegRead(key, "FormObjectType", "") != "Query"
            return ""
        json := RegRead(key, "FormObjectJson", "")
        if !RegExMatch(json, '"Name"\s*:\s*"([^"\\]+)"', &m)
            return ""
        db := RegRead(key, "SchemaName", "")
        server := RegRead(key, "ServerName", "")
        return db != "" && server != "" ? m[1] " @" db " (" server ")" : ""
    }

    static Slot(caption) {
        target := RegExReplace(caption, " - (查询|Query)$")
        loop 9
            if this.Favorite(this.root "\" A_Index) == target && target != ""
                return A_Index
        return 0
    }

    ; 未收藏但仍在标签栏里的查询，先核对窗体标题再尝试切换。
    static IsOpen(hwnd, caption) {
        old := A_DetectHiddenWindows
        DetectHiddenWindows true
        try {
            for child in WinGetControlsHwnd(hwnd)
                if WinGetClass(child) = "TQueryForm" && WinGetTitle(child) == caption
                    return true
        } finally DetectHiddenWindows old
        return false
    }

    static Restore(hwnd, caption) {
        try {
            if WinGetProcessName(hwnd) != "navicat.exe" || WinGetClass(hwnd) != "TNavicatMainForm"
                return false
            if this.Caption(WinGetTitle(hwnd)) == caption
                return true
            slot := this.Slot(caption)
            if !slot && !this.IsOpen(hwnd, caption)
                return false
            if !DllCall("IsWindowEnabled", "Ptr", hwnd)
                return false
            WinActivate(hwnd)
            if !WinWaitActive(hwnd,, 1)
                return false
            if this.Caption(WinGetTitle(hwnd)) == caption
                return true
            for key in ["Alt", "Shift", "LWin", "RWin"]
                if !KeyWait(key, "T0.5")
                    return false
            if !slot {
                start := WinGetTitle(hwnd)
                loop 32 {
                    if !WinActive(hwnd)
                        return false
                    SendInput("^{Tab}")
                    Sleep 70
                    current := WinGetTitle(hwnd)
                    if this.Caption(current) == caption
                        return true
                    if current == start
                        break
                }
                return false
            }
            if this.Slot(caption) != slot || !WinActive(hwnd)
                return false
            SendInput("^" slot)
            loop 25 {
                Sleep 60
                if this.Caption(WinGetTitle(hwnd)) == caption
                    return true
            }
        }
        return false
    }
}
