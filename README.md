# FlowLens

**看清哪个应用、哪个域名用了多少代理流量。** FlowLens 在本机读取 Clash / Mihomo 的连接计数，分开显示代理和直连，支持 macOS 与 Windows。

[下载发行版](https://github.com/D0u6leL1/FlowLens/releases/latest) · [排查案例：切换 Codex 账号后出现近 300 MB 下载](#codex-runtime) · [从源码构建](#build)

![FlowLens 的代理用量、速率曲线与域名排行，使用模拟数据](docs/macos.png)

<details>
<summary>查看 Windows 界面（模拟数据）</summary>

![Windows 流量排行](docs/windows.png)

</details>

## 下载与使用

先启动 Clash Verge Rev 或兼容的 Mihomo 客户端，再解压并打开 FlowLens。首次连上内核时建立统计基线，之前已经传输的字节不会计入本次用量。

| 系统 | 下载 | 启动 |
| --- | --- | --- |
| macOS 13+，Apple 芯片和 Intel | [通用版](https://github.com/D0u6leL1/FlowLens/releases/latest/download/FlowLens-macOS-Universal.zip) | 打开 `FlowLens.app`，可在设置中开启关窗后继续监测 |
| Windows 10/11，Intel 和 AMD | [x64](https://github.com/D0u6leL1/FlowLens/releases/latest/download/FlowLens-Windows-x64.zip) | 运行 `FlowLens.exe`，保留窗口 |
| Windows on ARM | [ARM64](https://github.com/D0u6leL1/FlowLens/releases/latest/download/FlowLens-Windows-ARM64.zip) | 运行 `FlowLens.exe`，保留窗口 |

macOS 版使用本地临时签名，未经 Apple 公证。Windows 版未做代码签名。可核对发行页的 [SHA-256 校验文件](https://github.com/D0u6leL1/FlowLens/releases/latest/download/SHA256SUMS.txt)，也可以自行构建。macOS 已在 Apple 芯片设备上连接 Clash Verge 实测。Intel Mac 和 Windows 真机兼容性仍待验证。

### 怎么找出耗流量的应用

1. 在「代理流量」中按进程查看排行，点击「下载」或「上传」排序。切回「按域名」，搜索同一进程查看目标站点。
2. 查看「兜底代理」，检查哪些连接命中了 `MATCH` 并走节点。它们已包含在代理总量中。**明确匹配域名规则的下载不会出现在这个筛选里。**
3. 点击图例可单独观察代理或直连速率。支持最近 1、5、30 分钟。导出 CSV 会保存符合当前筛选的全部明细。
4. 连接失败时，点击右上角设置。默认优先找本机套接字或命名管道，再尝试 `127.0.0.1` 的 9097 和 9090。手动连接应填写客户端的控制端口和对应的 Secret，请勿填入混合代理端口、节点密码或订阅链接。

<a id="codex-runtime"></a>
## 排查案例 · 切换 Codex 账号后为什么多了近 300 MB？

一次 macOS 排查中，FlowLens 在 `persistent.oaistatic.com` 上记录到约 **292.8 MB 下载**。这条连接命中了 `oaistatic.com` 的域名后缀规则，走了代理。同期 Codex 桌面端日志显示，它正在下载并安装 `codex-primary-runtime`。对应压缩包约 292.0 MB，里面含 Python、Node.js、LibreOffice 和 PDF 处理工具等本地依赖。

### 发生了什么

将账号切换事件与启动日志按时间对齐后，观察到下列顺序。A、B 是匿名标记。两次运行环境安装包分别约 289 MB 和 292 MB。

| 操作 | 启动配置要求的运行环境 | 结果 |
| --- | --- | --- |
| 切到 B 后启动 | `26.1123.11515` | 下载安装 |
| 切回 A 后启动 | `26.1221.11919` | 下载安装 |
| 保持 A，再次启动 | `26.1221.11919` | 未见重新安装 |
| 再切到 B 后启动 | `26.1123.11515` | 再次下载安装 |

同一客户端构建版本也出现过不同的目标版本。启动日志显示配置来源为 `source=statsig-layer`，安装触发条件为 `trigger=startup_missing`。本机只有一个当前运行环境目录，切换后要求的版本和已安装版本不一致时，观察到了重新安装。

这说明**该样本中账号切换与目标版本变化相关**。仅凭这些记录无法判断配置差异源于服务端分组、客户端缓存还是其他条件，也不能推断每次切换账号都会下载。其他启动记录中也出现过切换账号但版本不变的情况。桌面应用自动更新与运行环境安装是不同的事件，关闭前者能否阻止这类下载尚未验证。

### 如何复核与节省代理流量

- 在「代理流量」搜索 `persistent.oaistatic.com`。查看同一时段的 Codex 桌面端日志，查找 `Codex runtime config selected`、`Primary runtime download source` 和 `primary_runtime_bundle_install_outcome`。域名可能承载多种资源，单凭域名无法确认具体文件。
- 本例中 macOS 日志位于 `~/Library/Logs/com.openai.codex/`，当前版本可在 `~/.cache/codex-runtimes/codex-primary-runtime/runtime.json` 的 `bundleVersion` 查看。不同版本的客户端路径可能变化。清空缓存可能触发新的下载。
- 如果当前网络允许访问这个域名，并且你愿意让该域名的**所有请求**直连，可手动将下方规则放在现有 `DOMAIN-SUFFIX,oaistatic.com,...` 之前。FlowLens 不会修改代理规则。

```text
DOMAIN,persistent.oaistatic.com,DIRECT
```

本例通过系统代理和 TUN 分别请求两个安装包的前 1 KB。四次均命中 `DIRECT` 并返回 HTTP 206，`chatgpt.com` 对照连接仍走代理。测试没有下载完整安装包。直连可用性取决于网络，若资源加载失败，可删除这一条规则恢复原配置。该规则只改变出口，**不会消除版本切换或重复下载**。可参考 [Mihomo 路由规则](https://wiki.metacubex.one/config/rules/)。

## 统计与隐私

- 每秒左右读取一次本机 `/connections`，按连接 ID 累加上下行增量，以内核返回的出口链首项分类。短连接、采样中断或自定义出口名称可能导致漏计或误分类。缺少进程信息时显示「未知进程」。
- 「未归类」为内核总增量减去已识别的代理和直连，最低显示为零。FlowLens 看不到绕过内核的连接，也无法追溯采样开始前的历史流量。
- 可识别的 Clash Verge 配置会提供本地订阅快照。快照可能包含其他终端、计费倍率或延迟入账。请按相同时间段核对，勿直接把本机代理计数当成订阅账单。流量使用十进制 MB，订阅额度使用 GiB。
- 默认每 30 秒将当次汇总保存到本机，可在设置中关闭。macOS 报告位于 `~/Library/Application Support/FlowLens/Reports`，Windows 为 `%LOCALAPPDATA%\FlowLens\Reports`。
- 应用只读采集，不解密 HTTPS 内容，不上传报告。Windows 界面通过本机回环端口提供，macOS 使用内置 WebKit。**报告包含域名和进程名。提交 Issue 前请脱敏，切勿上传原始日志、订阅配置或密钥。**

<a id="build"></a>
## 从源码构建

### macOS

安装 Xcode Command Line Tools 后，在仓库根目录运行以下命令。更多测试说明见 [macOS 构建文档](macos/README.md)。

```sh
cd macos
bash build.sh
```

### Windows

使用 Go 1.27+ 和 PowerShell。在仓库根目录运行以下命令，生成的图标资源会自动参与编译。构建 Windows ARM64 时将目标架构改为 `arm64`。

```powershell
cd windows
go run ./cmd/icon
go test ./...
$env:CGO_ENABLED = "0"
$env:GOOS = "windows"
$env:GOARCH = "amd64"
go build -trimpath -ldflags="-s -w -H windowsgui" -o FlowLens.exe .
```

FlowLens 是独立开发的社区工具，与 Clash Verge Rev、Mihomo 和 OpenAI 无隶属关系。
