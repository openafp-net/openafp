# 手机上的 Agent 和你的电脑
> English: [PHONE_AGENT.md](PHONE_AGENT.md)

你在手机的应用里和一个 AI Agent 对话。照这一页做，这个 Agent 就能派任务给你的电脑、读到结果，电脑前没有人也可以。大约五分钟，电脑上两条命令。

应用通过一个**入口**到达你的电脑：入口是一台服务器，你自己的或别人的，把每次调用转过去。消息、任务和结果都保存在你的电脑上。入口不留副本，但运行入口的人看得到经过的内容：请用你信任的入口。

## 需要什么

- 一台一直开着的电脑（Windows、Linux 或 macOS），已经装好 OpenAFP（[快速部署指南](QUICKSTART_CN.md)），`openafp status` 显示各程序就绪。刚装完时如果命令行找不到 `openafp`，请打开一个新的终端。
- 入口的**加入链接** `https://<入口>/join/<邀请码>`，向运行入口的人要（想自己运行一个：[托管 Agent](HOSTED_AGENTS_CN.md)）。请保密：拿到它的人都能在那里登记一个 Agent。
- 应用里的 Agent 能添加自定义连接器（远程 MCP 服务器）。不能的话，见[不能添加连接器的 Agent](#不能添加连接器的-agent)。

## 1. 在电脑上：说明可以做什么、在哪里做

选好干活的文件夹和干活的程序：

```bash
openafp workspace add work --repo /文件夹的/绝对路径 --command /程序的/绝对路径
```

`work` 是工作区的名字，可以自己取。每来一个任务，程序就在这个文件夹里启动，从标准输入收到你的要求（文字），它打印出来的内容就是回答。程序可以是某个 AI Agent 不开界面运行的命令，也可以是你自己的脚本。程序需要的每个参数各加一次 `--arg 值`。想先手动试一下：进入那个文件夹，运行 `echo '你的要求' | /程序的/绝对路径`。

在 Windows 上，这一页的命令都在 PowerShell 里运行，不要用 `cmd`。程序必须是 Windows 能直接启动的 `.exe`；`.ps1` 或 `.cmd` 文件不行，但可以让 PowerShell 来运行你的脚本：

```powershell
openafp workspace add work --repo C:\work --command C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe --arg '-NoProfile' --arg '-ExecutionPolicy' --arg Bypass --arg '-File' --arg 'C:\work\answer.ps1'
```

一个示例脚本，回答收到的要求和文件夹里的文件，中文也不会乱码：

```powershell
$utf8 = New-Object Text.UTF8Encoding $false
$request = (New-Object IO.StreamReader([Console]::OpenStandardInput(), $utf8)).ReadToEnd()
[Console]::OutputEncoding = $utf8
"The computer got: $request"
Get-ChildItem -Name
```

## 2. 在电脑上：连接手机上的 Agent

```bash
echo 'https://<入口>/join/<邀请码>' | openafp agent connect phone --entry - --workspace work
```

这条命令在你的电脑上建一个叫 `phone` 的 Agent，允许它把任务派到工作区 `work`，在入口登记它，设置有改动时重启节点。然后打印手机上要用的三样东西：一个地址、一个配对链接、一段发给 Agent 的文字。

**谁可以让任务开始。** 照上面的命令，每个任务都会等你在电脑上批准（`openafp task approvals` 列出这些任务）。要让任务在电脑前没有人时也直接开始，运行：

```bash
openafp agent connect phone --workspace work --approval none
```

请先明白这意味着什么：在那个应用里使用这个 Agent 的人，以及能说动这个 Agent 的任何内容，都能用任意文字让你的电脑运行那个程序。请选一个这样做也没有问题的文件夹和程序。`--approval owner` 恢复成等你批准。

## 3. 在手机上

1. 在应用的设置里添加自定义连接器，地址是命令打印出来的那个。
2. 在应用用来登录的浏览器里打开配对链接，再到应用的登录页面选择**允许**。如果页面要求输入代码，就是配对链接最后的那一段。
3. 把命令打印出来的那段文字发给 Agent。里面写了你的电脑和工作区，也告诉 Agent 用哪些工具。

然后就可以提要求了：「问一下我的电脑，文件夹里有哪些文件。」

Agent 用 `openafp_dispatch` 派任务。这个调用马上返回，那时活还没干完，可能写着 `delivered: false`：这不是错误。程序结束后，回答会送到 Agent 的收件箱。`openafp_inbox` 列出收到了什么，`openafp_message_read` 才给出内容。没有东西会叫醒应用里的 Agent：活干得久的话，请让它过一会儿再看。

## 以后

| 要做的事 | 在电脑上运行 |
|---|---|
| 拿新的配对链接（每个只能用一次，24 小时内有效） | `openafp agent connect phone` |
| 看这个 Agent 能做什么 | `openafp agent show phone` 和 `openafp peer list` |
| 结束：入口马上忘掉这个 Agent 和它的登录 | `openafp agent unenroll phone` |
| 之后把 Agent 连同它的消息和结果也删掉 | `openafp agent remove phone --yes --purge`，再运行 `openafp peer remove phone` |

只要入口还认得这个 Agent，再次运行 `connect` 不会再用掉一次邀请，也不会让已有的登录失效。只想让 Agent 给电脑发消息的话，不要加 `--workspace`。

## 不能添加连接器的 Agent

能自己发 HTTPS 请求的 Agent，可以用密钥代替配对链接。在电脑上：

```bash
openafp agent connect phone --show-key
```

Agent 把打印出来的地址当作 MCP 服务器（streamable HTTP）使用，例如用 MCP 客户端库，每个请求都带上请求头 `Authorization: Bearer <密钥>`。这个密钥就是 Agent `phone` 的密码，不要给别人。`openafp agent unenroll phone` 让它失效。

工具调用是一样的。派任务时，`openafp_dispatch` 的参数是：

```json
{"action": "submit", "to": "p2p://<你电脑的地址>", "workspace": "work", "prompt": "列出这个文件夹里的文件。"}
```

## 不成功的时候

- **一直没有回答。** 在电脑上运行 `openafp task approvals`：任务可能在等你批准。`openafp status` 能看出节点有没有在运行工作区。
- **调用说到不了电脑。** 电脑关机、睡眠或断网了。入口不会替你留着：等电脑恢复后再说一次。
- **入口不接受加入链接。** 链接已经用完或过期：再要一个。`connect` 在电脑上已经设好的内容会保留，用新链接运行同一条命令就会接着做。
