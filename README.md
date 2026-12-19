# ye

个人 AutoHotkey v2 快捷键脚本，按模块组织。

## 结构

```
ye.ahk              入口：提权 → 加载模块 → 按开关启动
config.ahk          模块开关 + 全部可调参数
lib/
  Features.ahk      单条功能开关、热键登记及本机偏好
  IndicatorArt.ahk  椰子树、跃鱼、打字小猫和状态图标的矢量动画
  Util.ahk          跨模块共用函数（ShowTip / ShowMeter 自动走现代 OSD）
  Gdip.ahk          轻量级 GDI+ 预乘 Alpha 绘图封装
  Osd.ahk           现代 GDI+ 悬浮提示与进度条 OSD（替代原生 ToolTip）
modules/
  Indicator.ahk     右下角模式指示灯（Life/Work）+ 实时状态徽章（内置动画，支持自定义 .ico/.png）
  Nav.ahk           F13 导航块（hjkl 移动 / Alt 选中 / 鼠标宏）
  AppSwitch.ahk     Win+2/3 按模式切换程序
  Sms.ahk           短信验证码监听（依赖 adb）
  RegexGen.ahk      正则生成器
  PortCheck.ahk     端口占用查询（端口/进程详情 + 一键强杀）
  ShutdownTimer.ahk 定时关机 / 重启弹窗（大写键+F4）
  SnipOcr.ahk       框选贴图（轻量 Snipaste）+ 离线 WinRT OCR 取字（大写键+F1 / O）
  Layout.ahk        工作区窗口布局快照（对接 Life/Work 自动换场）+ 单窗精准分屏
  Palette.ahk       个人命令面板（模糊搜全部功能 / 计算器 / 时间戳 / Base64 & URL）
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

## 命令面板和模式

按 `大写键+Alt+空格` 打开面板。按回车或双击结果执行命令。仅用于管理快捷键的行不会响应回车或双击，启用和禁用只需点击右侧开关。

| 命令 | 功能 |
|---|---|
| `lf` / `wk` | 切换到 Life / Work，右下角显示椰子树和跃鱼 / 打字小猫 |
| `sf` / `save` | 首项为保存当前桌面布局快照，可自定义名称 |
| `sfl` / `sfw` | 直接保存为 life / work 布局 |

- 只有绑定键盘或鼠标快捷键的功能会显示开关。点击开关可立即启用或禁用功能及对应热键，右下角的「查看已禁用」可找回关闭的功能。`wk`、`lf`、`Save` 等菜单命令始终可用。
- 第一行「切换 Life / Work 模式」有两个独立开关。「启用」控制该命令和 `Ctrl+Alt+F11`。「恢复布局」控制所有模式切换入口，包括 `lf`、`wk` 和重选当前模式。关闭恢复后，切换只改变模式和程序组，保留现有窗口位置，仍可手动恢复布局。
- 菜单偏好保存在本机 `features.ini`，重载后继续生效。首次使用时，「恢复布局」沿用 `Config.Layout.autoOnModeSwitch`。
- 椰树以工作区右下角为轴，从任务栏上沿向上弹起，带出水花。鱼沿同一水平线跃出。Life 和自定义主图标的状态沿屏幕右侧竖排，均无圆形底板。
- Work 模式把状态融入小猫的书桌。闭麦时小猫戴上耳机，电脑背板保留爪印。防休眠开启时桌上出现热咖啡，屏幕光照亮猫脸。短信监听用对话气泡表示，定时关机或重启用桌面闹钟表示。
- 模式动画默认持续 3.2 秒，结束后停止刷新。可在 `Config.Indicator` 调整主图标和书桌场景的 `size`（84 px）、竖排图标的 `badgeSize`（46 px）或将 `animMs` 改为 `0` 关闭动画。文字提示和进度条缩放由 `Config.Osd.scale` 控制。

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
| `Alt+Shift+P` | 端口占用查询（查进程/命令行 + 一键强杀） |
| `Ctrl+Shift+N` | 新建 Hugo 博文 |
| `Alt+滚轮` | 横向滚动（跨 Barrier 也正常） |

> `Alt+滚轮` 必须写成 `!` 前缀 + `Send("{Blind}...")`，两者缺一不可，
> 原因见 `modules/Basic.ahk` 顶部的实证记录。热键速率告警阈值在
> `config.ahk` 的 `HotkeyRate` 里调。

大写键映射为 `F13`。单独轻点（默认不超过 200 毫秒，见 `Config.Nav.tapMs`）才切换大小写。长按或使用组合键后松开保持原大小写状态。

按住大写键进入导航模式：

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
| `t` | 置顶 / 取消置顶当前窗口 |
| `Alt+滚轮` / `Alt+中键` | 调节当前窗口透明度 / 还原 100% |
| `;` / `'` | 降低 / 提高屏幕亮度（内置屏 WMI + 外接屏 DDC/CI） |
| `[` / `]` | 降低 / 提高系统音量 |
| `s` | Windows 自带截图（`Win+Shift+S`） |
| `F1` | 框选贴图（拖拽/滚轮缩放/`Ctrl+滚轮`透明/`O` 识别/`Ctrl+C` 复制/双击或右键关闭） |
| `o` | 框选离线 OCR 取字（2x 放大 + 原生 WinRT OCR + 中文空格清洗） |
| `q` | 切换麦克风静音 |
| `a` | 切换防休眠（保持亮屏） |
| `x` | 双击强杀当前窗口进程（支持卡死未响应窗口） |
| `F4` | 定时关机 / 重启弹窗（倒计时 `y/m/w/d/h/min/s` 或指定时间 `yy/mm/dd hh:mm:ss`） |
| `Alt+Space` | 个人命令面板（模糊搜命令 / `sfl`/`sfw`/`lf`/`wk` 布局快切 / `=` 算式 / `ts` 时间戳 / `b64` & `url`） |

## 添加模块 / 新工具维护规范

1. `modules/` 下新建类，暴露 `static Start()`
2. `ye.ahk` 的 `#Include` 和 `Registry` 各加一行
3. `config.ahk` 的 `Modules` 加开关
4. **同步登记到命令面板（`大写键 + Alt + Space`）**：在 `modules/Palette.ahk` 的 `InitCommands()` 数组里追加一条入口，保证所有新功能都能被模糊搜索和热键速查覆盖：

```ahk
{ id: "MyMod.Open", title: "功能显示名", desc: "一句话说明", hotkey: "对应热键", kw: "英文/拼音检索词", needPrev: false, run: () => MyMod.Open() }
```

- `id` 使用稳定的「模块.功能」名称。模块内使用相同 ID 注册热键，例如 `Features.Bind("MyMod.Open", "!+m", (*) => MyMod.Open())`。
- `needPrev: true`：仅当该命令作用于**呼出面板前的活动窗口**（如置顶、改透明、截图、读选区）时设为 `true`，面板关闭后会自动切回原窗口再执行。
- 模块启动失败不会影响其他模块，会汇总成一条提示。
