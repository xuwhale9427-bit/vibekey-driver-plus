# VibeKey · AU05 聊天快捷键

用 Ulanzi VibeKey（USB AU05）控制聊天输入、听写和滚动。macOS 版基于 [gAmUssA/vibekey-driver](https://github.com/gAmUssA/vibekey-driver/tree/fe048ba58980bcb98110a476f3592e6b31955e26)，增补了 Muse、ChatGPT / Codex 操作和状态小窗。Windows 版为独立的 Go 实现，处于试用阶段。

非 Ulanzi 官方产品，与厂商无隶属关系。保留原作者 Viktor Gamov 的版权声明，详见 [MIT 许可证](LICENSE)。

## 开始之前

两端共用同一套设备键位。先退出 Ulanzi Studio，确认设备已输出下表的 F18–F23。若已匹配，无需写设备。若不匹配，请先在本地备份原映射，再按需用官方工具或 Mac 控制中心逐键设置，写入会更改设备。仓库不含个人配置或设备备份。

| 实体操作 | 设备输出 | macOS | Windows 试用版 |
|---|---|---|---|
| 麦克风 | F18 | Muse 前台松手后发 ⌃⌥⌘M，其他应用发 ⇧⌘D | 默认 Win+H，按系统听写行为启停 |
| 对号 | F19 | 回车，可能发送消息 | 回车，可能发送消息 |
| 叉键单击 | F20 | Muse 优先直接清空，其他支持的输入框全选删除 | 尝试清空支持 UI Automation 写入的编辑框 |
| 叉键双击 | F20 | Fn+F11 显示桌面 | Win+D |
| 叉键长按 | F20 | 通过助手尝试停止回复 | 按住约半秒后松开发 Esc |
| 旋钮左转 / 右转 | F21 / F22 | 上滚 / 下滚，Muse 和 Codex 底部区域会调整滚动位置 | 向前台窗口中上部投递滚轮消息 |
| 按下旋钮 | F23 | 通过助手新建聊天或 Muse 旁聊 | Ctrl+N，部分应用会新开窗口 |

先在空白聊天中用临时文字试按。快捷键作用于前台应用，清空前请确认光标在草稿框内。支持双击的叉键会短暂等待第二次按键。

## macOS 14+

安装 Swift 6 和 Xcode 命令行工具。在仓库根目录运行：

```sh
cd macOS
swift test
bash scripts/bundle.sh
bash scripts/helper.sh
open build
```

1. 将生成的 VibeKey.app 拖到「应用程序」。需要长按停止和按旋钮新建聊天时，也拖入并启动 VibeActions.app。助手会注册 ⌃⌥⌘S、⌃⌥⌘N 和额外的 ⌃⌥⌘D 清空键。它按标准应用路径识别目标应用。
2. 启动 VibeKey。在「系统设置 → 隐私与安全性」中为主程序开启输入监控和辅助功能，助手需要辅助功能。重新打开程序。若需要自动启动，可将所用程序加入登录项。重新签名后可能需要重新授权。
3. 在 Muse 将「语音输入（轻触）」设为 Control+Option+Command+M。确认 ChatGPT / Codex 的听写快捷键为 Shift+Command+D。语音识别由目标应用提供。按一次开始，再按一次停止，核对草稿后再发送。
4. 点菜单栏旋钮 →「显示状态小窗」查看连接和最近按键。Customize VibeKey 可调整映射，Quit VibeKey 退出主程序。助手独立运行，可在活动监视器退出。
5. 首次启动会生成 `~/.config/vibekey/config.json`。已有配置会保留。如要使用本版默认值，先退出并将旧配置移到仓库外备份，再重新启动。配置支持执行 shell 命令，请先审查外部配置。

主程序保留上游的设备写入和可选 Rex 集成。日常监听不需要 Rex。Muse 的 F18 松开处理及 F20 过滤依赖表中的键位。过滤也会影响其他键盘在 Muse 中单独按下的 F20。

## Windows 10 / 11 x64

安装 Go 1.22 或更高版本，在仓库根目录打开 PowerShell：

```powershell
cd Windows
go vet ./...
go build -trimpath -o VibeKey.exe .
.\VibeKey.exe
```

保留同目录的 [voice.txt](Windows/voice.txt)。默认 WIN+H，也可改为 CTRL+SHIFT+D 或 CTRL+ALT+M 后重启。先确认系统听写或对应应用快捷键可用。控制台可最小化，关闭即退出。程序注册全局 F18–F23，会响应其他键盘的同名按键，不检测 USB 连接，不写设备。清空依赖系统 Windows PowerShell 和 UI Automation，网页编辑器可能不支持。已交叉编译，尚未在 Windows 真机验证。

## 与 Ulanzi Studio 的区别及耗电对比

| 项目 | Ulanzi Studio | 本项目 |
|---|---|---|
| 使用场景 | 厂商设备管理、预设和配置 | AU05 日常聊天操作，无固件更新功能 |
| 后台方式 | 官方后台服务，可能重新下发设备映射 | Mac 监听 HID，另有每 3 秒的 Rex 状态检查；Windows 等待热键，叉键判断期间启用计时器 |
| 现有观察 | 一次 Mac 故障排查中后台 CPU 曾约 99.6% | 缺少相同环境下的配对功耗数据 |

CPU 百分比不等于耗电量。单次异常读数不能代表官方软件的常态，也不能推算省电比例。尚无 Windows 耗电对比数据。

**复测方法**　在同一台 Mac 上固定亮度、电源状态、设备和前台应用。每次只运行一套驱动，预热 2 分钟，再分别记录 10 分钟空闲和 10 分钟同频率按键时的活动监视器 CPU 与「能耗影响」。计入助手及子进程，交替测试三轮取中位数。能耗影响是相对指标，如需比较 Wh，应使用同一功率计记录整机能耗。

## 源码

- [macOS 主程序与核心逻辑](macOS/Sources) · [测试](macOS/Tests) · [可选助手](macOS/Helper) · [打包脚本](macOS/scripts)
- [Windows 程序](Windows/main.go) · [Go 模块](Windows/go.mod)

提交问题时请注明系统、应用版本、按键和实际表现，隐去聊天内容、账号与本机路径。
