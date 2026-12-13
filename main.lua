-- Moni-Action-LoopClick / main.lua
-- 用例 A（方案《动作之间的相互调用与协作》§6.1–§6.3）：GrabFrame 连续 OCR 的联动动作「循环点击屏幕」。
--
-- 定位基准 = 窗口左边缘：`ctx.window.get({handle})` 实时读（句柄由宿主注入 `ctx.params.window.handle`）。
-- 垂直中点优先用红框真值 `ctx.monitor.rect()`；GF 未打开（A436）时退回窗口矩形。
-- 窗口矩形 ≠ 红框矩形（正常态窗口含顶栏 40 / 底栏 46、红框左右内缩 2px；隐藏栏态窗口缩到红框大小），
-- 本包不硬编码这些常量，每次点击都重新读几何。
--
-- 长时运行（方案 §4.5）：宿主 manifest 尚未实现可选字段 `runtime.max_wall_ms`
-- （moni-core/src/action/manifest.rs 的 ActionManifest 没有该字段），所以本包**不声明**它，
-- 改为靠「宿主调用时间补回」机制运行：`ctx.sleep` / `ctx.rpa.act` / `ctx.window.get` /
-- `ctx.monitor.rect` 都经宿主预置 `__moni_wrap` 包装，耗时从脚本预算里剔除
-- （moni-actions/src/lua/sandbox.rs 的 `Deadline::extend`），两步之间的纯 Lua 计算远小于 20s 预算。
-- 循环只能由取消 / 紧急停止 / 宿主停止联动来结束。
--
-- 铁律 6 / 15.4：`ctx.params`、窗口几何、红框矩形全部校验后使用，缺字段或越界回可读错误，
-- 不索引越界、不假设字段存在、不 panic。

local DEFAULTS = {
  clicks_per_round = 5,
  click_step_px = 100,
  left_offset_px = 50,
  click_interval_ms = 5000,
  rounds = 5,
  scroll_delta = -3,
  scroll_back_steps = 30,
  edge_tolerance_px = 2,
  edge_fallback = "marker",
  max_cycles = 0,
  humanize = "normal",
  stop_on_user_input = true,
}

local HUMANIZE_VALUES = { "off", "low", "normal", "high" }
local EDGE_FALLBACK_VALUES = { "marker", "window" }

local function fail(code, message, hint)
  return { ok = false, code = code, message = message, hint = hint }
end

local function is_finite_number(value)
  return type(value) == "number"
    and value == value
    and value ~= math.huge
    and value ~= -math.huge
end

local function option_number(ctx, key, min, max)
  local raw = type(ctx.options) == "table" and ctx.options[key] or nil
  local value = is_finite_number(raw) and raw or DEFAULTS[key]
  if value < min then
    value = min
  elseif value > max then
    value = max
  end
  return math.floor(value)
end

local function option_bool(ctx, key)
  local raw = type(ctx.options) == "table" and ctx.options[key] or nil
  if type(raw) == "boolean" then
    return raw
  end
  return DEFAULTS[key]
end

local function option_enum(ctx, key, allowed)
  local raw = type(ctx.options) == "table" and ctx.options[key] or nil
  if type(raw) == "string" then
    for _, item in ipairs(allowed) do
      if raw == item then
        return raw
      end
    end
  end
  return DEFAULTS[key]
end

local function read_options(ctx)
  local cfg = {
    clicks_per_round = option_number(ctx, "clicks_per_round", 1, 20),
    click_step_px = option_number(ctx, "click_step_px", 1, 2000),
    left_offset_px = option_number(ctx, "left_offset_px", 0, 2000),
    click_interval_ms = option_number(ctx, "click_interval_ms", 0, 10000),
    rounds = option_number(ctx, "rounds", 1, 100),
    scroll_delta = option_number(ctx, "scroll_delta", -50, 50),
    scroll_back_steps = option_number(ctx, "scroll_back_steps", 0, 200),
    edge_tolerance_px = option_number(ctx, "edge_tolerance_px", 0, 64),
    edge_fallback = option_enum(ctx, "edge_fallback", EDGE_FALLBACK_VALUES),
    max_cycles = option_number(ctx, "max_cycles", 0, 100000),
    humanize = option_enum(ctx, "humanize", HUMANIZE_VALUES),
    stop_on_user_input = option_bool(ctx, "stop_on_user_input"),
  }
  -- 宿主 `input.scroll` 要求 delta 非零（0 → A425），夹 ±50；配置成 0 时回落默认向下格。
  if cfg.scroll_delta == 0 then
    cfg.scroll_delta = DEFAULTS.scroll_delta
  end
  return cfg
end

--- 校验矩形：必须是带有限数字 x/y/w/h 的表，且 w/h > 0。
local function rect_of(value)
  if type(value) ~= "table" then
    return nil
  end
  local x, y, w, h = value.x, value.y, value.w, value.h
  if not (is_finite_number(x) and is_finite_number(y) and is_finite_number(w) and is_finite_number(h)) then
    return nil
  end
  if w <= 0 or h <= 0 then
    return nil
  end
  return { x = math.floor(x), y = math.floor(y), w = math.floor(w), h = math.floor(h) }
end

local function error_code_of(err, fallback)
  if type(err) == "table" and type(err.code) == "string" and err.code ~= "" then
    return err.code
  end
  return fallback
end

local function error_detail_of(err)
  if type(err) == "table" and type(err.message) == "string" then
    return err.message
  end
  return tostring(err)
end

--- 只读窗口几何；句柄失效（A430）不自行退出，抛可读错误让宿主按 §6.1 重启联动动作。
local function read_window(ctx, handle)
  local ok, win = pcall(ctx.window.get, { handle = handle })
  if not ok then
    error({
      code = error_code_of(win, "A430_TARGET_NOT_FOUND"),
      message = ctx.t("error.window_lost", tostring(handle)),
      hint = ctx.t("error.window_lost.hint"),
      detail = error_detail_of(win),
    }, 0)
  end
  local rect = rect_of(type(win) == "table" and win.rect or nil)
  if rect == nil then
    error({
      code = "A425_ACTION_INPUT_INVALID",
      message = ctx.t("error.window_rect", tostring(handle)),
      detail = error_detail_of(win),
    }, 0)
  end
  return rect
end

--- 红框真值；GF 未打开（宿主回 A436）时返回 nil，由调用方退回窗口矩形。
local function read_red_rect(ctx)
  local ok, rect = pcall(ctx.monitor.rect)
  if not ok then
    return nil
  end
  return rect_of(rect)
end

local function act(ctx, cfg, steps)
  return ctx.rpa.act({ steps = steps }, {
    humanize = cfg.humanize,
    stop_on_user_input = cfg.stop_on_user_input,
  })
end

--- 读几何并做「窗口左边缘 ↔ 红框左边缘」校验（方案 §6.2 要点 1）。
--- 返回 win（窗口矩形）、base（垂直中点基准：红框优先）、edge_x（起点 x 的基准左边缘）。
local function read_geometry(ctx, cfg, handle, state)
  local win = read_window(ctx, handle)
  local red = read_red_rect(ctx)
  local base = red or win
  local edge_x = win.x
  if red ~= nil then
    local drift = math.abs(win.x - red.x)
    if drift > cfg.edge_tolerance_px then
      -- 偏差超限：记 warning 并以红框为准（edge_fallback=marker），不 panic、不静默。
      if state.last_drift ~= drift then
        state.last_drift = drift
        ctx.log("warn", ctx.t("warn.edge_drift", tostring(win.x), tostring(red.x), tostring(drift)), {
          window_x = win.x,
          red_x = red.x,
          drift_px = drift,
          tolerance_px = cfg.edge_tolerance_px,
        })
      end
      if cfg.edge_fallback == "marker" then
        edge_x = red.x
      end
    end
  end
  return win, base, edge_x
end

local function center_of(rect)
  return rect.x + math.floor(rect.w / 2), rect.y + math.floor(rect.h / 2)
end

function run(ctx)
  local cfg = read_options(ctx)
  local params = type(ctx.params) == "table" and ctx.params or {}
  local window = type(params.window) == "table" and params.window or nil
  local handle = window and window.handle or nil
  if handle == nil or (type(handle) ~= "number" and type(handle) ~= "string") then
    return fail("A425_ACTION_INPUT_INVALID", ctx.t("error.no_window"), ctx.t("error.no_window.hint"))
  end

  ctx.log("info", ctx.t("log.start", tostring(handle)), {
    clicks_per_round = cfg.clicks_per_round,
    rounds = cfg.rounds,
    left_offset_px = cfg.left_offset_px,
  })

  local state = { last_drift = nil }
  local cycles = 0
  local clicks = 0
  while true do
    if ctx.cancelled() then
      return fail("A502_CANCELLED", ctx.t("error.cancelled"))
    end
    if cfg.max_cycles > 0 and cycles >= cfg.max_cycles then
      break
    end
    cycles = cycles + 1

    for _ = 1, cfg.rounds do
      for index = 0, cfg.clicks_per_round - 1 do
        if ctx.cancelled() then
          return fail("A502_CANCELLED", ctx.t("error.cancelled"))
        end
        -- 每次点击都重新读几何：窗口移动 / 绑定跟随（约 100ms 变一次）时自动适配。
        local _, base, edge_x = read_geometry(ctx, cfg, handle, state)
        local x = edge_x - cfg.left_offset_px
        local y = base.y + math.floor(base.h / 2) + index * cfg.click_step_px
        act(ctx, cfg, { { type = "input.click", x = x, y = y } })
        clicks = clicks + 1
        -- 单次 ≤10s（宿主 `ctx.sleep` 上限），可取消、可被紧急停止打断。
        ctx.sleep(cfg.click_interval_ms)
      end
      if ctx.cancelled() then
        return fail("A502_CANCELLED", ctx.t("error.cancelled"))
      end
      local _, base = read_geometry(ctx, cfg, handle, state)
      local cx, cy = center_of(base)
      -- 每轮末向下滚一格（delta 负=下；宿主夹 ±50 且要求非零）。
      act(ctx, cfg, { { type = "input.scroll", x = cx, y = cy, delta = cfg.scroll_delta } })
    end

    -- 5 轮后滚回顶部（delta 取反 = 向上）。
    if cfg.scroll_back_steps > 0 then
      if ctx.cancelled() then
        return fail("A502_CANCELLED", ctx.t("error.cancelled"))
      end
      local _, base = read_geometry(ctx, cfg, handle, state)
      local cx, cy = center_of(base)
      for _ = 1, cfg.scroll_back_steps do
        if ctx.cancelled() then
          return fail("A502_CANCELLED", ctx.t("error.cancelled"))
        end
        act(ctx, cfg, { { type = "input.scroll", x = cx, y = cy, delta = -cfg.scroll_delta } })
      end
    end

    ctx.log("info", ctx.t("log.cycle", tostring(cycles), tostring(clicks)), {
      cycles = cycles,
      clicks = clicks,
    })
  end

  return { ok = true, cycles = cycles, clicks = clicks }
end
