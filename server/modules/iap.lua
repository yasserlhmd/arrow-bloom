--[[
Purchases and privacy (Phase A, step A6).

RPC
  verify_receipt {product, token, provider} -> {ok, product}
    Phase A: only "stub" test tokens ("test:<product>:<n>") pass, and only
    when the server runs with env IAP_ALLOW_TEST = "1" (local and CI).
    Phase B adds Google Play (purchases.products.get) and Apple (App Store
    Server API) checks here. Each token counts once (storage iap_tokens).
  account_delete {} -> {ok}
    "Delete my data": removes the player's storage objects in the game's
    collections and the account itself.
]]

local nk = require("nakama")

local M = {}
M.COLLECTIONS = { "cloud", "wallet", "journal", "academy", "feedback", "feedback_day", "iap_tokens", "profile" }

local function env(ctx, key)
  return ctx and ctx.env and ctx.env[key] or nil
end

function M.check_token(provider, product, token, allow_test)
  if type(product) ~= "string" or product == "" or not string.match(product, "^[%w_]+$") then
    return false, "bad product"
  end
  if type(token) ~= "string" or #token > 4096 then return false, "bad token" end
  if provider == "stub" then
    if not allow_test then return false, "test purchases are off" end
    if string.sub(token, 1, #("test:" .. product .. ":")) ~= "test:" .. product .. ":" then
      return false, "token does not match product"
    end
    return true
  end
  return false, "provider " .. tostring(provider) .. " not set up"
end

local function verify_receipt(ctx, payload)
  if not ctx.user_id then error("login first") end
  local req = nk.json_decode(payload)
  local ok, err = M.check_token(req.provider, req.product, req.token, env(ctx, "IAP_ALLOW_TEST") == "1")
  if not ok then return nk.json_encode({ ok = false, error = err }) end
  local key = string.sub(nk.sha256_hash and nk.sha256_hash(req.token) or req.token, 1, 120)
  local seen = nk.storage_read({ { collection = "iap_tokens", key = key, user_id = ctx.user_id } })
  if seen and #seen > 0 then return nk.json_encode({ ok = false, error = "already used" }) end
  nk.storage_write({ { collection = "iap_tokens", key = key, user_id = ctx.user_id,
    value = { product = req.product, provider = req.provider, at = math.floor(nk.time() / 1000) },
    permission_read = 0, permission_write = 0 } })
  return nk.json_encode({ ok = true, product = req.product })
end

local function account_delete(ctx, payload)
  if not ctx.user_id then error("login first") end
  local dels = {}
  for _, c in ipairs(M.COLLECTIONS) do
    local cursor = nil
    repeat
      local objs, next_cursor = nk.storage_list(ctx.user_id, c, 100, cursor)
      for _, o in ipairs(objs or {}) do
        table.insert(dels, { collection = c, key = o.key, user_id = ctx.user_id })
      end
      cursor = next_cursor
    until cursor == nil or cursor == ""
  end
  if #dels > 0 then nk.storage_delete(dels) end
  if nk.account_delete_id then nk.account_delete_id(ctx.user_id, false) end
  return nk.json_encode({ ok = true, deleted = #dels })
end

if nk.register_rpc then
  nk.register_rpc(verify_receipt, "verify_receipt")
  nk.register_rpc(account_delete, "account_delete")
end

return M
