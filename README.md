# ye

个人 AutoHotkey v2 快捷键脚本，按模块组织。

## 结构

```
ye.ahk              入口：提权 → 加载模块 → 按开关启动
config.ahk          模块开关 + 全部可调参数
lib/
  Util.ahk          跨模块共用函数
  Gdip.ahk          最小化 GDI+ 封装（抗锯齿绘制）
modules/
  Indicator.ahk     右下角模式指示灯，同时是 Life/Work 状态源
  Nav.ahk           F13 导航块（hjkl 移动 / Alt 选中 / 鼠标宏）
  AppSwitch.ahk     Win+2/3 按模式切换程序
  Sms.ahk           短信验证码监听（依赖 adb）
  RegexGen.ahk      正则生成器
  Basic.ahk         零散基础热键
_backup_v1/         v1 版本存档，不再维护
```

## 安装

需要 [AutoHotkey v2](https://www.autohotkey.com/)。

开机自启：在启动目录（`Win+R` → `shell:startup`）放一个转发脚本：

```ahk
#Requires AutoHotkey v2.0
#SingleInstance Force
Run '"' A_AhkPath '" "D:\yangbalu\source\ye\ye.ahk"'
ExitApp
```

这样模块代码不用塞进系统文件夹。脚本会自动提权——不提权的话热键对管理员权限的窗口无效。

## 启用 / 禁用模块

改 `config.ahk` 顶部的开关，然后 `Ctrl+Alt+R` 重载：

```ahk
static Modules := Map(
    "Indicator",  true,
    "Sms",        false,   ; 改成 false 就完全不加载，热键也不注册
    ...
)
```

尺寸、颜色、轮询间隔、程序映射等参数也都在 `config.ahk`，不用动模块代码。

## 主要热键

| 热键 | 功能 |
|---|---|
| `Ctrl+Alt+R` | 重载脚本 |
| `Ctrl+Alt+F11` | 切换 Life / Work 模式 |
| `Win+2` / `Win+3` | 按当前模式切换程序 |
| `Ctrl+Alt+F9` | 手动抓取短信验证码 |
| `Ctrl+Shift+F9` | 开 / 关短信监听 |
| `Alt+Shift+R` | 正则生成器 |
| `Ctrl+Shift+N` | 新建 Hugo 博文 |
| `Alt+滚轮` | 横向滚动（跨 Barrier 也正常） |

> `Alt+滚轮` 必须写成 `!` 前缀 + `Send("{Blind}...")`，两者缺一不可，
> 原因见 `modules/Basic.ahk` 顶部的实证记录。热键速率告警阈值在
> `config.ahk` 的 `HotkeyRate` 里调。

按住 `F13` 进入导航模式：

| 按键 | 功能 |
|---|---|
| `hjkl` | 方向移动（叠加 Alt = 选中，Ctrl = 按词跳） |
| `0` / `4` | 行首 / 行尾 |
| `g` / `gg` | 文末 / 文首 |
| `f` / `e` | 鼠标左 / 右键单击 |
| `v` | 连点（移动鼠标即停） |
| `m` | 设置连点间隔 |
| `r` | 鼠标归中 |
| `.` / `i` | 插入日期 / 时间 |
| `y` / `p` | 复制 / 粘贴 |

## 添加模块

1. `modules/` 下新建类，暴露 `static Start()`
2. `ye.ahk` 的 `#Include` 和 `Registry` 各加一行
3. `config.ahk` 的 `Modules` 加开关

模块启动失败不会影响其他模块，会汇总成一条提示。
