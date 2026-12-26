-- AICompanion resource planner v0.5.0
-- Selects only a small whitelist of vanilla ore tiles. It never chooses terrain,
-- player-built blocks, plants, objects, or arbitrary materials for destruction.

local Planner = {}
local MAX_SCAN_TILES = 256
local elapsed = 0
local failedTargets = {}
local lastDiagnostics = { reason = "not_scanned", scanned = 0, oreCandidates = 0 }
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

local function targetKey(position)
  if type(position) ~= "table" then return nil end
  local x, y = tonumber(position[1]), tonumber(position[2])
  if not x or not y then return nil end
  return tostring(math.floor(x)) .. ":" .. tostring(math.floor(y))
end

function Planner.isAllowedMaterial(material)
  return type(material) == "string" and ALLOWED_ORES[material] == true
end

function Planner.markFailed(position, reason, duration)
  local key = targetKey(position)
  if not key then return false end
  failedTargets[key] = {
    untilTime = elapsed + math.max(5, tonumber(duration) or 30),
    reason = tostring(reason or "unreachable")
  }
  return true
end

function Planner.clearFailure(position)
  local key = targetKey(position)
  if not key then return false end
  failedTargets[key] = nil
  return true
end

function Planner.update(dt)
  elapsed = elapsed + math.max(0, tonumber(dt) or 0)
  for key, failure in pairs(failedTargets) do
    if type(failure) ~= "table" or (tonumber(failure.untilTime) or 0) <= elapsed then
      failedTargets[key] = nil
    end
  end
end

function Planner.getAllowedMaterials()
  local result = {}
  for name in pairs(ALLOWED_ORES) do result[#result + 1] = name end
  table.sort(result)
  return result
end

function Planner.findNearest(center, radius)
  if type(center) ~= "table" or type(center[1]) ~= "number" or type(center[2]) ~= "number" then
    lastDiagnostics = { reason = "invalid_scan_origin", scanned = 0, oreCandidates = 0 }
    return nil, lastDiagnostics.reason
  end

  local active = activeAutonomousTarget()
  if active then
    lastDiagnostics = {
      reason = "active_autonomous_target",
      scanned = 0,
      oreCandidates = 1,
      selected = active.material,
      position = { active.position[1], active.position[2] }
    }
    return active, lastDiagnostics.reason
  end

  local mining = CompanionMining
  if type(mining) ~= "table" or type(mining.canMine) ~= "function" then
    lastDiagnostics = { reason = "mining_adapter_unavailable", scanned = 0, oreCandidates = 0 }
    return nil, lastDiagnostics.reason
  end
  local toolStatus = safeCall(mining, "getToolStatus")
  local canMine = safeCall(mining, "canMine")
  if canMine ~= true then
    local reason = type(toolStatus) == "table" and toolStatus.reason or "no_usable_mining_tool"
    lastDiagnostics = {
      reason = reason,
      scanned = 0,
      oreCandidates = 0,
      toolCount = type(toolStatus) == "table" and toolStatus.toolCount or 0
    }
    return nil, reason
  end
  if type(world) ~= "table" or type(world.material) ~= "function" then
    lastDiagnostics = { reason = "tile_material_api_unavailable", scanned = 0, oreCandidates = 0 }
    return nil, lastDiagnostics.reason
  end

  radius = math.max(1, math.min(8, tonumber(radius) or 6))
  local minX, maxX = math.floor(center[1] - radius), math.ceil(center[1] + radius)
  local minY, maxY = math.floor(center[2] - radius), math.ceil(center[2] + radius)
  local best = nil
  local inspected = 0
  local oreCandidates = 0
  local protectedCount = 0
  local coolingCount = 0

  -- Use direct tile-material queries rather than radialTileQuery. The latter's
  -- collision-set signature differs between API wrappers and silently made the
  -- previous planner report no resource on some runtimes.
  for x = minX, maxX do
    for y = minY, maxY do
      local position = { x, y }
      local tileDistance = distance(center, position)
      if tileDistance <= radius then
        inspected = inspected + 1
        local material = safeCall(world, "material", position, "foreground")
        if Planner.isAllowedMaterial(material) then
          oreCandidates = oreCandidates + 1
          local key = targetKey(position)
          local failure = key and failedTargets[key] or nil
          local coolingDown = type(failure) == "table"
            and (tonumber(failure.untilTime) or 0) > elapsed
          if coolingDown then
            coolingCount = coolingCount + 1
          else
            local protected = safeCall(world, "isTileProtected", position)
            if protected == true then
              protectedCount = protectedCount + 1
            elseif not best or tileDistance < best.distance then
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
  end

  lastDiagnostics = {
    reason = best and "ore_found" or "no_allowed_ore_nearby",
    scanned = inspected,
    oreCandidates = oreCandidates,
    protected = protectedCount,
    coolingDown = coolingCount,
    toolCount = type(toolStatus) == "table" and toolStatus.toolCount or 0,
    selectedTool = type(toolStatus) == "table" and toolStatus.selectedTool or nil,
    selected = best and best.material or nil,
    position = best and { best.position[1], best.position[2] } or nil,
    distance = best and best.distance or nil
  }

  return best, lastDiagnostics.reason
end

function Planner.getDiagnostics()
  local result = {}
  for key, value in pairs(lastDiagnostics or {}) do
    if type(value) == "table" then
      result[key] = { value[1], value[2] }
    else
      result[key] = value
    end
  end
  return result
end

Planner.version = "0.5.0"
CompanionResourcePlanner = Planner
return Planner
