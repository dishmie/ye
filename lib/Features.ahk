; 每个功能用稳定的「模块.功能」标识。仅记录禁用项，不改动 config.ahk。
class Features {
    static path := A_ScriptDir "\features.ini"
    static disabled := Map()
    static bindings := Map()

    static Load() {
        this.disabled.Clear()
        if !FileExist(this.path)
            return
        section := IniRead(this.path, "Disabled", , "")
        Loop Parse section, "`n", "`r" {
            pair := StrSplit(A_LoopField, "=", , 2)
            if (pair.Length = 2 && pair[2] = "1")
                this.disabled[pair[1]] := true
        }
    }

    static Enabled(id) => !this.disabled.Has(id)

    ; 保存 HotIf 的原始函数对象，确保开关只影响对应的热键变体。
    ; 直接停用热键，让原按键传给前台应用。
    static Bind(id, key, action, condition := "") {
        if condition
            HotIf(condition)
        try Hotkey(key, action, this.Enabled(id) ? "On" : "Off")
        finally HotIf()
        if !this.bindings.Has(id)
            this.bindings[id] := []
        this.bindings[id].Push({key: key, condition: condition})
    }

    static Toggle(id) {
        enable := !this.Enabled(id)
        if enable
            IniDelete(this.path, "Disabled", id)
        else
            IniWrite(1, this.path, "Disabled", id)

        if enable
            this.disabled.Delete(id)
        else
            this.disabled[id] := true
        for binding in this.bindings.Get(id, []) {
            if binding.condition
                HotIf(binding.condition)
            try Hotkey(binding.key, enable ? "On" : "Off")
            finally HotIf()
        }
        if id = "Nav.Tap" {
            Nav.SyncTapMenu()
            ; 关闭轻点切换时退出已锁定的大写，保留 F13 的组合键。
            if !enable && GetKeyState("CapsLock", "T")
                SetCapsLockState("Off")
        }
        ; 停用前已打开的后台任务也要停止，避免失去关闭入口。
        if (!enable && id = "Nav.Awake" && Nav.awake)
            Nav.ToggleAwake()
        if (!enable && id = "Sms.Listen" && Sms.listening)
            Sms.Toggle()
    }
}
