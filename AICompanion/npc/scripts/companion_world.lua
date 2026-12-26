-- AICompanion World Interface
-- A stable, AI-facing boundary between an agent/controller and Starbound.
-- The controller observes structured world state, submits named actions, and
-- polls explicit results. Game-specific mechanics stay behind this module.

local WorldInterface = {}

local API_VERSION = 1
local MAX_OBSERVED_ENTITIES = 24
local MAX_OBSERVED_OBJECTS = 24
local MAX_OBSERVED_PLANTS = 16
local MAX_ACTION_HISTORY = 32
local DEFAULT_OBSERVE_RADIUS = 12
local MAX_OBSERVE_RADIUS = 32
local MAX_COMMAND_RANGE = 24
local MAX_CONTAINER_INSPECTION_ITEMS = 48

-- Names generated from the vanilla object catalog by exact script path.
-- Only objects using the inspected wired-switch scripts are admitted here.
local SWITCH_OBJECTS = {}
for objectName in string.gmatch([[
officecomputer lunarbaseconsole trapchest drillconsole tier1switch tier4switch tier2switch tier3switch
apexconsole1 apexstatue3 apexconsolekeyboard tinywallswitch ancientsmallconsole neonhologram
peacekeepercomputer tarconsole movingsunflower foundryconsole boilervalve sewervalve medievalarmorswitch
medievalswitchlever castleswitch medievalbookcaseswitch medievalswitchshackle consoletribal1 consoletribal3
consoletribal2 consoletribal4 prisoncontrolpanel bunkerhandscanner bunkereyescanner hylotlconsole hylotlswitch
outpostsecurityconsole outpostbutton outpostkeypad outpostconsole opulentswitch doomswitch sereneswitch
waveswitch executiveswitch geometricswitch ironswitch darkcomputer plantpanel astroconsole stationconsole
industrialcomputer smallwallswitch smallwallswitchlit invisiblewallswitch foundryswitch industrialdisplay pumpsign
persistentswitch invisiblepersistentswitch
]], "%S+") do
  SWITCH_OBJECTS[objectName] = true
end

local MOMENTARY_SWITCH_OBJECTS = {
  smallwallbutton = true,
  tinywallbutton = true,
  foundrybutton = true,
  hylotlbutton = true
}


local function log(messageText)
  if sb and sb.logInfo then
    sb.logInfo("[AICompanion][WorldAPI] " .. tostring(messageText))
  end
end

local function state()
  self.companionWorld = self.companionWorld or {
    nextActionId = 1,
    actions = {},
    actionOrder = {},
    activeActionId = nil,
    observationSequence = 0
  }
  return self.companionWorld
end

local function copyPosition(position)
  if type(position) ~= "table" then return nil end
  if type(position[1]) ~= "number" or type(position[2]) ~= "number" then
    return nil
  end
  return { position[1], position[2] }
end

local function distance(a, b)
  if type(world) == "table" and type(world.magnitude) == "function" then
    local ok, result = pcall(world.magnitude, a, b)
    if ok and type(result) == "number" then return result end
  end
  local dx, dy = a[1] - b[1], a[2] - b[2]
  return math.sqrt(dx * dx + dy * dy)
end

local function itemType(name)
  if type(root) ~= "table" or type(root.itemType) ~= "function" then
    return nil
  end
  local ok, result = pcall(root.itemType, name)
  if ok then return result end
  return nil
end

local function describeInventory()
  local result = { capacity = 0, usedSlots = 0, items = {} }
  local inventory = storage and storage.companionInventory
  if type(inventory) ~= "table" or type(inventory.slots) ~= "table" then
    return result
  end

  result.capacity = tonumber(inventory.capacity) or 0
  for index, descriptor in ipairs(inventory.slots) do
    if type(descriptor) == "table" and type(descriptor.name) == "string" then
      result.usedSlots = result.usedSlots + 1
      result.items[#result.items + 1] = {
        slot = index,
        name = descriptor.name,
        count = tonumber(descriptor.count) or 1,
        itemType = itemType(descriptor.name)
      }
    end
  end
  return result
end

local function describeEntity(entityId, origin)
  if entityId == entity.id() then return nil end
  if type(world) ~= "table" then return nil end

  local okType, entityKind = pcall(world.entityType, entityId)
  if not okType or type(entityKind) ~= "string" then return nil end

  local okPosition, position = pcall(world.entityPosition, entityId)
  if not okPosition or type(position) ~= "table" then return nil end

  local entry = {
    id = entityId,
    type = entityKind,
    position = copyPosition(position),
    distance = math.floor(distance(origin, position) * 100 + 0.5) / 100
  }

  if type(world.entityName) == "function" then
    local okName, name = pcall(world.entityName, entityId)
    if okName and type(name) == "string" then entry.name = name end
  end
  if entityKind == "plant" then
    if type(world.entityDescription) == "function" then
      local okDescription, description = pcall(world.entityDescription, entityId)
      if okDescription and type(description) == "string" then entry.description = description end
    end
    if type(world.objectSpaces) == "function" then
      local okSpaces, spaces = pcall(world.objectSpaces, entityId)
      if okSpaces and type(spaces) == "table" then entry.occupiedSpaces = spaces end
    end
  end
  if entityKind == "npc" or entityKind == "monster" then
    if type(world.entitySpecies) == "function" then
      local okSpecies, species = pcall(world.entitySpecies, entityId)
      if okSpecies and type(species) == "string" then entry.species = species end
    end
    if type(world.entityHealth) == "function" then
      local okHealth, health = pcall(world.entityHealth, entityId)
      if okHealth and type(health) == "table" then
        entry.health = { current = health[1], maximum = health[2] }
      end
    end
    if type(world.entityAggressive) == "function" then
      local okAggressive, aggressive = pcall(world.entityAggressive, entityId)
      if okAggressive and type(aggressive) == "boolean" then entry.aggressive = aggressive end
    end
  end
  if type(world.entityDamageTeam) == "function" and
     (entityKind == "npc" or entityKind == "monster" or entityKind == "player") then
    local okTeam, team = pcall(world.entityDamageTeam, entityId)
    if okTeam and type(team) == "table" then
      entry.damageTeam = { type = team.type, team = team.team }
    end
  end
  if type(world.entityHandItem) == "function" and
     (entityKind == "npc" or entityKind == "monster" or entityKind == "player") then
    local okPrimary, primary = pcall(world.entityHandItem, entityId, "primary")
    local okAlt, alt = pcall(world.entityHandItem, entityId, "alt")
    if (okPrimary and primary) or (okAlt and alt) then
      entry.heldItems = {}
      if okPrimary and primary then entry.heldItems.primary = primary end
      if okAlt and alt then entry.heldItems.alt = alt end
    end
  end
  if type(world.entityCanDamage) == "function" and
     (entityKind == "npc" or entityKind == "monster" or entityKind == "player") then
    local okCanDamage, canDamage = pcall(world.entityCanDamage, entity.id(), entityId)
    if okCanDamage and type(canDamage) == "boolean" then entry.canDamage = canDamage end
  end

  return entry
end

local function observeEntities(origin, radius)
  local result = {}
  if type(world) ~= "table" or type(world.entityQuery) ~= "function" then
    return result
  end

  local ok, ids = pcall(world.entityQuery, origin, radius, {
    includedTypes = { "player", "npc", "monster", "itemDrop" },
    order = "nearest"
  })
  if not ok or type(ids) ~= "table" then return result end

  for _, entityId in ipairs(ids) do
    if #result >= MAX_OBSERVED_ENTITIES then break end
    local entry = describeEntity(entityId, origin)
    if entry then result[#result + 1] = entry end
  end
  return result
end

local function observeObjects(origin, radius)
  local result = {}
  if type(world) ~= "table" or type(world.objectQuery) ~= "function" then
    return result
  end

  local ok, ids = pcall(world.objectQuery, origin, radius)
  if not ok or type(ids) ~= "table" then return result end

  local seen = {}
  for _, objectId in ipairs(ids) do
    if #result >= MAX_OBSERVED_OBJECTS then break end
    if not seen[objectId] then
      seen[objectId] = true
      local entry = describeEntity(objectId, origin)
      if entry and entry.type == "object" then
        entry.kind = "world_object"
        entry.interaction = {
          status = "unknown",
          inspectable = true,
          interactable = false,
          reason = "interaction_adapter_not_implemented"
        }
        result[#result + 1] = entry
      end
    end
  end
  return result
end

local function observePlants(origin, radius)
  local result = {}
  if type(world) ~= "table" or type(world.entityQuery) ~= "function" or
     type(world.objectSpaces) ~= "function" then
    return result
  end

  local ok, ids = pcall(world.entityQuery, origin, radius, {
    includedTypes = { "plant" },
    boundMode = "metaboundbox",
    order = "nearest"
  })
  if not ok or type(ids) ~= "table" then return result end

  local seen = {}
  for _, plantId in ipairs(ids) do
    if #result >= MAX_OBSERVED_PLANTS then break end
    if not seen[plantId] then
      seen[plantId] = true
      local entry = describeEntity(plantId, origin)
      if entry and entry.type == "plant" and
         type(entry.occupiedSpaces) == "table" and #entry.occupiedSpaces > 0 then
        entry.kind = "harvestable_plant"
        entry.harvest = {
          action = "mine_plant",
          damageType = "plantish",
          requiresMiningTool = true
        }
        result[#result + 1] = entry
      end
    end
  end
  return result
end

local function observeTiles(origin, radius)
  local result = {}
  if type(world) ~= "table" or type(world.material) ~= "function" then
    return result
  end

  -- Bounded direct material scan keeps observations consistent with the ore
  -- planner and avoids relying on radialTileQuery collision-set semantics.
  local scanRadius = math.max(1, math.min(8, tonumber(radius) or 5))
  local minX, maxX = math.floor(origin[1] - scanRadius), math.ceil(origin[1] + scanRadius)
  local minY, maxY = math.floor(origin[2] - scanRadius), math.ceil(origin[2] + scanRadius)
  for _, layer in ipairs({ "foreground", "background" }) do
    for x = minX, maxX do
      for y = minY, maxY do
        if #result >= 64 then return result end
        local tilePosition = { x, y }
        if distance(origin, tilePosition) <= scanRadius then
          local materialOk, material = pcall(world.material, tilePosition, layer)
          if materialOk and material ~= false and material ~= nil then
            local tile = {
              position = tilePosition,
              layer = layer,
              material = material
            }
            if type(world.isTileProtected) == "function" then
              local protectedOk, protected = pcall(world.isTileProtected, tilePosition)
              if protectedOk then tile.protected = protected and true or false end
            end
            result[#result + 1] = tile
          end
        end
      end
    end
  end
  return result
end

local function agentMemory()
  if type(storage) ~= "table" then return nil end
  storage.companionAgentMemory = storage.companionAgentMemory or {
    goal = nil,
    facts = {},
    events = {},
    nextEventId = 1
  }
  local memory = storage.companionAgentMemory
  memory.facts = type(memory.facts) == "table" and memory.facts or {}
  memory.events = type(memory.events) == "table" and memory.events or {}
  return memory
end

local function safeMemoryValue(value, depth, seen)
  local valueType = type(value)
  if valueType == "nil" or valueType == "boolean" then return value end
  if valueType == "number" then
    if value ~= value or value == math.huge or value == -math.huge then return nil end
    return value
  end
  if valueType == "string" then return string.sub(value, 1, 1024) end
  if valueType ~= "table" or (depth or 0) >= 4 then return nil end
  seen = seen or {}
  if seen[value] then return nil end
  seen[value] = true
  local result, count = {}, 0
  for key, child in pairs(value) do
    if count >= 32 then break end
    if type(key) == "string" or type(key) == "number" then
      local safeChild = safeMemoryValue(child, (depth or 0) + 1, seen)
      if safeChild ~= nil then
        result[key] = safeChild
        count = count + 1
      end
    end
  end
  seen[value] = nil
  return result
end

local function memorySnapshot()
  local memory = agentMemory()
  if not memory then return { goal = nil, facts = {}, events = {} } end
  local facts = safeMemoryValue(memory.facts, 0) or {}
  local events = {}
  local start = math.max(1, #memory.events - 15)
  for index = start, #memory.events do
    local event = safeMemoryValue(memory.events[index], 0)
    if event then events[#events + 1] = event end
  end
  return {
    goal = safeMemoryValue(memory.goal, 0),
    facts = facts,
    events = events
  }
end

local function memorySetGoal(goal)
  local memory = agentMemory()
  if not memory then return false, "persistent_storage_unavailable" end
  if goal == nil then return false, "goal_required" end
  local safeGoal = safeMemoryValue(goal, 0)
  if safeGoal == nil then return false, "invalid_goal_value" end
  memory.goal = safeGoal
  memory.goalUpdatedAt = type(world.time) == "function" and world.time() or nil
  return true
end

local function memorySetFact(args)
  local memory = agentMemory()
  if not memory then return false, "persistent_storage_unavailable" end
  if type(args.key) ~= "string" or args.key == "" or #args.key > 128 then
    return false, "invalid_fact_key"
  end
  if args.value == nil then return false, "fact_value_required" end
  local safeValue = safeMemoryValue(args.value, 0)
  if safeValue == nil then return false, "invalid_fact_value" end
  local factCount = 0
  for _ in pairs(memory.facts) do factCount = factCount + 1 end
  if memory.facts[args.key] == nil and factCount >= 64 then return false, "fact_capacity_reached" end
  memory.facts[args.key] = {
    value = safeValue,
    source = type(args.source) == "string" and string.sub(args.source, 1, 128) or "agent",
    confidence = math.max(0, math.min(1, tonumber(args.confidence) or 1)),
    updatedAt = type(world.time) == "function" and world.time() or nil
  }
  return true
end

local function memoryAppendEvent(args)
  local memory = agentMemory()
  if not memory then return false, "persistent_storage_unavailable" end
  if type(args.kind) ~= "string" or args.kind == "" or #args.kind > 64 then
    return false, "invalid_event_kind"
  end
  local event = {
    id = memory.nextEventId or 1,
    kind = args.kind,
    data = safeMemoryValue(args.data or {}, 0),
    at = type(world.time) == "function" and world.time() or nil
  }
  memory.nextEventId = event.id + 1
  memory.events[#memory.events + 1] = event
  while #memory.events > 32 do table.remove(memory.events, 1) end
  return true, event.id
end

local function describeCapabilities()
  local hasMiningTool = self.companionWorldMining and
    self.companionWorldMining.canMine and
    self.companionWorldMining.canMine() or false
  local hasObjectQuery = type(world) == "table" and
    type(world.objectQuery) == "function" and
    type(world.entityExists) == "function" and
    type(world.entityType) == "function" and
    type(world.entityPosition) == "function"
  local hasScriptCalls = type(world) == "table" and
    type(world.callScriptedEntity) == "function"
  local hasContainerApi = type(world) == "table" and
    type(world.containerSize) == "function" and
    type(world.containerItemAt) == "function" and
    type(world.containerTakeAt) == "function"

  return {
    observe_world = true,
    inspect_tile = type(world) == "table" and type(world.material) == "function",
    mine_tile = hasMiningTool and true or false,
    stop_action = true,
    memory_get = true,
    memory_set_goal = true,
    memory_clear_goal = true,
    memory_set_fact = true,
    memory_forget_fact = true,
    memory_append_event = true,
    inspect_object = hasObjectQuery,
    inspect_plant = type(world) == "table" and type(world.entityQuery) == "function" and type(world.objectSpaces) == "function",
    mine_plant = hasMiningTool and type(world) == "table" and type(world.entityExists) == "function" and type(world.entityType) == "function" and type(world.objectSpaces) == "function" and type(world.damageTiles) == "function",
    inspect_entity = type(world) == "table" and type(world.entityExists) == "function" and type(world.entityType) == "function" and type(world.entityPosition) == "function",
    interact_with_object = hasScriptCalls,
    inspect_container = hasContainerApi,
    take_from_container = hasContainerApi and type(inventoryCanAddDescriptor) == "function" and type(inventoryAddDescriptor) == "function",
    deposit_to_container = hasContainerApi and type(world.containerAddItems) == "function" and type(inventoryRemoveItem) == "function",
    automatic_pickup = true,
    pickup_item = type(world) == "table" and type(world.takeItemDrop) == "function" and type(world.spawnItem) == "function" and type(inventoryCanAddDescriptor) == "function" and type(inventoryAddDescriptor) == "function",
    move_to_position = false,
    build_plan_create = type(CompanionBuildPlanner) == "table" and type(CompanionBuildPlanner.create) == "function",
    build_plan_status = type(CompanionBuildPlanner) == "table" and type(CompanionBuildPlanner.getStatus) == "function",
    build_plan_confirm_step = type(CompanionBuildPlanner) == "table" and type(CompanionBuildPlanner.confirmStep) == "function",
    build_plan_cancel = type(CompanionBuildPlanner) == "table" and type(CompanionBuildPlanner.cancel) == "function",
    autonomous_ore_gathering = type(CompanionResourcePlanner) == "table" and type(CompanionResourcePlanner.findNearest) == "function",
    place_tile = false,
    use_item = false,
    craft = false
  }
end

local function callObject(objectId, methodName, ...)
  if type(world) ~= "table" or type(world.callScriptedEntity) ~= "function" then
    return false, "scripted_entity_api_unavailable"
  end
  local ok, result = pcall(world.callScriptedEntity, objectId, methodName, ...)
  if not ok then return false, "object_method_failed" end
  return true, result
end

local function objectHasCapability(objectId, capability)
  local ok, result = callObject(objectId, "hasCapability", capability)
  return ok and result == true
end

local function isContainerObject(objectId)
  if type(world.containerSize) ~= "function" or type(world.containerItemAt) ~= "function" then
    return false, nil
  end
  local ok, size = pcall(world.containerSize, objectId)
  if not ok or type(size) ~= "number" or size < 0 then return false, nil end
  return true, math.floor(size)
end

local function describeContainer(objectId, size)
  local container = { size = size, usedSlots = 0, items = {} }
  for slot = 0, math.min(size - 1, MAX_CONTAINER_INSPECTION_ITEMS - 1) do
    local ok, item = pcall(world.containerItemAt, objectId, slot)
    if ok and type(item) == "table" and type(item.name) == "string" then
      container.usedSlots = container.usedSlots + 1
      container.items[#container.items + 1] = {
        slot = slot,
        name = item.name,
        count = tonumber(item.count) or tonumber(item.amount) or 1,
        parameters = type(item.parameters) == "table" and item.parameters or nil
      }
    end
  end
  return container
end

local function describeObjectInteraction(objectId, objectName)
  local isLockedDoor = objectHasCapability(objectId, "lockedDoor")
  local isDoor = isLockedDoor or objectHasCapability(objectId, "door")
  local isOpenDoor = isDoor and objectHasCapability(objectId, "openDoor") or false
  local isClosedDoor = isDoor and objectHasCapability(objectId, "closedDoor") or false
  local isSwitch = SWITCH_OBJECTS[objectName] == true
  local isMomentarySwitch = MOMENTARY_SWITCH_OBJECTS[objectName] == true
  local switchState = nil
  if isSwitch then
    local ok, value = callObject(objectId, "state")
    if ok and type(value) == "boolean" then switchState = value end
  end
  local isContainer, containerSize = isContainerObject(objectId)
  local interaction = {
    status = "known",
    interactable = (isDoor and not isLockedDoor) or isSwitch or isMomentarySwitch or isContainer,
    adapters = {}
  }
  if isDoor then
    interaction.adapters.door = true
    interaction.door = {
      locked = isLockedDoor,
      open = isOpenDoor,
      closed = isClosedDoor
    }
  end
  if isSwitch then
    interaction.adapters.switch = true
    interaction.switch = { state = switchState, stateKnown = type(switchState) == "boolean" }
  end
  if isMomentarySwitch then
    interaction.adapters.momentarySwitch = true
    interaction.momentarySwitch = { action = "press" }
  end
  if isContainer then
    interaction.adapters.container = true
    interaction.container = describeContainer(objectId, containerSize)
  end

  -- NPC toys expose a stable read-only contract in vanilla scripts/actions.
  -- This is observation only; starting a toy behavior remains a separate task.
  local toyOk, toyAvailable = callObject(objectId, "npcToy.isAvailable")
  if toyOk and type(toyAvailable) == "boolean" then
    local toy = { available = toyAvailable }
    local influenceOk, influences = callObject(objectId, "npcToy.getInfluence")
    if influenceOk and type(influences) == "table" then toy.influences = influences end
    local maxOk, maxNpcs = callObject(objectId, "npcToy.getMaxNpcs")
    if maxOk and type(maxNpcs) == "number" then toy.maxNpcs = maxNpcs end
    local standOk, standPosition = callObject(objectId, "npcToy.getPreciseStandPosition")
    if standOk and copyPosition(standPosition) then
      local objectPosition = world.entityPosition(objectId)
      toy.standPosition = { objectPosition[1] + standPosition[1], objectPosition[2] + standPosition[2] }
    end
    interaction.npcToy = toy
  end

  if not interaction.interactable then
    interaction.status = "unsupported"
    interaction.reason = "no_safe_interaction_adapter"
  end
  return interaction
end

function WorldInterface.init(miningModule)
  self.companionWorld = nil
  state()
  self.companionWorldMining = miningModule
  log("API INITIALIZED | version=" .. API_VERSION)
end

function WorldInterface.observe(options)
  options = type(options) == "table" and options or {}
  local radius = tonumber(options.radius) or DEFAULT_OBSERVE_RADIUS
  radius = math.max(1, math.min(MAX_OBSERVE_RADIUS, radius))

  local position = mcontroller.position()
  local current = state()
  current.observationSequence = current.observationSequence + 1

  local observedObjects = observeObjects(position, radius)
  local observedPlants = observePlants(position, radius)
  for _, object in ipairs(observedObjects) do
    local details = WorldInterface.inspectObject(object.id)
    if details.ok then
      object.interaction = details.object.interaction
      object.objectType = details.object.objectType
      object.category = details.object.category
      object.shortdescription = details.object.shortdescription
      object.itemTags = details.object.itemTags
      object.colonyTags = details.object.colonyTags
    end
  end

  local result = {
    apiVersion = API_VERSION,
    observationId = current.observationSequence,
    self = {
      entityId = entity.id(),
      position = copyPosition(position),
      facing = mcontroller.facingDirection()
    },
    radius = radius,
    entities = observeEntities(position, radius),
    objects = observedObjects,
    plants = observedPlants,
    nearbyTiles = observeTiles(position, options.tileRadius or 5),
    resourceReadiness = {
      scan = type(CompanionResourcePlanner) == "table"
        and type(CompanionResourcePlanner.getDiagnostics) == "function"
        and CompanionResourcePlanner.getDiagnostics() or nil,
      miningTool = type(CompanionMining) == "table"
        and type(CompanionMining.getToolStatus) == "function"
        and CompanionMining.getToolStatus() or nil
    },
    inventory = describeInventory(),
    memory = memorySnapshot(),
    capabilities = describeCapabilities(),
    currentActionId = current.activeActionId
  }

  if type(options.tile) == "table" then
    result.tile = WorldInterface.inspectTile(options.tile.position, options.tile.layer)
  end

  return result
end

function WorldInterface.inspectObject(objectId)
  if type(objectId) ~= "number" then
    return { ok = false, error = "invalid_object_id" }
  end
  if type(world) ~= "table" or type(world.entityExists) ~= "function" or
     type(world.entityType) ~= "function" or type(world.entityPosition) ~= "function" then
    return { ok = false, error = "object_query_api_unavailable" }
  end

  local existsOk, exists = pcall(world.entityExists, objectId)
  if not existsOk or not exists then
    return { ok = false, error = "object_not_found" }
  end
  local typeOk, entityKind = pcall(world.entityType, objectId)
  if not typeOk or entityKind ~= "object" then
    return { ok = false, error = "target_is_not_object" }
  end
  local positionOk, position = pcall(world.entityPosition, objectId)
  if not positionOk or type(position) ~= "table" then
    return { ok = false, error = "object_position_unavailable" }
  end

  local origin = mcontroller.position()
  local objectDistance = distance(origin, position)
  if objectDistance > MAX_COMMAND_RANGE then
    return { ok = false, error = "target_out_of_command_range" }
  end
  local object = {
    id = objectId,
    type = "object",
    position = copyPosition(position),
    distance = math.floor(objectDistance * 100 + 0.5) / 100
  }
  if type(world.entityName) == "function" then
    local nameOk, name = pcall(world.entityName, objectId)
    if nameOk and type(name) == "string" then object.name = name end
  end
  if type(world.getObjectParameter) == "function" then
    for _, key in ipairs({ "objectType", "category", "shortdescription", "itemTags", "colonyTags" }) do
      local parameterOk, value = pcall(world.getObjectParameter, objectId, key)
      if parameterOk and value ~= nil then object[key] = value end
    end
  end
  if object.objectType == "loungeable" and type(world.loungeableOccupied) == "function" then
    local occupiedOk, occupied = pcall(world.loungeableOccupied, objectId)
    if occupiedOk then object.loungeable = { occupied = occupied and true or false, actionAvailable = false } end
  end
  object.interaction = describeObjectInteraction(objectId, object.name)
  return { ok = true, object = object }
end

function WorldInterface.inspectEntity(targetId)
  if type(targetId) ~= "number" then return { ok = false, error = "invalid_entity_id" } end
  if type(world) ~= "table" or type(world.entityExists) ~= "function" or
     type(world.entityType) ~= "function" or type(world.entityPosition) ~= "function" then
    return { ok = false, error = "entity_query_api_unavailable" }
  end
  local existsOk, exists = pcall(world.entityExists, targetId)
  if not existsOk or not exists then return { ok = false, error = "entity_not_found" } end
  local typeOk, entityKind = pcall(world.entityType, targetId)
  if not typeOk or (entityKind ~= "player" and entityKind ~= "npc" and entityKind ~= "monster") then
    return { ok = false, error = "unsupported_entity_type" }
  end
  local positionOk, position = pcall(world.entityPosition, targetId)
  if not positionOk or type(position) ~= "table" then return { ok = false, error = "entity_position_unavailable" } end
  local entityDistance = distance(mcontroller.position(), position)
  if entityDistance > MAX_COMMAND_RANGE then return { ok = false, error = "target_out_of_command_range" } end
  local description = describeEntity(targetId, mcontroller.position())
  if not description then return { ok = false, error = "entity_inspection_failed" } end
  return { ok = true, entity = description }
end

local function validateObjectTarget(objectId)
  if type(objectId) ~= "number" then return false, "invalid_object_id" end
  if type(world) ~= "table" or type(world.entityExists) ~= "function" or
     type(world.entityType) ~= "function" or type(world.entityPosition) ~= "function" then
    return false, "object_query_api_unavailable"
  end
  local existsOk, exists = pcall(world.entityExists, objectId)
  if not existsOk or not exists then return false, "object_not_found" end
  local typeOk, entityKind = pcall(world.entityType, objectId)
  if not typeOk or entityKind ~= "object" then return false, "target_is_not_object" end
  local positionOk, position = pcall(world.entityPosition, objectId)
  if not positionOk or type(position) ~= "table" then return false, "object_position_unavailable" end
  local objectDistance = distance(mcontroller.position(), position)
  if objectDistance > MAX_COMMAND_RANGE then return false, "target_out_of_command_range" end
  local objectName = nil
  if type(world.entityName) == "function" then
    local nameOk, name = pcall(world.entityName, objectId)
    if nameOk and type(name) == "string" then objectName = name end
  end
  return true, nil, objectName, position
end

local function interactWithObject(args)
  local valid, reason, objectName = validateObjectTarget(args.objectId)
  if not valid then return { ok = false, error = reason } end
  local intent = args.intent
  if intent == "open" or intent == "close" or intent == "toggle" then
    local locked = objectHasCapability(args.objectId, "lockedDoor")
    local isDoor = locked or objectHasCapability(args.objectId, "door")
    if isDoor then
      if locked then return { ok = false, error = "door_locked" } end
      local isOpen = objectHasCapability(args.objectId, "openDoor")
      local shouldOpen = intent == "open" or (intent == "toggle" and not isOpen)
      if intent == "close" then shouldOpen = false end
      if shouldOpen == isOpen then
        return { ok = true, changed = false, state = isOpen and "open" or "closed", objectName = objectName }
      end
      local method = shouldOpen and "openDoor" or "closeDoor"
      local called, result = callObject(args.objectId, method)
      if not called then return { ok = false, error = "door_command_failed" } end
      return { ok = true, changed = true, state = shouldOpen and "open" or "closed", objectName = objectName, methodResult = result }
    end
  end

  if intent == "press" then
    if not MOMENTARY_SWITCH_OBJECTS[objectName] then
      return { ok = false, error = "unsupported_object_interaction" }
    end
    local called = callObject(args.objectId, "onNpcPlay", entity.id())
    if not called then return { ok = false, error = "momentary_switch_press_failed" } end
    return { ok = true, pressed = true, objectName = objectName }
  end

  if intent == "set_state" or intent == "toggle" then
    if not SWITCH_OBJECTS[objectName] then return { ok = false, error = "unsupported_object_interaction" } end
    local calledState, currentState = callObject(args.objectId, "state")
    local stateKnown = calledState and type(currentState) == "boolean"
    local desired = args.state
    if intent == "toggle" then
      if stateKnown then
        desired = not currentState
      else
        local calledToggle = callObject(args.objectId, "onInteraction", { sourceId = entity.id() })
        if not calledToggle then return { ok = false, error = "switch_toggle_failed" } end
        return { ok = true, changed = true, stateKnown = false, objectName = objectName }
      end
    end
    if type(desired) ~= "boolean" then return { ok = false, error = "invalid_switch_state" } end
    if stateKnown and desired == currentState then
      return { ok = true, changed = false, state = currentState, stateKnown = true, objectName = objectName }
    end
    local calledOutput = callObject(args.objectId, "output", desired)
    if not calledOutput then return { ok = false, error = "switch_command_failed" } end
    return { ok = true, changed = true, state = desired, stateKnown = true, objectName = objectName }
  end
  return { ok = false, error = "unsupported_interaction_intent" }
end

local function pickupItemDrop(args)
  local dropId = args.dropId
  if type(dropId) ~= "number" then return { ok = false, error = "invalid_drop_id" } end
  if type(world) ~= "table" or type(world.entityExists) ~= "function" or
     type(world.entityType) ~= "function" or type(world.entityPosition) ~= "function" or
     type(world.takeItemDrop) ~= "function" or type(world.spawnItem) ~= "function" then
    return { ok = false, error = "item_drop_api_unavailable" }
  end
  local existsOk, exists = pcall(world.entityExists, dropId)
  if not existsOk or not exists then return { ok = false, error = "item_drop_not_found" } end
  local typeOk, dropType = pcall(world.entityType, dropId)
  if not typeOk or dropType ~= "itemDrop" then return { ok = false, error = "target_is_not_item_drop" } end
  local positionOk, position = pcall(world.entityPosition, dropId)
  if not positionOk or type(position) ~= "table" then return { ok = false, error = "item_drop_position_unavailable" } end
  if distance(mcontroller.position(), position) > MAX_COMMAND_RANGE then
    return { ok = false, error = "target_out_of_command_range" }
  end
  local name = nil
  if type(world.entityName) == "function" then
    local nameOk, value = pcall(world.entityName, dropId)
    if nameOk and type(value) == "string" then name = value end
  end
  if not name then return { ok = false, error = "item_drop_name_unavailable" } end
  if type(inventoryCanAddDescriptor) ~= "function" or
     not inventoryCanAddDescriptor({ name = name }) then
    return { ok = false, error = "companion_inventory_full" }
  end

  local takeOk, descriptor = pcall(world.takeItemDrop, dropId)
  if not takeOk or type(descriptor) ~= "table" or type(descriptor.name) ~= "string" then
    return { ok = false, error = "item_drop_take_failed" }
  end
  local count = tonumber(descriptor.count) or tonumber(descriptor.amount) or 1
  local added = inventoryAddDescriptor(descriptor, count)
  if not added then
    pcall(world.spawnItem, descriptor.name, position, count, descriptor.parameters)
    return { ok = false, error = "inventory_add_failed_item_restored" }
  end
  return { ok = true, item = { name = descriptor.name, count = count }, dropId = dropId }
end

local function inspectContainer(args)
  local valid, reason = validateObjectTarget(args.objectId)
  if not valid then return { ok = false, error = reason } end
  local isContainer, size = isContainerObject(args.objectId)
  if not isContainer then return { ok = false, error = "target_is_not_container" } end
  return { ok = true, objectId = args.objectId, container = describeContainer(args.objectId, size) }
end

local function takeFromContainer(args)
  local valid, reason = validateObjectTarget(args.objectId)
  if not valid then return { ok = false, error = reason } end
  local isContainer, size = isContainerObject(args.objectId)
  if not isContainer then return { ok = false, error = "target_is_not_container" } end
  local slot = args.slot
  if type(slot) ~= "number" or slot < 0 or slot >= size or slot ~= math.floor(slot) then
    return { ok = false, error = "invalid_container_slot" }
  end
  local itemOk, preview = pcall(world.containerItemAt, args.objectId, slot)
  if not itemOk then return { ok = false, error = "container_read_failed" } end
  if type(preview) ~= "table" or type(preview.name) ~= "string" then
    return { ok = false, error = "container_slot_empty" }
  end
  if type(inventoryCanAddDescriptor) ~= "function" or not inventoryCanAddDescriptor(preview) then
    return { ok = false, error = "companion_inventory_full" }
  end
  local takeOk, taken = pcall(world.containerTakeAt, args.objectId, slot)
  if not takeOk or type(taken) ~= "table" or type(taken.name) ~= "string" then
    return { ok = false, error = "container_take_failed" }
  end
  local amount = tonumber(taken.count) or tonumber(taken.amount) or 1
  local added = inventoryAddDescriptor(taken, amount)
  if not added then
    if type(world.containerAddItems) == "function" then
      pcall(world.containerAddItems, args.objectId, {
        name = taken.name,
        amount = amount,
        parameters = taken.parameters
      })
    end
    return { ok = false, error = "inventory_add_failed_item_restored" }
  end
  return { ok = true, item = { name = taken.name, count = amount }, sourceSlot = slot }
end

local function depositToContainer(args)
  local valid, reason = validateObjectTarget(args.objectId)
  if not valid then return { ok = false, error = reason } end
  local isContainer = isContainerObject(args.objectId)
  if not isContainer then return { ok = false, error = "target_is_not_container" } end
  if type(world.containerAddItems) ~= "function" then return { ok = false, error = "container_add_api_unavailable" } end
  local inventory = storage and storage.companionInventory
  local slot = args.inventorySlot
  if type(inventory) ~= "table" or type(inventory.slots) ~= "table" or
     type(slot) ~= "number" or slot < 1 or slot > #inventory.slots or slot ~= math.floor(slot) then
    return { ok = false, error = "invalid_inventory_slot" }
  end
  local source = inventory.slots[slot]
  if type(source) ~= "table" or type(source.name) ~= "string" or (tonumber(source.count) or 1) < 1 then
    return { ok = false, error = "inventory_slot_empty" }
  end
  local descriptor = { name = source.name, amount = 1 }
  if type(source.parameters) == "table" then descriptor.parameters = source.parameters end
  local addOk, added = pcall(world.containerAddItems, args.objectId, descriptor)
  if not addOk or not added then return { ok = false, error = "container_add_failed" } end
  source.count = (tonumber(source.count) or 1) - 1
  if source.count <= 0 then table.remove(inventory.slots, slot) end
  return { ok = true, item = { name = descriptor.name, count = 1 }, inventorySlot = slot }
end

function WorldInterface.inspectTile(position, layer)
  position = copyPosition(position)
  layer = layer or "foreground"
  if not position then return { ok = false, error = "invalid_position" } end
  if layer ~= "foreground" and layer ~= "background" then
    return { ok = false, error = "invalid_layer" }
  end
  if type(world) ~= "table" or type(world.material) ~= "function" then
    return { ok = false, error = "world_material_unavailable" }
  end

  local tile = { position = position, layer = layer }
  local ok, material = pcall(world.material, position, layer)
  if not ok then return { ok = false, error = "material_query_failed" } end
  tile.material = material
  tile.empty = material == false
  tile.loaded = material ~= nil
  if type(world.isTileProtected) == "function" then
    local okProtected, protected = pcall(world.isTileProtected, position)
    if okProtected then tile.protected = protected and true or false end
  end
  return { ok = true, tile = tile }
end

local function rememberAction(action)
  local current = state()
  current.actions[action.id] = action
  current.actionOrder[#current.actionOrder + 1] = action.id
  while #current.actionOrder > MAX_ACTION_HISTORY do
    local oldId = table.remove(current.actionOrder, 1)
    if oldId ~= current.activeActionId then current.actions[oldId] = nil end
  end
end

local function newAction(actionName, args)
  local current = state()
  local id = "a" .. tostring(current.nextActionId)
  current.nextActionId = current.nextActionId + 1
  local action = {
    id = id,
    name = actionName,
    status = "rejected",
    submittedAt = world.time and world.time() or nil,
    args = args,
    result = nil,
    error = nil
  }
  rememberAction(action)
  return action
end

function WorldInterface.request(actionName, args)
  args = type(args) == "table" and args or {}
  if type(actionName) ~= "string" then
    return { accepted = false, error = "invalid_action_name" }
  end

  local action = newAction(actionName, args)
  local current = state()

  if actionName == "build_plan_create" then
    local planner = CompanionBuildPlanner
    if type(planner) ~= "table" or type(planner.create) ~= "function" then
      action.status = "failed"
      action.error = "build_planner_unavailable"
    else
      local steps = args.steps
      if type(steps) ~= "table" or #steps < 1 or #steps > 128 then
        action.status = "failed"
        action.error = "invalid_step_count"
      else
        local valid, reason = true, nil
        for index, step in ipairs(steps) do
          if type(step) ~= "table" or type(step.position) ~= "table"
            or type(step.position[1]) ~= "number" or type(step.position[2]) ~= "number" then
            valid, reason = false, "invalid_step_" .. tostring(index)
            break
          end
          if distance(mcontroller.position(), step.position) > MAX_COMMAND_RANGE then
            valid, reason = false, "build_step_out_of_command_range_" .. tostring(index)
            break
          end
          if type(world.isTileProtected) == "function" then
            local protectedOk, protected = pcall(world.isTileProtected, step.position)
            if protectedOk and protected == true then
              valid, reason = false, "build_step_protected_" .. tostring(index)
              break
            end
          end
        end
        if valid then
          local ok, result = planner.create(args.name, steps)
          action.status = ok and "completed" or "failed"
          action.result = { ok = ok }
          if ok then
            action.result.plan = result
          else
            action.result.error = result
            action.error = result
          end
        else
          action.status = "failed"
          action.error = reason
        end
      end
    end
    action.result = action.result or { ok = false, error = action.error }
    return { accepted = true, actionId = action.id, status = action.status, result = action.result, error = action.error }
  end

  if actionName == "build_plan_status" then
    local planner = CompanionBuildPlanner
    local plan = type(planner) == "table" and planner.getStatus and planner.getStatus() or nil
    action.status = "completed"
    action.result = { ok = true, plan = plan }
    return { accepted = true, actionId = action.id, status = action.status, result = action.result }
  end

  if actionName == "build_plan_confirm_step" then
    local planner = CompanionBuildPlanner
    local ok, result = false, "build_planner_unavailable"
    if type(planner) == "table" and type(planner.confirmStep) == "function" then
      ok, result = planner.confirmStep(args.stepIndex)
    end
    action.status = ok and "completed" or "failed"
    action.result = { ok = ok }
    if ok then
      action.result.plan = result
    else
      action.result.error = result
      action.error = result
    end
    return { accepted = true, actionId = action.id, status = action.status, result = action.result, error = action.error }
  end

  if actionName == "build_plan_cancel" then
    local planner = CompanionBuildPlanner
    local ok, reason = false, "build_planner_unavailable"
    if type(planner) == "table" and type(planner.cancel) == "function" then
      ok, reason = planner.cancel(args.reason)
    end
    action.status = ok and "completed" or "failed"
    action.result = { ok = ok }
    if not ok then
      action.result.error = reason
      action.error = reason
    end
    return { accepted = true, actionId = action.id, status = action.status, result = action.result, error = action.error }
  end

  if actionName == "memory_get" then
    action.status = "completed"
    action.result = { ok = true, memory = memorySnapshot() }
    return { accepted = true, actionId = action.id, status = action.status, result = action.result }
  end

  if actionName == "memory_set_goal" then
    local ok, reason = memorySetGoal(args.goal)
    action.status = ok and "completed" or "failed"
    action.result = { ok = ok, error = reason }
    action.error = reason
    return { accepted = true, actionId = action.id, status = action.status, result = action.result, error = action.error }
  end

  if actionName == "memory_clear_goal" then
    local memory = agentMemory()
    local hadGoal = memory.goal ~= nil
    memory.goal = nil
    memory.goalUpdatedAt = type(world.time) == "function" and world.time() or nil
    action.status = "completed"
    action.result = { ok = true, hadGoal = hadGoal }
    return { accepted = true, actionId = action.id, status = action.status, result = action.result }
  end

  if actionName == "memory_set_fact" then
    local ok, reason = memorySetFact(args)
    action.status = ok and "completed" or "failed"
    action.result = { ok = ok, error = reason }
    action.error = reason
    return { accepted = true, actionId = action.id, status = action.status, result = action.result, error = action.error }
  end

  if actionName == "memory_forget_fact" then
    local memory = agentMemory()
    local key = args.key
    if type(key) ~= "string" or key == "" then
      action.status = "failed"
      action.error = "invalid_fact_key"
    else
      local existed = memory.facts[key] ~= nil
      memory.facts[key] = nil
      action.status = "completed"
      action.result = { ok = true, existed = existed }
    end
    return { accepted = true, actionId = action.id, status = action.status, result = action.result, error = action.error }
  end

  if actionName == "memory_append_event" then
    local ok, eventId = memoryAppendEvent(args)
    action.status = ok and "completed" or "failed"
    action.result = { ok = ok }
    if ok then
      action.result.eventId = eventId
    else
      action.result.error = eventId
      action.error = eventId
    end
    return { accepted = true, actionId = action.id, status = action.status, result = action.result, error = action.error }
  end

  if actionName == "inspect_tile" then
    action.status = "completed"
    action.result = WorldInterface.inspectTile(args.position, args.layer)
    return { accepted = true, actionId = action.id, status = action.status, result = action.result }
  end

  if actionName == "inspect_object" then
    action.result = WorldInterface.inspectObject(args.objectId)
    if action.result.ok then
      action.status = "completed"
    else
      action.status = "failed"
      action.error = action.result.error
    end
    return { accepted = true, actionId = action.id, status = action.status, result = action.result, error = action.error }
  end

  if actionName == "inspect_entity" then
    action.result = WorldInterface.inspectEntity(args.entityId)
    action.status = action.result.ok and "completed" or "failed"
    action.error = action.result.error
    return { accepted = true, actionId = action.id, status = action.status, result = action.result, error = action.error }
  end

  if actionName == "interact_with_object" then
    action.result = interactWithObject(args)
    action.status = action.result.ok and "completed" or "failed"
    action.error = action.result.error
    return { accepted = true, actionId = action.id, status = action.status, result = action.result, error = action.error }
  end

  if actionName == "inspect_container" then
    action.result = inspectContainer(args)
    action.status = action.result.ok and "completed" or "failed"
    action.error = action.result.error
    return { accepted = true, actionId = action.id, status = action.status, result = action.result, error = action.error }
  end

  if actionName == "pickup_item" then
    action.result = pickupItemDrop(args)
    action.status = action.result.ok and "completed" or "failed"
    action.error = action.result.error
    return { accepted = true, actionId = action.id, status = action.status, result = action.result, error = action.error }
  end

  if actionName == "take_from_container" then
    action.result = takeFromContainer(args)
    action.status = action.result.ok and "completed" or "failed"
    action.error = action.result.error
    return { accepted = true, actionId = action.id, status = action.status, result = action.result, error = action.error }
  end

  if actionName == "deposit_to_container" then
    action.result = depositToContainer(args)
    action.status = action.result.ok and "completed" or "failed"
    action.error = action.result.error
    return { accepted = true, actionId = action.id, status = action.status, result = action.result, error = action.error }
  end

  if actionName == "stop_action" then
    if current.activeActionId then
      local active = current.actions[current.activeActionId]
      if active and active.status == "running" then
        if (active.name == "mine_tile" or active.name == "mine_plant") and self.companionWorldMining then
          self.companionWorldMining.clearTarget("cancelled_by_agent")
        end
        active.status = "cancelled"
        active.result = { reason = "cancelled_by_agent" }
      end
      current.activeActionId = nil
    end
    action.status = "completed"
    action.result = { stopped = true }
    return { accepted = true, actionId = action.id, status = action.status, result = action.result }
  end

  if actionName == "mine_plant" then
    if not self.companionWorldMining or type(self.companionWorldMining.setPlantTarget) ~= "function" then
      action.error = "plant_mining_adapter_unavailable"
      return { accepted = false, actionId = action.id, error = action.error }
    end
    if current.activeActionId then
      local active = current.actions[current.activeActionId]
      if active and active.status == "running" then
        action.error = "another_action_is_running"
        return { accepted = false, actionId = action.id, error = action.error }
      end
    end

    local plantId = args.plantId
    if type(plantId) ~= "number" then
      action.error = "invalid_plant_id"
      return { accepted = false, actionId = action.id, error = action.error }
    end
    if type(world) ~= "table" or type(world.entityExists) ~= "function" or
       type(world.entityType) ~= "function" or type(world.entityPosition) ~= "function" or
       type(world.objectSpaces) ~= "function" then
      action.error = "plant_query_api_unavailable"
      return { accepted = false, actionId = action.id, error = action.error }
    end

    local existsOk, exists = pcall(world.entityExists, plantId)
    if not existsOk or not exists then
      action.error = "plant_not_found"
      return { accepted = false, actionId = action.id, error = action.error }
    end
    local typeOk, entityKind = pcall(world.entityType, plantId)
    if not typeOk or entityKind ~= "plant" then
      action.error = "target_is_not_plant"
      return { accepted = false, actionId = action.id, error = action.error }
    end
    local positionOk, plantPosition = pcall(world.entityPosition, plantId)
    if not positionOk or type(plantPosition) ~= "table" then
      action.error = "plant_position_unavailable"
      return { accepted = false, actionId = action.id, error = action.error }
    end
    if distance(mcontroller.position(), plantPosition) > MAX_COMMAND_RANGE then
      action.error = "target_out_of_command_range"
      return { accepted = false, actionId = action.id, error = action.error }
    end

    local accepted, reason = self.companionWorldMining.setPlantTarget(plantId, args.position)
    if not accepted then
      action.error = reason or "plant_target_rejected"
      return { accepted = false, actionId = action.id, error = action.error }
    end

    action.status = "running"
    action.args = { plantId = plantId, position = copyPosition(args.position) }
    current.activeActionId = action.id
    return { accepted = true, actionId = action.id, status = action.status }
  end

  if actionName == "mine_tile" then
    if not self.companionWorldMining then
      action.error = "mining_adapter_unavailable"
      return { accepted = false, actionId = action.id, error = action.error }
    end
    if current.activeActionId then
      local active = current.actions[current.activeActionId]
      if active and active.status == "running" then
        action.error = "another_action_is_running"
        return { accepted = false, actionId = action.id, error = action.error }
      end
    end

    local target = copyPosition(args.position)
    local layer = args.layer or "foreground"
    if not target then action.error = "invalid_position"; return { accepted = false, actionId = action.id, error = action.error } end
    if layer ~= "foreground" and layer ~= "background" then
      action.error = "invalid_layer"
      return { accepted = false, actionId = action.id, error = action.error }
    end
    if distance(mcontroller.position(), target) > MAX_COMMAND_RANGE then
      action.error = "target_out_of_command_range"
      return { accepted = false, actionId = action.id, error = action.error }
    end

    local inspect = WorldInterface.inspectTile(target, layer)
    if not inspect.ok then action.error = inspect.error; return { accepted = false, actionId = action.id, error = action.error } end
    if inspect.tile.empty then action.error = "target_is_empty"; return { accepted = false, actionId = action.id, error = action.error } end
    if inspect.tile.protected then action.error = "target_is_protected"; return { accepted = false, actionId = action.id, error = action.error } end

    local accepted, reason = self.companionWorldMining.setTarget(target, layer)
    if not accepted then
      action.error = reason or "mining_target_rejected"
      return { accepted = false, actionId = action.id, error = action.error }
    end

    action.status = "running"
    action.args = { position = target, layer = layer }
    current.activeActionId = action.id
    return { accepted = true, actionId = action.id, status = action.status }
  end

  action.error = "unsupported_action"
  return { accepted = false, actionId = action.id, error = action.error }
end

function WorldInterface.poll(actionId)
  local current = state()
  local action = current.actions[actionId]
  if not action then return { found = false, error = "unknown_action_id" } end

  if action.status == "running" and
     (action.name == "mine_tile" or action.name == "mine_plant") and
     self.companionWorldMining then
    local miningStatus = self.companionWorldMining.getStatus()
    if not miningStatus.active then
      local reason = miningStatus.reason or "finished"
      -- Reaching an empty tile is a successful terminal state for a mining
      -- request, even if another game event removed it between acceptance and
      -- the NPC's next mining tick. Keep attribution separate: only the
      -- post-damage confirmation is reported as mined=true.
      local tileCleared = reason == "tile mined" or reason == "tile already empty"
      if tileCleared or reason == "plant felled" then
        action.status = "completed"
      elseif reason == "cancelled_by_agent" or reason == "stopped by player" or reason == "stopped by command" then
        action.status = "cancelled"
      else
        action.status = "failed"
      end
      action.result = {
        reason = reason,
        mined = reason == "tile mined",
        targetCleared = tileCleared,
        felled = reason == "plant felled",
        target = action.args
      }
      if current.activeActionId == action.id then current.activeActionId = nil end
    end
  end

  return {
    found = true,
    actionId = action.id,
    name = action.name,
    status = action.status,
    result = action.result,
    error = action.error
  }
end

function WorldInterface.authorizedPlayer(senderId)
  if type(senderId) ~= "number" or type(world) ~= "table" or
     type(world.entityExists) ~= "function" or
     not world.entityExists(senderId) or
     world.entityType(senderId) ~= "player" then
    return false
  end
  local playerPosition = world.entityPosition(senderId)
  return playerPosition ~= nil and distance(mcontroller.position(), playerPosition) <= 16
end

function WorldInterface.installMessageHandlers()
  if type(message) ~= "table" or type(message.setHandler) ~= "function" then return end

  -- Starbound handler arguments: (messageName, isLocal, ...).
  -- The bridge supplies the player entity ID as the first explicit payload value.
  message.setHandler("companionWorldObserve", function(_, isLocal, senderId, options)
    if not WorldInterface.authorizedPlayer(senderId) then return { ok = false, error = "unauthorized" } end
    return { ok = true, observation = WorldInterface.observe(options) }
  end)

  message.setHandler("companionWorldRequest", function(_, isLocal, senderId, actionName, args)
    if not WorldInterface.authorizedPlayer(senderId) then return { accepted = false, error = "unauthorized" } end
    return WorldInterface.request(actionName, args)
  end)

  message.setHandler("companionWorldPoll", function(_, isLocal, senderId, actionId)
    if not WorldInterface.authorizedPlayer(senderId) then return { found = false, error = "unauthorized" } end
    return WorldInterface.poll(actionId)
  end)
end

function WorldInterface.update(dt)
  local current = state()
  local actionId = current.activeActionId
  if actionId then
    WorldInterface.poll(actionId)
  end
end

-- Compatibility export for the installed companion.lua loader.
-- The active mod revision reads CompanionWorldInterface after require().
CompanionWorldInterface = WorldInterface

return WorldInterface
