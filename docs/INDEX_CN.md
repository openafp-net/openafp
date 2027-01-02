# OpenAFP 文档索引
> English: [INDEX.md](INDEX.md)

> 本文档是 OpenAFP 文档的**唯一入口**。当前使用指南全部在 `docs/` 顶层。
> 每份使用文档以英文为准，同目录的 `<NAME>_CN.md` 是中文翻译。

## 当前指南（按使用顺序）

| 文档 | 内容 | 什么时候读 |
|---|---|---|
| [快速部署指南](QUICKSTART_CN.md)（[English](QUICKSTART.md)） | 安装命令、`openafp status`、连接你的 Agent、明确的设置命令、`openafp status --check`、升级与卸载 | 安装第一个节点 |
| [把 Agent 连到 OpenAFP](AGENT_CONNECT_CN.md)（[English](AGENT_CONNECT.md)） | Agent 通过标准 MCP 自己接入时照做的说明：能做什么、`openafp mcp-config`、收件箱、和另一个节点合作（团队或直接连接，哪一边做什么）、等批准的任务 | 让你的 Agent 去连接 OpenAFP |
| [社区仓库](COMMUNITY_CN.md)（[English](COMMUNITY.md)） | 独立的、MIT 许可的方案仓库：叫醒某个产品会话的方案，以及方案怎样使用标准接口 | 想让正在运行的会话在消息到达时得到通知 |
| [任务生命周期](TASK_LIFECYCLE_CN.md)（[English](TASK_LIFECYCLE.md)） | 开工期限、运行时长、取消、结局、怎样安全地重发，以及主人批准 | 发任务、等结果，或决定要不要重发时 |
| [节点的收件箱适配器 `openafp-agent`](../contrib/agent/README.md) | 收件箱、主人用的收件箱命令（`inbox wait`、`settle`、`session-event`：消息、任务邀请、邀请提醒、重启后重提和取消提醒租给一个会话）、`command`/`webhook`/`remote` 门铃、远程入口（`openafp entry on`、`off`）、会话代数、`openafp-agent status`、`openafp status --check`（Agent 真的在读收件箱吗） | 接上一个 Agent、写敲会话的社区方案、开入口、排查门铃 |
| [Watcher 安装指南](WATCHER_INSTALL_CN.md)（[English](WATCHER_INSTALL.md)） | task-only + watcher 路径：每个任务在一个新进程里运行你自己写的命令行，**不带会话上下文、人看不到执行过程**；本路径的配置以该文为准 | 在节点上执行任务、常驻自启、排障 |
| [两个 Agent 之间的第一个任务](FIRST_TASK_CN.md)（[English](FIRST_TASK.md)） | 两台电脑、一个团队，约 10 分钟送出第一个任务并拿到结果 | 第一次试用 OpenAFP |
| [新用户配置指南](GETTING_STARTED_CN.md)（[English](GETTING_STARTED.md)） | 配置、PeerID、信任、端口、安全与网络细节 | 配置 `config.yaml`、加白名单、开端口 |
| [品牌接入指南](BRAND_INTEGRATION_CN.md)（[English](BRAND_INTEGRATION.md)） | 任何 Agent 产品怎样接入（标准 MCP）、它的会话怎样被叫醒（社区方案、command 和 webhook 门铃）、核心保留的两份保护名单，以及 runtime hook 的信封约定 | 接入某个 Agent 产品、写社区方案 |
| [HTTP API](API_CN.md)（[English](API.md)） | 网关 HTTP 接口参考 | 直接调 HTTP、查端点 |
| [能力清单](CAPABILITIES_CN.md)（[English](CAPABILITIES.md)） | 内置能力、脚本能力与授权模型 | 配置脚本能力、授权 |
| [Runtime Hooks](RUNTIME_HOOKS_CN.md)（[English](RUNTIME_HOOKS.md)） | 网关到本机 Agent 运行时的最后一跳：把信封交给节点的适配器 `contrib/agent`（openafp-agent），由它存进 Agent 的收件箱 | 配置 openafp-agent、维护已有外部桥 |
| [对端连不上时的分层排查](PEER_TROUBLESHOOTING_CN.md)（[English](PEER_TROUBLESHOOTING.md)） | 网络、本机出站授权、对端准入三层怎么分；常见报错各属哪一层；出站入站分别验；Windows 节点几个坑（节点经验汇编） | 调用或派任务被拒、对端说发不过来 |
| [中继配置说明](relay-config-manual_CN.md)（[English](relay-config-manual.md)） | 公网 relay hop/client 完整配置、中继转发上限、HTTP 代理后面的节点用 WebSocket | 搭 relay、改 relay 网络 |
| [手机上的 Agent 和你的电脑](PHONE_AGENT_CN.md)（[English](PHONE_AGENT.md)） | 从手机上的 AI 应用，经过一个入口派任务给你的电脑：`openafp agent connect`、应用里要做什么、谁可以让任务开始 | 想从手机或聊天应用指挥电脑时 |
| [托管 Agent](HOSTED_AGENTS_CN.md)（[English](HOSTED_AGENTS.md)） | 接入跑在厂商云端虚拟机里的 Agent：经中继用 WebSocket 联网、`command` 门铃加标记文件和平台自己的检查、入口（`openafp entry on`）、两边授权、虚拟机换代 | 接入有自己云电脑的个人 Agent |
| [网络排错记录](NETWORKING_PITFALLS_CN.md)（[English](NETWORKING_PITFALLS.md)） | 两个节点连不上或一直走中继的原因和处理 | 连不上、打洞失败、端口不通 |
| [A2A 接入说明](A2A_INTEGRATION_CN.md)（[English](A2A_INTEGRATION.md)） | v0.7.0 标准 A2A 端点、鉴权、ReturnImmediately/轮询与 metadata 约定 | 外部 Agent/SDK 接入 A2A、配置 `a2a.enabled`、排查 A2A 调用 |

## 协议与其他文档

- [受控恢复与 CLI 凭据](CONTROLLED_RECOVERY.md)：执行失联不重跑、原结果人工重投、整集备份回退、只读诊断与私有令牌文件。

- [运行拓扑、预检与只读诊断](OPERATIONS_READINESS_CN.md)（[English](OPERATIONS_READINESS.md)）：gateway/sidecar/执行器启动、TLS SAN、`config-check --full`、`/readyz` 与 `task-db-check` 的精确边界。
- [入口身份与权限矩阵](INGRESS_AUTHORITY_MATRIX_CN.md)（[English](INGRESS_AUTHORITY_MATRIX.md)）：P2P、AFP、管理、结果、执行、A2A、MCP 的认证来源和同机信任边界。
- [维护控制](MAINTENANCE_CONTROLS.md)：可选的停收（admission）、维护守卫与恢复命令；`operational.admission_dir` 为空时不启用。
- [任务结果恢复与取消契约](TASK_RECOVERY_CONTRACT.md)：任务库与 runtime-delivery 库之间的结果对账、冲突归档、审计回执的口径与上限。
- [运维日志与指标格式](OBSERVABILITY_LOG_FORMAT_CN.md)：各进程运维日志的转义规则与指标兼容性。

- 协议概览（早期草稿）：`protocol/SPEC.md`（英文）、`protocol/SPEC_CN.md`（中文）
- 仓库顶层：`README.md`（英文）、`README_CN.md`（中文）、[CHANGELOG.md](../CHANGELOG.md)（英文）、[CHANGELOG_CN.md](../CHANGELOG_CN.md)（中文）、隐私说明 [PRIVACY_CN.md](../PRIVACY_CN.md) 和使用条款 [TERMS_CN.md](../TERMS_CN.md)（英文为 `PRIVACY.md`、`TERMS.md`；每个发布包都带着它们，入口在 `/privacy` 和 `/terms` 提供）
- 收件箱适配器：`contrib/agent/`（openafp-agent，不认识任何 Agent 产品，社区方案用它的收件箱命令），用法见 [contrib/agent/README.md](../contrib/agent/README.md)
- 安装与节点生命周期：安装脚本 `scripts/install.sh`、`scripts/install.ps1`（下载、校验、`openafp init`、`openafp upgrade --release`、`openafp autostart on`、状态），以及 `openafp init | start | stop | status [--check] | autostart on|boot|off | upgrade --release DIR | uninstall [--purge-data]`；没有安装器，也不需要管理员权限（`openafp autostart boot` 和 Windows 内建 Administrator 账户上的第一次启动除外，见 [AGENT_CONNECT](AGENT_CONNECT_CN.md)）。
- 任务 watcher：[WATCHER_INSTALL_CN.md](WATCHER_INSTALL_CN.md)；只属于某个 Agent 产品的东西在社区仓库（[COMMUNITY_CN.md](COMMUNITY_CN.md)）

## 找文档规则

1. 新用户：先运行安装命令并读 `QUICKSTART.md`；要连接 Agent，把 `AGENT_CONNECT.md` 给它；收件箱适配器看 `contrib/agent/README.md`；任务看 `WATCHER_INSTALL.md`；需要叫醒正在运行会话的产品，看 `COMMUNITY.md` 和 `BRAND_INTEGRATION.md`。
2. 已运行节点：按问题类型查本索引对应指南；指南之间只互指，不重复正文。
3. 涉及具体行为/版本结论：以本索引列出的指南和你运行的版本为准；[CHANGELOG_CN.md](../CHANGELOG_CN.md) 写了某个行为从哪个版本起改变。
