--[[
Tester feedback from the game's "Send feedback" panel (game/scripts/tester.gd).

Storage
  feedback / <id>     owner = player, no client read or write
      {note, rating, level, mode, progress, version, channel, build, device, t, at}
  feedback_day / <YYYY-MM-DD>   owner = player: notes sent that day (limit)

Read notes in the Nakama console: Storage, collection "feedback".

RPC
  feedback {id, note, rating, level, mode, progress, version, channel, build, device, t} -> {ok}
]]

local nk = require("nakama")

local M = {}
M.MAX_PER_DAY = 30

local function str(v, n)
  if v == nil then return "" end
  return string.sub(tostring(v), 1, n)
end

function M.clean(req)
  local rating = math.floor(tonumber(req.rating) or 0)
  if rating < 0 or rating > 5 then rating = 0 end
  local item = {
    note = str(req.note, 1000),
    rating = rating,
    level = str(req.level, 40),
    mode = str(req.mode, 20),
    progress = math.floor(tonumber(req.progress) or 0),
    version = str(req.version, 20),
    channel = str(req.channel, 10),
    build = str(req.build, 12),
    device = str(req.device, 200),
    t = math.floor(tonumber(req.t) or 0),
  }
  if item.note == "" and item.rating == 0 then return nil, "empty feedback" end
  return item
end

local function feedback(ctx, payload)
  if not ctx.user_id then error("login first") end
  local req = nk.json_decode(payload)
  local item, err = M.clean(req)
  if not item then error(err) end
  local id = str(req.id, 40)
  if id == "" or not string.match(id, "^[%w%-]+$") then id = tostring(nk.time()) end
  item.at = math.floor(nk.time() / 1000)
  local day = os.date("!%Y-%m-%d", item.at)
  local seen = nk.storage_read({ { collection = "feedback", key = id, user_id = ctx.user_id } })
  if seen and #seen > 0 then return nk.json_encode({ ok = true, again = true }) end
  local count = 0
  local version = nil
  for _, o in ipairs(nk.storage_read({ { collection = "feedback_day", key = day, user_id = ctx.user_id } }) or {}) do
    count = tonumber(o.value.n) or 0
    version = o.version
  end
  if count >= M.MAX_PER_DAY then error("too much feedback today") end
  nk.storage_write({
    { collection = "feedback", key = id, user_id = ctx.user_id, value = item, permission_read = 0, permission_write = 0 },
    { collection = "feedback_day", key = day, user_id = ctx.user_id, value = { n = count + 1 }, version = version, permission_read = 0, permission_write = 0 },
  })
  return nk.json_encode({ ok = true })
end

if nk.register_rpc then
  nk.register_rpc(feedback, "feedback")
end

return M
