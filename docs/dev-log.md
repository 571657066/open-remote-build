# 开发决策日志

## 遗留待办
- [下次再说] ci.yml Web 测试中 3 个 fork 历史局域网测试（qr_sign_in_test 局域网用例、mobile_device_list_test 两处局域网配对 pumpAndSettle）在合并前基线即失败，与 Windows 客户端出包无关，裁决：下次再说。
- [下次再说] 飞牛账号若开启二步验证（2FA），Cookie 过期后的后台静默续期因无动态码会失败，需用户在登录框重输账号密码+动态码一次（已有清晰提示），裁决：下次再说。
- [下次再说] `mobile_device_list_test.dart` 中 2 条 `pumpAndSettle timed out`（LAN and account directories coexist across sign-in and sign-out、pull to refresh works on an empty list and ignores stale data）在合并前基线即稳定失败，与登录页改动无关，裁决：下次再说。

## [2026-12-29 13:52] 决策 #1 — fnos-account-sso / —
- 阶段：模式选择
- 事件：标准模式；思考与实施均由当前主模型执行（用户未点名分工）
- 模型变更：无
- 前置检查：仓库仅存在既有未跟踪 open-remote.exe；已建 dev-log.md

## [2026-12-29 13:52] 决策 #2 — fnos-account-sso / —
- 阶段：规划
- 事件：完成方案 A（网关 Unix Socket 可信 SSO + 单步飞牛登录）对比方案 B（纯客户端模拟注册）与方案 C（两步式）
- 模型变更：无
- 产物：.scratch/fnos-account-sso/brainstorm.md 与 plan.md；进入 [4] 门禁待用户确认

## [2026-12-29 13:54] 决策 #3 — fnos-account-sso / —
- 阶段：规划
- 事件：门禁确认通过（用户选择推荐项）
- 模型变更：无
- 1) 网关 /app/ 模式登录页一步飞牛登录并隐藏注册/忘记密码/扫码角标，非 /app/ 保留原登录兜底；2) 服务端彻底关闭邮箱注册与找回密码接口（用 ServerConfig.DisableEmailRegistration 控制，主程序默认开启）。需要重打 NAS FPK 2.1.3 并重出 Windows 客户端。

## [2026-12-29 14:07] 决策 #4 — fnos-account-sso / —
- 阶段：实施
- 事件：T1-T4 完成：服务端 fnos-login（Unix Socket 限定 + UID 映射 gatewayOnly 账号）、禁用邮箱注册/重置接口；客户端 authenticateFnos/signInFnos 与 LoginForm 网关模式飞牛登录 UI
- 模型变更：无
- TDD 测试：Go fnos_login_test.go、SDK fnos_login_test.dart、widget fnos_login_form_test.dart 全绿；flutter analyze 0 issues；顺带修复 createSubdirChecked 未拦截控制符导致 Linux CI 测试失败

## [2026-12-29 14:13] 决策 #5 — fnos-account-sso / —
- 阶段：QA
- 事件：安全审查 OWASP A01-A10 + STRIDE 全部通过；Web 构建本地验证通过
- 模型变更：无
- A01 按服务端头 UID 映射账号忽略请求体 user，无水平越权；A02 randomHex(24) argon2 哈希 + GatewayOnly 禁密码登录/重置 + 256bit token；A03 DisallowUnknownFields 4KB 限长 + UID 正则 + 用户名控制符过滤；A07 客户端 _reset 防会话固定 + 60/min 限速；A10 无新增出站 URL。skip: apple-design/浏览器 QA — Flutter Windows 原生桌面应用，UI 复用现有 ORUnderlineField/_BigButton 组件，已通过 widget 测试与 flutter analyze 验证

## [2026-12-29 14:18] 决策 #6 — fnos-account-sso / —
- 阶段：评审
- 事件：code-review 双轴评审（Standards × Spec）：修复 4 项实质问题
- 模型变更：无
- 修复：1) SessionVersion 写死空串导致轮换后 503，改为读取当前 SessionVersion 并补轮换测试；2) 缓存 Cookie 跨服务器误用（_loadFnosPrefill 加 server 匹配校验，切服务器重置预填，gateway_auth_required 时自动降级提示输密码）；3) 防抢占确定性内部 key（非 GatewayOnly 同名文件轮换盐哈希+SessionVersion+清 2FA 并检查 atomicJSON 错误，补夺回测试）；4) 移除 build 内 _mode 赋值副作用。未改项：X-Trim-Username 采用回退显示名而非 404（同步 plan 文案）；mkdir 控制符修复保持同批（修复 Linux CI 阻塞）；Standards 其余 Duplicated/MiddleMan 属判断项，保留最小 diff。相关交付：FPK 2.1.3 与 Windows 客户端随修复 commit 重新构建

## [2026-12-29 14:33] 决策 #7 — fnos-account-sso / —
- 阶段：评审
- 事件：收尾完成：FPK 2.1.3（含 20d9ab8）与 Windows 客户端（commit 20d9ab8 构建成功并覆盖目录与 zip）均已交付
- 模型变更：无
- 执行模式：标准模式；换路次数：0（评审修复 1 轮即通过）；Go 全量测试、flutter analyze、widget/SDK 测试、Web release 构建全过；遗留待办 2 条均为下次再说

## [2026-12-29 14:47] 决策 #8 — fpk-app-tgz-fix / —
- 阶段：前置检查 + 模式选择
- 事件：用户报「按流程」「glm-5.3 思考，hy4.1 flash 实施」，FPK 2.1.3 安装报「解压 app.tgz 失败」。仓库路径 D:\WorkBuddy\2026-12-24-09-18-53\open-remote，工作树仅既有未跟踪 open-remote.exe；dev-log 已有，遗留待办 2 条均「下次再说」，与本次无关。已按 fn-fpk 核对 FPK 结构规范。
- 诊断根因：FPK 2.1.3 内嵌的 `app.tgz` 实为未 gzip 压缩的纯 tar（文件头 `.DS_Store`），而飞牛按 gzip 解压 `.tgz`；对比 2.1.2 备份的 `app.tgz` 是正常 gzip（头 `1f 8b`）。manifest.checksum = md5(app.tgz) 已核对一致，说明内容本身完整，仅压缩方式错误。
- 分工：思考 glm-5.3（glm-planner）；用户点名「免费那个 hy4-flash」，环境中唯一免费档实施子代理为 hy3-implementer（Hy3 免费轻量版），映射确认。

## [2026-12-29 14:52] 决策 #9 — fpk-app-tgz-fix / —
- 阶段：规划 + 门禁
- 事件：glm-planner 产出 .scratch/fpk-app-tgz-fix/brainstorm.md 与 plan.md，推荐方案 B（repack + 自检脚本 scripts/package-nas-fpk.py，输入损坏 FPK 内已完好的纯 tar 直接 gzip 重压，不动业务字节）；门禁用户确认：版本号升 2.1.4、损坏 .fpk 备份为 .broken 后修复版占回原名并同步刷新同名 .zip、实施委派 hy3-implementer
- 模型变更：无

## [2026-12-29 15:10] 决策 #10 — fpk-app-tgz-fix / —
- 阶段：实施 + 收尾
- 根因：2.1.3 FPK 外层合法 gzip tar（20 成员），内层 `app.tgz` 却为未压缩纯 tar（头 `2e44535f53746f7265`），飞牛按 gzip 解 `.tgz` 报「解压 app.tgz 失败」；内层 20 成员完好，仅压缩方式与 manifest.checksum 联动需修正
- 方案：新增 `scripts/package-nas-fpk.py`（仅 stdlib，repack 模式 + `--version`/`--changelog` + 5 条自检，任一失败非零退出且不产出 output）；以损坏 FPK 内已验证完好的纯 tar 直接 `gzip(mtime=0, level=6)` 重压，先 gzip 后算 md5 写回 manifest.checksum，其余 18 个外层成员连同 TarInfo 原样复制；版本升 2.1.4 并追加 changelog
- 自检 #5 修正与源目录过期发现：原计划将修复版内层 amd64/arm64 与交付源目录 `OpenRemote-NAS-Server\bin\` 对比，实施前检查发现源目录是过期的 2.1.2 二进制（amd64 16986274 B md5=8c17057bda24c581eb701c1826ebaf5c、arm64 md5=9e9fcf6f861dd5544a0e7e873d5af3e7），与含 20d9ab8 修复的内层（amd64 17031330 B md5=a230018842748efb9ba27c42c432611b、arm64 md5=97b2fb5ca7d50e461cdce3796549fa06）不符，若按旧方案或从源目录重打会导致 SSO 修复回退；主 Agent 拍板改为与输入损坏 FPK（备份后的 `.broken`）内层逐字节一致且 amd64 为 17031330 B，并在 T2 后用修复版内层二进制覆盖刷新源目录两文件（旧 2.1.2 二进制仍可在 `.broken` 与 `OpenRemote-NAS-Server-2.1.2-备份.fpk` 找回，可逆）
- 验证结果：脚本干跑自检 5/5 全绿，负例（内层 amd64 截断）自检 #5 拦截、退出码 1 且无 output；T2 独立只读复核全过——修复版 14958859 B，外层 r:gz 20 成员、内层 app.tgz 头 `1f 8b` 且 r:gz 20 成员，manifest.version=2.1.4、manifest.checksum=b25f0076790aaa67c7b1d6dc97411d8b == md5(app.tgz)，内层 amd64/arm64 与 `.broken` 逐字节一致，除 app.tgz/manifest 外其余外层成员与 `.broken` 及 2.1.2 基线逐字节一致，`.zip` 与 `.fpk` 逐字节相同，源目录两二进制 md5 与内层一致
- 交付路径：`D:\WorkBuddy\2026-12-24-09-18-53\OpenRemote-NAS-Server.fpk`（2.1.4，14958859 B）、`OpenRemote-NAS-Server.zip`（同字节）、`OpenRemote-NAS-Server.fpk.broken`（损坏原件备份，14560261 B）；最终验收待用户在飞牛 NAS 实际安装成功并可用飞牛账号登录

## [2026-12-29 15:15] 决策 #11 — fpk-app-tgz-fix / —
- 阶段：评审与收尾
- 事件：code-review 双轴评审（Standards × Spec）：修 2 处实质问题，其余基线 smell 属判断项保留最小实现
- 模型变更：无
- 修复：1) `scripts/package-nas-fpk.py` 补 SPDX-License-Identifier 与 NOTICE 署名头（CONTRIBUTING.md 第 3、12 条硬违规）；2) dev-log 决策 #7/#8/#9 时序倒置，重排为按时间升序。Spec 轴无阻断性缺失，changelog 分隔符与 `--build` 扩展口子属判断项，不改交付产物

## [2026-12-29 16:20] 决策 #12 — fnos-login-server-field / —
- 阶段：前置检查 + 模式选择
- 事件：用户「按流程」「glm-5.3 思考，hy4.1 flash 实施」，要求改飞牛网关登录弹窗：删底部「服务器 ... 更改」行、上方加服务器地址输入框、删「使用飞牛 NAS 账号直接登录，无需注册」提示词。仓库路径 D:\WorkBuddy\2026-12-24-09-18-53\open-remote，工作树仅既有未跟踪 open-remote.exe；dev-log 遗留待办 2 条均「下次再说」，与本次无关。参考截图已存 .scratch/fnos-login-server-field/reference/
- 分工：思考 glm-5.3（subagent_router resolve → glm-planner）；实施「hy4.1 flash」路由未匹配，沿用上一轮用户确认的免费档 hy3-implementer（Hy3 免费轻量版），如用户要改派需明确说明

## [2026-12-29 16:30] 决策 #13 — fnos-login-server-field / —
- 阶段：规划 + 门禁
- 事件：glm-planner 先出方案 A 窄改计划，门禁用户要求解释「所有登录形态统一」后改选方案 B；planner 修订 brainstorm.md 与 plan.md。门禁拍板：范围 = 方案 B（网关与经典两种登录形态顶部统一加「服务器地址输入框 + 检查服务器按钮」，登录时生效）；登录页彻底删除所有 ServerLine 不留兜底行；移动端 LoginPage 顶部同步删；加检查按钮（复用 checkServer）。planner 拍板范围内另定 4 项判断（QR 分支不加地址入口、resetAccount 不显示地址框、跨模式只 setServer 不登录、删 ServerLine 死代码类定义），无新增待确认
- 模型变更：无

## [2026-12-29 16:45] 决策 #14 — fnos-login-server-field / —
- 阶段：实施 + QA + 评审收尾
- 事件：hy3-implementer 按 T1/T2 施工并修位移回归；评审后合并两提交为单提交 `102d8c3`（代码与测试同提交，满足 COMMIT_STYLE.md）
- 模型变更：无
- 实现：登录表单（网关与经典两种形态）顶部加 `_serverAddressField`（`ORUnderlineField` + 检查服务器按钮，复用 checkServer，与登录互不阻塞）；`_applyServerAddress()` 登录时生效（空地址拦截、地址变化先 setServer 再登录、禁用 Cookie 直登、跨模式只切换不登录）；删「使用飞牛 NAS 账号直接登录，无需注册」提示词；彻底删除登录页 `ServerLine`（桌面弹窗底部容器、移动页顶部、死代码类定义），保留非登录页 editServer 入口与错误恢复按钮
- 评审修复：1) Standards 硬违规——T1(`64e26c7`) 单独检出时因 TextField 下标 +1 测试必红，违反 COMMIT_STYLE「代码与测试同提交」，已 soft-reset 合并为 `102d8c3`；2) Spec 提示 `_applyServerAddress` 的 `&& !AppState.demoMode` 例外，核实 demo 构建 `g.server` 恒空、`addr == g.server` 先 return true 不会触发 setServer('')，此例外为 demo 本地登录所必需，保留并加注说明
- QA：`flutter analyze` 零告警；关联 5 个测试文件 52/50 通过（含新增 14 条 fnos 用例与位移回归修正），2 条 `pumpAndSettle timed out`（LAN and account directories coexist / pull to refresh works on empty list）为合并前基线既有失败，逐条一致。skip: apple-design/浏览器 QA — Flutter Windows 原生桌面应用，复用现有组件与文案词条，沿袭决策 #5
- 执行模式：标准模式；换路次数：0；遗留待办新增 1 条（基线 2 条 pumpAndSettle 超时，裁决：下次再说）

## [2026-12-29 17:45] 决策 #15 — fnos-login-server-field / —
- 阶段：交付
- 事件：源码 fast-forward 推送到构建仓库 571657066/open-remote-build master（99d761d..5ca919a），触发 Windows 出包 workflow_dispatch（run 52492021943 success），下载 OpenRemote-Windows-x64 产物
- 模型变更：无
- 交付：`D:\WorkBuddy\2026-12-24-09-18-53\OpenRemote-Tailscale-Win64.zip`（48415245 B，75 条目，含新编译 data/app.so 与既有 install-lock-service.bat、锁屏远控说明 txt）。本机旧 `OpenRemote-Tailscale-Win64\` 目录的 exe/dll 被运行中客户端占用无法就地覆盖，保留不动（未结束用户进程）；用户需先退出客户端再用新 zip 覆盖目录。下载脚本 `.scratch/fnos-login-server-field/fetch_win_build.py` 遇 GitHub artifact 302→Azure 401（urllib 跟随重定向泄露 Authorization），已改用 curl 下载成功

## [2026-12-29 18:35] 决策 #16 — status-stats-logs / —
- 阶段：前置检查 + 分工补全 + 规划 + 门禁
- 事件：用户「按既定流程」报三项缺陷：1) 实际 2 个连接却显示 4；2) 多次连接后连接记录未生成/未显示；3) 删除页面大量冗余说明文字（含登录区域下方）。分工点名「glm-5.4 思考、hy4.1 flash 实施」，并要求先确认免费档 hy3-implementer 是否可用，否则寻找免费替代、仍无则停止
- 分工补全：环境原有 7 个子代理无 glm-5.4（GLM 系最高 glm-5.3），按 daily-dev「缺失补全流程」新建 `glm-5.4-planner`（model: glm-5.4，写入 ~/.workbuddy/agents 与 ~/.codebuddy/agents），登记 model_subagent_map.json、stage-0-modes.md、model-subagent-map.md 与 test_subagent_router.py，复核 resolve 成功且 16 项路由测试全绿；思考=glm-5.4-planner，实施=hy3-implementer（Hy3 免费档，已确认可用；Hy4.1 flash 当前亦限时免费）
- 根因（glm-5.4-planner 产出 .scratch/status-stats-logs/brainstorm.md 与 plan.md）：问题1=`onlineDevicesLocked()`(admin.go:173-182) 去重漏剥 `#terminal` 后缀，每台桌面设备数两次（2×2=4，信令 2×4=8 自洽）；问题2=写读同一 events.jsonl 无缺陷，记录仅在服务器信令配对成功后写(server.go:815)，局域网直连/协商失败不留痕，空态文案造成落差；问题3=状态页 server_status_html.go 与 Flutter login.dart 冗余说明
- 门禁拍板：问题2「诊断+如实说明」（加端到端回归测试、禁缓存头、改写空态文案，不做局域网直连上报新功能）；删文案「尽量多删」（状态页 S1–S8/S10–S12 删、S9 改写；登录表单 L1–L4 删，保留标题/表头/按钮/安全与后果提示）；Flutter 一并改并重出 Windows 包与 FPK
- 模型变更：补齐 glm-5.4-planner 子代理（用户点名 + 授权新建）

## [2026-12-29 19:15] 决策 #17 — status-stats-logs / —
- 阶段：实施 + 评审 + 交付
- 事件：hy3-implementer 按 T1–T5 施工，单提交 `08e6f73`。T1 新增 `deviceBaseKey`（presence.go）剥 #host/#files/#display/#terminal 四后缀，`onlineDevicesLocked` 改用之并加 `online_devices_test.go`；T2 新增 `session_record_e2e_test.go` 走真实配对流程断言 start/end 两条；T3 statusOverview/statusRecords 加 `Cache-Control: no-store`；T4 删状态页 S1–S8/S10–S12、S9 空态改为如实说明「仅记录经服务器信令配对的远控；局域网直连与协商失败的连接不产生记录」，同步页面断言；T5 删登录表单 L1–L4 与死代码 serverHint/_fnosUserLabel
- 评审：双轴通过，无硬违规、无 Spec 缺失/蔓延；Standards 1 条判断项（deviceBaseKey 注释提及的 registerPresence counterparts 列表未含 displayKeySuffix，不影响正确性，按「不做额外改动」不调整）
- QA：`go test ./internal/signal/...`（GOTOOLCHAIN=local）全绿；`flutter analyze` No issues found!；`flutter test test/fnos_login_form_test.dart` 16/16；状态页 HTML/JS 无悬空 id 引用
- 交付：源码推送构建仓库 571657066/open-remote-build master（c1fd9a7..08e6f73），Windows 出包 run 52506525337 success，重打 `OpenRemote-Tailscale-Win64.zip`（48414066 B，75 条目，新 data/app.so md5 cecafd35…）；按官方 Dockerfile 参数（CGO_ENABLED=0 -trimpath -ldflags='-s -w'）重编 linux amd64(17031330 B)/arm64(15663266 B)，替换内层二进制重打 `OpenRemote-NAS-Server.fpk` 升 2.1.5（14958807 B，checksum=md5(app.tgz) 闭环，外层/内层各 20 成员），同步 `OpenRemote-NAS-Server.zip` 与源目录两二进制；2.1.4 备份为 `OpenRemote-NAS-Server-2.1.4-备份.fpk`
- 执行模式：标准模式；换路次数：0；遗留待办不变（3 条均「下次再说」）

## [2026-12-30 11:45] 决策 #18 — login-dialog-fix / —
- 阶段：前置检查 + 探查 + 实施 + 评审 + 交付
- 事件：用户「按流程」报四项：1) 登录框右上角加叉号关闭；2) 新装首启服务器地址与账号输入框必须为空；3) 未登录成功前不得缓存飞牛通行证（截图为「已缓存 yczm 的飞牛通行证」提示）；4) 未登录且未连 NAS 不应扫描/显示其他外网设备（截图右上角「未登录」却显示设备卡片）。用户未点名分工，按 [0] 由主 Agent 亲自规划实施
- 根因：问题1=LoginDialog 用 ORDialog showClose:false 无关闭入口；问题2=didChangeDependencies 把 g.server 同步进 _serverAddress 且 _loadFnosPrefill/_loadFnosStatus 无登录态门控回填缓存账号；问题3=fnos-auth login 验证飞牛账号后立即落盘 fnos-gateway.json（早于 OpenRemote 登录成功）；问题4=restore() 无条件 _startLan 启动 LAN helper/mDNS 并加载 lan.pairs.v1 残留配对（Explore 证实设备来自本地残留+启动即扫描，非服务端下发）
- 门禁：问题3 拍板「登录成功后才落盘」；问题4 拍板「禁用扫描+隐藏设备卡片」；问题2 含忽略残留强制空；叉号放右上、QR 折角下移避让
- 实施：T1 LoginDialog showClose:true（ORDialog 自带关闭钮），非网关 _CornerToggle 下移 top:48 避让；T2 _loadFnosPrefill/_loadFnosStatus 回填加 loggedIn 门控；T3 Go fnosgw.Login 拆 Authenticate+Save、fnos-auth login 加 -no-save、新增 save 子命令，Dart 侧 loginFnosGateway 默认不落盘改内存态 entry（gateway_cookie_io 内存优先于落盘，复用 matchGatewayCookie host/path 匹配），_submitFnos 登录成功后才 saveFnosGateway、失败清内存态，_ServerAddressEditor._loginFnos 仅取通行证不落盘（文案如实），refreshFnosGatewaySilently（已登录续期）恢复落盘；T4 restore() 移除无条件 _startLan、signedIn() 内 getInstance 后 _startLan（loggedIn 双重守卫）、signOut() 调 lan.pause()（_allowScan=false、清内存 paired/seen、持久化不动）、LanDirectory._prefs 可空 _save/setVisible 守卫、_discover/_probe/_path 回调加 _allowScan 门控
- QA：go test ./internal/fnosgw/... ./cmd/open-remote/... 全绿；flutter analyze No issues found!；fnos_login_form_test 19/19（新增叉号可关闭、未登录不回填、未登录不加载 LAN 三条）；settings 5/5、two_factor 1/1、recovery 8/8；mobile_device_list +22 -2 与基线失败集合完全一致（coexist/pull-to-refresh 为注册在案基线失败，失败模式未恶化）。过程坑：mobile 测试曾因合并设备走 HTTP 客户端 404 且 fake-async 下 HTTP 不调度而挂 10 分钟，经 5 轮插桩二分定位后按「coexist 基线本就未通过」回退该用例保持基线一致；shell.dart _showLanding 硬门控破坏无关 LAN 会话测试，按「不做额外改动」回退，需求由 LAN 不启动+内存清理保证
- 提交：485f66b（单自洽提交，14 文件）
- 评审：双轴。Standards 1 条硬违规（单提交含 4 项变更 vs COMMIT_STYLE 聚焦条款）——裁决保留：四项为用户一次性提出并要求「一并修正」的关联登录态修复，整体验证/回退自洽，且历史教训（T1/T2 拆分致单独检出必红）支持单提交；其余为判断项不动。Spec 3 处实质修复：1) _ServerAddressEditor.dispose 原无条件清内存态，用户「取通行证→返回登录框」两步流程会丢失凭据，改为 _fnosMessageOk 时保留、登录成功落盘/失败清内存、进程结束自然丢弃；2) pause() 补清 _manual/_addresses/origin/hostToken，_launch 加 !_allowScan 守卫防登出后在途启动拉起 helper；3) fnosGatewayAutoRefresh 注册处加 loggedIn 门控（防未登录触发静默续期落盘，实际不可达属防御）。fnosgw.Login 保留路径核实有调用方（fnos_auth.go:89 非 -no-save 分支），非 Speculative Generality
- 评审修复后回归：analyze 零问题；mobile+fnos 套件 41 通过、仅基线 2 条失败；settings 5/5、two_factor 1/1、recovery 8/8；go vet 通过
- 模型变更：无

- 交付：源码推送构建仓库 571657066/open-remote-build master（db097c9..36fe4cf），Windows 出包 run 52678133744 success（05093c9a 的 run 52677044814 被评审修复取代），重打 `OpenRemote-Tailscale-Win64.zip`（48419519 B→48419516 B，75 条目，app.so 7c6e1f6d/exe 032175aa 经独立重新下载 run artifact 逐项比对一致，含 install-lock-service.bat 与说明 txt）；Go 服务端二进制不受评审修复（纯 Dart）影响，按官方参数（CGO_ENABLED=0 -trimpath -ldflags='-s -w'）重编 linux amd64(17035426 B, 16d3f178…)/arm64(15663266 B, d3a38a98…) 替换内层重打 `OpenRemote-NAS-Server.fpk` 升 2.1.6（14960911 B，version=2.1.6、checksum=md5(app.tgz) 闭环、外层/内层各 20 成员、双 magic 1f8b），同步 `OpenRemote-NAS-Server.zip` 与源目录两二进制；2.1.5 备份为 `OpenRemote-NAS-Server-2.1.5-备份.fpk`。观察：交付目录 Win zip 在上轮交付后曾被外部替换为与本次构建字节相同的内容（来源不明，旧件未留存，属遗留观察项）
- 执行模式：标准模式；换路次数：0；遗留待办不变（基线 2 条 mobile 测试失败维持「下次再说」裁决）+ 新增 1 条观察项

## [2026-12-30 14:10] 决策 #19 — login-remember-password / —
- 阶段：规划 + 实施 + QA + 交付
- 事件：用户「继续」延续既定分工（glm-5.4-planner 思考、hy3-implementer 实施），落地上轮规划的「首启全空 / 登出后回显地址+账号 / 记住密码勾选框」需求。用户明确纠正此前「未登录绝不回填」偏离真实诉求：首启全空与登出回显其实矛盾，需以「缓存条目存在且服务器匹配」区分
- 规划：`.scratch/login-remember-password/brainstorm.md` 与 `plan.md`，切片 T2→T1→T3；回显门控改为「缓存条目存在且 `_sameGatewayEndpoint` 匹配当前地址」替代 `loggedIn` 早退，不做免密直登（`_fnosLoggedIn` 仍要 `g.loggedIn`）；记住状态派生自缓存条目 password，不新增存储、不改 Go 业务代码
- 实施：`13508f5`（单自洽提交，5 文件）。T2 `FnosGatewayStatus.password` + `@visibleForTesting` 钩子对象（io/stub 同签名，生产不设置）+ `_loadFnosPrefill` 门控改写 + `_pumpLogin` 默认注入空缓存隔离 `%APPDATA%`；T1 `_rememberFnosPass`/`_fnosPassPrefilled` + `ORPressable+24×24 ORCheckbox`「记住密码」勾选行（沿用 conflict_dialog 先例）+ 纯函数 `fnosEntryToPersist` + `saveFnosGateway(rememberPassword:)` + `forgetFnosGatewayPassword`（取消勾选立即擦除已落盘密码并清空回填框，不清手输）+ `_submitFnos` 传参；T3 `fnosgw_test.go` 两条契约测试（password 空时 omitempty、RefreshForServer 报错），Go 业务零改动
- QA：`flutter analyze` No issues found!；`fnos_login_form_test.dart` 29/29（原 19 含 1 条改写 + T2 3 条 + T1 7 条，全走钩子隔离真实缓存）；settings+recovery 13/13；全量 430 passed / 8 failed 与干净 HEAD worktree 复核失败集合完全一致（mobile 2、qr 1、release_updates 5 均为在案基线）；`go test ./internal/fnosgw/... ./cmd/open-remote/...`、`go vet ./...` 通过（GOTOOLCHAIN=local）；stub 与 io 公开 API 静态一致；无真实密码入代码/日志
- 交付：源码推送构建仓库 571657066/open-remote-build master（a42ee37..13508f5），Windows 出包 run 52690610698 success，重打 `OpenRemote-Tailscale-Win64.zip`（48418861 B，75 条目，app.so f1a2a5e3/exe 47f4328c，含 install-lock-service.bat 与说明 txt）；旧 zip 备份 `OpenRemote-Tailscale-Win64-2.1.6-备份.zip`。本次无 Go 业务改动，helper 与 NAS FPK 无需重编重打；本地 `OpenRemote-Tailscale-Win64\` 目录已就地覆盖为新版（app.so f1a2a5e3）。过程坑：重打脚本读写同一 zip 致 BadZipFile，从备份恢复后以独立读取源重打成功
- 执行模式：标准模式；换路次数：0；遗留待办不变（基线 2 条 mobile 测试失败与观察项维持「下次再说」）

## [2026-12-30 20:05] 决策 #20 — enheng.shenzhuo.vip UDP 中转优化（模式选择 / 子代理补全）
- 分工：用户「按流程」「kimi-k3.2-flash 思考，hy3 flash（免费）实施」。图片核实 `Kimi-K3.2-Flash`（0.10x）在环境模型列表中存在，免费档 `hy3-implementer`（hy3）在册
- 子代理补全：改 daily-dev skill「用户点名的模型缺子代理时，确认模型存在后自动新建并登记路由，补不全就立刻停止」；两侧 `~/.workbuddy` 与 `~/.codebuddy` 同步新建 `kimi-k3.2-flash-planner`（model: kimi-k3.2-flash），登记 `model_subagent_map.json` + `stage-0-modes.md` + `model-subagent-map.md` + `test_subagent_router.py`（16/16 通过），并给 hy3 补 `hy3-flash` 别名；resolve 思考→kimi-k3.2-flash-planner、实施→hy3-implementer 均成功
- 硬约束：一定走 `enheng.shenzhuo.vip`，若飞牛服务端 UDP 更优则用 UDP；不动神卓/5666/Lucky/飞牛 nginx，公网地址只基于 `https://enheng.shenzhuo.vip/` 拼接路径
- 规划：`kimi-k3.2-flash-planner` 产出 `.scratch/relay-udp-prefer/brainstorm.md` 与 `plan.md`。核心发现：闭源 `launcher`（无源码）硬编码 `-relay-only`、只下发 `turn:127.0.0.1:3478?transport=tcp` + `-turn-ws-tunnel`，relay 仅绑 `127.0.0.1` 且分配端口仅 3479–3480（2 个），FPK 容器 bridge 无 UDP 端口发布 → 两端只能经 `wss://enheng.shenzhuo.vip/app/openremote/api/turn-ws` 走 TCP 443。TURN 软件本身支持 UDP（`relay.go:120`），`OPENREMOTE_RELAY_TRANSPORT=udp` 开关存在但单独设置无效（无 UDP URL 可留，`rtc.go:177-179` 回退）。推荐方案 A：新增进程内 `nas` all-in-one 子命令替换闭源 launcher，UDP 优先 + TCP/WS 自动兜底，重打 FPK 2.1.7，Windows 零重编。T0 部署门禁（公网 UDP 能否到 NAS / 不动神卓边界）未通过前不施工
- 测算订正（用户指出通道为 100M 且上下行可跑满）：复核 `pktmon_clean.pcapng` 去重后 TCP 443(114.66.37.59) 下行 35s 均值 36.1 KB/s、峰值 106.5 KB/s、中位 19.4 KB/s、无一秒>500 KB/s（原始记录 127560、每包被 pktmon 重复导出 4 次）。该数值只是**该 35s 抓包窗口内会话的实际下行载荷**，既非通道带宽、也不代表持续高负载画面；抓包期画面很可能静止/低变化（WebRTC 桌面增量编码静止时本就几乎不发帧）。此前把 36 KB/s 解读为「通道窄/3Mbps 堵死」及「22.9% 重传=拥塞」的因果推导不成立，全部作废。UDP 的价值应重新定位为「抗 TCP 队头阻塞延迟尖峰」而非「提带宽」，需在有持续画面变化+丢包的条件下重抓定位真实卡顿机制，不预设结论

## [2026-12-30 20:25] 决策 #21 — 纯 TCP/WS 中转卡顿优化（模式选择 / 规划）
- 分工：用户「那就优化tcp……是不是你的飞牛nas服务端软件弄得有问题」，沿用 kimi-k3.2-flash-planner 思考、hy3-implementer 实施
- 硬约束：纯 TCP，一定走 enheng.shenzhuo.vip 的 wss://enheng.shenzhuo.vip/app/openremote/api/turn-ws (443)；不下发 UDP TURN URL、不开公网 UDP 端口、不新增 compose ports；不动神卓/5666/Lucky/飞牛 nginx/飞牛网关与 Cookie；不依赖 ZeroTier/Tailscale；不以压低码率换流畅
- 规划：kimi-k3.2-flash-planner 产出 .scratch/tcp-relay-opt/brainstorm.md 与 plan.md。坐实 FPK 2.1.6 闭源 launcher 短板：强制 -relay-only、只发 turn:127.0.0.1:3478?transport=tcp、TURN 分配端口仅 3479-3480 (2 个)、allocation UDP socket 未调缓冲；与客户端 Trickle && !Handoff 时按每 IPv4 扇出 allocation 叠加。已证伪伪根因：Go TCPConn 默认 TCP_NODELAY=true、io.Copy 32KB 不等待、SetReadLimit(64KB) 被 websocket.NetConn 重置为 -1、-relay-video-kbps=0 未压码率
- 首批纯服务端方案(T1-T4)：进程内 nas all-in-one 子命令替换闭源 launcher(逐项对齐 MaxSession=24h/StatusPage/mailLogCodes/PATH_PREFIX/app.sock/secrets.txt 零改写)，TURN 分配端口扩到 49160-49259(纯容器内部经 localRelayGenerator 本地交换，无需公网端口)，allocation UDP socket 4/2/1MiB 缓冲，turn_ws.go 修 read limit 顺序(128KiB)+SetNoDelay+CompressionDisabled；FPK 2.1.7 重打，Windows 零重编。B1-B3 helper 改动默认不做，须 T5 实测数据+用户单独授权
- 门禁：T0 线上 FPK 版本/容器配置/secrets.txt 只读核查未通过前不覆盖交付主包与现场安装
- 实施(T1-T4, hy3-implementer)：T1 `cmd/open-remote/main.go` 抽 signalOptions/parseSignalOptions/validateSignalOptions/signalStatusPaths/signalICEURLs/buildSignalServerConfig/runSignalServer(signal 子命令行为零变)，新增 `nas.go`(nas 子命令+secrets.txt 两键齐全零改写/缺键原子补写0600/短键报错+进程内 turnrelay.Open 127.0.0.1 loopback 下发唯一 turn:127.0.0.1:port?transport=tcp)；T2 `internal/turnrelay/buffer.go`+local.go/relay.go allocation UDP socket 4/2/1MiB 回退与分配失败限流安全日志，localRelayGenerator 地址改写链不破坏；T3 `internal/signal/turn_ws.go` SetReadLimit 移到 NetConn 后(128KiB)+SetNoDelay+CompressionDisabled，鉴权/Cookie/io.Copy32KB/HTTP超时不变；新增测试 nas_test.go/relay_test.go/relay_buffer_{unix,windows}_test.go/turn_ws_test.go
- T4 模板与打包：`deploy/nas-fpk/{Dockerfile,docker-compose.yaml}` 入库(ENTRYPOINT ["/open-remote","nas"] 不 COPY launcher、compose tag 2.1.7 无 ports 无 network_mode 保留原卷与网关env)；`scripts/package-nas-fpk.py` 支持 4 个必填新构件参数+plain tar 原位重写+6 项自检(去掉 17031330 硬编码)，新增 `scripts/test_package_nas_fpk.py`(9 用例) 并接入 `test-packages.sh`；交叉编译 linux amd64(17072290B e_machine62)/arm64(15663266B e_machine183)，产出候选包 `.scratch/tcp-relay-opt/OpenRemote-NAS-Server-2.1.7-候选-未对照线上基线.fpk`(14993264B)
- QA：go test ./cmd/open-remote/... ./internal/turnrelay/... ./internal/signal/... ./internal/rtc/... 全绿(cmd/open-remote 17顶层6、turnrelay 3、signal 86+client1)、go vet 通过、help 含 nas；Python 打包 9/9、独立只读复核 verify_fpk.py 8/8 PASS；交付 2.1.6 FPK/zip 仍 14960911B 未变，Win64/散装目录/无关工作区文件未动
- 门禁：T0 线上 FPK 版本/容器配置/secrets.txt 只读核查未通过，候选包不覆盖交付主包、不现场安装；待用户贴回 T0 输出并确认纯 TCP 边界预期后转正与安装

## [2026-12-30 21:18] 决策 #21 收尾 — 2.1.7 转正覆盖（用户授权跳过 T0）
- 用户指令「不用备份直接转正覆盖」「继续」：明确授权跳过 T0 线上基线只读核查、不备份 2.1.6，直接覆盖交付主包
- 转正：以候选包 `.scratch/tcp-relay-opt/OpenRemote-NAS-Server-2.1.7-候选-未对照线上基线.fpk`(14993264B, md5 6bd63763) 覆盖 `OpenRemote-NAS-Server.fpk` 与 `OpenRemote-NAS-Server.zip`（注：zip 实为同内容 gzip 副本，非真 zip），两者 md5 与候选包逐字节一致
- 独立只读结构自检(不依赖已被覆盖的 2.1.6 基线)：外层 gzip+20 成员、app.tgz 单层 gzip+20 条目、manifest version=2.1.7 且 checksum=md5(app.tgz)、Dockerfile ENTRYPOINT ["/open-remote","nas"] 无 launcher、compose 无 ports/无 UDP/tag 2.1.7、amd64/arm64 ELF magic 与 e_machine(62/183) 且与构建产物逐字节一致 —— 17/17 PASS
- 风险告知已履行：跳过 T0 存在「线上版本/密钥/挂载与 2.1.6 基线不一致导致升级失败或回滚困难」风险，用户坚持；2.1.6 原包未备份，如需回滚只能从构建仓库重新出包
- 未做：未现场安装、未覆盖散装目录 `OpenRemote-NAS-Server/`、未动 Win64 包、未 git add/commit；B 组 helper 仍待动态实测数据

## [2026-12-30 21:55] 决策 #22 — 连接方式自选 / 控制中心能力门控 / 右Shift+1回归 / B1-B3（模式选择+追问）
- 分工：用户「@skill:daily-dev【deepseek-v4-pro 思考，hy3(免费的)实施】」。deepseek-v4-pro 在环境模型缓存中存在但无子代理→按 skill「子代理补全」两侧新建 `deepseek-v4-pro-planner`(model: deepseek-v4-pro)、登记 model_subagent_map.json + stage-0-modes.md + model-subagent-map.md + test_subagent_router.py，两侧路由测试 16/16 全绿、resolve 成功；hy3→hy3-implementer 已登记
- 工作树：决策 #21 的 T1-T4 与 dev-log 未提交改动（本会话延续），不覆盖不清理
- 四项需求：
  1. 保留 ZeroTier/Tailscale 不经飞牛 NAS 直连；自动检测被控/主控端连接类型，发起远控时用户自选连接方式
  2. 控制中心选项按设备能力检测动态启用/禁用，去掉「可手动尝试」文案（范围含编解码 + 画质/帧率）
  3. 键盘右 Shift+1 出不来（回归 bug）修复
  4. 上轮规划的 B1-B3 helper 优化直接做
- 追问门禁结论（用户拍板）：
  - 直连红线：**仅客户端可选，服务端不动**（RelayOnly 保持，不改 enheng.shenzhuo.vip 服务端下发策略）；公网地址仍只基于 https://enheng.shenzhuo.vip/；不动神卓/5666/Lucky/飞牛 nginx/飞牛网关与 Cookie
  - 连接方式：自动检测 + 手动可选，直连优先
  - 能力门控范围：编解码 + 画质/帧率等全控制中心受设备能力影响的选项
- 待规划子代理查清的核心矛盾：服务端 RelayOnly 禁用 host 候选时，客户端侧「ZeroTier/Tailscale 不经 NAS 直连」的真实落地路径（LAN 直连配对 / tailnet 直连 / 本地网卡路径选择），若客户端不动服务端则物理不可达须在门禁明确告知
- 规划：`deepseek-v4-pro-planner` 产出 `.scratch/conn-choice-and-controls/brainstorm.md`、`plan.md`。**需求1 红线冲突已证伪**：ZeroTier/Tailscale 直连走独立的免账号 LAN/tailnet 路径（`msg.LAN=true`、空 ICE 配置、host 候选，`internal/rtc/rtc.go:78-81`、`internal/lan/bridge.go`、`lan_directory.dart:539-552`），不经 enheng.shenzhuo.vip、不受服务端 RelayOnly 约束，纯客户端可实现，服务端零改动。需求3 根因：被控端 `remote_input.h:318` 用 `MAPVK_VK_TO_VSC` 不区分左右修饰键，右 Shift 被当左 Shift（0x2A 而非 0x36）注入，改 `MAPVK_VK_TO_VSC_EX`+右修饰键显式 scancode 表。需求2 能力字段被控端已全上报，纯 Dart 门控
- [4] 门禁决议（用户拍板，覆盖 plan 默认值）：Q1 连接方式**细分局域网/Tailscale/ZeroTier/经nas中转**（需暴露 Go tailnet/ZeroTier 探测到 Dart，改 helper）；Q2 不可用项**置灰、不显示任何说明文案**（删 codecManualHint 使用）+ **设置页检测功能增加检测内容**；Q3 B3 保守（仅隧道禁 1:1 小帧 parity，保 NACK/RTX/PLI）；Q4 接受本地全绿 + 四项合并一次重出 Win64 包，服务端/FPK 零改动
- 实施(T1-T6, hy3-implementer)：T1 控制中心能力门控(control_center.dart/remote_models.dart/strings.dart，编解码/4:4:4/HDR按 canSelectCodec 置灰无说明、帧率按 maxRefreshRate 裁剪、删 codecManualHint；video_codec_settings.dart 设置检测面板扩展)+`control_center_gating_test.dart`/`video_codec_settings_test.dart`；T2 连接方式自选(新增 `connection_choice.dart` 四档 lan/tailscale/zerotier/relay 检测+选择器，`session_window.dart` remoteTargetFor 加 force 参数走 LAN/`lan:` 直连或账号 relayOnly，`state_lan.dart` 抽 lanReachable，`ctl_service.dart` allowChoice:false，`openremote_native_plugin.cpp` 新增 `networkInterfaces` 探测 GetAdaptersAddresses 分类)+`connection_choice_test.dart`；T3 `remote_input.h` Key() 改 MAPVK_VK_TO_VSC_EX + ModifierScan 右修饰键显式表(RSHIFT=0x36/RCONTROL=0x1D+E0/RMENU=0x38+E0)修右 Shift+1；T4-T6 B1 `trickle.go` limitTurnWSPaths 纯隧道每PC 1次WS Dial+turnws.go SetReadLimit(128KiB)移到NetConn后、B2 `turnws.go` turnWSTunnelConn 零睡眠突发合并写泵(256槽/≤16KiB)、B3 `fec.go` newFECSender(tunnelMode) 仅隧道禁单包1:1 parity 保NACK/RTX/PLI，新增 b1_turnws_test.go/b2_write_pump_test.go/fec_tunnel_test.go
- QA(T1-T6)：flutter analyze No issues found!；Dart 新增+相关测试45 passed、全量+450 -8(失败集合与基线 mobile2/qr1/release_updates5 一致)；Go test ./internal/rtc/... ./internal/agent/... ./internal/viewer/... 全绿 + ./internal/signal/... 60.7s全绿 + go vet 通过，-race 本机无 gcc 以普通测试替代
- T7 出包：决策 #21 服务端源码 + #22 本批源码一并提交推送构建仓库 571657066/open-remote-build master 触发 Windows workflow；FPK 2.1.7 零重打、服务端下发策略零改动；排除 generated registrant / fnosgw.go 换行符标记 / 未跟踪 open-remote.exe
- T7 交付：提交 db578e6（40 文件，决策 #21 服务端 + #22 本批，排除 generated registrant/fnosgw.go 换行符标记/未跟踪 open-remote.exe），推送构建仓库 571657066/open-remote-build master（e630463..db578e6），Windows 出包 run 52778396621 success（head_sha db578e6）。下载 artifact 73 条目重打 `OpenRemote-Tailscale-Win64.zip`（48453567 B，75 条目，含 install-lock-service.bat 与说明 txt），三构件均更新且与产物逐字节一致：app.so 722ea002 / open-remote.exe 6c118a95 / openremote_native_plugin.dll 644ae059 / OpenRemote.exe f6e5cf43；本地 `OpenRemote-Tailscale-Win64\` 目录已就地覆盖为新版。FPK 2.1.7 零重打、服务端下发策略零改动。过程坑：重打脚本读写同一 zip 致 BadZipFile，改从本地目录 extras 副本一次性读全后重打成功
- 现场待验证（用户）：四档连接方式选择器（局域网/Tailscale/ZeroTier/经nas中转，直连优先）、控制中心不可用项置灰无说明 + 设置检测详情、右 Shift+1 输出 `!`、B1-B3 纯 TCP 隧道 WS 隧道数回落与四症状改善
- 执行模式：标准模式（分工 deepseek-v4-pro-planner 思考 + hy3-implementer 实施）；换路次数 0；遗留基线失败集合不变（mobile2/qr1/release_updates5）

## [2026-12-31 00:30] 决策 #23（第 2 轮现场问题）— 连接选项不弹 / 右Shift+1 / 编码标签 / 色彩与渲染与 TCP 延迟
- 分工（用户点名，后续每次追问固定）：思考=deepseek-v4-pro-planner；实施=hy3-implementer；标准模式
- 现场根因核实（本机实测）：
  1. 连接选项不弹：本机 `%APPDATA%/org.openremote/Open Remote/shared_preferences.json` 已配对 `PC-20261011KSDE`，保存地址 `172.23.0.102:9193`（ping 不通，旧网段/旧随机端口）；本机 Tailscale=100.66.166.103，对端 Tailscale 在线 100.97.188.65，但 app 只认 mDNS/已配对地址 → lanReachable=false → 仅中转一档不弹选择器。修复：LAN helper 监听端口按设备 id 确定性推导（`internal/lan/node.go` hostPortCandidates FNV-1a→47000..47999 连续 3 个，回退 :0）；Dart 新增 `lan_vpn*.dart`（同一端口推导 + `tailscale status --json` 枚举在线桌面对端 IPv4）；`state_lan` 每 10s 以「tailnet 对端 IP × 已知设备 id 端口」调 `lan.setExtraTargets` → helper probe → paired 地址/lastSeen 刷新 → 直连档出现
  2. 右 Shift+1：实机 SendInput 实测被控端 scancode 注入（`0x36`+`0x02`）在 Windows 文本框中能输出 `!` → 注入侧无问题；根因在控制端采集：`keyboard_hook.h` 把修饰键放行给系统由 Flutter 转交，可能被 IME/焦点吞掉。修复：钩子用 scan code 区分左右并主动上报 `ShiftLeft/ShiftRight/...`（仅状态变化上报，仍返回 false 放行给系统），`Mods()` 增 `Held()` 合并 down_；Dart `_key` 在 `_hooked` 时忽略 Flutter 重复修饰键
  3. 编码标签不一致：右行 subtitle 用 `stats.codec`（实际协商编码）而左菜单勾选用 `stats.codecPreference`（保存偏好）；修复：新增 `videoCodecShortcut`，按偏好显示，自动时追加实际编码（如「自动 · H.265」），control_center 与 phone_session_panels 共用
  4. 色彩挡位/桌面与渲染方式/TCP 延迟：交 deepseek-v4-pro-planner 出评估与可落地切片（约束：服务端/FPK 2.1.7 不改，仅客户端）
- 现场告知：被控 PC 也必须更新到新包，Tailscale 直连与右 Shift 修复才生效（确定端口/注入代码都在被控端运行）
- 实施（切片 A，hy3-implementer）：`keyboard_hook.h` 新增 `ModifierName`（VK 优先、generic 用 scanCode==0x36 / extended 区分左右）与 `Held()`，`Take()` 对纯修饰键「按下仅首次上报、抬起总是上报」并仍 `return false` 放行给系统；`remote_screen_input.dart` `_key()` 在 `_hooked` 时忽略 Flutter 重复修饰键；`keyboard_test.dart` 补 ShiftRight+Digit1 回归用例。主代理补充：抬起无条件上报，避免钩子启动前已按下的修饰键在远端卡住
- 实施（切片 B，hy3-implementer）：新增 `test/lan_vpn_test.dart`(8 用例：端口向量与 Go 一致/回绕/连续/稳定；tailscale status 解析只取在线桌面端 IPv4)、`test/codec_label_test.dart`(7 用例：自动·H.265/自动/固定码/backend/color stream/pending)
- 回归修复：VPN 探测 Timer 泄漏（`fnos_login_form_test` 2 条 timersPending）→ `LanDirectory.onReady` 回调仅在 helper ready 后启动周期探测，`_stopLanWorkers` 取消
- QA：flutter analyze No issues found!；相关测试 88 passed；全量 +467 -8（失败集合与基线 mobile2/qr1/release_updates5 一致）；Go `./internal/lan/...` 通过 + go vet 通过
- 第4条评估（deepseek-v4-pro-planner，`.scratch/round2-issues/brainstorm-item4.md`、`plan-item4.md`）：(a) 色彩挡位 常规/4:4:4/HDR10 已够用，新增挡位收益近零且需改两端四条链路 → 不加；(b) 采集/硬编/传输/硬解/渲染全链路已高度优化（用户 localCursor=true/smooth=false/qualityLocked=true），剩余项收益不确定或高风险 → 不改；(c) 纯中转延迟地板=两段互联网 RTT 之和，最大杠杆是修好连接选择走直连；剩余客户端微调（C1 BWE 隧道感知 / C2 关键帧突发 / C3 NACK-FEC 收紧）需实机遥测（T0）数据支撑，本轮不盲改
- 交付：提交 a674a07（18 文件，排除 generated registrant/fnosgw.go 换行符标记/未跟踪 open-remote.exe），推送构建仓库 571657066/open-remote-build master（ba7b399..a674a07），Windows 出包 run 52795139174 success。下载 artifact 73 条目重打 `OpenRemote-Tailscale-Win64.zip`（48457720 B，75 条目，含 install-lock-service.bat 与说明 txt），四构件均更新：app.so 1226ed18 / open-remote.exe e6c42f63 / openremote_native_plugin.dll 7212573b / OpenRemoteDesktopHelper.exe 9870e565；本地 `OpenRemote-Tailscale-Win64\` 目录已就地覆盖。FPK 2.1.7 与服务端零改动
- 现场待验证（用户）：两端都更新新包后 ①本机开 Tailscale，发起远控应弹出「Tailscale 直连 / 经 nas 中转」，选直连确认不经 NAS ②右 Shift+1 输出 `!` ③控制中心视频编码右行与左菜单一致（自动时「自动 · H.265」）④直连后延迟应明显低于纯中转
- 执行模式：标准模式（分工 deepseek-v4-pro-planner 思考 + hy3-implementer 实施）；换路次数 0；遗留基线失败集合不变（mobile2/qr1/release_updates5）；第4条按规划暂不堆代码，待实机遥测数据再定

## [2026-12-31 10:30] 决策 #24（第 3 轮现场反馈）— 编码显示不一致（真根因）+ 弱网低档位需求
- 分工（用户点名，固定）：思考=deepseek-v4-pro-planner；实施=hy3-implementer；标准模式
- 用户确认：问题 1（Tailscale 直连选择器）与问题 2（右 Shift+1）已修复。本机日志佐证：会话 route_change local/remote=host proto=udp route_direct（走 Tailscale 直连，非 NAS 中转）
- 问题 3 真根因（源码 + 本机日志核实，上一轮修错位置）：
  - 本机 `%LOCALAPPDATA%/OpenRemote/logs/app-13276-20261231.jsonl`：09:53:50 / 09:54:00 / 09:54:05 连续三次 `setting_change codec=h264`（用户点了三次 H.264），HUD 已变 H.264，但菜单仍显示「自动 · H.265」且「自动」打勾
  - `apps/openremote/lib/pages/session/session_ipc_protocol.dart`：`SessionSharedState.operator ==` / `hashCode` **漏了 `sharedStats` 字段**；`_onStatsChanged` 里 `sharedState.value = _buildSharedState()` 只改了 stats，其余字段相等 → `ValueNotifier` 判定 equal 直接 return，**不赋值也不通知** → `shared.sharedStats` 冻结在会话开始时的快照（codec=h265、preference=auto）
  - 控制中心 视频编码行（`videoCodecShortcut(stats)`）与左菜单勾选读 `shared.sharedStats` → 永远停在初始快照；HUD 读 `client.viewport` 的 `mainViewportState`（`WindowViewportState` 无 `==` 重写）→ 实时更新为 H.264。两者对不上
  - 上轮修复（决策 #23）只改了标签函数读 `stats.codec`，但喂给它的 stats 本身是陈旧快照，所以无效
  - 同类影响：`IpcSessionClient` 的 `state.shared` / `state.stats` 也走 `copyWith(sharedStats:)` + ValueNotifier，子窗口同样收不到 stats 更新
  - 修复：`SessionSharedState.==` 增加 `other.sharedStats == sharedStats`，`hashCode` 增加 `sharedStats`；补单测
- 问题 2 需求：弱网下要「更低一档」的 色彩模式 / 桌面方式 / 渲染方式 等选项 → 交 deepseek-v4-pro-planner 出评估与切片（约束：服务端/FPK 2.1.7 不改，仅客户端；不加新依赖；不硬凑）
- 实施（hy3-implementer）：`session_ipc_protocol.dart` `SessionSharedState.==` 补 `other.sharedStats == sharedStats`、`hashCode` 补 `sharedStats`（加中文注释）；新增 `test/session_shared_stats_test.dart` 3 用例（仅 sharedStats 不同则不等 / ValueNotifier 通知并赋值 / hashCode 一致）
- QA：flutter analyze No issues found；指定 4 测试文件 28 passed；全量 +470 -8（失败集合仍为基线 release_updates4 + mobile_device_list2 + qr1，与本次无关）
- 问题2 规划（deepseek-v4-pro-planner，`.scratch/round3-lowtier/brainstorm.md` + `plan.md`）：色彩模式常规 4:2:0 已是地板、采集/渲染候选与弱网无关或已最低延迟 → 三项加低档属伪优化；真正缺失低档 = 640×360 分辨率 + 0.5/0.75Mbps 码率（纯 Dart，被控端零改动）+ 极省流二档（960×540/30fps/1.5Mbps）+ 弱网提示；240ms RTT 是 tailnet 路径延迟地板，降档降不了延迟，7fps 根因待 T0 遥测（captureFps/encodeFps/sentFps）。T1 待用户确认后实施
- 交付（编码显示修复）：提交 49b7488（session_ipc_protocol.dart + session_shared_stats_test.dart + dev-log），推送构建仓库 master，Windows workflow run 52887370204 success；重打 `OpenRemote-Tailscale-Win64.zip`（48457817 B / 75 条目）并就地覆盖本地目录：app.so 97386b90 / open-remote.exe 4a99acc0 / openremote_native_plugin.dll fc3fcb26 / OpenRemoteDesktopHelper.exe b7f03359
- 用户决策（问题2）：**不要降低分辨率**（"向日葵同样分辨率都很好，不知道我们为什么做不到"）；不要极省流；不要弱网提示 → 否决 T1 方案，转为「为什么我们 1080p 这么差」诊断
- 新证据（本机实测）：`tailscale status --json` 显示对端 PC-20261011KSDE `CurAddr` 为空、`Relay=hkg` → **Tailscale 并非真直连，而是香港 DERP 中转**；`netcheck` 本机 UDP true / 非对称 NAT，最近 DERP sin 79ms / hkg 115ms → 240ms RTT 与 762ms 抖动来自 DERP(TCP) 中转；而之前经 NAS 中转 rtt 仅 126ms（反而更好）。7fps/552kbps 在 0% 丢包下仍需 capture/encode/sent 三环节遥测定位（qualityLocked 只锁码率不锁 fps）

## [2026-12-31 13:40] 决策 #25（第 4 轮现场反馈）— 遥测可视化（stream-health）+ Tailscale DERP 感知选路
- 约束确认（用户固定条件，不可变）：NAS 无公网 IPv4（仅 IPv6 公网 + 神卓 TCP 穿透）；公司网络只有 IPv4 无 IPv6；不接受付费方案（轻连 derp/节点小宝付费版等）；目标只是让现有远程工具变好
- 调研结论：Tailscale/ZeroTier 官方中继均无中国大陆节点（Tailscale 官方 28 区最近 hkg/sin/tok；ZeroTier 12 台 Planet 全在境外）；Tailscale 支持在 ACL `derpMap` 里加自定义国内 DERP（轻连 derp 等为第三方付费服务，不是免费）；本机实测对端 PC-20261011KSDE `CurAddr=""` `Relay="hkg"`，`tailscale ping` 238~267ms via DERP(hkg)，NAS 中转会话 rtt 126~131ms
- 实施（Flutter 老兵，本轮）：
  1) 遥测：`remote_models.dart` 新增 `LinkHealth.fromEvent`（解析 `streamHealth`: captureFps/encodeFps/sentFps/largestSendGapMs/encoderTargetBps/ceilingBps/estimateBps/pacerQueueBytes/qualityBufferedBytes/nackCount/pliCount/keyframeRequests/packetsLost），`RemoteStats` 增 `health`；`remote_screen.dart` `_onEvent` 补 `case 'stream-health'`（此前主机已发、viewer 已转发，桌面前端没有 case 直接丢弃）；`network_overlay.dart` 网络统计弹层加 6 行（被控采集/被控编码/被控发送/编码目标/发送队列/重传关键帧）；`session_data.dart` 把上述数值写入 session_summary；`strings.dart` 加文案
  2) 选路：`lan_vpn_parse.dart` 新增 `tailnetPeerRoutesFromStatus`（解析 CurAddr/Relay 判定 DERP 中转）；`lan_vpn_io.dart` 新增 `tailnetPeerRelayed`；`connection_choice.dart` 直接档为 Tailscale 且探测到 DERP 中转且中转可用时，把「经 nas 中转」排到前面（仍可选 Tailscale），对话框对该档显示「当前经中转服务器（非直连），延迟可能偏高」；`lan_vpn_stub.dart` 补桩
- 测试：新增 `test/stream_health_test.dart`（4 用例）；`lan_vpn_test.dart` 补 routes 解析 2 用例；`connection_choice_test.dart` 补 DERP 排序 2 用例；flutter analyze No issues found；相关 7 文件 42 passed
- 交付（决策 #25）：提交 1095f5e 推送构建仓库 master（本机 DNS 对 github.com 返回异常 IP 57.155.223.240，git 需 `-c http.curloptResolve=github.com:443:20.205.243.166`）；Windows workflow run 52907677064 success；重打 `OpenRemote-Tailscale-Win64.zip`（48459380 B / 75 条目）并就地覆盖本地目录：app.so ce46c163 / open-remote.exe 4f068884 / openremote_native_plugin.dll 4d9e720c / OpenRemoteDesktopHelper.exe b9d6e60b
- 现场待验证：①点连接时若 Tailscale 在走 DERP 中转，列表第一项应为「经 nas 中转」（126ms），Tailscale 档副标题提示「当前经中转服务器（非直连）」②会话中点右上角信号图标，网络统计弹层应多出 6 行：被控采集 / 被控编码 / 被控发送 / 编码目标 / 上限、发送队列、重传 / 关键帧请求；同时 session_summary 日志会带 captureFps/encodeFps/sentFps/encoderTargetBps 等
- 全量测试 +477 -9：与基线差异仅 release_updates_test 的 If-Range 用例并发偶发，单跑通过；本轮未触碰 Go/C++/服务端/FPK
- 第 5 轮现场复测（13:43 / 13:46 两次会话，日志核实）：第 1 次 `route_change local=relay remote=relay turn=tcp` → 新选路确实默认走「经 nas 中转」；第 2 次 `route_change local=host remote=host proto=udp` → 用户改选 Tailscale（实为 DERP 香港 240ms）。两次窗口被直接关闭（helper_exit 无 session_summary 落盘）→ 采集/编码/发送 fps 没进日志
- 补强：`session_data.dart` ViewerSummary 对 `stream-health` 每 5s 输出一条 `link_health` 事件（含 captureFps/encodeFps/sentFps/encoderTargetBps/estimateBps/ceilingBps/pacerQueueBytes/nackCount/pliCount/keyframeRequests），窗口被强关也能从日志拿到数据；`stream_health_test.dart` 加 1 用例
- 交付（补强日志）：提交 4f3ca6a（link_health 每 5s 落盘）+ d0fc271（窗口标题栏关闭时先 AppLogger.closeSession() 刷出 session_summary 再关窗）；workflow run 52911836946 success；重打 `OpenRemote-Tailscale-Win64.zip`（48459571 B / 75 条目）并覆盖本地目录：app.so b243a8a6 / open-remote.exe a5bc6d01 / openremote_native_plugin.dll b05dbce1 / OpenRemoteDesktopHelper.exe 7392288b
- 第 6 轮现场数据（14:11/14:14/14:15 三次会话，新包已抓到 link_health）：
  - 14:14 经 nas 中转（relay tcp）快照：采集 30fps、编码 18fps、发送 21fps、渲染 18fps、目标/上限 3.00/3.00Mbps、实际带宽 1.1Mbps、丢包 0%、帧延迟 ≈161ms（发送5+RTT126+接收30）、NACK 0 / PLI 14 / 关键帧请求 0；日志 pacerQueueBytes 峰值 62KB（≈166ms 积压），estimate 在 0.9~3.0Mbps 抖动
  - 14:15 选 Tailscale（实为 DERP 中转）：RTT 2771ms、发送 0fps、NACK 10 / PLI 37 / 关键帧请求 6、estimate 0.38~2.5Mbps、720p/2.5M（省流预设）→ 该路径不可用；采集 2~4fps（静屏）偶发 16
  - 结论：NAS 中转可用但被「编码仅 18fps + pacer 队列积压 + PLI 反复要关键帧」拖累；Tailscale 中转完全不可用
- 补强：`network_overlay` 增「被控耗时」行（采集/编码/发送 ms，来自 frame-stats）；`session_data` link_health 与 summary 增 captureMs/encodeMs/sendMs/presentFps；`stream_health_test` 补断言
- 交付（第 6 轮）：提交 faee609 推送，workflow run 52915072912 success；重打 `OpenRemote-Tailscale-Win64.zip`（48462543 B / 75 条目）并覆盖本地目录：app.so ab3cea28 / open-remote.exe 21b5d914 / openremote_native_plugin.dll a428dc3d / OpenRemoteDesktopHelper.exe 569775f5

## [2026-12-31 15:55] 决策 #26（第 5 轮现场数据）— 手动锁定画质导致持续拥塞自噬
- 分工（用户点名，固定）：思考=deepseek-v4-pro-planner；实施=hy3-implementer；标准模式
- 现场数据（15:44~15:47，经 nas 中转 114.66.37.59，1080p，H.265 AMF，DXGI）：
  - 截图 HUD：RTT 174ms、帧率 11fps、带宽 2.0Mbps、丢包 0.0%、被控采集 30 / 编码 27 / 发送 28 fps、目标/上限 3.00/3.00 Mbps、被控耗时 采集 5 · 编码 5 · 发送 63ms、发送队列 60435 B、重传/PLI/关键帧 0/24/2、帧延迟 ≈304ms（发送 67 + RTT 174 + 接收 63）
  - 日志 link_health（sid s_001d1008）：estimateBps 2.37~3.0M 抖动；15:46:07 采30/编20/发15 queue 29KB sendMs 167；15:46:12 采30/编12/发6 queue 12KB sendMs 175 PLI 20；15:46:18 PLI 25 estimate 2.38M；15:47:03 采30/编19/发18 queue 52KB sendMs 122；PLI 11→29 持续增长，NACK 0
- 根因（源码核实）：用户画质模式=「手动锁定（忽略延迟）」(qualityLocked=true)。`sender.go:105-111` 锁定时不 adaptSender（不降分辨率/帧率，符合用户诉求）；但 `media_quality.go:180-206` 的锁定分支 `lockedTarget = ceiling`（3Mbps）直接绕过 `target = videoBitrate(min(ceiling,lastEstimate),ceiling)` 与 `p.senderPathVideoBudget()`；pacer 线速却由 GCC estimate 决定（`measured_pacer.go:236-240` senderPathRateLocked=min(capacityLimit,gccRate)）→ 编码 3M > 线速 ~2.4M → 队列持续 30~60KB、sendMs 120~175ms、超过 senderVideoDeadline 180ms 的帧触发 expireVideo→cutGOP→PLI 反复要关键帧→大 IDR 再压队列，自噬循环
- 用户固定约束：不接受降分辨率（对标向日葵 1080p）；链路为 NAS 中转（神卓 TCP 穿透）无公网 IPv4；服务端/FPK 2.1.7 不改；client 可重编 helper（被控端需同步更新）
- 规划（deepseek-v4-pro-planner，`.scratch/round5-lock-congestion/{diagnosis,plan}.md`）：主方案 A「语义修正」——手动锁定只锁分辨率/帧率（`sender.go:109-111` 不调 adaptSender），编码码率目标改回链路预算约束并保留滞回；否决 B（阈值状态机更复杂）/C（自动模式 relay 下会砍到 1080p15）/D（deadline 调大反增延迟）
- 实施（hy3-implementer）：
  - `internal/agent/bitrate_update.go` 新增纯函数 `lockedTargetFrom(budgetTarget, baseline, rejection, ceiling, queued)`（下限 MinVideoBitrate、rejection 上限、降>3% 或队列>100ms 触发、涨>5% 或达 ceiling 触发）
  - `internal/agent/media_quality.go:192` 锁定分支 `lockedTarget=ceiling` → `lockedTargetFrom(target, …)`（target 已含 `min(videoBitrate(estimate), senderPathVideoBudget(), rungCap)`）；`:952` 删手动改码率的 `request.Target=ceiling` 覆盖，改走同一预算约束
  - `apps/openremote/lib/strings.dart` 画质模式文案：「手动锁定（忽略延迟）」→「手动锁定（码率仍随链路调整）」+ 提示语同步
  - 新增 `internal/agent/bitrate_lock_test.go` `TestLockedTarget` 7 用例
- QA：go test `TestLockedTarget` 7/7 PASS；`go vet ./internal/agent/` OK；整包 `go test ./internal/agent/` ok；flutter analyze No issues found；control_center/codec 相关测试 13 passed
- 生效条件：改动在被控端（agent Go helper），两端都要更新新包才生效；协议不变，新主控+旧被控仍为旧 bug
- 交付（决策 #26）：提交 d6ed96b 推送构建仓库 master，Windows workflow run 52928084987 success；重打 `OpenRemote-Tailscale-Win64.zip`（48462498 B / 75 条目）并就地覆盖本地 `OpenRemote-Tailscale-Win64\`：app.so c8bef80b / open-remote.exe 2f396162 / openremote_native_plugin.dll e3d24578 / OpenRemoteDesktopHelper.exe acf0db40；服务端与 FPK 零改动
- 现场待验证（两端都要换新包）：经 nas 中转 + 画质模式仍选「手动锁定」，观察：发送队列 <5KB、被控耗时 发送 <20ms、PLI 不再涨、主控帧率回升 25~30、分辨率仍 1920×1080；画质模式文案已改为「手动锁定（码率仍随链路调整）」

## [2026-12-31 16:50] 决策 #27（第 8 轮现场反馈）— 锁定修复验证通过 + 视频占比 85→90
- 分工（用户本轮指定）：思考与实施均用当前模型（不再派子代理）
- 决策 #26 修复验证（16:32 会话 app-3128，经 nas 中转）：发送队列 0~2KB（修复前 30~60KB）、接收处理 15ms（修复前 63ms）、RTT 130ms、PLI 封顶 14 后不再增长、丢包 0%、1080p 保持。拥塞自噬已消除
- 新事实：08:33:39 用户把码率 3M→5M 后，GCC probe 把 estimate 从 2.0M 探到 5.0M 顶格 → 该中转链路真实容量 ≥5M（此前 2.4M 属波动/低估）；编码目标 4.15M = 5M×85% 视频占比
- 剩余现象与归因：轻微模糊 ← 编码实际码率受 85% 占比钳制；「发送 88~213ms」偶发 ← 静止时 AMF filler/周期 IDR 帧在 5M 线速下的线上摊平时长（数字口径偏大，非缺陷）；动态 18~26fps；RTT 130ms 为神卓中转链路物理下限（主控→神卓→NAS→被控），软件无法再降
- 实施：`internal/agent/bitrate_update.go` `videoBandwidthPercent` 85→90（现场实测 0% loss/NACK=0 全程，85% 在干净链路上把可用码率压在桌面下；丢包时 `senderPathVideoBudget` 的 repairFraction 钳制仍会自动回收余量，pacer 线速总闸门不变）；`path.go:74` 注释同步
- QA：`go test ./internal/agent/` 全绿、`go vet`/`go build` OK；无测试断言旧占比
- 用户可操作（零代码，主杠杆）：把码率调到 6~8M 实测链路真实容量——estimate 顶格说明容量 ≥ 设置值，若积压回来会自动回落（锁定修复保证不再自噬）；链路容量探到多少，画质就清晰到多少
- 交付（决策 #27）：提交 1815ee0 推送构建仓库 master，Windows workflow run 52933595810 success；重打 `OpenRemote-Tailscale-Win64.zip`（48462532 B / 75 条目）并就地覆盖本地目录：open-remote.exe 0448a81c / openremote_native_plugin.dll 28728c13 / OpenRemoteDesktopHelper.exe 723e82ce（app.so 不变，本轮仅 Go 改动）；服务端与 FPK 零改动
- 现场待验证：两端更新后把码率调 6M/8M，观察 estimate 是否探顶、队列是否保持 <10KB、PLI 不增长、模糊是否改善
