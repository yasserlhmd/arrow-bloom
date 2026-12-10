--[[
Arrow Bloom cloud save: "guest first, link later".

Every device logs in silently with a device id (a guest account). The game
keeps playing from its local save and calls the `cloud_sync` RPC to back up:

  progress  merged so nothing is ever lost: highest level, best stars,
            union of pictures, dailies, tips and themes, the streak from
            whichever side played the daily most recently.
  wallet    coins, hints and boosters live in the Nakama wallet. The game
            sends what changed as events; the server checks each one,
            drops repeats (same event id, or a one-time reward key it has
            already paid) and returns the true balance.

`cloud_link` attaches the guest to Google or Apple (100 coin reward, once),
or redeems a code made on another device with `cloud_code`. If the login
already belongs to another account, the guest's progress and coins are
merged into it and the device is moved over.
]]

local nk = require("nakama")

local M = {}

local COLL = "cloud"
local SYSTEM = "00000000-0000-0000-0000-000000000000"

M.CURRENCIES = { "coins", "hints", "magnets", "xrays", "freezes" }
M.DEFAULTS = { coins = 50, hints = 3, magnets = 0, xrays = 0, freezes = 1 }
-- Most a first backup may bring from an old local-only save.
M.SEED_CAP = { coins = 50000, hints = 500, magnets = 200, xrays = 200, freezes = 2 }
-- Most a player can gain from play in one day (UTC).
M.DAILY_CAP = { coins = 6000, hints = 25, magnets = 15, xrays = 15, freezes = 4 }
-- Test-build coin packs (no real payment yet). Off once store billing lands.
M.PURCHASE_CAP = { coins = 1500, hints = 10, magnets = 5, xrays = 5, freezes = 1 }
M.MAX_IDS = 600

local function env(name, default)
  local ctx_env = M.env or {}
  local v = ctx_env[name]
  if v == nil or v == "" then return default end
  return v
end

-- ---------------------------------------------------------------- merge

local function num(v) return tonumber(v) or 0 end

local function max_num(a, b)
  if a == nil then return b end
  if b == nil then return a end
  return math.max(num(a), num(b))
end

local function union_map(a, b)
  local out = {}
  for k, v in pairs(a or {}) do out[k] = v end
  for k, v in pairs(b or {}) do
    if out[k] == nil or out[k] == false then out[k] = v end
  end
  return out
end

local function union_list(a, b)
  local seen, out = {}, {}
  for _, list in ipairs({ a or {}, b or {} }) do
    for _, v in ipairs(list) do
      if not seen[v] then
        seen[v] = true
        out[#out + 1] = v
      end
    end
  end
  table.sort(out, function(x, y) return tostring(x) < tostring(y) end)
  return out
end

local function last_of(list)
  if list == nil or #list == 0 then return "" end
  return tostring(list[#list])
end

local function max_str(a, b)
  a = a and tostring(a) or ""
  b = b and tostring(b) or ""
  if a > b then return a end
  return b
end

-- Merge two progress tables. Both sides are kept: the result is never
-- behind either input. Unknown keys: the newer side wins (by "t").
function M.merge(a, b)
  a = a or {}
  b = b or {}
  local newer, older = a, b
  if num(b.t) > num(a.t) then newer, older = b, a end
  local out = {}
  for k, v in pairs(older) do out[k] = v end
  for k, v in pairs(newer) do out[k] = v end

  out.t = max_num(a.t, b.t) or 0
  out.level = max_num(a.level, b.level) or 1
  out.zen_n = max_num(a.zen_n, b.zen_n)

  -- Endless level rules: version -> first level; the later start wins.
  if a.level_rules ~= nil or b.level_rules ~= nil then
    local lr = {}
    for _, src in ipairs({ a.level_rules or {}, b.level_rules or {} }) do
      for k, v in pairs(src) do lr[k] = math.max(lr[k] or 0, num(v)) end
    end
    out.level_rules = lr
  end

  local stars = {}
  for k, v in pairs(a.stars or {}) do stars[k] = num(v) end
  for k, v in pairs(b.stars or {}) do stars[k] = math.max(stars[k] or 0, num(v)) end
  out.stars = stars

  out.pictures = union_map(a.pictures, b.pictures)
  out.tips = union_map(a.tips, b.tips)
  out.owned_themes = union_list(a.owned_themes, b.owned_themes)
  out.trained = (a.trained == true) or (b.trained == true)
  out.no_ads = (a.no_ads == true) or (b.no_ads == true)
  out.gift_day = max_str(a.gift_day, b.gift_day)

  -- Streak: the side whose latest daily is more recent knows the streak.
  local la, lb = last_of(a.daily_done), last_of(b.daily_done)
  if la > lb then out.streak = num(a.streak)
  elseif lb > la then out.streak = num(b.streak)
  else out.streak = math.max(num(a.streak), num(b.streak)) end
  local done = union_list(a.daily_done, b.daily_done)
  while #done > 60 do table.remove(done, 1) end
  out.daily_done = done

  if a.free_run ~= nil or b.free_run ~= nil then
    local fa, fb = a.free_run or {}, b.free_run or {}
    local fr = {}
    for k, v in pairs(older.free_run or {}) do fr[k] = v end
    for k, v in pairs(newer.free_run or {}) do fr[k] = v end
    if type(fa.best) == "number" or type(fb.best) == "number" then
      fr.best = max_num(fa.best, fb.best)
    end
    out.free_run = fr
  end

  -- Combo records (game/scripts/combo.gd merge): bests are maxima, medals union.
  if type(a.combo) == "table" or type(b.combo) == "table" then
    local ca = type(a.combo) == "table" and a.combo or {}
    local cb = type(b.combo) == "table" and b.combo or {}
    local c = { best = max_num(ca.best, cb.best) or 0, runs = max_num(ca.runs, cb.runs) or 0,
      levels = {}, tiers = {}, medals = {} }
    for _, key in ipairs({ "levels", "tiers" }) do
      for _, src in ipairs({ ca[key], cb[key] }) do
        if type(src) == "table" then
          for k, v in pairs(src) do c[key][k] = math.max(c[key][k] or 0, num(v)) end
        end
      end
    end
    for _, src in ipairs({ ca.medals, cb.medals }) do
      if type(src) == "table" then
        for k, v in pairs(src) do if v then c.medals[k] = true end end
      end
    end
    out.combo = c
  end

  -- Sticker book (game/scripts/stickers.gd merge): counts and spent spares
  -- only grow, so take the larger of each; finished sets are a union.
  if type(a.stickers) == "table" or type(b.stickers) == "table" then
    local sa = type(a.stickers) == "table" and a.stickers or {}
    local sb = type(b.stickers) == "table" and b.stickers or {}
    local st = { got = {}, paid = {}, new = {}, used = max_num(sa.used, sb.used) or 0,
      clears = max_num(sa.clears, sb.clears) or 0, dups = max_num(sa.dups, sb.dups) or 0,
      book = (sa.book == true) or (sb.book == true) }
    local seen = {}
    for _, src in ipairs({ sa, sb }) do
      if type(src.got) == "table" then
        for k, v in pairs(src.got) do st.got[k] = math.max(st.got[k] or 0, num(v)) end
      end
      if type(src.paid) == "table" then
        for k, v in pairs(src.paid) do if v then st.paid[k] = true end end
      end
      if type(src.new) == "table" then
        for _, id in ipairs(src.new) do
          if not seen[id] then seen[id] = true; table.insert(st.new, id) end
        end
      end
    end
    out.stickers = st
  end
  return out
end

-- ---------------------------------------------------------------- storage

local function read(user_id, key)
  local objs = nk.storage_read({ { collection = COLL, key = key, user_id = user_id } })
  if objs and objs[1] then return objs[1].value, objs[1].version end
  return nil, nil
end

local function write(user_id, key, value, version, owner_read)
  local obj = {
    collection = COLL, key = key, user_id = user_id, value = value,
    permission_read = owner_read and 1 or 0, permission_write = 0,
  }
  if version then obj.version = version end  -- "*" = only if new
  nk.storage_write({ obj })
end

local function new_ledger()
  return { seeded = false, keys = {}, ids = {}, day = "", gained = {} }
end

local function wallet_of(user_id)
  local acc = nk.account_get_id(user_id)
  local w = acc.wallet
  if type(w) == "string" then w = nk.json_decode(w) end
  local out = {}
  for _, c in ipairs(M.CURRENCIES) do out[c] = num((w or {})[c]) end
  return out
end

local function today()
  return os.date("!%Y-%m-%d", math.floor(nk.time() / 1000))
end

-- ---------------------------------------------------------------- events

-- Check one event against the ledger and the running wallet. Returns
-- "ok", "dup" or "rejected" plus the delta to apply.
function M.check_event(ev, ledger, wallet, allow_purchase)
  if type(ev) ~= "table" or type(ev.id) ~= "string" or ev.id == "" then
    return "rejected", nil
  end
  for _, id in ipairs(ledger.ids) do
    if id == ev.id then return "dup", nil end
  end
  local key = ev.k
  if type(key) == "string" and key ~= "" and ledger.keys[key] ~= nil then
    return "dup", nil
  end
  local reason = ev.r or "play"
  local d = {}
  local any = false
  for _, c in ipairs(M.CURRENCIES) do
    local v = math.floor(num((ev.d or {})[c]))
    if v ~= 0 then d[c] = v; any = true end
  end
  if not any then return "ok", d end
  for c, v in pairs(d) do
    if wallet[c] + v < 0 then return "rejected", nil end
    if v > 0 then
      if reason == "purchase" then
        if not allow_purchase or v > M.PURCHASE_CAP[c] then return "rejected", nil end
      else
        if num(ledger.gained[c]) + v > M.DAILY_CAP[c] then return "rejected", nil end
      end
    end
  end
  return "ok", d
end

local function remember_id(ledger, id)
  ledger.ids[#ledger.ids + 1] = id
  while #ledger.ids > M.MAX_IDS do table.remove(ledger.ids, 1) end
end

local function apply_events(events, ledger, wallet)
  local allow_purchase = env("ALLOW_TEST_PURCHASES", "true") == "true"
  if ledger.day ~= today() then
    ledger.day = today()
    ledger.gained = {}
  end
  local change, accepted, rejected = {}, {}, {}
  for _, ev in ipairs(events or {}) do
    local status, d = M.check_event(ev, ledger, wallet, allow_purchase)
    if status == "rejected" then
      rejected[#rejected + 1] = (type(ev) == "table" and ev.id) or ""
    else
      accepted[#accepted + 1] = ev.id
      if status == "ok" then
        for c, v in pairs(d) do
          wallet[c] = wallet[c] + v
          change[c] = (change[c] or 0) + v
          if v > 0 and (ev.r or "play") ~= "purchase" then
            ledger.gained[c] = num(ledger.gained[c]) + v
          end
        end
        if type(ev.k) == "string" and ev.k ~= "" then ledger.keys[ev.k] = d end
        remember_id(ledger, ev.id)
      end
    end
  end
  return change, accepted, rejected
end

local function has_change(change)
  for _, v in pairs(change) do if v ~= 0 then return true end end
  return false
end

-- Seed a new account's wallet once: from the old local save (capped) or
-- the starting amounts.
local function seed(ledger, wallet, given)
  local change = {}
  for _, c in ipairs(M.CURRENCIES) do
    local want = M.DEFAULTS[c]
    if type(given) == "table" and given[c] ~= nil then
      want = math.max(0, math.min(math.floor(num(given[c])), M.SEED_CAP[c]))
    end
    local diff = want - wallet[c]
    if diff ~= 0 then
      change[c] = diff
      wallet[c] = want
    end
  end
  ledger.seeded = true
  return change
end

-- ---------------------------------------------------------------- sync

function M.sync(user_id, req)
  for attempt = 1, 3 do
    local progress, pver = read(user_id, "progress")
    local ledger, lver = read(user_id, "ledger")
    ledger = ledger or new_ledger()
    ledger.keys = ledger.keys or {}
    ledger.ids = ledger.ids or {}
    ledger.gained = ledger.gained or {}
    local wallet = wallet_of(user_id)
    local change = {}
    if not ledger.seeded then
      change = seed(ledger, wallet, req.seed)
    end
    local ev_change, accepted, rejected = apply_events(req.events, ledger, wallet)
    for c, v in pairs(ev_change) do change[c] = (change[c] or 0) + v end
    local merged = M.merge(progress, req.progress)
    local ok, err = pcall(function()
      write(user_id, "ledger", ledger, lver or "*", false)
      write(user_id, "progress", merged, pver or "*", true)
    end)
    if ok then
      if has_change(change) then
        nk.wallet_update(user_id, change, { source = "cloud_sync" }, true)
      end
      return { progress = merged, wallet = wallet, accepted = accepted, rejected = rejected,
        linked = M.linked(user_id), reward = tonumber(env("LINK_REWARD", "100")) }
    end
    if attempt == 3 then error(err) end
  end
end

-- ---------------------------------------------------------------- linking

function M.linked(user_id)
  local acc = nk.account_get_id(user_id)
  local u = acc.user or {}
  local out = {}
  if u.google_id and u.google_id ~= "" then out[#out + 1] = "google" end
  if u.apple_id and u.apple_id ~= "" then out[#out + 1] = "apple" end
  if u.gamecenter_id and u.gamecenter_id ~= "" then out[#out + 1] = "gamecenter" end
  if u.facebook_id and u.facebook_id ~= "" then out[#out + 1] = "facebook" end
  return out
end

-- Pay the link reward once per account (keyed in the ledger).
function M.link_reward(user_id)
  local amount = math.floor(tonumber(env("LINK_REWARD", "100")) or 100)
  if amount <= 0 then return 0 end
  for attempt = 1, 3 do
    local ledger, lver = read(user_id, "ledger")
    ledger = ledger or new_ledger()
    ledger.keys = ledger.keys or {}
    if ledger.keys["link_reward"] ~= nil then return 0 end
    ledger.keys["link_reward"] = { coins = amount }
    if pcall(write, user_id, "ledger", ledger, lver or "*", false) then
      nk.wallet_update(user_id, { coins = amount }, { source = "link_reward" }, true)
      return amount
    end
  end
  return 0
end

-- Move everything from src (a guest) into dst. One-time rewards both
-- accounts earned are only counted once.
function M.absorb(src, dst)
  if src == dst then return end
  local sp = read(src, "progress")
  local sl = read(src, "ledger") or new_ledger()
  local sw = wallet_of(src)
  for attempt = 1, 3 do
    local dp, dpv = read(dst, "progress")
    local dl, dlv = read(dst, "ledger")
    dl = dl or new_ledger()
    dl.keys = dl.keys or {}
    dl.ids = dl.ids or {}
    local transfer = {}
    for _, c in ipairs(M.CURRENCIES) do transfer[c] = sw[c] end
    if not sl.seeded then
      -- The guest never backed up; its wallet is just the starting amounts.
      transfer = {}
    end
    for key, d in pairs(sl.keys or {}) do
      if dl.keys[key] ~= nil then
        for c, v in pairs(d) do
          if transfer[c] then transfer[c] = transfer[c] - num(v) end
        end
      else
        dl.keys[key] = d
      end
    end
    for _, id in ipairs(sl.ids or {}) do remember_id(dl, id) end
    if not dl.seeded then
      -- dst never synced: take the guest's balance as its starting point.
      dl.seeded = sl.seeded
    end
    local change = {}
    for c, v in pairs(transfer) do if v > 0 then change[c] = v end end
    local merged = M.merge(dp, sp)
    local ok, err = pcall(function()
      write(dst, "ledger", dl, dlv or "*", false)
      write(dst, "progress", merged, dpv or "*", true)
    end)
    if ok then
      if has_change(change) then
        nk.wallet_update(dst, change, { source = "absorb", from = src }, true)
      end
      local zero = {}
      for _, c in ipairs(M.CURRENCIES) do if sw[c] > 0 then zero[c] = -sw[c] end end
      if has_change(zero) then
        nk.wallet_update(src, zero, { source = "absorbed", into = dst }, true)
      end
      sl.absorbed_into = dst
      pcall(write, src, "ledger", sl, nil, false)
      return
    end
    if attempt == 3 then error(err) end
  end
end

-- Hand this device over from the guest account to dst and return a session
-- token for dst.
local function switch_device(guest, dst, device_id)
  if type(device_id) == "string" and device_id ~= "" then
    -- Nakama won't remove an account's last login, so park the emptied
    -- guest on a placeholder id first.
    pcall(nk.link_custom, guest, "absorbed-" .. guest)
    nk.unlink_device(guest, device_id)
    nk.link_device(dst, device_id)
  end
  local acc = nk.account_get_id(dst)
  local exp = math.floor(nk.time() / 1000) + 7 * 86400
  local token = nk.authenticate_token_generate(dst, acc.user.username, exp)
  return token
end

local CODE_CHARS = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

-- 8 characters from a random UUID (crypto random on the server).
local function new_code()
  local hex = nk.uuid_v4():gsub("-", "")
  local s = ""
  for i = 1, 8 do
    local byte = tonumber(hex:sub(i * 2 - 1, i * 2), 16)
    local j = (byte % #CODE_CHARS) + 1
    s = s .. CODE_CHARS:sub(j, j)
  end
  return s
end

-- Make a short code that lets another device join this account.
function M.make_code(user_id)
  local code = new_code()
  nk.storage_write({ {
    collection = "link_codes", key = code, user_id = SYSTEM,
    value = { user_id = user_id, exp = nk.time() + 15 * 60 * 1000 },
    permission_read = 0, permission_write = 0,
  } })
  return code
end

local function redeem_code(code)
  code = string.upper(tostring(code or "")):gsub("[^A-Z0-9]", "")
  local objs = nk.storage_read({ { collection = "link_codes", key = code, user_id = SYSTEM } })
  if not objs or not objs[1] then return nil end
  local v = objs[1].value
  nk.storage_delete({ { collection = "link_codes", key = code, user_id = SYSTEM } })
  if num(v.exp) < nk.time() then return nil end
  return v.user_id
end

function M.link(user_id, req)
  local provider = req.provider
  local device_id = req.device_id
  if provider == "code" then
    local dst = redeem_code(req.code)
    if not dst then return { error = "code" } end
    if dst == user_id then return { linked = true, same = true } end
    M.absorb(user_id, dst)
    return { switched = true, token = switch_device(user_id, dst, device_id) }
  end
  if provider ~= "google" and provider ~= "apple" then return { error = "provider" } end
  local link_fn = provider == "google" and nk.link_google or nk.link_apple
  local ok = pcall(link_fn, user_id, req.token)
  if ok then
    return { linked = true, reward = M.link_reward(user_id) }
  end
  -- Already used by another account: sign in to that one and bring the
  -- guest's progress along.
  local auth_fn = provider == "google" and nk.authenticate_google or nk.authenticate_apple
  local found, dst = pcall(auth_fn, req.token, nil, false)
  if not found or not dst then return { error = "token" } end
  M.absorb(user_id, dst)
  local reward = M.link_reward(dst)
  return { switched = true, reward = reward, token = switch_device(user_id, dst, device_id) }
end

-- "Reset all progress" in the game: start over on the server too. The
-- link reward stays claimed so resetting can't farm it.
function M.reset(user_id, req)
  local ledger, lver = read(user_id, "ledger")
  ledger = ledger or new_ledger()
  local keep = (ledger.keys or {})["link_reward"]
  ledger.keys = { link_reward = keep }
  ledger.seeded = true
  local wallet = wallet_of(user_id)
  local change = {}
  for _, c in ipairs(M.CURRENCIES) do
    local diff = M.DEFAULTS[c] - wallet[c]
    if diff ~= 0 then change[c] = diff end
    wallet[c] = M.DEFAULTS[c]
  end
  local progress = req.progress or {}
  write(user_id, "ledger", ledger, lver, false)
  write(user_id, "progress", progress, nil, true)
  if has_change(change) then
    nk.wallet_update(user_id, change, { source = "reset" }, true)
  end
  return { progress = progress, wallet = wallet, accepted = {}, rejected = {},
    linked = M.linked(user_id), reward = tonumber(env("LINK_REWARD", "100")) }
end

-- ---------------------------------------------------------------- RPCs

local function rpc(fn)
  return function(context, payload)
    M.env = context.env
    if not context.user_id or context.user_id == "" then
      error({ "sign in first", 16 })
    end
    local req = {}
    if payload and payload ~= "" then req = nk.json_decode(payload) end
    return nk.json_encode(fn(context.user_id, req or {}))
  end
end

nk.register_rpc(rpc(M.sync), "cloud_sync")
nk.register_rpc(rpc(M.link), "cloud_link")
nk.register_rpc(rpc(M.reset), "cloud_reset")
nk.register_rpc(rpc(function(uid) return { code = M.make_code(uid), minutes = 15 } end), "cloud_code")

return M
