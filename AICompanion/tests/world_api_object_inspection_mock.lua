local currentEntity = 900
local objects = { 101, 102, 105, 107, 108, 109 }
local entityTypes = { [101] = "object", [102] = "object", [103] = "npc", [104] = "object", [105] = "object", [106] = "itemDrop", [107] = "object", [108] = "object", [109] = "object" }
local entityPositions = { [101] = { 3, 4 }, [102] = { 8, 4 }, [103] = { 1, 1 }, [104] = { 40, 0 }, [105] = { 4, 0 }, [106] = { 2, 0 }, [107] = { 5, 0 }, [108] = { 6, 0 }, [109] = { 7, 0 } }
local entityNames = { [101] = "woodenchest", [102] = "tinywallswitch", [103] = "testnpc", [104] = "distantobject", [105] = "door", [106] = "silverore", [107] = "persistentswitch", [108] = "smallwallbutton", [109] = "jukebox" }
local switchStates = { [102] = false }
local persistentStates = { [107] = false }
local buttonPressed = false
local doorStates = { [105] = false }
local doorLocked = false
local containerSlots = { [101] = { [0] = { name = "copperore", count = 12 }, [1] = nil } }

self = {}
storage = { companionInventory = { capacity = 20, slots = {} } }
entity = { id = function() return currentEntity end }
mcontroller = { position = function() return { 0, 0 } end, facingDirection = function() return 1 end }
root = { itemType = function() return "material" end }

function inventoryCanAddDescriptor(descriptor)
  local inv = storage.companionInventory
  if #inv.slots < inv.capacity then return true end
  for _, item in ipairs(inv.slots) do
    if item.name == descriptor.name and not item.parameters and not descriptor.parameters then return true end
  end
  return false
end

function inventoryAddDescriptor(descriptor, amount)
  if not inventoryCanAddDescriptor(descriptor) then return false end
  for _, item in ipairs(storage.companionInventory.slots) do
    if item.name == descriptor.name and not item.parameters and not descriptor.parameters then
      item.count = item.count + (amount or descriptor.count or 1)
      return true
    end
  end
  local copy = { name = descriptor.name, count = amount or descriptor.count or 1 }
  if descriptor.parameters then copy.parameters = descriptor.parameters end
  table.insert(storage.companionInventory.slots, copy)
  return true
end

function inventoryRemoveItem(name, amount)
  for i = #storage.companionInventory.slots, 1, -1 do
    local item = storage.companionInventory.slots[i]
    if item.name == name and item.count >= amount then
      item.count = item.count - amount
      if item.count == 0 then table.remove(storage.companionInventory.slots, i) end
      return true
    end
  end
  return false
end

world = {
  time = function() return 123.5 end,
  magnitude = function(a, b)
    local dx, dy = a[1] - b[1], a[2] - b[2]
    return math.sqrt(dx * dx + dy * dy)
  end,
  material = function(position, layer)
    return layer == "foreground" and "copperore" or "backgroundstone"
  end,
  objectQuery = function(_, radius)
    local found = {}
    for _, id in ipairs(objects) do
      if world.magnitude({0, 0}, entityPositions[id]) <= radius then found[#found + 1] = id end
    end
    return found
  end,
  entityExists = function(id) return entityTypes[id] ~= nil end,
  entityType = function(id) return entityTypes[id] end,
  entityPosition = function(id) return entityPositions[id] end,
  entityName = function(id) return entityNames[id] end,
  entityQuery = function() return { 103, 106 } end,
  entitySpecies = function(id) if id == 103 then return "human" end end,
  entityHealth = function(id) if id == 103 then return { 75, 100 } end end,
  entityAggressive = function(id) if id == 103 then return false end end,
  entityDamageTeam = function(id) if id == 103 then return { type = "friendly", team = 1 } end end,
  entityHandItem = function(id, hand) if id == 103 and hand == "primary" then return "protectoratebroadsword" end end,
  entityCanDamage = function(_, id) return id == 103 end,
  getObjectParameter = function(id, key) if id == 101 and key == "objectType" then return "container" end end,
  takeItemDrop = function(id)
    if id ~= 106 then return nil end
    entityTypes[id] = nil
    return { name = "silverore", count = 3 }
  end,
  spawnItem = function(name, position, count, parameters)
    world.restoredDrop = { name = name, position = position, count = count, parameters = parameters }
    return 999
  end,
  callScriptedEntity = function(id, method, arg)
    if method == "hasCapability" and id == 105 then
      if arg == "door" then return not doorLocked end
      if arg == "closedDoor" then return not doorStates[id] and not doorLocked end
      if arg == "openDoor" then return doorStates[id] and not doorLocked end
      if arg == "lockedDoor" then return doorLocked end
    end
    if method == "openDoor" and id == 105 then doorStates[id] = true; return true end
    if method == "closeDoor" and id == 105 then doorStates[id] = false; return true end
    if method == "state" and id == 102 then return switchStates[id] end
    if method == "output" and id == 102 then switchStates[id] = arg; return true end
    if method == "output" and id == 107 then persistentStates[id] = arg; return true end
    if method == "onInteraction" and id == 107 then persistentStates[id] = not persistentStates[id]; return true end
    if method == "onNpcPlay" and id == 108 then buttonPressed = true; return true end
    if id == 109 and method == "npcToy.isAvailable" then return true end
    if id == 109 and method == "npcToy.getInfluence" then return { "music" } end
    if id == 109 and method == "npcToy.getMaxNpcs" then return 2 end
    if id == 109 and method == "npcToy.getPreciseStandPosition" then return { 1, 0 } end
    error("unknown scripted method")
  end,
  containerSize = function(id)
    if id ~= 101 then error("not a container") end
    return 2
  end,
  containerItemAt = function(id, slot)
    if id ~= 101 then error("not a container") end
    return containerSlots[id][slot]
  end,
  containerTakeAt = function(id, slot)
    local item = containerSlots[id][slot]
    containerSlots[id][slot] = nil
    return item
  end,
  containerAddItems = function(id, item)
    for slot = 0, 1 do
      if not containerSlots[id][slot] then
        containerSlots[id][slot] = { name = item.name, count = item.amount or item.count or 1, parameters = item.parameters }
        return true
      end
    end
    return false
  end
}

local api = dofile("npc/scripts/companion_world.lua")
api.init(nil)
local observation = api.observe({ radius = 12, tileRadius = 3 })
assert(#observation.nearbyTiles > 0 and #observation.nearbyTiles <= 64,
  "world observation should include a bounded direct tile scan without radialTileQuery")
assert(type(observation.resourceReadiness) == "table",
  "LLM observation should expose mining/resource readiness")
assert(#observation.objects == 6, "should report nearby objects")
assert(observation.objects[1].name == "woodenchest", "should report object name")
assert(observation.objects[1].interaction.adapters.container == true, "chest should be identified as a container")
assert(observation.objects[1].objectType == "container", "object type metadata should be exposed")
assert(observation.objects[2].interaction.adapters.switch == true, "switch should have a safe adapter")
assert(observation.objects[3].interaction.adapters.door == true, "door should have a safe adapter")
assert(observation.objects[4].interaction.adapters.switch == true, "persistent switch should have a safe adapter")
assert(observation.objects[5].interaction.adapters.momentarySwitch == true, "momentary button should have a safe adapter")
assert(observation.objects[6].interaction.npcToy.available == true, "NPC toy availability should be inspected")
assert(observation.objects[6].interaction.npcToy.standPosition[1] == 8, "NPC toy stand position should be world-relative")
assert(observation.capabilities.inspect_object == true, "inspect_object should be available")
assert(observation.capabilities.memory_set_fact == true, "persistent agent memory should be available")
assert(observation.capabilities.inspect_entity == true, "inspect_entity should be available")
assert(observation.entities[1].species == "human", "NPC species should be observed")
assert(observation.entities[1].health.current == 75 and observation.entities[1].health.maximum == 100, "NPC health should be observed")
assert(observation.entities[1].aggressive == false, "NPC aggression should be observed")
assert(observation.entities[1].heldItems.primary == "protectoratebroadsword", "held item should be observed")
assert(observation.capabilities.interact_with_object == true, "safe object interactions should be advertised")
assert(observation.capabilities.take_from_container == true, "container withdrawal should be advertised")
assert(observation.capabilities.deposit_to_container == true, "container deposit should be advertised")
assert(observation.capabilities.automatic_pickup == true, "passive pickup should be reported separately")
assert(observation.capabilities.pickup_item == true, "explicit pickup should be advertised when its adapter exists")

local setGoal = api.request("memory_set_goal", { goal = { id = "gather_ore", target = "copperore", phase = "collect" } })
assert(setGoal.status == "completed", "agent goal should persist")
local setFact = api.request("memory_set_fact", { key = "known_chest_101", value = false, source = "observation", confidence = 0.8 })
assert(setFact.status == "completed", "boolean false facts should be stored")
local event = api.request("memory_append_event", { kind = "object_inspected", data = { objectId = 101, name = "woodenchest" } })
assert(event.status == "completed" and event.result.eventId == 1 and event.result.error == nil, "agent event should be appended without a false error")
local memoryRead = api.request("memory_get", {})
assert(memoryRead.result.memory.goal.id == "gather_ore", "goal should be readable")
local clearGoal = api.request("memory_clear_goal", {})
assert(clearGoal.status == "completed" and storage.companionAgentMemory.goal == nil, "goal should be clearable")
assert(memoryRead.result.memory.facts.known_chest_101.value == false, "false fact should survive serialization")
assert(memoryRead.result.memory.events[1].kind == "object_inspected", "event journal should be readable")
local forgetFact = api.request("memory_forget_fact", { key = "known_chest_101" })
assert(forgetFact.status == "completed" and storage.companionAgentMemory.facts.known_chest_101 == nil, "fact should be removable")
for index = 1, 35 do
  local appended = api.request("memory_append_event", { kind = "tick", data = { index = index } })
  assert(appended.status == "completed", "event append should remain stable")
end
assert(#storage.companionAgentMemory.events == 32, "event journal should remain bounded")

local inspectEntity = api.request("inspect_entity", { entityId = 103 })
assert(inspectEntity.accepted and inspectEntity.status == "completed", "entity inspection should complete")
assert(inspectEntity.result.entity.health.current == 75, "entity inspection should include health")

local pickup = api.request("pickup_item", { dropId = 106 })
assert(pickup.accepted and pickup.status == "completed", "explicit pickup should complete")
assert(pickup.result.item.count == 3 and storage.companionInventory.slots[1].name == "silverore", "pickup should preserve the full item stack")
assert(entityTypes[106] == nil, "picked-up drop should be removed from world")

local inspect = api.request("inspect_object", { objectId = 101 })
assert(inspect.accepted and inspect.status == "completed", "inspect action should complete synchronously")
assert(inspect.result.ok and inspect.result.object.interaction.container.usedSlots == 1, "inspect should report container contents")
assert(api.poll(inspect.actionId).status == "completed", "inspect action should be pollable")

local inspectContainer = api.request("inspect_container", { objectId = 101 })
assert(inspectContainer.accepted and inspectContainer.status == "completed", "container inspection should complete")
assert(inspectContainer.result.container.items[1].name == "copperore", "container inspection should expose slot content")

local take = api.request("take_from_container", { objectId = 101, slot = 0 })
assert(take.accepted and take.status == "completed", "container withdrawal should complete")
assert(take.result.item.name == "copperore" and take.result.item.count == 12, "withdrawal should preserve stack count")
assert(storage.companionInventory.slots[2].count == 12, "withdrawn stack should enter companion inventory")

local deposit = api.request("deposit_to_container", { objectId = 101, inventorySlot = 2 })
assert(deposit.accepted and deposit.status == "completed", "container deposit should complete")
assert(storage.companionInventory.slots[2].count == 11, "one deposited unit should leave companion inventory")
assert(containerSlots[101][0].count == 1, "deposited item should enter container")

local switch = api.request("interact_with_object", { objectId = 102, intent = "set_state", state = true })
assert(switch.status == "completed" and switch.result.state == true, "switch should support explicit state")
local switchToggle = api.request("interact_with_object", { objectId = 102, intent = "toggle" })
assert(switchToggle.status == "completed" and switchToggle.result.state == false, "switch should support toggle")

local persistentSet = api.request("interact_with_object", { objectId = 107, intent = "set_state", state = true })
assert(persistentSet.status == "completed" and persistentStates[107] == true, "persistent switch should support explicit state")
local persistentToggle = api.request("interact_with_object", { objectId = 107, intent = "toggle" })
assert(persistentToggle.status == "completed" and persistentStates[107] == false, "persistent switch should support toggle")
local pressButton = api.request("interact_with_object", { objectId = 108, intent = "press" })
assert(pressButton.status == "completed" and buttonPressed, "momentary button should support press")

local openDoor = api.request("interact_with_object", { objectId = 105, intent = "open" })
assert(openDoor.status == "completed" and openDoor.result.state == "open", "door should open")
local closeDoor = api.request("interact_with_object", { objectId = 105, intent = "close" })
assert(closeDoor.status == "completed" and closeDoor.result.state == "closed", "door should close")
doorLocked = true
local lockedDoor = api.request("interact_with_object", { objectId = 105, intent = "open" })
assert(lockedDoor.status == "failed" and lockedDoor.error == "door_locked", "locked doors must not be opened")
doorLocked = false

local missing = api.request("inspect_object", { objectId = 999 })
assert(missing.accepted and missing.result.ok == false and missing.error == "object_not_found", "missing object should return explicit error")
local wrongType = api.request("inspect_object", { objectId = 103 })
assert(wrongType.result.ok == false and wrongType.error == "target_is_not_object", "non-object entity should be rejected")
local distant = api.request("inspect_object", { objectId = 104 })
assert(distant.result.ok == false and distant.error == "target_out_of_command_range", "distant object should be rejected")
local invalid = api.request("inspect_object", { objectId = "101" })
assert(invalid.result.ok == false and invalid.error == "invalid_object_id", "invalid id should be rejected")
local unknownIntent = api.request("interact_with_object", { objectId = 102, intent = "launch" })
assert(unknownIntent.status == "failed" and unknownIntent.error == "unsupported_interaction_intent", "unknown intent should be rejected")
print("WORLD API OBJECT + CONTAINER MOCK TESTS: PASS")
