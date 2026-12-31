#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Warn VarUnset, Off
#Include ..\lib\SlashText.ahk

; 模拟 Chromium 自定义剪贴板中的 UTF-16 字段，不注册热键或修改系统剪贴板。
CodeSelection(json) {
    data := Buffer(64 + StrPut(json, "UTF-16") * 2, 0)
    StrPut("vscode-editor-data", data, "UTF-16")
    NumPut("UInt", StrLen(json), data, 60)
    StrPut(json, data.Ptr + 64, StrLen(json) + 1, "UTF-16")
    return SlashText.CodeMetadata(data.Ptr, data.Size)
}

try {
    if SlashText.CursorSteps("甲/a`r`n乙/b") != 7
        throw Error("CRLF must count as one cursor step")
    if CodeSelection('{"version":1,"isFromEmptySelection":false}') != 1
        throw Error("VS Code explicit selection")
    if CodeSelection('{"version":1,"isFromEmptySelection":true}') != 0
        throw Error("VS Code automatic line copy")
    if CodeSelection('{"version":1}') != -1
        throw Error("VS Code metadata unavailable")
    for row in [
        ["src\lib\tracking\index.ts", "src/lib/tracking/index.ts", "src\lib\tracking\index.ts", "src/lib/tracking/index.ts"],
        ["a\b/c", "a/b/c", "a\b\c", "a/b\c"],
        ["\\主机\目录//", "//主机/目录//", "\\主机\目录\\", "//主机/目录\\"],
        ["a/" Chr(13) Chr(10) "b\", "a/" Chr(13) Chr(10) "b/", "a\" Chr(13) Chr(10) "b\", "a\" Chr(13) Chr(10) "b/"],
        ["  AbC  ", "  AbC  ", "  AbC  ", "  AbC  "],
        ["", "", "", ""]
    ] {
        for i, mode in ["/", "\", "invert"] {
            actual := SlashText.Convert(row[1], mode)
            if !(actual == row[i + 1])
                throw Error("Unexpected result for " mode " on " row[1])
            if !(SlashText.Convert(actual, mode) == (mode = "invert" ? row[1] : actual))
                throw Error("Unexpected second conversion for " mode)
        }
    }
    FileAppend("PASS slash conversions" Chr(10), "*")
} catch as e {
    FileAppend("FAIL " e.Message Chr(10) e.Stack Chr(10), "**", "UTF-8")
    ExitApp 1
}
ExitApp 0
