-- AICompanion: safe snapshot of nearby players and hostile creatures
-- Version: 0.5.0
-- Uses documented Starbound world/entity queries. No movement or combat actions here.

local Context = {}

-- Loaded by companion_ai_integration.lua before this context module.
-- Keep this optional so isolated Lua mocks can run without Starbound's require path.
local resourcePlanner = CompanionResourcePlanner
local UPDATE_INTERVAL = 1.0
local elapsed = 0
local cachedContext = nil
local diagnosticElapsed = 0
local DIAGNOSTIC_INTERVAL = 5.0
local emptyPlayerQuerySeconds = 0
local EMPTY_QUERY_CONFIRM_SECONDS = 3.0

local function safeCall(owner, methodName, ...)
  if type(owner) ~= "table" or type(owner[methodName]) ~= "function" then return nil end
  local ok, result = pcall(owner[methodName], ...)
  if ok then return result end
  return nil
end

local function vectorDistance(a, b)
  if type(world) == "table" and type(world.magnitude) == "function" then
    local ok, value = pcall(world.magnitude, a, b)
    if ok and type(value) == "number" then return value end
  end
  if type(a) == "table" and type(b) == "table" then
    local dx = (tonumber(a[1]) or 0) - (tonumber(b[1]) or 0)
    local dy = (tonumber(a[2]) or 0) - (tonumber(b[2]) or 0)
    return math.sqrt(dx * dx + dy * dy)
  end
  return nil
end

local function healthRatio(entityId)
  local health = safeCall(world, "entityHealth", entityId)
  if type(health) ~= "table" then return 1 end
  local current = tonumber(health[1])
  local maximum = tonumber(health[2])
  if not current or not maximum or maximum <= 0 then return 1 end
  return math.max(0, math.min(1, current / maximum))
end

local function queryPlayers(center, radius)
  if type(world) ~= "table" or type(world.playerQuery) ~= "function" then
    return {}, false, "playerQuery_unavailable"
  end
  local ok, result = pcall(world.playerQuery, center, radius, { order = "nearest" })
  if not ok then return {}, false, tostring(result) end
  if type(result) ~= "table" then return {}, false, "playerQuery_non_table_result" end
  return result, true, nil
end

local function playerIdentity(playerId)
  local uniqueId = safeCall(world, "entityUniqueId", playerId)
  if type(uniqueId) == "string" and uniqueId ~= "" then
    -- Keep the raw key: current companion.lua already indexes storage.playersMemory by it.
    return uniqueId, true
  end
  -- Current legacy handler falls back to tostring(playerId); same behavior, but marked session-only.
  return tostring(playerId), false
end

local function findNearbyHostiles(center, radius, targetId)
  local result = { count = 0, nearestDistance = nil, nearestId = nil }
  local monsters = safeCall(world, "monsterQuery", center, radius, { order = "nearest" }) or {}
  if type(monsters) ~= "table" then return result end

  for _, monsterId in ipairs(monsters) do
    local aggressive = safeCall(world, "entityAggressive", monsterId) == true
    local canDamage = targetId ~= nil and safeCall(world, "entityCanDamage", monsterId, targetId) == true
    if aggressive and canDamage then
      local position = safeCall(world, "entityPosition", monsterId)
      local distance = position and vectorDistance(center, position) or nil
      result.count = result.count + 1
      if distance and (result.nearestDistance == nil or distance < result.nearestDistance) then
        result.nearestDistance = distance
        result.nearestId = monsterId
      end
    end
  end
  return result
end

local function inventoryHasRoom()
  if type(storage) ~= "table" or type(storage.companionInventory) ~= "table" then
    return true -- inventory may be initialized later in the NPC init sequence
  end
  local inventory = storage.companionInventory
  local slots = type(inventory.slots) == "table" and inventory.slots or {}
  local used = 0
  for _, descriptor in pairs(slots) do
    if type(descriptor) == "table" and descriptor.name then used = used + 1 end
  end
  local capacity = math.max(0, tonumber(inventory.capacity) or 20)
  return used < capacity
end

local function isMiningToolDrop(descriptor)
  if type(descriptor) ~= "table" or type(descriptor.name) ~= "string"
    or type(root) ~= "table" or type(root.itemType) ~= "function" then
    return false
  end
  local ok, itemType = pcall(root.itemType, descriptor.name)
  return ok and (itemType == "miningtool" or itemType == "beamminingtool")
end

local function findUsefulItem(center, radius)
  if not inventoryHasRoom() then return nil end
  local drops = safeCall(world, "itemDropQuery", center, radius, { order = "nearest" }) or {}
  if type(drops) ~= "table" then return nil end

  local needsMiningTool = type(CompanionMining) == "table"
    and type(CompanionMining.canMine) == "function"
    and safeCall(CompanionMining, "canMine") ~= true
  local bestItem, bestTool
  for _, dropId in ipairs(drops) do
    local descriptor = safeCall(world, "itemDropItem", dropId)
    if type(descriptor) == "table" and type(descriptor.name) == "string" and descriptor.name ~= "" then
      local position = safeCall(world, "entityPosition", dropId)
      local distance = position and vectorDistance(center, position) or nil
      if type(position) == "table" and type(distance) == "number" then
        local candidate = {
          entityId = dropId,
          name = descriptor.name,
          count = tonumber(descriptor.count) or 1,
          position = { position[1], position[2] },
          distance = distance,
          itemRole = isMiningToolDrop(descriptor) and "mining_tool" or "general"
        }
        if candidate.itemRole == "mining_tool" and needsMiningTool then
          if not bestTool or distance < bestTool.distance then bestTool = candidate end
        elseif not bestItem or distance < bestItem.distance then
          bestItem = candidate
        end
      end
    end
  end

  -- When the companion cannot mine, a dropped mining tool is a strategic
  -- prerequisite and takes priority over ordinary nearby loot.
  return bestTool or bestItem
end

local function findPointOfInterest(center, radius, memory)
  if type(world) ~= "table" or type(world.objectQuery) ~= "function" then return nil end
  local ok, objectIds = pcall(world.objectQuery, center, radius or 14)
  if not ok or type(objectIds) ~= "table" then return nil end

  local best = nil
  for _, objectId in ipairs(objectIds) do
    local position = safeCall(world, "entityPosition", objectId)
    local name = safeCall(world, "entityName", objectId)
    if type(position) == "table" and type(name) == "string" and name ~= "" then
      local distance = vectorDistance(center, position)
      if distance and distance >= 2.5 then
        local tileX, tileY = math.floor(position[1]), math.floor(position[2])
        local keyName = string.sub(name, 1, 32)
        local key = "poi:" .. keyName .. ":" .. tostring(tileX) .. ":" .. tostring(tileY)
        local known = memory and type(memory.getFact) == "function" and memory.getFact(key) ~= nil
        if not known and (not best or distance < best.distance) then
          best = {
            entityId = objectId,
            name = name,
            key = key,
            position = { position[1], position[2] },
            distance = distance
          }
        end
      end
    end
  end
  return best
end

local function build(options, memory)
  options = type(options) == "table" and options or {}
  local selfId = safeCall(entity, "id")
  local selfPosition = safeCall(entity, "position")
  if selfId == nil or type(selfPosition) ~= "table" then
    return {
      threatLevel = 0,
      healthRatio = 1,
      playerVisible = false,
      explorationAllowed = options.explorationAllowed ~= false,
      activeTask = options.activeTask == true,
      taskBlocked = options.taskBlocked == true,
      usefulItemNearby = options.usefulItemNearby == true,
      resourceNearby = false,
      nearbyResource = nil,
      pointOfInterest = options.pointOfInterest == true,
      sensorSelfAvailable = false,
      sensorSelfId = selfId,
      sensorPlayerQueryOk = false,
      sensorPlayerQueryError = "self_entity_state_unavailable",
      sensorNoPlayersConfirmed = false,
      sensorPlayerCount = 0,
      sensorVisiblePlayerCount = 0,
      sensorNearestPlayerId = nil,
      sensorNearestPlayerDistance = nil,
      sensorNearestPlayerVisible = false,
      sensorNearestPlayerIdentity = nil,
      sensorSelfPosition = nil,
      playerPosition = nil
    }
  end

  local selfHealth = healthRatio(selfId)
  local ownThreats = findNearbyHostiles(selfPosition, tonumber(options.threatRadius) or 14, selfId)
  local nearbyItem = findUsefulItem(selfPosition, tonumber(options.itemRadius) or 8)
  local nearbyResource, resourceScanReason = nil, "resource_gathering_disabled"
  if options.resourceGatheringEnabled ~= false and type(resourcePlanner) == "table"
    and type(resourcePlanner.findNearest) == "function" then
    nearbyResource, resourceScanReason = resourcePlanner.findNearest(
      selfPosition, tonumber(options.resourceRadius) or 6
    )
  end
  local resourceDiagnostics = type(resourcePlanner) == "table"
    and type(resourcePlanner.getDiagnostics) == "function"
    and resourcePlanner.getDiagnostics() or { reason = resourceScanReason }
  local pointOfInterest = findPointOfInterest(selfPosition, tonumber(options.poiRadius) or 14, memory)
  local threatLevel = math.min(1, ownThreats.count * 0.28)
  if ownThreats.nearestDistance and ownThreats.nearestDistance < 5 then
    threatLevel = math.max(threatLevel, 0.75)
  end

  local players, playerQueryOk, playerQueryError = queryPlayers(
    selfPosition, tonumber(options.playerRadius) or 24
  )
  if playerQueryOk then
    if #players == 0 then
      emptyPlayerQuerySeconds = math.min(EMPTY_QUERY_CONFIRM_SECONDS, emptyPlayerQuerySeconds + UPDATE_INTERVAL)
    else
      emptyPlayerQuerySeconds = 0
    end
  else
    -- A failed query is unknown, never evidence that the area is empty.
    emptyPlayerQuerySeconds = 0
  end

  local noPlayersConfirmed = playerQueryOk and #players == 0
    and emptyPlayerQuerySeconds >= EMPTY_QUERY_CONFIRM_SECONDS
  local nearest = nil
  local nearestVisible = nil
  local visiblePlayerCount = 0
  if type(players) == "table" then
    for _, playerId in ipairs(players) do
      local position = safeCall(world, "entityPosition", playerId)
      local distance = position and vectorDistance(selfPosition, position) or nil
      if position and distance then
        local identity, stable = playerIdentity(playerId)
        local displayName = safeCall(world, "entityName", playerId) or "Unknown player"
        if memory and type(memory.observePlayer) == "function" then
          memory.observePlayer(identity, displayName, playerId, stable)
        end
        local visible = safeCall(entity, "entityInSight", playerId) == true
        if visible then visiblePlayerCount = visiblePlayerCount + 1 end
        local candidate = {
          id = playerId,
          identity = identity,
          identityStable = stable,
          name = displayName,
          position = position,
          distance = distance,
          visible = visible,
          healthRatio = healthRatio(playerId)
        }
        if not nearest or distance < nearest.distance then nearest = candidate end
        -- Prefer the closest visible player. A nearer player behind a wall must
        -- not hide another player the companion can actually see and approach.
        if visible and (not nearestVisible or distance < nearestVisible.distance) then
          nearestVisible = candidate
        end
      end
    end
  end
  nearest = nearestVisible or nearest

  local playerNeedsHelp = false
  local playerThreatCount = 0
  if nearest then
    local playerThreats = findNearbyHostiles(nearest.position, tonumber(options.playerThreatRadius) or 10, nearest.id)
    playerThreatCount = playerThreats.count
    playerNeedsHelp = nearest.healthRatio <= (tonumber(options.helpHealthThreshold) or 0.45) and playerThreatCount > 0
  end

  local playerTrust = 0
  local playerBond = 0
  local playerDisposition = "stranger"
  local playerRelationship = "unknown"
  if nearest and memory and type(memory.getPlayer) == "function" then
    local profile = memory.getPlayer(nearest.identity)
    if type(profile) == "table" then
      playerTrust = -(tonumber(profile.aggression) or 0)
      playerBond = tonumber(profile.bond) or 0
      playerRelationship = profile.relationship or "friendly"
      if type(memory.getPlayerDisposition) == "function" then
        playerDisposition = memory.getPlayerDisposition(nearest.identity)
      end
    end
  end

  return {
    threatLevel = threatLevel,
    hostileCount = ownThreats.count,
    nearestHostileDistance = ownThreats.nearestDistance,
    underAttack = ownThreats.nearestDistance ~= nil and ownThreats.nearestDistance <= 4.5,
    healthRatio = selfHealth,
    playerVisible = nearest ~= nil and nearest.visible,
    playerId = nearest and nearest.id or nil,
    playerIdentity = nearest and nearest.identity or nil,
    playerName = nearest and nearest.name or nil,
    playerDistance = nearest and nearest.distance or nil,
    playerPosition = nearest and { nearest.position[1], nearest.position[2] } or nil,
    sensorSelfPosition = { selfPosition[1], selfPosition[2] },
    playerHealthRatio = nearest and nearest.healthRatio or nil,
    playerNeedsHelp = playerNeedsHelp,
    playerThreatCount = playerThreatCount,
    playerTrust = playerTrust,
    playerBond = playerBond,
    playerDisposition = playerDisposition,
    playerRelationship = playerRelationship,
    playerNeedsCompany = options.playerNeedsCompany == true,
    activeTask = options.activeTask == true,
    taskBlocked = options.taskBlocked == true,
    -- The Brain may dispatch collection for a drop within the approach radius.
    -- The action adapter navigates first when the legacy pickup radius is exceeded.
    usefulItemNearby = (nearbyItem ~= nil
      and type(nearbyItem.entityId) == "number"
      and type(nearbyItem.position) == "table"
      and tonumber(nearbyItem.distance) ~= nil
      and nearbyItem.distance <= (tonumber(options.itemRadius) or 8.0))
      or options.usefulItemNearby == true,
    nearbyItem = nearbyItem,
    resourceNearby = nearbyResource ~= nil,
    nearbyResource = nearbyResource,
    resourceScanReason = resourceScanReason or (resourceDiagnostics and resourceDiagnostics.reason),
    resourceScanTiles = resourceDiagnostics and resourceDiagnostics.scanned or 0,
    resourceOreCandidates = resourceDiagnostics and resourceDiagnostics.oreCandidates or 0,
    resourceToolCount = resourceDiagnostics and resourceDiagnostics.toolCount or 0,
    resourceSelectedTool = resourceDiagnostics and resourceDiagnostics.selectedTool or nil,
    pointOfInterest = pointOfInterest ~= nil or options.pointOfInterest == true,
    pointOfInterestData = pointOfInterest,
    explorationAllowed = options.explorationAllowed ~= false,
    sensorSelfAvailable = true,
    sensorSelfId = selfId,
    sensorPlayerQueryOk = playerQueryOk,
    sensorPlayerQueryError = playerQueryError,
    sensorNoPlayersConfirmed = noPlayersConfirmed,
    sensorPlayerCount = #players,
    sensorVisiblePlayerCount = visiblePlayerCount,
    sensorNearestPlayerId = nearest and nearest.id or nil,
    sensorNearestPlayerDistance = nearest and nearest.distance or nil,
    sensorNearestPlayerVisible = nearest and nearest.visible or false,
    sensorNearestPlayerIdentity = nearest and nearest.identity or nil
  }
end

local function logSensorSnapshot(context)
  if type(sb) ~= "table" or type(sb.logInfo) ~= "function" then return end
  local function value(v, fallback)
    if v == nil then return fallback or "none" end
    return tostring(v)
  end
  local distance = type(context.sensorNearestPlayerDistance) == "number"
    and string.format("%.2f", context.sensorNearestPlayerDistance) or "none"
  sb.logInfo(string.format(
    "[AICompanion][Sense] npcId=%s | selfAvailable=%s | playerQuery=%s | emptyConfirmed=%s | players=%s | visiblePlayers=%s | nearestId=%s | distance=%s | nearestVisible=%s | playerVisible=%s | identity=%s | relationship=%s | bond=%.1f | disposition=%s | threat=%.2f | hostileCount=%s | playerNeedsHelp=%s | ore=%s | oreTiles=%s | scanTiles=%s | miningTools=%s | miningTool=%s",
    value(context.sensorSelfId),
    value(context.sensorSelfAvailable, "false"),
    context.sensorPlayerQueryOk and "ok" or "failed",
    value(context.sensorNoPlayersConfirmed, "false"),
    value(context.sensorPlayerCount, "0"),
    value(context.sensorVisiblePlayerCount, "0"),
    value(context.sensorNearestPlayerId),
    distance,
    value(context.sensorNearestPlayerVisible, "false"),
    value(context.playerVisible, "false"),
    value(context.sensorNearestPlayerIdentity),
    value(context.playerRelationship, "unknown"),
    tonumber(context.playerBond) or 0,
    value(context.playerDisposition, "stranger"),
    tonumber(context.threatLevel) or 0,
    value(context.hostileCount, "0"),
    value(context.playerNeedsHelp, "false"),
    value(context.resourceScanReason, "unknown"),
    value(context.resourceOreCandidates, "0"),
    value(context.resourceScanTiles, "0"),
    value(context.resourceToolCount, "0"),
    value(context.resourceSelectedTool, "none")
  ))
  if context.sensorPlayerQueryError then
    sb.logInfo("[AICompanion][Sense] playerQueryError | " .. string.sub(tostring(context.sensorPlayerQueryError), 1, 180))
  end
end

function Context.update(dt, options, memory)
  local step = math.max(0, tonumber(dt) or 0)
  elapsed = elapsed + step
  diagnosticElapsed = diagnosticElapsed + step
  if cachedContext and elapsed < UPDATE_INTERVAL then return cachedContext end
  elapsed = elapsed % UPDATE_INTERVAL
  cachedContext = build(options, memory)
  if diagnosticElapsed >= DIAGNOSTIC_INTERVAL then
    diagnosticElapsed = diagnosticElapsed % DIAGNOSTIC_INTERVAL
    logSensorSnapshot(cachedContext)
  end
  return cachedContext
end

function Context.buildNow(options, memory)
  cachedContext = build(options, memory)
  elapsed = 0
  return cachedContext
end

Context.version = "0.5.0"
CompanionAIContext = Context
return Context
