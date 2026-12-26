-- AICompanion: first-stage vanilla-style block mining
-- This module deliberately mines only an explicitly assigned target.
-- It does not autonomously destroy nearby terrain and does not equip mining
-- tools into NPC weapon slots (native miningtool/beamaxe handling by NPCs is
-- not established yet).

local Mining = {}

local DEFAULT_REACH = 5.0 -- practical NPC mining reach after grounded pathfinding; measured to tile center
local DEFAULT_DAMAGE_TYPE = "blockish"
local DEFAULT_LAYER = "foreground"
local TARGET_EPSILON = 0.15

local function log(message)
  if sb and sb.logInfo then
    sb.logInfo("[AICompanion][Mining] " .. tostring(message))
  end
end

local function validPosition(position)
  return type(position) == "table" and
    type(position[1]) == "number" and
    type(position[2]) == "number"
end

local function tilePosition(position)
  return { math.floor(position[1]), math.floor(position[2]) }
end

local function tileCenter(position)
  return { position[1] + 0.5, position[2] + 0.5 }
end

local function itemConfigFor(descriptor)
  if type(descriptor) ~= "table" or type(descriptor.name) ~= "string" then
    return nil
  end
  if type(root) ~= "table" or type(root.itemConfig) ~= "function" then
    return nil
  end

  local ok, result = pcall(root.itemConfig, {
    name = descriptor.name,
    count = 1,
    parameters = descriptor.parameters
  })
  if not ok or type(result) ~= "table" then
    return nil
  end

  -- root.itemConfig normally returns {config = ..., parameters = ...}.
  -- Accept a direct config table too, so this helper is tolerant of API wrappers.
  if type(result.config) == "table" then
    return result.config
  end
  return result
end

local function isMiningTool(descriptor)
  if type(descriptor) ~= "table" or type(descriptor.name) ~= "string" then
    return false
  end
  if type(root) ~= "table" or type(root.itemType) ~= "function" then
    return false
  end

  local ok, itemType = pcall(root.itemType, descriptor.name)
  return ok and (itemType == "miningtool" or itemType == "beamminingtool")
end

local function getInventory()
  if type(storage) ~= "table" then return nil end
  local inventory = storage.companionInventory
  if type(inventory) ~= "table" or type(inventory.slots) ~= "table" then
    return nil
  end
  return inventory
end

local function descriptorAtInventoryIndex(index)
  local inventory = getInventory()
  if not inventory then return nil end
  local descriptor = inventory.slots[index]
  if type(descriptor) ~= "table" or type(descriptor.name) ~= "string" then
    return nil
  end
  return descriptor
end

local function toolStats(descriptor)
  if not isMiningTool(descriptor) then return nil end
  local config = itemConfigFor(descriptor)
  if not config then return nil end

  local damage = tonumber(config.tileDamage)
  local fireTime = tonumber(config.fireTime)
  local harvestLevel = tonumber(config.harvestLevel)

  -- Some special tools (for example fish axes) are not ordinary block-mining
  -- tools and do not provide the complete set of mining parameters.
  if not damage or damage <= 0 or not fireTime or fireTime <= 0 then
    return nil
  end

  return {
    config = config,
    damage = damage,
    fireTime = fireTime,
    harvestLevel = harvestLevel or 99,
    durability = tonumber(config.durability),
    durabilityPerUse = tonumber(config.durabilityPerUse),
    damageBlunted = tonumber(config.tileDamageBlunted),
    score = damage / fireTime
  }
end

local function chooseTool()
  local inventory = getInventory()
  if not inventory then return nil end

  local best
  for index, descriptor in ipairs(inventory.slots) do
    local stats = toolStats(descriptor)
    if stats then
      local currentDurability = stats.durability
      if currentDurability then
        local parameters = descriptor.parameters
        if type(parameters) == "table" and
           type(parameters.companionMiningDurability) == "number" then
          currentDurability = parameters.companionMiningDurability
        end
      end

      local usable = not stats.durability or currentDurability > 0
      if usable then
        local candidate = {
          index = index,
          descriptor = descriptor,
          stats = stats,
          remainingDurability = currentDurability
        }
        if not best or candidate.stats.score > best.stats.score then
          best = candidate
        end
      end
    end
  end

  return best
end

local function decrementToolDurability(tool)
  local stats = tool.stats
  if not stats.durability or not stats.durabilityPerUse then
    return true
  end

  local descriptor = descriptorAtInventoryIndex(tool.index)
  if not descriptor then return false end

  descriptor.parameters = descriptor.parameters or {}
  local remaining = tonumber(descriptor.parameters.companionMiningDurability)
  if remaining == nil then remaining = stats.durability end
  remaining = remaining - stats.durabilityPerUse

  if remaining <= 0 then
    local inventory = getInventory()
    table.remove(inventory.slots, tool.index)
    log("TOOL BROKE | " .. descriptor.name)
    return false
  end

  descriptor.parameters.companionMiningDurability = remaining
  return true
end

local function getTargetMaterial(target)
  if type(world) ~= "table" or type(world.material) ~= "function" then
    return nil
  end
  return world.material(target.position, target.layer)
end

-- Procedural trees and hanging vines are exposed by Starbound as "plant"
-- entities. Their occupied tile cells are returned by world.objectSpaces().
local function getPlantSpaces(plantId)
  if type(world) ~= "table" or type(world.objectSpaces) ~= "function" then
    return nil
  end
  local ok, spaces = pcall(world.objectSpaces, plantId)
  if not ok or type(spaces) ~= "table" then return nil end
  return spaces
end

local function plantOrigin(plantId)
  if type(world) == "table" and type(world.entityPosition) == "function" then
    local ok, position = pcall(world.entityPosition, plantId)
    if ok and validPosition(position) then return position end
  end
  return nil
end

local function plantContainsTile(plantId, requestedTile)
  if not validPosition(requestedTile) then return false end
  local spaces = getPlantSpaces(plantId)
  if not spaces then return false end
  local origin = plantOrigin(plantId)
  local wanted = tilePosition(requestedTile)

  for _, space in ipairs(spaces) do
    if validPosition(space) then
      local absolute = tilePosition(space)
      if absolute[1] == wanted[1] and absolute[2] == wanted[2] then
        return true
      end
      if origin then
        local localTile = {
          math.floor(origin[1] + space[1]),
          math.floor(origin[2] + space[2])
        }
        if localTile[1] == wanted[1] and localTile[2] == wanted[2] then
          return true
        end
      end
    end
  end
  return false
end

local function nearestPlantTile(plantId, fromPosition)
  local spaces = getPlantSpaces(plantId)
  if not spaces then return nil end
  local origin = plantOrigin(plantId)
  local bestTile, bestDistance

  local function consider(tile)
    local center = tileCenter(tile)
    local dx = center[1] - fromPosition[1]
    local dy = center[2] - fromPosition[2]
    local currentDistance = math.sqrt(dx * dx + dy * dy)
    if not bestDistance or currentDistance < bestDistance then
      bestTile, bestDistance = tile, currentDistance
    end
  end

  for _, space in ipairs(spaces) do
    if validPosition(space) then
      consider(tilePosition(space))
      if origin then
        consider({
          math.floor(origin[1] + space[1]),
          math.floor(origin[2] + space[2])
        })
      end
    end
  end
  return bestTile, bestDistance
end

local function targetCenter(target)
  if type(target) ~= "table" then return nil end
  -- The selected plant cell must remain fixed while the NPC follows its path.
  -- It is advanced only after the current occupied cell is actually removed.
  if validPosition(target.position) then
    return tileCenter(target.position)
  end
  return nil
end

function Mining.init()
  self.companionMining = self.companionMining or {
    target = nil,
    timer = 0,
    enabled = true,
    lastStatus = nil,
    pathFailures = 0,
    pathRetryTimer = 0,
    outOfReachElapsed = 0
  }
  log("MODULE INITIALIZED | explicit-target mode | v0.5.1")
end

function Mining.setTarget(position, layer, owner)
  if not validPosition(position) then
    return false, "invalid position"
  end
  layer = layer or DEFAULT_LAYER
  if layer ~= "foreground" and layer ~= "background" then
    return false, "invalid layer"
  end

  self.companionMining = self.companionMining or {}
  self.companionMining.target = {
    kind = "tile",
    position = tilePosition(position),
    layer = layer
  }
  self.companionMining.owner = type(owner) == "string" and owner or "manual"
  self.companionMining.timer = 0
  self.companionMining.lastStatus = nil
  self.companionMining.pathFailures = 0
  self.companionMining.pathRetryTimer = 0
  self.companionMining.outOfReachElapsed = 0
  self.companionMining.approachSide = nil
  log("TARGET SET | " .. self.companionMining.target.position[1] .. "," ..
    self.companionMining.target.position[2] .. " | " .. layer)
  return true
end

function Mining.setPlantTarget(plantId, requestedTile)
  if type(plantId) ~= "number" then
    return false, "invalid_plant_id"
  end
  if type(world) ~= "table" or type(world.entityExists) ~= "function" or
     type(world.entityType) ~= "function" or type(world.objectSpaces) ~= "function" then
    return false, "plant_query_api_unavailable"
  end

  local existsOk, exists = pcall(world.entityExists, plantId)
  if not existsOk or not exists then return false, "plant_not_found" end
  local typeOk, entityKind = pcall(world.entityType, plantId)
  if not typeOk or entityKind ~= "plant" then return false, "target_is_not_plant" end

  local position = mcontroller.position()
  local targetTile
  if validPosition(requestedTile) then
    requestedTile = tilePosition(requestedTile)
    if not plantContainsTile(plantId, requestedTile) then
      return false, "tile_not_occupied_by_plant"
    end
    targetTile = requestedTile
  else
    targetTile = nearestPlantTile(plantId, position)
  end
  if not targetTile then return false, "plant_spaces_unavailable" end

  self.companionMining = self.companionMining or {}
  self.companionMining.target = {
    kind = "plant",
    entityId = plantId,
    position = targetTile
  }
  self.companionMining.owner = "manual"
  self.companionMining.timer = 0
  self.companionMining.lastStatus = nil
  self.companionMining.pathFailures = 0
  self.companionMining.pathRetryTimer = 0
  self.companionMining.outOfReachElapsed = 0
  self.companionMining.approachSide = nil
  log("PLANT TARGET SET | id=" .. tostring(plantId) .. " | tile=" ..
    targetTile[1] .. "," .. targetTile[2])
  return true
end

function Mining.clearTarget(reason)
  if self.companionMining then
    self.companionMining.target = nil
    self.companionMining.timer = 0
    self.companionMining.lastStatus = reason or "stopped"
  end
  return true
end

function Mining.isActive()
  return type(self.companionMining) == "table" and
    self.companionMining.enabled and self.companionMining.target ~= nil
end

function Mining.getApproachPosition()
  local state = self.companionMining
  if type(state) ~= "table" or not state.enabled or not state.target then
    return nil
  end

  local target = state.target
  local currentPosition = mcontroller.position()
  local center = targetCenter(target)
  if not center then return nil end
  local nearestSide = currentPosition[1] <= center[1] and -1 or 1
  local side = state.approachSide or nearestSide

  -- Aim for a standing point beside the target, never inside its occupied cell.
  return {center[1] + side * 1.35, center[2] + 0.5}
end

function Mining.canMine()
  return chooseTool() ~= nil
end

-- Read-only diagnostic used by the autonomous planner. It exposes neither
-- inventory mutation nor item parameters to external callers.
function Mining.getToolStatus()
  local inventory = getInventory()
  if not inventory then
    return { available = false, reason = "inventory_unavailable", toolCount = 0 }
  end
  local toolCount = 0
  for _, descriptor in ipairs(inventory.slots) do
    if isMiningTool(descriptor) then toolCount = toolCount + 1 end
  end
  local selected = chooseTool()
  if not selected then
    return {
      available = false,
      reason = toolCount > 0 and "no_usable_mining_tool" or "no_mining_tool_in_inventory",
      toolCount = toolCount
    }
  end
  return {
    available = true,
    reason = "ready",
    toolCount = toolCount,
    selectedTool = selected.descriptor.name,
    durability = selected.remainingDurability
  }
end

function Mining.isInReach()
  local state = self.companionMining
  if type(state) ~= "table" or not state.enabled or not state.target then
    return false, nil
  end
  local position = mcontroller.position()
  local center = targetCenter(state.target)
  if not center then return false, nil end
  local distance
  if type(world) == "table" and type(world.magnitude) == "function" then
    local ok, value = pcall(world.magnitude, position, center)
    if ok and type(value) == "number" then distance = value end
  end
  if not distance then
    local dx, dy = center[1] - position[1], center[2] - position[2]
    distance = math.sqrt(dx * dx + dy * dy)
  end
  log("REACH CHECK | kind=" .. tostring(state.target.kind or "tile") ..
    " | npc=" .. string.format("%.2f,%.2f", position[1], position[2]) ..
    " | target=" .. string.format("%.2f,%.2f", center[1], center[2]) ..
    " | distance=" .. string.format("%.2f", distance) ..
    " | limit=" .. tostring(DEFAULT_REACH))
  return distance <= DEFAULT_REACH, distance
end

function Mining.getStatus()
  local state = self.companionMining
  if type(state) ~= "table" then
    return { active = false, reason = "not_initialized" }
  end
  return {
    active = state.enabled and state.target ~= nil,
    reason = state.lastStatus,
    owner = state.owner or "manual",
    target = state.target and {
      kind = state.target.kind or "tile",
      position = state.target.position and { state.target.position[1], state.target.position[2] } or nil,
      layer = state.target.layer,
      entityId = state.target.entityId
    } or nil,
    pathFailures = state.pathFailures or 0,
    pathRetryRemaining = state.pathRetryTimer or 0
  }
end

function Mining.pathRetryRemaining()
  local state = self.companionMining
  if type(state) ~= "table" then return 0 end
  return math.max(0, tonumber(state.pathRetryTimer) or 0)
end

function Mining.pathFailed()
  local state = self.companionMining
  if type(state) ~= "table" or not state.target then return end

  state.pathFailures = (state.pathFailures or 0) + 1
  state.pathRetryTimer = 3.0
  local center = targetCenter(state.target) or tileCenter(state.target.position)
  state.approachSide = -(state.approachSide or
    (mcontroller.position()[1] <= center[1] and -1 or 1))
  log("PATH FAILED | attempt=" .. tostring(state.pathFailures))

  if state.pathFailures >= 3 then
    Mining.clearTarget("pathfinding failed repeatedly")
    log("TARGET CANCELLED | unreachable after 3 path attempts")
  end
end

function Mining.update(dt)
  local state = self.companionMining
  if type(state) ~= "table" or not state.enabled or not state.target then
    return
  end

  if state.lastStatus == "out of reach" then
    state.outOfReachElapsed = (state.outOfReachElapsed or 0) + dt
    if state.outOfReachElapsed >= 12.0 then
      local targetKind = state.target.kind or "tile"
      Mining.clearTarget("target unreachable")
      log("TARGET CANCELLED | kind=" .. tostring(targetKind) .. " | reason=out_of_reach_timeout")
      return
    end
  else
    state.outOfReachElapsed = 0
  end

  state.timer = math.max(0, (state.timer or 0) - dt)
  state.pathRetryTimer = math.max(0, (state.pathRetryTimer or 0) - dt)
  if state.timer > 0 or state.pathRetryTimer > 0 then return end

  local target = state.target

  if target.kind == "plant" then
    local existsOk, exists = pcall(world.entityExists, target.entityId)
    if not existsOk or not exists then
      Mining.clearTarget("plant felled")
      log("PLANT FELLED | id=" .. tostring(target.entityId))
      return
    end

    local typeOk, entityKind = pcall(world.entityType, target.entityId)
    if not typeOk or entityKind ~= "plant" then
      Mining.clearTarget("plant target no longer valid")
      return
    end

    local position = mcontroller.position()
    local plantTile = target.position
    if not plantContainsTile(target.entityId, plantTile) then
      local nextTile = nearestPlantTile(target.entityId, position)
      if not nextTile then
        state.timer = 0.5
        return
      end
      target.position = nextTile
      plantTile = nextTile
      log("PLANT TARGET CELL ADVANCED | tile=" .. plantTile[1] .. "," .. plantTile[2])
    end

    local center = tileCenter(plantTile)
    local dx, dy = center[1] - position[1], center[2] - position[2]
    local targetDistance = math.sqrt(dx * dx + dy * dy)
    if targetDistance > DEFAULT_REACH then
      if state.lastStatus ~= "out of reach" then
        log("PLANT OUT OF REACH | distance=" .. string.format("%.2f", targetDistance))
        state.lastStatus = "out of reach"
      end
      state.timer = 0.25
      return
    end

    local tool = chooseTool()
    if not tool then
      if state.lastStatus ~= "no mining tool" then
        log("NO USABLE MINING TOOL FOR PLANT HARVEST")
        state.lastStatus = "no mining tool"
      end
      state.timer = 1.0
      return
    end

    if type(world.damageTiles) ~= "function" then
      log("ERROR | world.damageTiles unavailable for plant harvesting")
      state.timer = 1.0
      return
    end

    -- Starbound's plantish tile-damage type is the native damage category for
    -- plants. objectSpaces() supplies the occupied cells for trees and vines.
    -- Try foreground first, then background; only one successful hit is applied.
    local damaged, damagedLayer = false, nil
    local appliedDamage = tool.stats.damage
    log("PLANT DAMAGE REQUEST | id=" .. tostring(target.entityId) ..
      " | tile=" .. plantTile[1] .. "," .. plantTile[2] ..
      " | tool=" .. tostring(tool.descriptor.name) ..
      " | damage=" .. tostring(tool.stats.damage) ..
      " | harvestLevel=" .. tostring(tool.stats.harvestLevel))
    for _, layer in ipairs({ "foreground", "background" }) do
      appliedDamage = tool.stats.damage
      if layer == "background" and tool.stats.damageBlunted then
        appliedDamage = tool.stats.damageBlunted
      end
      local ok, result = pcall(
        world.damageTiles,
        { plantTile },
        layer,
        position,
        "plantish",
        appliedDamage,
        tool.stats.harvestLevel,
        entity.id()
      )
      if ok and result == true then
        damaged = true
        damagedLayer = layer
        break
      elseif not ok then
        log("PLANT DAMAGE CALL FAILED | layer=" .. layer .. " | " .. tostring(result))
      end
    end

    if not damaged then
      Mining.clearTarget("plant rejected damage")
      log("PLANT DAMAGE REJECTED | id=" .. tostring(target.entityId) ..
        " | tile=" .. plantTile[1] .. "," .. plantTile[2])
      return
    end

    decrementToolDurability(tool)
    state.pathFailures = 0
    state.lastStatus = "working"
    log("PLANT HIT | tool=" .. tool.descriptor.name ..
      " | id=" .. tostring(target.entityId) ..
      " | layer=" .. tostring(damagedLayer) ..
      " | damage=" .. tostring(appliedDamage))

    local stillExistsOk, stillExists = pcall(world.entityExists, target.entityId)
    if not stillExistsOk or not stillExists then
      Mining.clearTarget("plant felled")
      log("PLANT FELLED | id=" .. tostring(target.entityId))
      return
    end

    state.timer = tool.stats.fireTime
    return
  end

  local material = getTargetMaterial(target)
  if material == false then
    Mining.clearTarget("tile already empty")
    return
  elseif material == nil then
    -- nil means unloaded/null material in the standard World API; do not clear
    -- a task just because its region is temporarily unavailable.
    state.timer = 0.5
    return
  end

  if type(world.isTileProtected) == "function" and
     world.isTileProtected(target.position) then
    Mining.clearTarget("protected tile")
    return
  end

  local position = mcontroller.position()
  local center = tileCenter(target.position)
  local distance
  if type(world.magnitude) == "function" then
    distance = world.magnitude(position, center)
  else
    local dx, dy = center[1] - position[1], center[2] - position[2]
    distance = math.sqrt(dx * dx + dy * dy)
  end

  if distance > DEFAULT_REACH then
    if state.lastStatus ~= "out of reach" then
      log("TARGET OUT OF REACH | npc=" .. string.format("%.2f,%.2f", position[1], position[2]) ..
        " | target=" .. string.format("%.2f,%.2f", center[1], center[2]) ..
        " | distance=" .. string.format("%.2f", distance) ..
        " | limit=" .. tostring(DEFAULT_REACH))
      state.lastStatus = "out of reach"
    end
    state.timer = 0.25
    return
  end

  local tool = chooseTool()
  if not tool then
    if state.lastStatus ~= "no mining tool" then
      log("NO USABLE MINING TOOL IN COMPANION INVENTORY")
      state.lastStatus = "no mining tool"
    end
    state.timer = 1.0
    return
  end

  local damage = tool.stats.damage
  if target.layer == "background" and tool.stats.damageBlunted then
    damage = tool.stats.damageBlunted
  end

  if type(world.damageTiles) ~= "function" then
    log("ERROR | world.damageTiles unavailable")
    state.timer = 1.0
    return
  end

  log("TILE DAMAGE REQUEST | tile=" .. target.position[1] .. "," .. target.position[2] ..
    " | material=" .. tostring(material) ..
    " | tool=" .. tostring(tool.descriptor.name) ..
    " | damage=" .. tostring(damage) ..
    " | harvestLevel=" .. tostring(tool.stats.harvestLevel))

  -- Vanilla pickslash uses beamish, while vanilla laser mining uses blockish.
  -- Native miningtool configs do not expose a damage-type field; blockish is
  -- therefore used as the standard mining damage type for this first pass.
  local ok, damaged = pcall(
    world.damageTiles,
    { target.position },
    target.layer,
    position,
    DEFAULT_DAMAGE_TYPE,
    damage,
    tool.stats.harvestLevel,
    entity.id()
  )

  if not ok then
    log("DAMAGE CALL FAILED | " .. tostring(damaged))
    state.timer = 1.0
    return
  end

  if damaged then
    decrementToolDurability(tool)
    state.pathFailures = 0
    state.lastStatus = "working"
    log("TILE HIT | tool=" .. tool.descriptor.name ..
      " | material=" .. tostring(material) ..
      " | damage=" .. tostring(damage))
  else
    -- A false result can mean the tile cannot be damaged by this tool or the
    -- target has become invalid. Stop rather than repeatedly hitting it.
    Mining.clearTarget("tile rejected damage")
    return
  end

  state.timer = tool.stats.fireTime

  local after = getTargetMaterial(target)
  if after == false then
    Mining.clearTarget("tile mined")
    log("TARGET MINED | " .. tostring(material))
  end
end

-- Compatibility export for the installed companion.lua loader.
-- The active mod revision reads CompanionMining after require().
CompanionMining = Mining

return Mining
