# 踩坑记录（2026-12-10，v3.7 会话实录）

接手的 agent / 用户按本文件避坑，别重复交学费。分四组：编译机、杀软、启动脚本、会话数据。

## A. 编译机（Windows 11 + zig 0.15.2 + DSH 类 agent 工具）

1. **zig 孙进程写缓存被沙箱拦截**：`zig build test` 在受限会话里报
   `compiler_rt ... manifest_create AccessDenied` / `unable to write ...builtin.zig`，
   但 pwsh 自己往同一路径写文件完全正常。链路是 pwsh → zig.exe → build.exe → zig.exe
   （`--listen=-` 管道孙进程），文件权限没问题（icacls/写探针都过），
   **是进程沙箱拦孙进程写工作区外**。
   - 解法：编译前 `$env:ZIG_GLOBAL_CACHE_DIR = "D:\MarkLab\_handoff_work\zigcache-global"`
     （工作区内新目录），AccessDenied 立即消失。
   - 教训：遇到"目录明明可写却 AccessDenied"，先换缓存目录位置验证，
     不要浪费时间在 ACL 上（本会话用 diagnose-windows-sandbox-acl 查了一圈，结论 NOT_THIS_CLASS）。
2. **zig 0.15.2 的 API 搬迁**：没有 `std.mem.indexOfUi8`（用 `std.ascii.indexOfIgnoreCase`）；
   `std.time.sleep` 也没了（`std.Thread.sleep` 或干脆 extern kernel32 `Sleep`）。
3. **XP 构建原先是 `single_threaded = true`**（build-xp.zig）——任何 `std.Thread.spawn`
   直接 compileError。v3.7.2 起改为启用线程（看门狗需要），所用 API（CreateThread/Sleep/
   Peek/FlushConsoleInput）全部 XP 原生，无 Vista+ 依赖；`host test` 不编译 terminal.zig，
   这类错误只有 XP 构建才能暴露——**每次改完必须双构建**（实证：v3.7.2b 的 `wbuf`
   shadow 编译错、以及一次把未含新代码的旧 dist 二进制提交上去，都是 XP 构建失败才暴露的。
   **dist 里的 exe 必须验证是在源码修改之后重新拷贝的**，光 commit 源码不带二进制更新=骗git）。
4. 构建产物验证铁律：**哈希对比现网部署**（本仓库 dist 的 v3.6e = `24EDAACE…`，
   v3.7 = `EB673C1D…`，v3.7.2 起 micro-agent + retrobridge 双双入库，`--version` 直接分出血统）。
5. 从别的机器传编译资产：zip 会带出**双重同名目录**（解压后套一层），先摊平再干活。

## B. Defender / 杀软

1. **Virus:Win32/Begseabug.A 会误报并静默吞掉 `micro-agent.exe` / `retrobridge.exe`**
   （未签名 Go/Zig 小二进制经典误判）。现场表现：文件"自己消失"，bridge 起不来。
   11-27、11-13 两波检出记录在 `Get-MpThreatDetection`。
2. 本机已加排除项（管理员）：`Add-MpPreference -ExclusionPath "E:\RETRO-X86"` 和仓库目录。
   **每台要调试这两目录的新 Windows 机器都得来一遍**，XP/Win7 老机无此问题。
3. 症状对照表：桥 exe 没了 → agent.bat 报 9009 →（v3.6 之前的脚本）误报"时钟错乱"。
   看到时钟报错先查 `Test-Path retrobridge.exe` 和 Defender 隔离区。

## C. 启动脚本（bat）

1. **`if not errorlevel 3` 是"≥3"，不是"==3"**：进程起不动时 cmd 给 9009，同样落进
   "时钟错"分支——这是本次误报的根因。v3.7 起改为：先 `if exist` 拦缺失（exit 4），
   再 `if "%ERRORLEVEL%"=="3"` 精确匹配桥自己的判定。改 bat 必须实测两个分支
   （建临时目录 + 残缺包模拟隔离场景，`echo. | cmd /c` 喂 pause）。
2. `net time /setsntp` 在 Win7 之后的 net.exe 已移除该选项（只打 usage），
   w32time 服务默认没起（0x80070426）。NTP 补救分支只对 XP 目标机有意义，
   现代 Windows 上失败属预期，别被它带偏排查方向。
3. bat 编码铁律：**纯 ASCII + CRLF + 无 BOM**（违反=XP 上乱码/断行）；`.zig` 源用 LF
   （.gitattributes 已管）。注释里别写中文破折号/全角符号，界面字符串纯 ASCII。

## D. 会话数据（sessions\*.json）

1. **1MB 工具输出巨石事件**（2026-12-10）：一条 `tool_result` 1,048,602 字符
   （Windows 卷表转储，v3.5 的截断上限恰好就是 1MB）→ 之后每轮驮 ~55万 真 token
   → 端点行为退化（长流/空回复/断连）。v3.7 已把上限降到 32KB。
2. **抢救流程（已验证）**：文件本身是合法 JSON 时，不要反序列化再回写
   （会破坏未改动消息的字节原样性），用**字节级定位替换**：
   锚文本 find → `rfind('"content":"')` → 沿转义扫描找闭合引号 → 与解析树交叉核对
   → 换成摘要占位。尾部的 `Error: stream produced no content` 错误墙要一并剪掉，
   否则模型恢复会话后会模仿错误回复；把用户最后一个未回答的问题回补成末条消息。
   抢救前必须备份（本次：`D:\MarkLab\_handoff_work\auto-1796881646.PRE-RESCUE.json`）。
3. session 文件字段格式：`tool_id/tool_name` 只在 tool_call/tool_result 上出现，
   user/assistant 只有 `role/content(+images)`——手工修 JSON 要对齐，否则 loader 挑刺。
4. **盘符漂移**：U盘(KDATA) 在 Win7 机上挂 D:、本机挂 E:。日志里
   "CA bundle loaded: D:\RETRO-X86\..." 不代表跑在内部硬盘上——先核卷标再下结论。
5. 交付纪律：**U盘↔工作副本的往回同步会覆盖/丢文件**（11-27 14:08 那次把 dist 部署的
   micro-agent.exe 换掉、retrobridge.exe 弄丢、留下 `micro-agent.exet` 孤儿）。
   权威顺序 = git 仓库 dist → 拷出；从测试机带回来的只有 sessions/日志值得收，exe 一律以仓库为准。

## E. 挂账（v3.7 未做）

- 估算器没用 `last_usage_in` 真值校准（chars/2 对英文高估约一倍，方向安全但不准）。
- `compact_threshold_pct` 无会话命令可调（只能 config.json）。
- responses + thinking=high 在 token-plan 上的推理预算问题属服务商侧，v3.6e 已可见化，未根治。
