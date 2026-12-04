-- DECO: log video-register writes (deduped), coin/start after the game enables the BG, timed snapshots.
-- env: VR_OUT dir, VR_SNAP_EVERY s, VR_QUIT s (both relative to the first mode_set write with bkg_ena)
local sp = manager.machine.devices[":maincpu"].spaces["program"]
local names = {[0xe402]="mode_set",[0xe403]="back_h",[0xe406]="part_h",[0xe407]="part_v",
               [0xe410]="ccb",[0xe411]="center_h_space",[0xe412]="center_v"}
local last, t_game, done, objw = {}, nil, {}, 0
local out = os.getenv("VR_OUT")
local every = tonumber(os.getenv("VR_SNAP_EVERY") or "5")
local quit = tonumber(os.getenv("VR_QUIT") or "60")
local logf = io.open(out.."/regs.log","w")
local function now() return manager.machine.time:as_double() end
gtap = sp:install_write_tap(0xe402, 0xe412, "vregs", function(offset, data, mask)
  local n = names[offset]
  if n and last[offset] ~= data then
    last[offset] = data
    if t_game then logf:write(string.format("%9.3f %-15s %02X\n", now(), n, data)); logf:flush() end
  end
  if offset == 0xe402 and (data & 0x08) ~= 0 and not t_game then t_game = now() end
  return data
end)
gtap2 = sp:install_write_tap(0xd800, 0xdbff, "objram", function(offset, data, mask) objw = objw + 1; return data end)
local function field(sub)
  for _, port in pairs(manager.machine.ioport.ports) do
    for name, f in pairs(port.fields) do if name == sub then return f end end
  end
end
local coin, start = field("Coin 1"), field("1 Player Start")
local n = 0
emu.register_periodic(function()
  if not t_game then return end
  local d = now() - t_game
  local function once(k, cond, fn) if cond and not done[k] then done[k] = true; fn() end end
  once("c1", d >= 2.0, function() coin:set_value(1) end)
  once("c0", d >= 2.3, function() coin:set_value(0) end)
  once("s1", d >= 4.0, function() start:set_value(1) end)
  once("s0", d >= 4.3, function() start:set_value(0) end)
  if d >= (n + 1) * every then
    n = n + 1
    manager.machine.video:snapshot()
    local st = {}
    for a, nm in pairs(names) do st[#st+1] = string.format("%s=%02X", nm, last[a] or 0) end
    table.sort(st)
    logf:write(string.format("%9.3f SNAP#%d +%ds objram_writes=%d %s\n", now(), n - 1, n * every, objw, table.concat(st, " "))); logf:flush()
  end
  once("quit", d >= quit, function() manager.machine:exit() end)
end)
