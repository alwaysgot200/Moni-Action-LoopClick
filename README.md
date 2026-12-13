# Moni-Action-LoopClick

Moni 动作：**循环点击屏幕**。以抓取框窗口左边缘外侧为起点，按固定间隔向下逐点点击，每轮末中键向下滚一格，若干轮后滚回顶部并整体循环——注入会改变红框内画面，正是「连续 OCR」想要的持续变化。

> 动作协议：`moni-action-v2` · 动作 ID `3a5630cc1b1540d58d1b5901714cf088` · 引擎 Lua 5.4 · 版本 1.0.0

## 功能

- **与连续 OCR 联动**：在抓取框菜单「联动动作」里选择本动作并勾选「随连续 OCR 启停」；宿主把窗口句柄注入 `ctx.params.window.handle`，动作每次点击都实时读窗口几何与红框真值。
- **几何自适应**：窗口左边缘与红框左边缘偏差超容差时，可切到以红框为准（`edge_fallback=marker`）或仍用窗口边缘（`window`）。
- **可中断**：句柄失效回 `A430` 可读错误，由宿主按重启策略处理；开启「用户动鼠标即停」时用户操作即结束。
- **纯客户端**：无网络请求，不依赖任何外部服务。

## 安装

1. 用 Moni 客户端的「动作市场」安装，或把本目录放进 `<数据目录>/actions/3a5630cc1b1540d58d1b5901714cf088/`。
2. 在「动作设置」里授权：`window.read`、`monitor.read`、`input.inject`。

## 使用

1. 打开抓取框，在菜单「联动动作」里选择本动作并勾选「随连续 OCR 启停」。
2. 宿主会把窗口句柄注入 `ctx.params.window.handle`；**在首页单击运行会因缺少句柄回 `A430`**。
3. 退出连续 OCR / 关闭抓取框时宿主取消本动作；重新进入会用新句柄 + 新红框重启。

## 选项

| 选项 | 类型 | 默认 | 说明 |
|---|---|---|---|
| `clicks_per_round` | int 1–20 | 5 | 每轮向下点击次数 |
| `click_step_px` | int 1–2000 | 100 | 同一轮内相邻点击的 y 增量 |
| `left_offset_px` | int 0–2000 | 50 | 起点 x = 窗口左边缘 − 该值 |
| `click_interval_ms` | int 0–10000 | 5000 | 每次点击后的等待 |
| `rounds` | int 1–100 | 5 | 点击 + 向下滚一格为一轮，做几轮后滚回顶部 |
| `scroll_delta` | int −50–50 | −3 | 滚轮格数，负数向下、正数向上，不能为 0 |
| `scroll_back_steps` | int 0–200 | 30 | 每组结束后反向滚动次数 |
| `edge_tolerance_px` | int 0–64 | 2 | 窗口左边缘与红框左边缘允许偏差 |
| `edge_fallback` | enum `marker`/`window` | `marker` | 超差时的基准边 |
| `max_cycles` | int 0–100000 | 0 | 0 = 一直循环到取消 |
| `humanize` | enum | `normal` | 宿主反机器人拟人注入档位 |
| `stop_on_user_input` | bool | true | 用户移动鼠标即结束 |

## 错误码

`A430` 缺少窗口句柄或句柄失效（附可读提示）；参数越界在运行前即被拒绝。全部文案见 `locales/*.json`。

## 开发

```bash
# 校验动作包（Moni 发行包内自带 devtools）
moni-actions-devtools check .
```

`action.json` 为本地清单；`main.lua` 为唯一入口；`locales/zh-CN.json`、`locales/en.json` 提供文案（新增文案需两侧同步）。

## 许可

MIT，见 [LICENSE](LICENSE)。公开的只是本样例动作源码；市场上的付费包由服务端加密下发，本仓库不含任何加密密钥或凭据。
