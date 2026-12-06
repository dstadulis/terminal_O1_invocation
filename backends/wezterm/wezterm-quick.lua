-- SPDX-License-Identifier: MIT
-- ============================================================================
-- backends/wezterm/wezterm-quick.lua
-- Dedicated WezTerm Quick Terminal Visor Configuration (O(1) Invocation)
--
-- Launched in an isolated process by `terminal-o1-daemon`:
--   wezterm-gui --config-file <this-file> start --always-new-process \
--               --class org.wezfurlong.wezterm.quick
--
-- Leaves regular WezTerm instances (`org.wezfurlong.wezterm`) completely untouched.
-- Optional user aesthetic hook: ~/.config/wezterm/quick-overrides.lua returning
-- `function(config) ... end` (e.g., to customize font or color_scheme).
-- ============================================================================

local wezterm = require 'wezterm'
local mux = wezterm.mux
local act = wezterm.action

local config = wezterm.config_builder and wezterm.config_builder() or {}

-- Allow optional user theme/font customization without colliding with gui-startup hooks
local overrides_path = (wezterm.home_dir or os.getenv('HOME') or '') .. '/.config/wezterm/quick-overrides.lua'
local override_probe = io.open(overrides_path, 'r')
if override_probe then
  override_probe:close()
  local ok_override, apply_override = pcall(dofile, overrides_path)
  if not ok_override then
    if wezterm.log_error then
      wezterm.log_error('[terminal-o1] quick-overrides.lua load error: ' .. tostring(apply_override))
    end
  elseif type(apply_override) == 'function' then
    local ok_apply, apply_err = pcall(apply_override, config)
    if not ok_apply and wezterm.log_error then
      wezterm.log_error('[terminal-o1] quick-overrides.lua runtime error: ' .. tostring(apply_err))
    end
  elseif apply_override ~= nil and wezterm.log_error then
    wezterm.log_error('[terminal-o1] quick-overrides.lua must return a function(config), got ' .. type(apply_override))
  end
end

local VISOR_HEIGHT_RATIO = tonumber(os.getenv('TERMINAL_O1_HEIGHT_RATIO') or '') or 0.45
if VISOR_HEIGHT_RATIO <= 0.1 or VISOR_HEIGHT_RATIO > 1.0 then
  VISOR_HEIGHT_RATIO = 0.45
end

-- Visor Window Chrome & Lifecycle Invariants
config.window_decorations = 'RESIZE'
config.hide_tab_bar_if_only_one_tab = true
config.use_fancy_tab_bar = false
config.window_close_confirmation = 'NeverPrompt'
config.quit_when_all_windows_are_closed = true
config.native_macos_fullscreen_mode = false
config.adjust_window_size_when_changing_font_size = false

if config.window_background_opacity == nil then
  config.window_background_opacity = 0.96
end
if config.macos_window_background_blur == nil then
  config.macos_window_background_blur = 20
end
if config.window_padding == nil then
  config.window_padding = { left = 12, right = 12, top = 8, bottom = 8 }
end

local last_screen_sig = {}
local level_applied = {}

local function snap_visor_to_active_screen(gui_win, pane, force_resize)
  if not gui_win or not wezterm.gui or not wezterm.gui.screens then
    return
  end
  local ok_scr, screens = pcall(wezterm.gui.screens)
  if not ok_scr or not screens or not screens.active then
    return
  end

  local active = screens.active
  local win_id = tostring(gui_win:window_id())
  local sig = string.format('%s:%d:%d:%d:%d', active.name or 'screen', active.x, active.y, active.width, active.height)

  if force_resize or last_screen_sig[win_id] ~= sig then
    local target_w = math.floor(active.width)
    local target_h = math.floor(active.height * VISOR_HEIGHT_RATIO)
    pcall(function()
      gui_win:set_inner_size(target_w, target_h)
    end)
    last_screen_sig[win_id] = sig
  end

  pcall(function()
    gui_win:set_position(active.x, active.y)
  end)

  if not level_applied[win_id] and pane then
    pcall(function()
      gui_win:perform_action(act.SetWindowLevel('AlwaysOnTop'), pane)
      level_applied[win_id] = true
    end)
  end
end

wezterm.on('gui-startup', function(cmd)
  local _, pane, mux_win = mux.spawn_window(cmd or {})
  local gui_win = mux_win and mux_win:gui_window() or nil
  if gui_win then
    snap_visor_to_active_screen(gui_win, pane, true)
  end
end)

wezterm.on('window-focus-changed', function(window, pane)
  if window:is_focused() then
    snap_visor_to_active_screen(window, pane, false)
  end
end)

return config
