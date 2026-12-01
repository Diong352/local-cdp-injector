# local-cdp-injector

[![最新版本](https://img.shields.io/github/v/release/Diong352/local-cdp-injector?label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC&color=2ea043)](https://github.com/Diong352/local-cdp-injector/releases/latest)
[![下载量](https://img.shields.io/github/downloads/Diong352/local-cdp-injector/total?label=%E4%B8%8B%E8%BD%BD&color=0969da)](https://github.com/Diong352/local-cdp-injector/releases)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE)](https://learn.microsoft.com/powershell/)

> 用纯 PowerShell 给「已经登录着的浏览器标签页」注入自己的 JavaScript，页面跳转、刷新之后自动补回去。
> 零依赖：不需要 Node.js、Python、浏览器扩展，也不用改浏览器二进制。

**不想看代码、只想下下来用** → [下载最新打包版](https://github.com/Diong352/local-cdp-injector/releases/latest)（解压即用，含脚本、启动器和这张示意图）

![注入示例](docs/demo.png)

*上图不是截图贴上去的：`examples/demo-panel.js` 通过 CDP 注入到 example.com，右下角那个深色卡片就是注入进去的 UI（Shadow DOM 隔离，不受页面样式影响）。*

## 它解决什么问题

平时想给某个网页塞点自己的脚本，通常有三条路：

| 办法 | 麻烦的地方 |
|---|---|
| 装 Tampermonkey 之类的扩展 | 要手动装扩展、手动装脚本、换个浏览器就得重来；企业/学校电脑常常不让装 |
| Puppeteer / Playwright | 要 Node 或 Python 环境，而且它是**另开一个浏览器**，你的登录态、插件、书签全都没有 |
| 手动开 F12 粘贴 | 一刷新就没了 |

这个项目走的是第四条路：**Chrome DevTools Protocol（CDP）**。
你自己打开浏览器、自己登录，然后用一个本地端口连上去，把脚本塞进当前页面。脚本是你自己的浏览器在跑，登录态天然就在。

## 快速开始

```powershell
# 1. 启动一个带调试端口的浏览器（用独立配置目录，不影响你平时的浏览器）
powershell -ExecutionPolicy Bypass -File .\start-edge.ps1 -Url https://example.com

# 2. 注入（右下角会出现一个演示面板）
powershell -ExecutionPolicy Bypass -File .\injector.ps1 -Script .\examples\demo-panel.js
```

刷一下页面，面板会自己回来 —— 这就是 `Page.addScriptToEvaluateOnNewDocument` 的作用。

## 参数

`start-edge.ps1`

| 参数 | 默认 | 说明 |
|---|---|---|
| `-Port` | `9222` | 调试端口 |
| `-Url` | 空 | 启动后顺手打开的地址 |
| `-ProfileDir` | `%LOCALAPPDATA%\local-cdp-injector\profile` | 独立配置目录，登录态存在这里 |
| `-EdgePath` | 自动找 Edge / Chrome | 浏览器路径 |

`injector.ps1`

| 参数 | 默认 | 说明 |
|---|---|---|
| `-Script` | **必填** | 要注入的 JS 文件（UTF-8） |
| `-Port` | `9222` | 调试端口 |
| `-UrlMatch` | `.` | 只注入 URL 命中这个正则的标签页 |
| `-UrlSkip` | 空 | 跳过 URL 命中这个正则的标签页（登录页、埋点页等） |
| `-AliveExpr` | `!!window.__INJECTED__` | 探活表达式，你的脚本要设置这个全局标记 |
| `-ProbeSec` | `3` | 每隔几秒探活一次 |
| `-Once` | 关 | 只扫一遍就退出（调试用） |
| `-Log` | 空 | 日志写文件（UTF-8） |

## 写自己的注入脚本

三个约定，照 `examples/demo-panel.js` 抄就行：

1. **设全局标记**：`window.__INJECTED__ = true;`（注入器靠它判断脚本还在不在）
2. **自己判重**：`if (window.__MY_PANEL__) return;`，否则跳转补注入时会插出第二份 UI
3. **UI 用 Shadow DOM**：`el.attachShadow({mode:'open'})`，不会和页面样式互相污染

写完之后：

```powershell
powershell -ExecutionPolicy Bypass -File .\injector.ps1 -Script .\my-script.js -UrlMatch 'example\.com' -Log .\run.log
```

## 工作原理

```
┌──────────────┐   HTTP /json/list    ┌───────────────────────────┐
│ injector.ps1 │ ───────────────────► │ Edge / Chrome (--remote-  │
│ (PowerShell) │                      │ debugging-port=9222)      │
│              │   WebSocket 每页一条  │                           │
│              │ ◄──────────────────► │  tab: https://...         │
└──────────────┘                      └───────────────────────────┘
         │
         ├─ Page.addScriptToEvaluateOnNewDocument   ← 以后每次跳转/刷新自动注入
         ├─ Runtime.evaluate(源码)                  ← 当前文档先补一次
         └─ 每 3 秒 Runtime.evaluate(探活表达式)     ← 掉了就补（自愈）
```

几个踩过的坑，都写进代码注释了：

- **Edge / Chrome 136+ 不允许在默认用户目录上开调试端口**，会报 `DevTools remote debugging requires a non-default data directory`。所以必须用独立 profile（`start-edge.ps1` 干的就是这件事）。
- **WebSocket 不能注入完就断**：预注入钩子绑定在连接上，连接一断，后续跳转就不会再注入了。必须常连接。
- **单个标签页出错不能拖垮守护进程**：所有 CDP 收发都包了 try/catch，出错只丢掉那一条连接。
- **探活要容忍拿不到回包**：页面正在跳转时 `Runtime.evaluate` 常常超时，这时候应当"当作它还在"，而不是狂重连。

### 实测过的情况

- `-Once` 扫 9 个标签页，只把脚本注入到命中的那 1 个
- 同一个页面连续刷新 3 次，面板每次自己回来（日志里是 `已注入(补)`）
- 某个标签页网络异常、那条 WebSocket 直接报错 → 只丢掉这一条连接，守护进程继续跑（常连接方案最容易在这里翻车）
- 整包复制到带空格和中文的路径下（`桌面\测试 文件夹\子 目录\`），`-DryRun` 解析出的脚本路径依然正确

## 常见问题

**Q：为什么不用我平时的浏览器？**
A：136+ 之后官方禁止在默认 profile 上开调试端口。独立 profile 是唯一不动浏览器文件的办法。副作用是这个窗口第一次要单独登录一次。

**Q：注入的脚本能拿到登录态吗？**
A：能，它和你手打 F12 粘贴的代码权限完全一样，跑在页面自己的上下文里。

**Q：能注入 iframe 里的页面吗？**
A：`/json/list` 只列顶层页面。同源 iframe 可以直接从顶层 `contentDocument` 摸进去；跨域 iframe 需要单独连它的 target（`Target.attachToTarget`），本工具没做，需要的话自己扩展。

**Q：端口 9222 连不上怎么办？**
A：先确认浏览器是 `start-edge.ps1` 起的（独立 profile）。如果开的是你平时那个 Edge/Chrome，136+ 会直接忽略 `--remote-debugging-port`，端口永远是闭的；`curl http://127.0.0.1:9222/json/version` 会直接连不上。

**Q：刷新/跳转之后脚本没了？**
A：注入器的连接断了。预注入钩子挂在 WebSocket 连接上，注入器一退就失效 —— 所以要让 `injector.ps1` 常驻（别用 `-Once`），并确认日志里持续有 `已注入(补)`。

**Q：一次能注入几个标签页？**
A：命中 `-UrlMatch` 的全部注入，每个标签页一条独立连接、各自探活，互不影响。

**Q：会不会被杀毒软件拦？**
A：PowerShell 脚本可能被 SmartScreen 拦。从网上下载的 zip 记得右键 → 属性 → 解除锁定。

## 免责声明

本项目是浏览器调试协议的技术演示。**请只在你自己的、你有权操作的页面上使用**。
用它绕过任何网站的用户协议、考勤或计费机制，后果自负，与作者无关。

## License

MIT
