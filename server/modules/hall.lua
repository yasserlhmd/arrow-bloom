--[[
Puzzle Hall: players publish boards made in the level editor; others play,
like, share and report them. Ranking (Trending, Hall of Fame, New, creator
badges) runs in the game (game/scripts/hall_rank.gd) over the summaries this
module returns, so the formulas live in one tested place.

Storage
  hall_boards / <board id>   owner = author, public read
      {code, name, by, by_id, t, w, h, arrows, waves}
  hall_stats  / <board id>   owner = player, owner read
      {p = plays, w = wins, f = won first try, l = liked, r = reported, sh = shares, t}
  hall_agg    / <board id>   owner = system, public read
      all-time summary + {week = ISO week id, wk = summary for that week, reviewed}

RPCs (JSON in, JSON out)
  hall_publish {code, name}            -> {id}
  hall_stat    {id, played, won, first_try, liked, reported, shared} -> {ok}
  hall_list    {cursor}                -> {boards = [...], cursor}
  hall_review  {id, ok}                -> {ok}   (moderators only)
Moderators: members of the "moderators" group.
]]

local nk = require("nakama")

local SYSTEM = "00000000-0000-0000-0000-000000000000"
local MAX_SIDE = 16
local STEP = { { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 } }
local KINDS = { "Normal", "Chain", "Coin", "Normal" }
local M = {}

-- ------------------------------------------------------------ board codes
-- Same layout as game/scripts/board_code.gd.

local function checksum(bytes, n)
  local c = 0x5A
  for i = 1, n do
    c = (c * 31 + bytes[i]) % 256
  end
  return c
end

function M.decode(code)
  if type(code) ~= "string" or #code < 8 or #code > 2000 then
    return nil, "bad code"
  end
  local ok, raw = pcall(nk.base64url_decode, code)
  if not ok or not raw then
    return nil, "bad code"
  end
  local b = { string.byte(raw, 1, -1) }
  local n = #b
  if n < 6 or b[1] ~= 1 then
    return nil, "bad version"
  end
  if checksum(b, n - 1) ~= b[n] then
    return nil, "bad checksum"
  end
  local w, h, count = b[2], b[3], b[4]
  if w < 1 or h < 1 or w > MAX_SIDE or h > MAX_SIDE or count < 2 then
    return nil, "bad size"
  end
  local p = 5
  local used, arrows = {}, {}
  for i = 1, count do
    if p + 1 > n then return nil, "short" end
    local tx, ty = math.floor(b[p] / 16), b[p] % 16
    local len, kind = b[p + 1] % 64, math.floor(b[p + 1] / 64)
    p = p + 2
    if len < 1 then return nil, "bad arrow" end
    local moves = {}
    local k = 0
    while k < len do
      if p > n then return nil, "short" end
      for j = 0, 3 do
        moves[#moves + 1] = math.floor(b[p] / (4 ^ j)) % 4
      end
      p = p + 1
      k = k + 4
    end
    local cells = { { tx, ty } }
    local x, y = tx, ty
    for s = 1, len - 1 do
      local d = STEP[moves[s] + 1]
      x, y = x + d[1], y + d[2]
      cells[#cells + 1] = { x, y }
    end
    for _, c in ipairs(cells) do
      if c[1] < 0 or c[2] < 0 or c[1] >= w or c[2] >= h then return nil, "outside" end
      local key = c[1] * 32 + c[2]
      if used[key] then return nil, "overlap" end
      used[key] = true
    end
    arrows[i] = { cells = cells, dir = moves[len] + 1, kind = KINDS[kind + 1], two_way = (kind == 3 and len >= 2) }
  end
  if p > n then return nil, "short" end
  local locks = b[p]
  p = p + 1
  for _ = 1, locks do
    if p + 1 > n - 1 then return nil, "short" end
    local li, ki = b[p] + 1, b[p + 1] + 1
    p = p + 2
    if li > count or ki > count or li == ki then return nil, "bad lock" end
    arrows[li].key = ki
  end
  return { w = w, h = h, arrows = arrows }
end

-- Greedy solve (exact for this puzzle). Returns waves, or nil if stuck.
function M.solve(board)
  local occ = {}
  local arrows = board.arrows
  for i, a in ipairs(arrows) do
    for _, c in ipairs(a.cells) do
      occ[c[1] * 32 + c[2]] = i
    end
  end
  local removed, left = {}, #arrows
  local function ray_free(x, y, d)
    while true do
      x, y = x + d[1], y + d[2]
      if x < 0 or y < 0 or x >= board.w or y >= board.h then return true end
      if occ[x * 32 + y] then return false end
    end
  end
  local function free(i)
    local a = arrows[i]
    if a.key and not removed[a.key] then return false end
    local head = a.cells[#a.cells]
    if ray_free(head[1], head[2], STEP[a.dir]) then return true end
    if a.two_way then
      local t0, t1 = a.cells[1], a.cells[2]
      return ray_free(t0[1], t0[2], { t0[1] - t1[1], t0[2] - t1[2] })
    end
    return false
  end
  local waves = 0
  while left > 0 do
    local wave = {}
    for i = 1, #arrows do
      if not removed[i] and free(i) then wave[#wave + 1] = i end
    end
    if #wave == 0 then return nil end
    for _, i in ipairs(wave) do
      removed[i] = true
      left = left - 1
      for _, c in ipairs(arrows[i].cells) do
        occ[c[1] * 32 + c[2]] = nil
      end
    end
    waves = waves + 1
  end
  return waves
end

-- ------------------------------------------------------------ helpers

local function week_id(t)
  return math.floor((t + 3 * 86400) / (7 * 86400))  -- weeks start Monday
end

local function empty_summary()
  return { players = 0, plays = 0, finishers = 0, first_try = 0, likes = 0, reports = 0, replays = 0, shares = 0 }
end

-- What one player's stat record contributes to a summary.
local function contribution(st)
  local s = empty_summary()
  if not st then return s end
  local p = st.p or 0
  if p > 0 then
    s.players = 1
    s.plays = p
    s.replays = math.max(0, p - 1)
  end
  if (st.w or 0) > 0 then
    s.finishers = 1
    if st.f then s.first_try = 1 end
  end
  if st.l then s.likes = 1 end
  if st.r then s.reports = 1 end
  s.shares = st.sh or 0
  return s
end

local function apply(sum, old, new)
  local a, b = contribution(old), contribution(new)
  for k, _ in pairs(empty_summary()) do
    sum[k] = math.max(0, (sum[k] or 0) + b[k] - a[k])
  end
end

local function read_one(collection, key, user_id)
  local r = nk.storage_read({ { collection = collection, key = key, user_id = user_id } })
  if r and r[1] then return r[1].value, r[1].version end
  return nil, nil
end

-- Moderators are members of the "moderators" group (core.lua creates it;
-- Yaser adds people in the Nakama console).
local function is_moderator(ctx)
  if not ctx.user_id then return false end
  local groups = nk.user_groups_list(ctx.user_id, 100)
  for _, g in ipairs(groups or {}) do
    local group = g.group or g
    if group.name == "moderators" and (g.state == nil or g.state <= 2) then return true end
  end
  return false
end

local function board_id(code)
  return string.sub(nk.sha256_hash(code), 1, 12)
end

-- ------------------------------------------------------------ RPCs

local function hall_publish(ctx, payload)
  local req = nk.json_decode(payload)
  local board, err = M.decode(req.code)
  if not board then error("invalid board: " .. err) end
  local waves = M.solve(board)
  if not waves then error("board is not solvable") end
  local id = board_id(req.code)
  local existing = read_one("hall_boards", id, nil)
  if existing then
    return nk.json_encode({ id = id, existed = true })
  end
  local account = nk.account_get_id(ctx.user_id)
  local name = tostring(req.name or "Untitled"):sub(1, 40)
  local by = tostring(req.by or (account and account.user and account.user.display_name) or "Player"):sub(1, 24)
  local t = math.floor(nk.time() / 1000)
  nk.storage_write({ {
    collection = "hall_boards", key = id, user_id = ctx.user_id,
    value = { code = req.code, name = name, by = by, by_id = ctx.user_id, t = t, w = board.w, h = board.h, arrows = #board.arrows, waves = waves },
    permission_read = 2, permission_write = 0,
  } })
  local agg = empty_summary()
  agg.week = week_id(t)
  agg.wk = empty_summary()
  nk.storage_write({ { collection = "hall_agg", key = id, user_id = SYSTEM, value = agg, permission_read = 2, permission_write = 0 } })
  return nk.json_encode({ id = id })
end

local function hall_stat(ctx, payload)
  local req = nk.json_decode(payload)
  local id = tostring(req.id or "")
  if not read_one("hall_boards", id, nil) then error("no such board") end
  local old = read_one("hall_stats", id, ctx.user_id)
  local new = {}
  if old then for k, v in pairs(old) do new[k] = v end end
  local t = math.floor(nk.time() / 1000)
  if req.played then new.p = (new.p or 0) + 1 end
  if req.won then
    if (new.w or 0) == 0 and (new.p or 0) <= 1 then new.f = true end
    new.w = (new.w or 0) + 1
  end
  if req.liked ~= nil then new.l = req.liked and true or false end
  if req.reported then new.r = true end
  if req.shared then new.sh = math.min(20, (new.sh or 0) + 1) end
  new.t = t
  nk.storage_write({ { collection = "hall_stats", key = id, user_id = ctx.user_id, value = new, permission_read = 1, permission_write = 0 } })
  -- Fold the change into the board's summaries (retry on a write race).
  for _ = 1, 5 do
    local agg, version = read_one("hall_agg", id, SYSTEM)
    agg = agg or empty_summary()
    apply(agg, old, new)
    local wk = week_id(t)
    if agg.week ~= wk then
      agg.week = wk
      agg.wk = empty_summary()
      -- A player's earlier activity this week isn't known, so count this
      -- update as their whole week.
      apply(agg.wk, nil, new)
    else
      agg.wk = agg.wk or empty_summary()
      local old_wk = (old and old.t and week_id(old.t) == wk) and old or nil
      apply(agg.wk, old_wk, new)
    end
    if req.reported and not (old and old.r) then agg.reviewed = false end
    local ok = pcall(nk.storage_write, { {
      collection = "hall_agg", key = id, user_id = SYSTEM, value = agg, version = version or "*",
      permission_read = 2, permission_write = 0,
    } })
    if ok then break end
  end
  return nk.json_encode({ ok = true })
end

local function hall_list(ctx, payload)
  local req = (payload and payload ~= "") and nk.json_decode(payload) or {}
  local out = {}
  local cursor = req.cursor
  local next_cursor = nil
  for _ = 1, 3 do
    local objects, c = nk.storage_list(nil, "hall_boards", 100, cursor)
    local keys = {}
    for _, o in ipairs(objects or {}) do
      keys[#keys + 1] = { collection = "hall_agg", key = o.key, user_id = SYSTEM }
    end
    local aggs = {}
    if #keys > 0 then
      for _, a in ipairs(nk.storage_read(keys)) do aggs[a.key] = a.value end
    end
    local mine = {}
    if ctx.user_id and #keys > 0 then
      local mk = {}
      for _, o in ipairs(objects) do mk[#mk + 1] = { collection = "hall_stats", key = o.key, user_id = ctx.user_id } end
      for _, s in ipairs(nk.storage_read(mk)) do mine[s.key] = s.value end
    end
    for _, o in ipairs(objects or {}) do
      local v = o.value
      v.id = o.key
      v.agg = aggs[o.key] or empty_summary()
      v.mine = mine[o.key]
      out[#out + 1] = v
    end
    next_cursor = c
    cursor = c
    if not c or c == "" then break end
  end
  return nk.json_encode({ boards = out, cursor = next_cursor, now = math.floor(nk.time() / 1000), me = ctx.user_id })
end

local function hall_review(ctx, payload)
  if not is_moderator(ctx) then error("moderators only") end
  local req = nk.json_decode(payload)
  local id = tostring(req.id or "")
  if req.ok then
    local agg, version = read_one("hall_agg", id, SYSTEM)
    if not agg then error("no such board") end
    agg.reviewed = true
    agg.reports = 0
    nk.storage_write({ { collection = "hall_agg", key = id, user_id = SYSTEM, value = agg, version = version, permission_read = 2, permission_write = 0 } })
  else
    local board = read_one("hall_boards", id, nil)
    if board then
      nk.storage_delete({ { collection = "hall_boards", key = id, user_id = board.by_id } })
    end
  end
  return nk.json_encode({ ok = true })
end

if nk.register_rpc then
  nk.register_rpc(hall_publish, "hall_publish")
  nk.register_rpc(hall_stat, "hall_stat")
  nk.register_rpc(hall_list, "hall_list")
  nk.register_rpc(hall_review, "hall_review")
end

return M
