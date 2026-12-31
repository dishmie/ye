; Windows Terminal 的 UI Automation 接口。只读 TabItem，不访问终端正文或发送按键。
class TerminalTabs {
    static Read(hwnd) {
        static uia := ComObject("{FF48DBA4-60EF-4201-AA87-54103EEF594E}", "{30CBE57D-D9D0-452A-AB13-7AC5AC4825EE}")
        static condition := this.TypeCondition(uia, 50019)
        ComCall(6, uia, "Ptr", hwnd, "Ptr*", &ptr := 0) ; ElementFromHandle
        root := ComValue(13, ptr)
        ComCall(6, root, "Int", 4, "Ptr", ComObjValue(condition), "Ptr*", &ptr := 0) ; FindAll descendants
        items := ComValue(13, ptr)
        ComCall(3, items, "Int*", &count := 0)
        tabs := []
        loop count {
            ComCall(4, items, "Int", A_Index - 1, "Ptr*", &ptr := 0)
            item := ComValue(13, ptr)
            ComCall(23, item, "Ptr*", &name := 0) ; CurrentName (BSTR)
            try title := name ? StrGet(name) : ""
            finally DllCall("oleaut32\SysFreeString", "Ptr", name)
            ComCall(16, item, "Int", 10010, "Ptr*", &ptr := 0) ; SelectionItemPattern
            if !ptr
                continue
            pattern := ComValue(13, ptr)
            tabs.Push({title: title, id: this.RuntimeId(item), selected: this.IsSelected(pattern), pattern: pattern})
        }
        return tabs
    }

    static TypeCondition(uia, controlType) {
        ; UIA_ControlTypePropertyId，VARIANT(VT_I4) 按值传递。
        if A_PtrSize = 8 {
            value := Buffer(24, 0)
            NumPut("UShort", 3, value)
            NumPut("Int", controlType, value, 8)
            ComCall(23, uia, "Int", 30003, "Ptr", value, "Ptr*", &ptr := 0)
        } else
            ComCall(23, uia, "Int", 30003, "Int64", 3, "Int64", controlType, "Ptr*", &ptr := 0)
        return ComValue(13, ptr)
    }

    static RuntimeId(item) {
        ComCall(4, item, "Ptr*", &ids := 0) ; GetRuntimeId，接管 SAFEARRAY(VT_I4)
        id := ""
        if ids
            for n in ComValue(0x2003, ids, 1)
                id .= (id = "" ? "" : ".") n
        return id
    }

    static IsSelected(pattern) {
        ComCall(6, pattern, "Int*", &selected := 0)
        return !!selected
    }

    static Select(tab) {
        if this.IsSelected(tab.pattern)
            return true
        ComCall(3, tab.pattern) ; IUIAutomationSelectionItemPattern::Select
        loop 5 {
            if this.IsSelected(tab.pattern)
                return true
            Sleep 20
        }
        return this.IsSelected(tab.pattern)
    }
}
