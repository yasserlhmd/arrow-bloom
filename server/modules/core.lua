-- Arrow Bloom server basics shared by every feature.
local nk = require("nakama")

-- A "moderators" group for the Puzzle Hall. Add people in the console.
nk.run_once(function(context)
  local groups = nk.groups_list("moderators", nil, nil, nil, 1)
  if groups == nil or #groups == 0 then
    -- Groups need a real user as owner: a fixed server-owned account.
    local owner = nk.authenticate_custom("arrowbloom-server-owner", "arrowbloom", true)
    local ok, err = pcall(nk.group_create, owner, "moderators", owner, "en",
      "Arrow Bloom moderators", nil, false, {}, 100)
    if not ok then nk.logger_warn("moderators group: " .. tostring(err)) end
  end
end)

-- Cheap check for the game and the deploy job.
nk.register_rpc(function(context, payload)
  return nk.json_encode({ ok = true, time = nk.time() })
end, "ping")
