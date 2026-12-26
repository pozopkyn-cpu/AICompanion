-- AICompanion resource planner v0.5.0
-- Selects only a small whitelist of vanilla ore tiles. It never chooses terrain,
-- player-built blocks, plants, objects, or arbitrary materials for destruction.

local Planner = {}
local MAX_SCAN_TILES = 256
local ALLOWED_ORES = {
  copperore = true,
  silverore = true,
  goldore = true,
  platinumore = true,
  diamondore = true,
  uraniumore = true,
  titaniumore = true,
  durasteelore = true,
  aegisaltore = true,
  feroziumore = true,
  violiumore = true,
  solariumore = true,
  rubiumore = true,
  ceruliumore = true
}

local function safeCall(owner, name, ...)
  if type(owner) ~= "table" or type(owner[name]) ~= "function" then return nil end
  local ok, result = pcall(owner[name], ...)
  if ok then return result end
  return nil
end

local function distance(a, b)
  local value = safeCall(world, "magnitude", a, b)
  if type(value) == "number" then return value end
  local dx = (tonumber(a[1]) or 0) - (tonumber(b[1]) or 0)
  local dy = (tonumber(a[2]) or 0) - (tonumber(b[2]) or 0)
  return math.sqrt(dx * dx + dy * dy)
end

local function activeAutonomousTarget()
  local mining = CompanionMining
  if type(mining) ~= "table" or type(mining.getStatus) ~= "function" then return nil end
  local status = mining.getStatus()
  if type(status) ~= "table" or status.active ~= true or status.owner ~= "autonomous" then return nil end
  if type(status.target) ~= "table" or type(status.target.position) ~= "table" then return nil end
  local position = status.target.position
  local material = safeCall(world, "material", position, status.target.layer or "foreground")
  if type(material) ~= "string" or not ALLOWED_ORES[material] then return nil end
  local origin = safeCall(entity, "position")
  return {
    position = { position[1], position[2] },
    layer = status.target.layer or "foreground",
    material = material,
    distance = type(origin) == "table" and distance(origin, position) or 0,
    active = true
  }
end

function Planner.isAllowedMaterial(material)
  return type(material) == "string" and ALLOWED_ORES[material] == true
end

function Planner.getAllowedMaterials()
  local result = {}
  for name in pairs(ALLOWED_ORES) do result[#result + 1] = name end
  table.sort(result)
  return result
end

function Planner.findNearest(center, radius)
  if type(center) ~= "table" or type(center[1]) ~= "number" or type(center[2]) ~= "number" then
    return nil, "invalid_scan_origin"
  end

  local active = activeAutonomousTarget()
  if active then return active end

  local mining = CompanionMining
  if type(mining) ~= "table" or type(mining.canMine) ~= "function" then
    return nil, "mining_adapter_unavailable"
  end
  local canMine = safeCall(mining, "canMine")
  if canMine ~= true then return nil, "no_usable_mining_tool" end
  if type(world) ~= "table" or type(world.radialTileQuery) ~= "function"
    or type(world.material) ~= "function" then
    return nil, "tile_query_api_unavailable"
  end

  radius = math.max(1, math.min(8, tonumber(radius) or 6))
  local ok, positions = pcall(world.radialTileQuery, center, radius, "foreground")
  if not ok or type(positions) ~= "table" then return nil, "tile_query_failed" end

  local best = nil
  local inspected = 0
  for _, rawPosition in ipairs(positions) do
    inspected = inspected + 1
    if inspected > MAX_SCAN_TILES then break end
    if type(rawPosition) == "table" and type(rawPosition[1]) == "number"
      and type(rawPosition[2]) == "number" then
      local position = { math.floor(rawPosition[1]), math.floor(rawPosition[2]) }
      local tileDistance = distance(center, position)
      if tileDistance <= radius and (not best or tileDistance < best.distance) then
        local material = safeCall(world, "material", position, "foreground")
        if Planner.isAllowedMaterial(material) then
          local protected = safeCall(world, "isTileProtected", position)
          if protected ~= true then
            best = {
              position = position,
              layer = "foreground",
              material = material,
              distance = tileDistance,
              active = false
            }
          end
        end
      end
    end
  end

  if not best then return nil, "no_allowed_ore_nearby" end
  return best
end

Planner.version = "0.5.0"
CompanionResourcePlanner = Planner
return Planner
