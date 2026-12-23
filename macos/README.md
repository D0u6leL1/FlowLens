# FlowLens for macOS

macOS 13 或更新系统，Apple 芯片与 Intel 通用。启动 Clash Verge 后双击 FlowLens.app。应用使用系统自带的 WebKit 和本机接口，无需另装运行环境。此为本地临时签名，未进行 Apple 公证。

- 在“代理流量”和“兜底代理”里按域名或进程排序。兜底表示命中 Match 且走节点，是否需要直连仍要结合业务判断。
- 本机约每秒取一次 Clash 连接快照，首次取样仅作为基线。暂停、内核重启、断线和休眠后重新建立基线。短连接可能漏计。未归类流量按内核合计减去已识别的代理和直连计算，最小为零。
- 自动连接优先读取当前用户 Clash Verge 的 Unix 套接字，随后尝试 127.0.0.1 的 9097、9090。可在设置中手动指定本机控制端口和 Secret。程序只读连接统计，无需开启局域网访问。
- 自动连接 Verge 套接字时尝试读取本地 profiles.yaml 当前订阅的额度。快照可能延迟，并包含其他终端，无法直接用作本机计费记录。
- 默认每 30 秒自动保存当前会话的 TXT。按 ⌘R 打开 ~/Library/Application Support/FlowLens/Reports，或从菜单栏进入。CSV 导出包含当前筛选条件下所有原始统计行。报告会保留域名和进程名，请注意隐私。
- 默认关闭窗口即退出。可从设置启用“关闭窗口后继续在菜单栏监测”，点击菜单栏心电图图标可恢复窗口、暂停采集、打开报告目录或退出。按 ⌘Q 退出。设置仅在当次运行中有效。

## 从源码构建

需要 macOS Command Line Tools。运行 ./build.sh 生成通用应用。运行 ./build.sh test 生成测试版。仅测试版包含自动化界面检查，运行后会在约 9 秒内检查实时采集、暂停、报告、重置，并自动退出。

模拟测试可在源码目录执行 FLOW_DEMO=1 ./FlowLensTest.app/Contents/MacOS/FlowLens，生成 preview.png 和 demo.csv。计数逻辑测试可运行下列命令。

    clang -fobjc-arc -DFLOW_TEST -O2 -framework Foundation -lcurl Monitor.m StatsTest.m -o StatsTest
    ./StatsTest
