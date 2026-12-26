-- Starbound require executes a script but returns nil; modules export through globals.
require "/npc/scripts/companion_mining.lua"
local companionMining = CompanionMining
require "/npc/scripts/companion_world.lua"
local companionWorld = CompanionWorldInterface
require "/npc/scripts/companion_memory.lua"
local companionMemory = CompanionMemory

require "/npc/scripts/companion_personality.lua"
local companionPersonality = CompanionPersonality

require "/npc/scripts/companion_goals.lua"
local companionGoals = CompanionGoals

require "/npc/scripts/companion_brain.lua"
local companionBrain = CompanionBrain


function getRelationship(aggression)

  aggression = aggression or 0

  if aggression <= 0 then
    return "friendly"
  elseif aggression < 5 then
    return "cautious"
  elseif aggression < 15 then
    return "angry"
  else
    return "hostile"
  end

end

-- ==========================================
-- CONTEXTUAL DIALOGUE SYSTEM
-- ==========================================

function chooseDialogue(memory, relationship)

  local dialogues = {}

  -- Первая встреча
  if memory.interactions == 1 and relationship == "friendly" then

    dialogues = {
      "Привет. Кажется, я тебя раньше не видел.",
      "Здравствуй. Рад знакомству.",
      "О, новый человек. Как тебя зовут?"
    }

  -- Повторные встречи
  elseif relationship == "friendly" then

    dialogues = {
      "Опять ты. Уже начинаю привыкать.",
      "Рад тебя видеть.",
      "Хорошо, что ты заглянул.",
      "Как твои дела?",
      "Давно мы не разговаривали."
    }

  elseif relationship == "cautious" then

    dialogues = {
      "Держись от неприятностей подальше. Тогда поладим.",
      "Снова ты. Надеюсь, на этот раз без неприятностей.",
      "Я пока не решил, можно ли тебе доверять."
    }

  elseif relationship == "angry" then

    dialogues = {
      "После того, что ты сделал, я тебе не доверяю.",
      "Я всё ещё зол из-за твоего поступка.",
      "Мне неприятно снова тебя видеть."
    }

  elseif relationship == "hostile" then

    dialogues = {
      "Не подходи ко мне.",
      "Убирайся. Я не хочу тебя видеть.",
      "Ещё один шаг — и пожалеешь."
    }

  end

  if #dialogues == 0 then
    return ""
  end

  -- Исключаем последнюю произнесённую реплику
  local available = {}

  for _, dialogue in ipairs(dialogues) do
    if dialogue ~= memory.lastDialogue then
      table.insert(available, dialogue)
    end
  end

  if #available == 0 then
    available = dialogues
  end

  local selected = available[math.random(#available)]

  memory.lastDialogue = selected

  return selected
end

-- ==========================================
-- Р РЋР С›Р ТђР В Р С’Р СњР вЂўР СњР ВР вЂў Р СџР В Р вЂўР вЂќР СџР С›Р В§Р СћР вЂўР СњР ВР в„ў Р ВР вЂњР В Р С›Р С™Р С’
-- ==========================================

function addPlayerPreference(memory, category, value, source, importance)

  if not memory or type(value) ~= "string" then
    return false
  end

  local allowedCategories = {
    activities = true,
    items = true,
    dislikes = true
  }

  if not allowedCategories[category] then
    return false
  end

  value = value:gsub("^%s+", ""):gsub("%s+$", "")

  if value == "" then
    return false
  end

  memory.facts = memory.facts or {}
  memory.facts.preferences = memory.facts.preferences or {}

  local preferences = memory.facts.preferences
  preferences[category] = preferences[category] or {}

  local list = preferences[category]

  for _, preference in ipairs(list) do

    if preference.value:lower() == value:lower() then

      preference.source = source or preference.source
      preference.importance = importance or preference.importance

      sb.logInfo(
        "[AICompanion] PREFERENCE UPDATED | " ..
        category .. ": " .. value
      )

      return true
    end

  end

  table.insert(list, {
    value = value,
    source = source or "unknown",
    importance = importance or 1
  })

  sb.logInfo(
    "[AICompanion] PREFERENCE SAVED | " ..
    category .. ": " .. value
  )

  return true
end

-- ==========================================
-- Р ВР СњР ВР В¦Р ВР С’Р вЂєР ВР вЂ”Р С’Р В¦Р ВР Р‡ Р СџР С’Р СљР Р‡Р СћР В NPC
-- ==========================================

-- ==========================================
-- COMPANION INVENTORY
-- ==========================================

function initializeCompanionInventory()

  storage.companionInventory =
    storage.companionInventory or {}

  local inventory = storage.companionInventory

  inventory.slots = inventory.slots or {}
  inventory.capacity = inventory.capacity or 20

  sb.logInfo(
    "[AICompanion] INVENTORY INITIALIZED | Slots: " ..
    tostring(#inventory.slots) ..
    "/" .. tostring(inventory.capacity)
  )

end


function inventoryGetCount(itemName)

  local inventory = storage.companionInventory
  if not inventory then return 0 end

  local total = 0

  for _, item in ipairs(inventory.slots) do
    if item.name == itemName then
      total = total + (item.count or 1)
    end
  end

  return total

end


function inventoryAddDescriptor(descriptor, amount)

  if type(descriptor) == "string" then
    descriptor = { name = descriptor, count = 1 }
  end

  if type(descriptor) ~= "table" or
     type(descriptor.name) ~= "string" then
    return false
  end

  amount = amount or descriptor.count or 1

  if type(amount) ~= "number" or amount < 1 then
    return false
  end

  amount = math.floor(amount)

  local inventory = storage.companionInventory

  if not inventory then
    initializeCompanionInventory()
    inventory = storage.companionInventory
  end

  local hasParameters =
    type(descriptor.parameters) == "table" and
    next(descriptor.parameters) ~= nil

  -- Р СџРЎР‚Р ВµР Т‘Р СР ВµРЎвЂљРЎвЂ№ Р В±Р ВµР В· Р С‘Р Р…Р Т‘Р С‘Р Р†Р С‘Р Т‘РЎС“Р В°Р В»РЎРЉР Р…РЎвЂ№РЎвЂ¦ Р С—Р В°РЎР‚Р В°Р СР ВµРЎвЂљРЎР‚Р С•Р Р† Р СР С•Р В¶Р Р…Р С• РЎРѓР С”Р В»Р В°Р Т‘РЎвЂ№Р Р†Р В°РЎвЂљРЎРЉ.
  if not hasParameters then

    for slotIndex, existing in ipairs(inventory.slots) do

      local existingHasParameters =
        type(existing.parameters) == "table" and
        next(existing.parameters) ~= nil

      if existing.name == descriptor.name and
         not existingHasParameters then

        existing.count = (existing.count or 1) + amount

        sb.logInfo(
          "[AICompanion] INVENTORY STACKED | " ..
          descriptor.name .. " x" .. tostring(existing.count)
        )

        return true, slotIndex
      end

    end

  end

  if #inventory.slots >= inventory.capacity then
    sb.logInfo("[AICompanion] INVENTORY FULL")
    return false
  end

  -- Р РЋР С•РЎвЂ¦РЎР‚Р В°Р Р…РЎРЏР ВµР С Р Р†РЎРѓР Вµ Р С—Р С•Р В»РЎРЏ Р С•Р С—Р С‘РЎРѓР В°Р Р…Р С‘РЎРЏ Р С—РЎР‚Р ВµР Т‘Р СР ВµРЎвЂљР В°.
  local stored = {}

  for key, value in pairs(descriptor) do
    stored[key] = value
  end

  stored.count = amount

  table.insert(inventory.slots, stored)
  local insertedIndex = #inventory.slots

  sb.logInfo(
    "[AICompanion] ITEM ADDED | " ..
    stored.name .. " x" .. tostring(amount)
  )

  return true, insertedIndex

end


function inventoryAddItem(itemName, amount)

  if type(itemName) ~= "string" or itemName == "" then
    return false
  end

  amount = amount or 1

  if type(amount) ~= "number" or amount < 1 then
    return false
  end

  amount = math.floor(amount)

  -- Р РЋР С•Р В·Р Т‘Р В°РЎвЂР С РЎв‚¬РЎвЂљР В°РЎвЂљР Р…Р С•Р Вµ Р С•Р С—Р С‘РЎРѓР В°Р Р…Р С‘Р Вµ Р С—РЎР‚Р ВµР Т‘Р СР ВµРЎвЂљР В° Starbound.
  local descriptor = root.createItem(
    { name = itemName, count = amount },
    npc.level()
  )

  if not descriptor then
    sb.logInfo(
      "[AICompanion] ITEM CREATION FAILED | " .. itemName
    )
    return false
  end

  local added = inventoryAddDescriptor(descriptor, amount)
  return added

end


function inventoryRemoveItem(itemName, amount)

  amount = amount or 1

  if type(amount) ~= "number" or amount < 1 then
    return false
  end

  amount = math.floor(amount)

  local inventory = storage.companionInventory
  if not inventory then return false end

  if inventoryGetCount(itemName) < amount then
    return false
  end

  for i = #inventory.slots, 1, -1 do

    local item = inventory.slots[i]

    if item.name == itemName then

      local removed = math.min(item.count or 1, amount)

      item.count = (item.count or 1) - removed
      amount = amount - removed

      if item.count <= 0 then
        table.remove(inventory.slots, i)
      end

      if amount <= 0 then
        return true
      end

    end

  end

  return true

end


-- ==========================================
-- COMPANION EQUIPMENT
-- ==========================================

local companionArmorSlotTypes = {
  head = "headarmor",
  chest = "chestarmor",
  legs = "legsarmor",
  back = "backarmor"
}

local companionAllowedEquipmentSlots = {
  primary = true,
  sheathedprimary = true,
  alt = true,
  sheathedalt = true,
  head = true,
  chest = true,
  legs = true,
  back = true
}

local function companionItemFitsEquipmentSlot(itemName, equipmentSlot)

  if type(itemName) ~= "string" or itemName == "" then
    return false
  end

  local expectedType = companionArmorSlotTypes[equipmentSlot]
  if expectedType then
    return root.itemType(itemName) == expectedType
  end

  if type(root.itemHasTag) ~= "function" then
    return false
  end

  if equipmentSlot == "primary" or
     equipmentSlot == "sheathedprimary" then
    return root.itemHasTag(itemName, "melee") or
           root.itemHasTag(itemName, "ranged")
  end

  if equipmentSlot == "alt" or
     equipmentSlot == "sheathedalt" then
    return root.itemHasTag(itemName, "shield")
  end

  return false
end


-- Read weapon slots from bmain.lua's live caches first.
-- npc.getItemSlot() can lag behind the sheathed-slot cache used by vanilla combat.
local companionWeaponSlotCacheKeys = {
  primary = "primary",
  alt = "alt",
  sheathedprimary = "sheathedPrimary",
  sheathedalt = "sheathedAlt"
}

local function companionGetEquipmentSlotItem(equipmentSlot)

  local cacheKey = companionWeaponSlotCacheKeys[equipmentSlot]
  if cacheKey and self[cacheKey] ~= nil then
    return self[cacheKey]
  end

  if type(npc.getItemSlot) == "function" then
    local current = npc.getItemSlot(equipmentSlot)
    if current ~= nil then
      return current
    end
  end

  local savedSlots = storage.itemSlots
  if type(savedSlots) == "table" then
    return savedSlots[string.lower(equipmentSlot)]
  end

  return nil
end


local function companionEquipmentSlotIsEmpty(equipmentSlot)
  local current = companionGetEquipmentSlotItem(equipmentSlot)
  return current == nil or current == ""
end


function inventoryEquipItem(itemName, equipmentSlot, inventoryIndex)

  if not companionAllowedEquipmentSlots[equipmentSlot] then
    return false
  end

  local inventory = storage.companionInventory
  if not inventory then return false end

  if type(setNpcItemSlot) ~= "function" then
    sb.logInfo("[AICompanion] setNpcItemSlot UNAVAILABLE")
    return false
  end

  -- When called by the pickup system, use the exact inventory row.
  -- This prevents selecting another copy with different parameters.
  if type(inventoryIndex) ~= "number" then
    inventoryIndex = nil
    for i, item in ipairs(inventory.slots) do
      if item.name == itemName and (item.count or 1) > 0 then
        inventoryIndex = i
        break
      end
    end
  end

  local incoming = inventoryIndex and inventory.slots[inventoryIndex]
  if not incoming or incoming.name ~= itemName or
     (incoming.count or 1) <= 0 then
    return false
  end

  if not companionItemFitsEquipmentSlot(itemName, equipmentSlot) then
    sb.logInfo(
      "[AICompanion] WRONG EQUIPMENT TYPE | " ..
      itemName .. " -> " .. equipmentSlot
    )
    return false
  end

  local descriptor = {}
  for key, value in pairs(incoming) do
    descriptor[key] = value
  end
  descriptor.count = 1

  local previous = companionGetEquipmentSlotItem(equipmentSlot)
  if type(previous) == "string" then
    previous = { name = previous, count = 1 }
  end

  -- Store the previous item before replacing it. If the inventory cannot
  -- accept it, leave the currently equipped item untouched.
  if type(previous) == "table" and previous.name then
    local storedPrevious = inventoryAddDescriptor(previous, 1)
    if not storedPrevious then
      sb.logInfo("[AICompanion] CANNOT SWAP | INVENTORY FULL")
      return false
    end
  end

  setNpcItemSlot(equipmentSlot, descriptor)

  sb.logInfo(
    "[AICompanion] EQUIPMENT SLOT UPDATED | " ..
    equipmentSlot .. " <- " .. itemName ..
    (previous and previous.name and (" | replaced=" .. previous.name) or "")
  )

  incoming.count = (incoming.count or 1) - 1
  if incoming.count <= 0 then
    table.remove(inventory.slots, inventoryIndex)
  end

  sb.logInfo(
    "[AICompanion] ITEM EQUIPPED | " ..
    itemName .. " -> " .. equipmentSlot
  )

  return true
end


-- ==========================================
-- COMPANION EQUIPMENT SCORING + SAFE SWAP
-- ==========================================

local function companionCopyItemDescriptor(item)
  if type(item) == "string" then
    return { name = item, count = 1 }
  end
  if type(item) ~= "table" or type(item.name) ~= "string" then
    return nil
  end
  local copy = {}
  for key, value in pairs(item) do
    copy[key] = value
  end
  return copy
end

local function companionGetItemConfig(item)
  if type(root.itemConfig) ~= "function" or item == nil then
    return nil
  end
  local ok, result = pcall(root.itemConfig, item)
  if not ok and type(item) == "table" and item.name then
    ok, result = pcall(root.itemConfig, item.name)
  end
  if not ok or type(result) ~= "table" then
    return nil
  end
  local configData = result.config or result
  if type(configData) ~= "table" then
    return nil
  end
  return configData
end

local function companionArmorItemScore(item)
  local descriptor = companionCopyItemDescriptor(item)
  if not descriptor then return 0 end

  local configData = companionGetItemConfig(descriptor)
  if not configData then return 0 end

  local level = 0
  if type(descriptor.parameters) == "table" then
    level = tonumber(descriptor.parameters.level) or 0
  end
  level = tonumber(configData.level) or level

  local score = level * 10
  local effects = configData.leveledStatusEffects or {}

  if type(effects) == "table" then
    for _, effect in ipairs(effects) do
      if type(effect) == "table" then
        local stat = effect.stat
        local amount = tonumber(effect.amount)
        local multiplier = tonumber(effect.baseMultiplier) or tonumber(effect.multiplier)

        if stat == "protection" then
          score = score + (amount or multiplier or 0) * 100
        elseif stat == "powerMultiplier" then
          score = score + math.max(0, (multiplier or amount or 1) - 1) * 200
        elseif stat == "maxHealth" then
          score = score + (amount or multiplier or 0) * 2
        elseif stat == "maxEnergy" then
          score = score + (amount or multiplier or 0) * 1
        end
      end
    end
  end

  -- Direct status effects are a small tie-breaker only; do not treat every
  -- named effect as a guaranteed positive benefit.
  if type(configData.statusEffects) == "table" then
    score = score + math.min(#configData.statusEffects, 4)
  end

  return score
end

-- Consume one exact inventory row, then return the previous slot item to
-- inventory. Roll back the consumed row if the old item cannot be stored.
function companionEquipInventoryItem(inventoryIndex, equipmentSlot)
  local inventory = storage.companionInventory
  if not inventory or type(inventory.slots) ~= "table" then return false end
  if type(inventoryIndex) ~= "number" or not inventory.slots[inventoryIndex] then return false end
  if not companionAllowedEquipmentSlots[equipmentSlot] then return false end
  if type(setNpcItemSlot) ~= "function" then return false end

  local sourceRow = inventory.slots[inventoryIndex]
  local incoming = companionCopyItemDescriptor(sourceRow)
  if not incoming then return false end
  incoming.count = 1

  local previous = companionGetEquipmentSlotItem(equipmentSlot)
  previous = companionCopyItemDescriptor(previous)

  -- Remove one unit first so a full inventory can use the vacated row for
  -- the replaced item. Keep the original row for a complete rollback.
  local originalRow = sourceRow
  local removedWholeRow = (tonumber(sourceRow.count) or 1) <= 1
  if removedWholeRow then
    table.remove(inventory.slots, inventoryIndex)
  else
    sourceRow.count = (tonumber(sourceRow.count) or 1) - 1
  end

  if previous then
    previous.count = 1
    local stored = inventoryAddDescriptor(previous, 1)
    if not stored then
      if removedWholeRow then
        table.insert(inventory.slots, math.min(inventoryIndex, #inventory.slots + 1), originalRow)
      else
        originalRow.count = (tonumber(originalRow.count) or 0) + 1
      end
      sb.logInfo("[AICompanion] EQUIPMENT SWAP CANCELLED | inventory full | slot=" .. equipmentSlot)
      return false
    end
  end

  setNpcItemSlot(equipmentSlot, incoming)
  sb.logInfo(
    "[AICompanion] EQUIPMENT UPGRADE | slot=" .. equipmentSlot ..
    " | equipped=" .. incoming.name ..
    " | replaced=" .. tostring(previous and previous.name or "empty")
  )
  return true
end

function companionAutoEquipSlot(itemDescriptor)

  if type(itemDescriptor) ~= "table" or
     type(itemDescriptor.name) ~= "string" then
    return nil
  end

  local itemName = itemDescriptor.name
  local itemType = root.itemType(itemName)

  -- Villager NPCs inherit randomized starter clothing in these slots.
  -- Picked-up armor must replace it; inventoryEquipItem() stores the old item.
  for equipmentSlot, expectedType in pairs(companionArmorSlotTypes) do
    if itemType == expectedType then
      local current = companionGetEquipmentSlotItem(equipmentSlot)
      local candidateScore = companionArmorItemScore(itemDescriptor)
      local currentScore = current and companionArmorItemScore(current) or 0
      sb.logInfo(
        "[AICompanion] ARMOR EVALUATION | " .. itemName ..
        " | slot=" .. equipmentSlot ..
        " | candidateScore=" .. string.format("%.2f", candidateScore) ..
        " | currentScore=" .. string.format("%.2f", currentScore)
      )
      if current and candidateScore <= currentScore + 5 then
        return nil
      end
      return equipmentSlot
    end
  end

  if type(root.itemHasTag) ~= "function" then
    return nil
  end

  -- Shields occupy the vanilla NPC off-hand slots.
  if root.itemHasTag(itemName, "shield") then
    if companionEquipmentSlotIsEmpty("alt") then
      return "alt"
    elseif companionEquipmentSlotIsEmpty("sheathedalt") then
      return "sheathedalt"
    end
    return nil
  end

  -- Melee and ranged weapons share the vanilla primary weapon slots.
  local isWeapon = root.itemHasTag(itemName, "melee") or
                   root.itemHasTag(itemName, "ranged")

  if isWeapon then
    if companionEquipmentSlotIsEmpty("primary") then
      return "primary"
    elseif companionEquipmentSlotIsEmpty("sheathedprimary") then
      return "sheathedprimary"
    end
  end

  return nil
end


function companionTryAutoEquip(inventoryIndex)

  local inventory = storage.companionInventory
  if not inventory then return false end

  local item = inventory.slots[inventoryIndex]
  if not item then return false end

  local equipmentSlot = companionAutoEquipSlot(item)
  if not equipmentSlot then
    return false
  end

  return inventoryEquipItem(item.name, equipmentSlot, inventoryIndex)
end

function extraInit()

  initializeCompanionInventory()


  storage.playersMemory = storage.playersMemory or {}

  local playerCount = 0

  sb.logInfo("[AICompanion] ===== PLAYER MEMORY LOADED =====")

  for playerId, memory in pairs(storage.playersMemory) do

    playerCount = playerCount + 1

    -- Р РЋР С•Р Р†Р СР ВµРЎРѓРЎвЂљР С‘Р СР С•РЎРѓРЎвЂљРЎРЉ РЎРѓР С• РЎРѓРЎвЂљР В°РЎР‚РЎвЂ№Р СР С‘ РЎРѓР С•РЎвЂ¦РЎР‚Р В°Р Р…Р ВµР Р…Р С‘РЎРЏР СР С‘
    memory.interactions = memory.interactions or 0
    memory.memories = memory.memories or {}
    memory.recentEvents = memory.recentEvents or {}
    memory.facts = memory.facts or {}

    -- Р вЂ™Р С•РЎРѓРЎРѓРЎвЂљР В°Р Р…Р С•Р Р†Р В»Р ВµР Р…Р С‘Р Вµ РЎРѓРЎвЂљРЎР‚РЎС“Р С”РЎвЂљРЎС“РЎР‚РЎвЂ№ Р Р…Р В°Р В±Р В»РЎР‹Р Т‘Р ВµР Р…Р С‘Р в„–
    memory.facts.observations =
      memory.facts.observations or {}

    memory.facts.observations.combatSourceKinds =
      memory.facts.observations.combatSourceKinds or {}

    -- Р вЂ™Р С•РЎРѓРЎРѓРЎвЂљР В°Р Р…Р С•Р Р†Р В»Р ВµР Р…Р С‘Р Вµ Р С—РЎР‚Р ВµР Т‘Р С—Р С•РЎвЂЎРЎвЂљР ВµР Р…Р С‘Р в„–
    memory.facts.preferences =
      memory.facts.preferences or {}

    memory.aggression = memory.aggression or 0

    sb.logInfo(
      "[AICompanion] FACTS LOADED | Player: " ..
      tostring(memory.name) ..
      " | Name fact: " ..
      tostring(memory.facts.playerName and memory.facts.playerName.value or "none")
    )

    local aggression = memory.aggression
    local relationship = getRelationship(aggression)

    sb.logInfo(
      "[AICompanion] Player: " ..
      tostring(memory.name) ..
      " | Interactions: " ..
      tostring(memory.interactions) ..
      " | Memories: " ..
      tostring(#memory.memories) ..
      " | Aggression: " ..
      tostring(aggression) ..
      " | Relationship: " ..
      relationship
    )

  end

  sb.logInfo(
    "[AICompanion] Known players: " ..
    tostring(playerCount)
  )

  sb.logInfo("[AICompanion] ===============================")

end

-- ==========================================
-- Р С›Р вЂР В Р С’Р вЂР С›Р СћР С™Р С’ Р вЂ™Р вЂ”Р С’Р ВР СљР С›Р вЂќР вЂўР в„ўР РЋР СћР вЂ™Р ВР Р‡
-- ==========================================

function handleInteract(args)

  storage.playersMemory = storage.playersMemory or {}

  local playerId = args.sourceId

  local uniqueId = world.entityUniqueId(playerId)

  if uniqueId == nil then
    uniqueId = tostring(playerId)
  else
    uniqueId = tostring(uniqueId)
  end

  -- ==========================================
  -- Р СџР вЂўР В Р вЂ™Р С’Р Р‡ Р вЂ™Р РЋР СћР В Р вЂўР В§Р С’
  -- ==========================================

  if storage.playersMemory[uniqueId] == nil then

    storage.playersMemory[uniqueId] = {
      name = world.entityName(playerId),
      interactions = 0,
      memories = {},
      recentEvents = {},
      aggression = 0
    }

    sb.logInfo("[AICompanion] ===== FIRST MEETING =====")

    sb.logInfo(
      "[AICompanion] Name: " ..
      tostring(storage.playersMemory[uniqueId].name)
    )

    sb.logInfo(
      "[AICompanion] ID: " ..
      uniqueId
    )

    sb.logInfo(
      "[AICompanion] This player is new to me."
    )

    sb.logInfo("[AICompanion] ===========================")

  else

    -- ==========================================
    -- Р СџР С›Р вЂ™Р СћР С›Р В Р СњР С’Р Р‡ Р вЂ™Р РЋР СћР В Р вЂўР В§Р С’
    -- ==========================================

    sb.logInfo("[AICompanion] ===== KNOWN PLAYER =====")

    sb.logInfo(
      "[AICompanion] Welcome back, " ..
      tostring(storage.playersMemory[uniqueId].name)
    )

    sb.logInfo(
      "[AICompanion] Previous interactions: " ..
      tostring(storage.playersMemory[uniqueId].interactions)
    )

    sb.logInfo(
      "[AICompanion] Previous memories: " ..
      tostring(#storage.playersMemory[uniqueId].memories)
    )

    sb.logInfo("[AICompanion] ==========================")

  end

  local memory = storage.playersMemory[uniqueId]

  -- Р вЂ™Р С•РЎРѓРЎРѓРЎвЂљР В°Р Р…Р В°Р Р†Р В»Р С‘Р Р†Р В°Р ВµР С Р С•РЎвЂљРЎРѓРЎС“РЎвЂљРЎРѓРЎвЂљР Р†РЎС“РЎР‹РЎвЂ°Р С‘Р Вµ Р С—Р С•Р В»РЎРЏ
  memory.interactions = memory.interactions or 0
  memory.memories = memory.memories or {}
  memory.recentEvents = memory.recentEvents or {}
  memory.aggression = memory.aggression or 0

  memory.interactions = memory.interactions + 1

  memory.name = world.entityName(playerId)

  -- ==========================================
  -- Р вЂќР С›Р вЂєР вЂњР С›Р РЋР В Р С›Р В§Р СњР В«Р вЂў Р В¤Р С’Р С™Р СћР В« Р С› Р ВР вЂњР В Р С›Р С™Р вЂў
  -- ==========================================

  memory.facts = memory.facts or {}

  -- Р вЂ”Р В°Р С—Р С•Р СР С‘Р Р…Р В°Р ВµР С Р С‘Р СРЎРЏ Р С‘Р С–РЎР‚Р С•Р С”Р В° Р С”Р В°Р С” Р С—Р С•РЎРѓРЎвЂљР С•РЎРЏР Р…Р Р…РЎвЂ№Р в„– РЎвЂћР В°Р С”РЎвЂљ
  memory.facts.playerName = {
    value = memory.name,
    source = "player_identity",
    importance = 5
  }

  -- ==========================================
  -- Р СџР В Р вЂўР вЂќР СџР С›Р В§Р СћР вЂўР СњР ВР Р‡ Р ВР вЂњР В Р С›Р С™Р С’
  -- ==========================================

  memory.facts.preferences =
    memory.facts.preferences or {}

  -- Р вЂєРЎР‹Р В±Р С‘Р СРЎвЂ№Р Вµ Р В·Р В°Р Р…РЎРЏРЎвЂљР С‘РЎРЏ
  memory.facts.preferences.activities =
    memory.facts.preferences.activities or {}

  -- Р СџРЎР‚Р ВµР Т‘Р С—Р С•РЎвЂЎР С‘РЎвЂљР В°Р ВµР СРЎвЂ№Р Вµ Р С—РЎР‚Р ВµР Т‘Р СР ВµРЎвЂљРЎвЂ№
  memory.facts.preferences.items =
    memory.facts.preferences.items or {}

  -- Р СњР ВµР В»РЎР‹Р В±Р С‘Р СРЎвЂ№Р Вµ Р В·Р В°Р Р…РЎРЏРЎвЂљР С‘РЎРЏ
  memory.facts.preferences.dislikes =
    memory.facts.preferences.dislikes or {}

  sb.logInfo(
    "[AICompanion] PREFERENCES READY | Player: " ..
    tostring(memory.name) ..
    " | Activities: " ..
    tostring(#memory.facts.preferences.activities) ..
    " | Items: " ..
    tostring(#memory.facts.preferences.items) ..
    " | Dislikes: " ..
    tostring(#memory.facts.preferences.dislikes)
  )

  sb.logInfo(
    "[AICompanion] LONG-TERM FACT SAVED | Player name: " ..
    tostring(memory.facts.playerName.value)
  )

  -- ==========================================
  -- Р С›Р СџР В Р вЂўР вЂќР вЂўР вЂєР Р‡Р вЂўР Сљ Р С›Р СћР СњР С›Р РЃР вЂўР СњР ВР вЂў Р С™ Р ВР вЂњР В Р С›Р С™Р Р€
  -- ==========================================

  local aggression = memory.aggression or 0
  local relationship = getRelationship(aggression)

  -- Count friendly conversations separately from the lifetime interaction total.
  memory.friendlyGiftConversations = memory.friendlyGiftConversations or 0
  if relationship == "friendly" then
    memory.friendlyGiftConversations = memory.friendlyGiftConversations + 1
  end

  sb.logInfo("[AICompanion] ===== RELATIONSHIP REACTION =====")

  sb.logInfo(
    "[AICompanion] Player: " ..
    tostring(memory.name)
  )

  sb.logInfo(
    "[AICompanion] Aggression: " ..
    tostring(aggression)
  )

  sb.logInfo(
    "[AICompanion] Relationship: " ..
    relationship
  )

  -- ==========================================
  -- Р В Р вЂўР С’Р С™Р В¦Р ВР Р‡ NPC
  -- ==========================================

  local reaction = chooseDialogue(memory, relationship)

  if reaction ~= "" then
    npc.say(reaction, {}, {})
  end

  sb.logInfo(
    "[AICompanion] Reaction: " ..
    reaction
  )

  sb.logInfo("[AICompanion] ===================================")

  -- ==========================================
  -- Р РЋР С›Р ТђР В Р С’Р СњР Р‡Р вЂўР Сљ Р РЋР С›Р вЂќР вЂўР В Р вЂ“Р С’Р СњР ВР вЂў Р вЂ™Р РЋР СћР В Р вЂўР В§Р В
  -- ==========================================

  local meetingNumber = memory.interactions

  local newMemory = {
    type = "interaction",
    person = memory.name,
    meeting = meetingNumber,

    dialogue = reaction,

    relationship = relationship,

    text = memory.name ..
      " пришёл ко мне. Во время встречи №" ..
      tostring(meetingNumber) ..
      " я сказал: " ..
      tostring(reaction),

    importance = 2
  }

  -- Р С™РЎР‚Р В°РЎвЂљР С”Р С•Р Р†РЎР‚Р ВµР СР ВµР Р…Р Р…Р В°РЎРЏ Р С—Р В°Р СРЎРЏРЎвЂљРЎРЉ: Р С—Р С•РЎРѓР В»Р ВµР Т‘Р Р…Р С‘Р Вµ 10 РЎРѓР С•Р В±РЎвЂ№РЎвЂљР С‘Р в„–
  table.insert(memory.recentEvents, newMemory)

  while #memory.recentEvents > 10 do
    table.remove(memory.recentEvents, 1)
  end

  -- Р вЂќР С•Р В»Р С–Р С•Р Р†РЎР‚Р ВµР СР ВµР Р…Р Р…Р В°РЎРЏ Р С‘РЎРѓРЎвЂљР С•РЎР‚Р С‘РЎРЏ
  table.insert(memory.memories, newMemory)

  sb.logInfo("[AICompanion] ===== PLAYER MEMORY =====")

  sb.logInfo(
    "[AICompanion] Name: " ..
    tostring(memory.name)
  )

  sb.logInfo(
    "[AICompanion] Player ID: " ..
    uniqueId
  )

  sb.logInfo(
    "[AICompanion] Interactions: " ..
    tostring(memory.interactions)
  )

  sb.logInfo(
    "[AICompanion] Memories: " ..
    tostring(#memory.memories)
  )

  sb.logInfo(
    "[AICompanion] Meeting number: " ..
    tostring(meetingNumber)
  )

  sb.logInfo(
    "[AICompanion] Last memory: " ..
    newMemory.text
  )

  sb.logInfo("[AICompanion] ===========================")

  -- After two friendly conversations, give this player one item.
  -- The memory flag prevents repeat gifts; if inventory is empty, retry later.
  local giftDelivered = false
  if relationship == "friendly" and memory.friendlyGiftConversations >= 2 and
     not memory.giftGiven and (self.companionShareCooldown or 0) <= 0 and
     type(companionShareLoot) == "function" then
    if companionShareLoot(playerId, nil, 1, false) then
      memory.giftGiven = true
      self.companionShareCooldown = 60
      giftDelivered = true
      npc.say("Вот, возьми. Это моя вещь.", {}, {})
    end
  end

  if not giftDelivered and reaction ~= "" then
    npc.say(reaction, {}, {})
  end

  return nil

end

-- ==========================================
-- Р вЂР С›Р вЂўР вЂ™Р С›Р вЂў Р РЋР С›Р вЂР В«Р СћР ВР вЂў
-- ==========================================

local originalDamage = damage

function damage(args)

  -- Preserve the most recent valid attacker for the tactical layer. The
  -- vanilla hostiletracking tree remains the primary target source; this is
  -- a fallback for cases where its blackboard target is not visible here.
  local sourceId = args and args.sourceId
  if sourceId ~= nil and world.entityExists(sourceId) then
    local sourceType = world.entityType(sourceId)
    if sourceType == "monster" or sourceType == "npc" or sourceType == "player" then
      local valid = true
      if type(entity.isValidTarget) == "function" then
        local ok, result = pcall(entity.isValidTarget, sourceId)
        valid = ok and result == true
      end
      if valid then
        self.companionLastAggressor = sourceId
        self.companionLastAggressorTimer = 12
        sb.logInfo(
          "[AICompanion] COMBAT ATTACKER RECORDED | id=" .. tostring(sourceId) ..
          " | type=" .. tostring(sourceType)
        )
      end
    end
  end

  -- ==========================================
  -- Preserve vanilla damage handling
  -- ==========================================

  originalDamage(args)

  -- ==========================================
  -- Р СџР В Р С›Р вЂ™Р вЂўР В Р Р‡Р вЂўР Сљ Р ВР РЋР СћР С›Р В§Р СњР ВР С™ Р Р€Р В Р С›Р СњР С’
  -- ==========================================

  local playerId = args.sourceId

  if playerId == nil then
    return
  end

  if not world.entityExists(playerId) then
    return
  end

  if world.entityType(playerId) ~= "player" then
    return
  end

  -- ==========================================
  -- Р СџР С›Р вЂєР Р€Р В§Р С’Р вЂўР Сљ Р Р€Р СњР ВР С™Р С’Р вЂєР В¬Р СњР В«Р в„ў ID Р ВР вЂњР В Р С›Р С™Р С’
  -- ==========================================

  local uniqueId = world.entityUniqueId(playerId)

  if uniqueId == nil then
    uniqueId = tostring(playerId)
  else
    uniqueId = tostring(uniqueId)
  end

  -- ==========================================
  -- Р вЂўР РЋР вЂєР В Р ВР вЂњР В Р С›Р С™ Р вЂўР В©Р Рѓ Р СњР вЂў Р вЂ”Р СњР С’Р С™Р С›Р Сљ
  -- ==========================================

  storage.playersMemory = storage.playersMemory or {}

  if storage.playersMemory[uniqueId] == nil then

    storage.playersMemory[uniqueId] = {
      name = world.entityName(playerId),
      interactions = 0,
      memories = {},
      recentEvents = {},
      aggression = 0
    }

    sb.logInfo("[AICompanion] ===== PLAYER FOUND IN COMBAT =====")

    sb.logInfo(
      "[AICompanion] Name: " ..
      tostring(storage.playersMemory[uniqueId].name)
    )

    sb.logInfo(
      "[AICompanion] This player was not known before."
    )

    sb.logInfo("[AICompanion] ==================================")

  end

  -- Р СџР С•Р В»РЎС“РЎвЂЎР В°Р ВµР С Р С—Р В°Р СРЎРЏРЎвЂљРЎРЉ Р С‘Р С–РЎР‚Р С•Р С”Р В°
  local memory = storage.playersMemory[uniqueId]

  memory.name = world.entityName(playerId)

  -- ==========================================
  -- Р СџР С›Р вЂєР Р€Р В§Р С’Р вЂўР Сљ Р В¤Р С’Р С™Р СћР ВР В§Р вЂўР РЋР С™Р ВР в„ў Р Р€Р В Р С›Р Сњ
  -- ==========================================

  local damageAmount = tonumber(args.damage) or 0

  local weapon = tostring(
    args.sourceKind or "unknown"
  )

  -- ==========================================
  -- Р СњР С’Р вЂР вЂєР В®Р вЂќР вЂўР СњР ВР Р‡ Р вЂ”Р С’ Р вЂќР вЂўР в„ўР РЋР СћР вЂ™Р ВР Р‡Р СљР В Р ВР вЂњР В Р С›Р С™Р С’
  -- ==========================================

  if weapon ~= "unknown" then

    memory.facts = memory.facts or {}

    memory.facts.observations =
      memory.facts.observations or {}

    memory.facts.observations.combatSourceKinds =
      memory.facts.observations.combatSourceKinds or {}

    local observations =
      memory.facts.observations.combatSourceKinds

    if observations[weapon] == nil then

      observations[weapon] = {
        value = weapon,
        count = 0,
        importance = 1
      }

    end

    local observation = observations[weapon]

    observation.count = observation.count + 1

    if observation.count >= 5 then
      observation.importance = 3
    elseif observation.count >= 2 then
      observation.importance = 2
    end

    sb.logInfo(
      "[AICompanion] BEHAVIOR OBSERVED | Source: " ..
      weapon ..
      " | Count: " ..
      tostring(observation.count) ..
      " | Importance: " ..
      tostring(observation.importance)
    )

  end

  -- ==========================================
  -- Р СњР С’Р С™Р С’Р СџР вЂєР ВР вЂ™Р С’Р вЂўР Сљ Р С›Р вЂР ВР вЂќР Р€
  -- ==========================================

  memory.aggression =
    (memory.aggression or 0) + damageAmount

  -- ==========================================
  -- Р С›Р СџР В Р вЂўР вЂќР вЂўР вЂєР Р‡Р вЂўР Сљ Р вЂ™Р С’Р вЂ“Р СњР С›Р РЋР СћР В¬ Р РЋР С›Р вЂР В«Р СћР ВР Р‡
  -- ==========================================

  local importance = 2

  if damageAmount >= 10 then
    importance = 6
  elseif damageAmount >= 5 then
    importance = 4
  end

  -- ==========================================
  -- Р РЋР С›Р вЂ”Р вЂќР С’Р РѓР Сљ Р вЂ™Р С›Р РЋР СџР С›Р СљР ВР СњР С’Р СњР ВР вЂў
  -- ==========================================

  local damageMemory = {
    type = "damage",

    person = memory.name,

    damage = damageAmount,

    weapon = weapon,

    importance = importance,

    text = memory.name ..
      " причинил мне " ..
      tostring(damageAmount) ..
      " урона оружием " ..
      weapon .. "."
  }

  table.insert(memory.recentEvents, damageMemory)

  while #memory.recentEvents > 10 do
    table.remove(memory.recentEvents, 1)
  end

  table.insert(memory.memories, damageMemory)

  -- ==========================================
  -- Р вЂ™Р В«Р вЂ™Р С›Р вЂќР ВР Сљ Р В Р вЂўР вЂ”Р Р€Р вЂєР В¬Р СћР С’Р Сћ Р вЂ™ Р вЂєР С›Р вЂњ
  -- ==========================================

  sb.logInfo("[AICompanion] ===== DAMAGE MEMORY =====")

  sb.logInfo(
    "[AICompanion] Name: " ..
    tostring(memory.name)
  )

  sb.logInfo(
    "[AICompanion] Player ID: " ..
    uniqueId
  )

  sb.logInfo(
    "[AICompanion] Damage: " ..
    tostring(damageAmount)
  )

  sb.logInfo(
    "[AICompanion] Weapon: " ..
    weapon
  )

  sb.logInfo(
    "[AICompanion] Importance: " ..
    tostring(importance)
  )

  sb.logInfo(
    "[AICompanion] Total aggression: " ..
    tostring(memory.aggression)
  )

  sb.logInfo(
    "[AICompanion] Total memories: " ..
    tostring(#memory.memories)
  )

  sb.logInfo(
    "[AICompanion] Memory: " ..
    damageMemory.text
  )

  sb.logInfo("[AICompanion] ===========================")

end


-- ==========================================
-- COMPANION COMBAT TACTICS
-- Uses the vanilla npccombat behavior for movement, aiming, attacks and shield blocking.
-- This layer only chooses which of the two equipped primary weapons should be active.
-- ==========================================

local function companionCombatItemName(item)
  if type(item) == "table" then
    return item.name
  elseif type(item) == "string" then
    return item
  end
  return nil
end

local function companionCombatHasTag(item, tag)
  local itemName = companionCombatItemName(item)
  if not itemName or type(root.itemHasTag) ~= "function" then
    return false
  end
  return root.itemHasTag(itemName, tag)
end

local function companionCombatWeaponDps(item)
  local configData = companionGetItemConfig(item)
  if not configData then return 0 end

  local primaryAbility = configData.primaryAbility
  if type(primaryAbility) ~= "table" then return 0 end

  local baseDps = primaryAbility.baseDps
  if type(baseDps) == "number" then return math.max(0, baseDps) end
  if type(baseDps) == "table" then
    local total, count = 0, 0
    for _, value in pairs(baseDps) do
      local number = tonumber(value)
      if number then
        total = total + number
        count = count + 1
      end
    end
    if count > 0 then return math.max(0, total / count) end
  end
  return 0
end

local function companionCombatWeaponLevel(item)
  local descriptor = companionCopyItemDescriptor(item)
  local configData = companionGetItemConfig(descriptor or item)
  local level = 0
  if descriptor and type(descriptor.parameters) == "table" then
    level = tonumber(descriptor.parameters.level) or 0
  end
  if configData then level = tonumber(configData.level) or level end
  return level
end

local function companionCombatWeaponScore(item, distance, energyReady)
  local itemName = companionCombatItemName(item)
  if not itemName then return nil end

  local melee = companionCombatHasTag(item, "melee")
  local ranged = companionCombatHasTag(item, "ranged")
  if not melee and not ranged then return nil end

  local dps = companionCombatWeaponDps(item)
  local level = companionCombatWeaponLevel(item)
  local score = 0

  if type(distance) ~= "number" then
    -- Outside combat, maintain a generally strong loadout. Distance-specific
    -- preferences take over as soon as hostiletracking gives us a target.
    score = dps * 8 + level * 3
  elseif melee then
    if distance <= 5 then
      score = 126
    elseif distance <= 8 then
      score = 90
    elseif distance <= 12 then
      score = 55
    else
      score = 20
    end
    if not energyReady then score = score + 12 end
  else
    if companionCombatHasTag(item, "shotgun") then
      if distance <= 8 then score = 108
      elseif distance <= 13 then score = 72
      else score = 28 end
    elseif companionCombatHasTag(item, "sniperrifle") or
           companionCombatHasTag(item, "bow") or
           companionCombatHasTag(item, "rifle") then
      if distance >= 14 then score = 108
      elseif distance >= 8 then score = 76
      else score = 28 end
    elseif companionCombatHasTag(item, "rocketlauncher") or
           companionCombatHasTag(item, "grenadelauncher") then
      if distance >= 16 then score = 105
      elseif distance >= 9 then score = 65
      else score = 10 end
    elseif companionCombatHasTag(item, "pistol") or
           companionCombatHasTag(item, "machinepistol") or
           companionCombatHasTag(item, "assaultrifle") then
      if distance >= 6 and distance <= 20 then score = 86
      elseif distance < 6 then score = 58
      else score = 68 end
    else
      if distance >= 7 then score = 70 else score = 48 end
    end
    if not energyReady then score = score - 35 end
  end

  -- DPS and item level break ties between weapon families.
  score = score + math.min(dps, 40) * 0.25 + level * 0.5
  return score
end

local function companionCombatSwapPrimaryWeapons(reason, distance)
  local currentPrimary = self.primary
  local reservePrimary = self.sheathedPrimary
  if not reservePrimary or type(setNpcItemSlot) ~= "function" then return false end

  setNpcItemSlot("primary", reservePrimary)
  setNpcItemSlot("sheathedprimary", currentPrimary)
  self.companionCombatWeaponSwapCooldown = 2.0

  sb.logInfo(
    "[AICompanion] TACTICAL WEAPON SWITCH | reason=" .. tostring(reason) ..
    " | distance=" .. (type(distance) == "number" and string.format("%.2f", distance) or "none") ..
    " | primary=" .. tostring(companionCombatItemName(self.primary)) ..
    " | reserve=" .. tostring(companionCombatItemName(self.sheathedPrimary))
  )
  return true
end

local function companionCombatEnsureShieldReady()
  if companionCombatHasTag(self.alt, "shield") then return false end
  if not companionCombatHasTag(self.sheathedAlt, "shield") then return false end
  if type(setNpcItemSlot) ~= "function" then return false end

  local currentAlt = self.alt
  local reserveAlt = self.sheathedAlt
  setNpcItemSlot("alt", reserveAlt)
  setNpcItemSlot("sheathedalt", currentAlt)

  sb.logInfo(
    "[AICompanion] TACTICAL SHIELD READY | shield=" ..
    tostring(companionCombatItemName(self.alt))
  )
  return true
end

local function companionCombatGetTarget()
  local boardTarget = nil
  if self.board and type(self.board.getEntity) == "function" then
    local ok, result = pcall(function() return self.board:getEntity("target") end)
    if ok then boardTarget = result end
  end

  local function validTarget(id)
    if id == nil or not world.entityExists(id) then return false end
    if type(entity.isValidTarget) == "function" then
      local ok, result = pcall(entity.isValidTarget, id)
      return ok and result == true
    end
    return true
  end

  -- A recent direct aggressor takes priority over the general hostile list.
  if (self.companionLastAggressorTimer or 0) > 0 and
     validTarget(self.companionLastAggressor) then
    return self.companionLastAggressor, "directDamage"
  end

  if validTarget(boardTarget) then
    return boardTarget, "hostiletracking"
  end

  return nil, "none"
end

local function companionCombatBestWeapon(distance, energyReady)
  local best = nil
  local bestScore = -math.huge

  local function consider(item, source, index)
    local score = companionCombatWeaponScore(item, distance, energyReady)
    if score and score > bestScore then
      bestScore = score
      best = { item = item, source = source, index = index, score = score }
    end
  end

  consider(self.primary, "primary", nil)
  consider(self.sheathedPrimary, "sheathedprimary", nil)

  local inventory = storage.companionInventory
  if inventory and type(inventory.slots) == "table" then
    for index, item in ipairs(inventory.slots) do
      consider(item, "inventory", index)
    end
  end

  return best
end

function companionAutoEquipmentUpdate(dt)
  self.companionShareCooldown = math.max(0, (self.companionShareCooldown or 0) - dt)
  self.companionLastAggressorTimer = math.max(0, (self.companionLastAggressorTimer or 0) - dt)
  if self.companionLastAggressorTimer <= 0 then
    self.companionLastAggressor = nil
  end

  self.companionArmorOptimizerTimer = (self.companionArmorOptimizerTimer or 0) - dt
  if self.companionArmorOptimizerTimer > 0 then return end
  self.companionArmorOptimizerTimer = 1.5

  local inventory = storage.companionInventory
  if not inventory or type(inventory.slots) ~= "table" then return end

  -- Perform at most one armor upgrade per scan. Re-scan next cycle because
  -- inventory row indices can shift after a swap.
  for index, item in ipairs(inventory.slots) do
    if type(item) == "table" and type(item.name) == "string" then
      local itemType = root.itemType(item.name)
      local targetSlot = nil
      for slotName, expectedType in pairs(companionArmorSlotTypes) do
        if itemType == expectedType then
          targetSlot = slotName
          break
        end
      end

      if targetSlot then
        local current = companionGetEquipmentSlotItem(targetSlot)
        local candidateScore = companionArmorItemScore(item)
        local currentScore = current and companionArmorItemScore(current) or 0

        if candidateScore > currentScore + 5 then
          if companionEquipInventoryItem(index, targetSlot) then
            sb.logInfo(
              "[AICompanion] BEST ARMOR SELECTED | slot=" .. targetSlot ..
              " | item=" .. item.name ..
              " | candidateScore=" .. string.format("%.2f", candidateScore) ..
              " | previousScore=" .. string.format("%.2f", currentScore)
            )
            return
          end
        end
      end
    end
  end
end

function companionCombatTacticsUpdate(dt)
  self.companionCombatWeaponSwapCooldown = math.max(
    0,
    (self.companionCombatWeaponSwapCooldown or 0) - dt
  )
  self.companionCombatTacticsTimer = (self.companionCombatTacticsTimer or 0) - dt
  if self.companionCombatTacticsTimer > 0 then return end
  self.companionCombatTacticsTimer = 0.5

  local targetId, targetSource = companionCombatGetTarget()
  local distance = nil
  if targetId then
    local targetPosition = world.entityPosition(targetId)
    if targetPosition then
      distance = world.magnitude(mcontroller.position(), targetPosition)
    else
      targetId = nil
    end
  end

  -- Do not re-equip a generic "best" weapon when combat ends. The previous
  -- no-target scoring caused the NPC to put its melee weapon back every time
  -- the target briefly disappeared, then switch to a ranged weapon again.
  -- Keep the last combat weapon until another valid hostile target is found.
  if not targetId or type(distance) ~= "number" then
    self.companionTacticsDiagTimer = (self.companionTacticsDiagTimer or 0) - 0.5
    if self.companionTacticsDiagTimer <= 0 then
      self.companionTacticsDiagTimer = 3
      sb.logInfo(
        "[AICompanion] TACTICAL IDLE | target=none | keeping=" ..
        tostring(companionCombatItemName(self.primary))
      )
    end
    return
  end

  companionCombatEnsureShieldReady()

  local energyReady = true
  if status and type(status.resourcePercentage) == "function" then
    energyReady = status.resourcePercentage("energy") > 0
  end
  if status and type(status.resourceLocked) == "function" and status.resourceLocked("energy") then
    energyReady = false
  end

  local best = companionCombatBestWeapon(distance, energyReady)
  if not best then
    return
  end

  local currentScore = companionCombatWeaponScore(self.primary, distance, energyReady) or -math.huge
  if best.source == "primary" or best.score < currentScore + 12 then
    self.companionTacticsDiagTimer = (self.companionTacticsDiagTimer or 0) - 0.5
    if self.companionTacticsDiagTimer <= 0 then
      self.companionTacticsDiagTimer = 3
      sb.logInfo(
        "[AICompanion] TACTICAL SCAN | target=" .. tostring(targetId or "none") ..
        " | source=" .. tostring(targetSource) ..
        " | distance=" .. (type(distance) == "number" and string.format("%.2f", distance) or "none") ..
        " | active=" .. tostring(companionCombatItemName(self.primary)) ..
        " | reserve=" .. tostring(companionCombatItemName(self.sheathedPrimary)) ..
        " | best=" .. tostring(companionCombatItemName(best.item)) ..
        " | bestScore=" .. string.format("%.2f", best.score)
      )
    end
    return
  end

  if self.companionCombatWeaponSwapCooldown > 0 then return end

  if best.source == "sheathedprimary" then
    companionCombatSwapPrimaryWeapons("distance/loadout score", distance)
  elseif best.source == "inventory" then
    local selectedName = companionCombatItemName(best.item)
    if companionEquipInventoryItem(best.index, "primary") then
      self.companionCombatWeaponSwapCooldown = 2.0
      sb.logInfo(
        "[AICompanion] TACTICAL WEAPON SWITCH | reason=best inventory weapon" ..
        " | target=" .. tostring(targetId or "none") ..
        " | distance=" .. (type(distance) == "number" and string.format("%.2f", distance) or "none") ..
        " | selected=" .. tostring(selectedName)
      )
    end
  end
end


-- ==========================================
-- COMPANION ITEM PICKUP
-- ==========================================

-- ==========================================
-- COMPANION LOOT SHARING / MANUAL DROP API
-- ==========================================

local function companionItemIsEquipment(item)
  local descriptor = companionCopyItemDescriptor(item)
  if not descriptor then return false end
  local itemType = root.itemType(descriptor.name)
  if itemType == "headarmor" or itemType == "chestarmor" or
     itemType == "legsarmor" or itemType == "backarmor" then
    return true
  end
  return companionCombatHasTag(descriptor, "melee") or
         companionCombatHasTag(descriptor, "ranged") or
         companionCombatHasTag(descriptor, "shield")
end

local function companionRemoveInventoryAmount(index, amount)
  local inventory = storage.companionInventory
  local row = inventory and inventory.slots and inventory.slots[index]
  if not row then return false end

  local current = math.max(1, math.floor(tonumber(row.count) or 1))
  amount = math.max(1, math.min(current, math.floor(tonumber(amount) or 1)))
  row.count = current - amount
  if row.count <= 0 then
    table.remove(inventory.slots, index)
  end
  return true
end

-- Transfer inventory to the world transactionally: remove it first, spawn it,
-- and restore the exact original row if spawning fails. This prevents a gift
-- from remaining in the companion inventory after it has appeared for player.
local function companionTransferInventoryItem(index, amount, position, logPrefix)
  local inventory = storage.companionInventory
  local row = inventory and inventory.slots and inventory.slots[index]
  if not row or type(row.name) ~= "string" then return false end
  if type(world.spawnItem) ~= "function" then return false end

  local originalRow = row
  local originalCount = math.max(1, math.floor(tonumber(row.count) or 1))
  local amountToTransfer = math.max(1, math.min(
    originalCount,
    math.floor(tonumber(amount) or 1)
  ))
  local descriptor = companionCopyItemDescriptor(row)
  if not descriptor then return false end
  descriptor.count = amountToTransfer

  if not companionRemoveInventoryAmount(index, amountToTransfer) then
    return false
  end

  local ok, dropId = pcall(
    world.spawnItem,
    descriptor.name,
    position,
    amountToTransfer,
    descriptor.parameters
  )

  if not ok or not dropId then
    -- No other inventory operation can interleave during this function, so
    -- restoring the original row in place preserves its exact parameters.
    if amountToTransfer >= originalCount then
      table.insert(inventory.slots, math.min(index, #inventory.slots + 1), originalRow)
    else
      originalRow.count = originalCount
    end

    sb.logInfo(
      "[AICompanion] " .. tostring(logPrefix) .. " FAILED | item=" ..
      descriptor.name .. " | spawnError=" .. tostring(ok and "no entity returned" or dropId) ..
      " | inventory restored"
    )
    return false
  end

  sb.logInfo(
    "[AICompanion] " .. tostring(logPrefix) .. " | " .. descriptor.name ..
    " x" .. tostring(amountToTransfer) ..
    " | remaining=" .. tostring(originalCount - amountToTransfer) ..
    " | dropId=" .. tostring(dropId)
  )
  return true
end

-- Shares one or more inventory items by dropping them beside a nearby player.
-- With no itemName, one random non-equipment loot item is shared.
function companionShareLoot(playerId, itemName, amount, includeEquipment)
  if playerId == nil or not world.entityExists(playerId) or
     world.entityType(playerId) ~= "player" then
    return false
  end

  local playerPosition = world.entityPosition(playerId)
  if not playerPosition then return false end
  local npcPosition = mcontroller.position()
  if world.magnitude(npcPosition, playerPosition) > 8 then
    sb.logInfo("[AICompanion] LOOT SHARE REJECTED | player too far")
    return false
  end

  local inventory = storage.companionInventory
  if not inventory or type(inventory.slots) ~= "table" then return false end

  local selectedIndex = nil
  if itemName then
    for index, item in ipairs(inventory.slots) do
      if item.name == itemName and (tonumber(item.count) or 1) > 0 then
        selectedIndex = index
        break
      end
    end
  else
    local candidates = {}
    for index, item in ipairs(inventory.slots) do
      if type(item) == "table" and type(item.name) == "string" and
         (tonumber(item.count) or 1) > 0 and
         (includeEquipment or not companionItemIsEquipment(item)) then
        table.insert(candidates, index)
      end
    end
    if #candidates == 0 and not includeEquipment then
      for index, item in ipairs(inventory.slots) do
        if type(item) == "table" and type(item.name) == "string" and
           (tonumber(item.count) or 1) > 0 then
          table.insert(candidates, index)
        end
      end
    end
    if #candidates > 0 then
      selectedIndex = candidates[math.random(#candidates)]
    end
  end

  if not selectedIndex then
    sb.logInfo("[AICompanion] LOOT SHARE FAILED | no matching inventory item")
    return false
  end

  local row = inventory.slots[selectedIndex]
  local amountToDrop = math.max(1, math.floor(tonumber(amount) or 1))
  amountToDrop = math.min(amountToDrop, math.max(1, math.floor(tonumber(row.count) or 1)))

  local dropPosition = { playerPosition[1], playerPosition[2] + 1 }
  local itemNameToShare = row.name
  if not companionTransferInventoryItem(selectedIndex, amountToDrop, dropPosition, "LOOT SHARED") then
    return false
  end

  sb.logInfo(
    "[AICompanion] LOOT SHARE COMPLETE | item=" .. itemNameToShare ..
    " | player=" .. tostring(playerId)
  )
  return true
end

-- Explicitly drops an item from the companion inventory near the companion.
function companionDropLoot(itemName, amount)
  local inventory = storage.companionInventory
  if not inventory or type(inventory.slots) ~= "table" then return false end

  for index, item in ipairs(inventory.slots) do
    if item.name == itemName then
      local count = math.max(1, math.min(
        math.floor(tonumber(amount) or 1),
        math.floor(tonumber(item.count) or 1)
      ))
      local position = mcontroller.position()
      return companionTransferInventoryItem(
        index,
        count,
        { position[1] + 1, position[2] + 1 },
        "LOOT DROPPED"
      )
    end
  end
  return false
end

local function companionInstallLootMessageHandlers()
  if type(message) ~= "table" or type(message.setHandler) ~= "function" then return end

  message.setHandler("companionShareLoot", function(_, senderId, itemName, amount)
    return companionShareLoot(senderId, itemName, amount, false)
  end)

  message.setHandler("companionDropLoot", function(_, _, itemName, amount)
    return companionDropLoot(itemName, amount)
  end)

  message.setHandler("companionGetLoot", function()
    return storage.companionInventory and storage.companionInventory.slots or {}
  end)
end

local function companionInstallMiningMessageHandlers()
  if type(message) ~= "table" or type(message.setHandler) ~= "function" then return end

  message.setHandler("companionMineAt", function(_, senderId, position, layer)
    if senderId == nil or not world.entityExists(senderId) or
       world.entityType(senderId) ~= "player" then
      return false
    end

    local playerPosition = world.entityPosition(senderId)
    if not playerPosition or world.magnitude(mcontroller.position(), playerPosition) > 16 then
      return false
    end

    if type(position) ~= "table" or type(position[1]) ~= "number" or
       type(position[2]) ~= "number" or world.magnitude(playerPosition, position) > 24 then
      return false
    end

    return companionMining.setTarget(position, layer or "foreground")
  end)

  message.setHandler("companionStopMining", function(_, senderId)
    if senderId == nil or not world.entityExists(senderId) or
       world.entityType(senderId) ~= "player" then
      return false
    end
    local playerPosition = world.entityPosition(senderId)
    if not playerPosition or world.magnitude(mcontroller.position(), playerPosition) > 16 then
      return false
    end
    return companionMining.clearTarget("stopped by player")
  end)
end


function inventoryCanAddDescriptor(descriptor)

  if type(descriptor) ~= "table" or
     type(descriptor.name) ~= "string" then
    return false
  end

  local inventory = storage.companionInventory
  if not inventory then return false end

  local hasParameters =
    type(descriptor.parameters) == "table" and
    next(descriptor.parameters) ~= nil

  -- Р СџР С•Р Р†РЎвЂљР С•РЎР‚РЎРЏР ВµР С Р С—РЎР‚Р В°Р Р†Р С‘Р В»Р В° inventoryAddDescriptor:
  -- Р С—РЎР‚Р ВµР Т‘Р СР ВµРЎвЂљ Р В±Р ВµР В· Р С‘Р Р…Р Т‘Р С‘Р Р†Р С‘Р Т‘РЎС“Р В°Р В»РЎРЉР Р…РЎвЂ№РЎвЂ¦ Р С—Р В°РЎР‚Р В°Р СР ВµРЎвЂљРЎР‚Р С•Р Р† Р СР С•Р В¶Р Р…Р С• РЎРѓР В»Р С•Р В¶Р С‘РЎвЂљРЎРЉ
  -- Р Р† РЎС“Р В¶Р Вµ РЎРѓРЎС“РЎвЂ°Р ВµРЎРѓРЎвЂљР Р†РЎС“РЎР‹РЎвЂ°Р С‘Р в„– РЎРѓР В»Р С•РЎвЂљ РЎРѓ РЎвЂљР В°Р С”Р С‘Р С Р В¶Р Вµ Р С—РЎР‚Р ВµР Т‘Р СР ВµРЎвЂљР С•Р С.
  if not hasParameters then
    for _, existing in ipairs(inventory.slots) do

      local existingHasParameters =
        type(existing.parameters) == "table" and
        next(existing.parameters) ~= nil

      if existing.name == descriptor.name and
         not existingHasParameters then
        return true
      end
    end
  end
  local hasFreeSlot = #inventory.slots < inventory.capacity

  return hasFreeSlot
end


function companionPickupUpdate(dt)

  self.companionPickupTimer =
    (self.companionPickupTimer or 0) - dt

  if self.companionPickupTimer > 0 then
    return
  end

  -- Р СџРЎР‚Р С•Р Р†Р ВµРЎР‚РЎРЏР ВµР С Р С—РЎР‚Р ВµР Т‘Р СР ВµРЎвЂљРЎвЂ№ Р Т‘Р Р†Р В° РЎР‚Р В°Р В·Р В° Р Р† РЎРѓР ВµР С”РЎС“Р Р…Р Т‘РЎС“.
  self.companionPickupTimer = 0.5

  if type(world.entityQuery) ~= "function" or
     type(world.takeItemDrop) ~= "function" or
     type(world.spawnItem) ~= "function" then
    return
  end

  local position = mcontroller.position()

  local drops = world.entityQuery(position, 3, {
    includedTypes = {"itemdrop"}
  })

  if type(drops) ~= "table" then
    return
  end

  self.companionPickupDiagTimer =
    (self.companionPickupDiagTimer or 0) - dt

  if self.companionPickupDiagTimer <= 0 then
    self.companionPickupDiagTimer = 2
    sb.logInfo(
      "[AICompanion] PICKUP SCAN | drops=" ..
      tostring(#drops)
    )
  end

  for _, dropId in ipairs(drops) do

    if world.entityExists(dropId) then

      local dropPosition = world.entityPosition(dropId)
        or position

      -- Р РЃРЎвЂљР В°РЎвЂљР Р…Р В°РЎРЏ РЎвЂћРЎС“Р Р…Р С”РЎвЂ Р С‘РЎРЏ Р С—РЎР‚Р С‘Р Р…Р С‘Р СР В°Р ВµРЎвЂљ РЎвЂљР С•Р В»РЎРЉР С”Р С• dropId.
      local taken = world.takeItemDrop(dropId)
if type(taken) == "table" and
         type(taken.name) == "string" then

        local amount = tonumber(taken.count) or 1

        if inventoryCanAddDescriptor(taken) then

          local added, inventoryIndex = inventoryAddDescriptor(
            taken,
            amount
          )

          if added then
            companionTryAutoEquip(inventoryIndex)

            sb.logInfo(
              "[AICompanion] PICKED UP | " ..
              taken.name .. " x" .. tostring(amount)
            )
          else
            -- Р вЂўРЎРѓР В»Р С‘ Р Т‘Р С•Р В±Р В°Р Р†Р В»Р ВµР Р…Р С‘Р Вµ Р Р…Р ВµР С•Р В¶Р С‘Р Т‘Р В°Р Р…Р Р…Р С• Р Р…Р Вµ РЎС“Р Т‘Р В°Р В»Р С•РЎРѓРЎРЉ,
            -- Р Р†Р С•Р В·Р Р†РЎР‚Р В°РЎвЂ°Р В°Р ВµР С Р С—РЎР‚Р ВµР Т‘Р СР ВµРЎвЂљ Р Р† Р СР С‘РЎР‚.
            world.spawnItem(
              taken.name,
              dropPosition,
              amount,
              taken.parameters
            )

            sb.logInfo(
              "[AICompanion] PICKUP FAILED, ITEM RESTORED | " ..
              taken.name
            )
          end

        else
          -- Р ВР Р…Р Р†Р ВµР Р…РЎвЂљР В°РЎР‚РЎРЉ Р Р…Р Вµ Р СР С•Р В¶Р ВµРЎвЂљ Р С—РЎР‚Р С‘Р Р…РЎРЏРЎвЂљРЎРЉ Р С—РЎР‚Р ВµР Т‘Р СР ВµРЎвЂљ:
          -- Р Р†Р С•Р В·Р Р†РЎР‚Р В°РЎвЂ°Р В°Р ВµР С Р ВµР С–Р С• Р Р…Р В° Р С—РЎР‚Р ВµР В¶Р Р…Р ВµР Вµ Р СР ВµРЎРѓРЎвЂљР С•.
          world.spawnItem(
            taken.name,
            dropPosition,
            amount,
            taken.parameters
          )
        end

      end
    end
  end
end


-- Р СџР С•Р Т‘Р С”Р В»РЎР‹РЎвЂЎР В°Р ВµР С Р С—Р С•Р Т‘Р В±Р С•РЎР‚ Р С” РЎв‚¬РЎвЂљР В°РЎвЂљР Р…Р С•Р СРЎС“ РЎвЂ Р С‘Р С”Р В»РЎС“ NPC.
-- Р ВРЎРѓРЎвЂ¦Р С•Р Т‘Р Р…РЎС“РЎР‹ extraInit РЎРѓР С•РЎвЂ¦РЎР‚Р В°Р Р…РЎРЏР ВµР С Р С‘ Р С•Р В±РЎРЏР В·Р В°РЎвЂљР ВµР В»РЎРЉР Р…Р С• Р Р†РЎвЂ№Р В·РЎвЂ№Р Р†Р В°Р ВµР С.

-- Preserve AICompanion-owned data when vanilla recreates persistent NPCs.
local companionVanillaPreservedStorage = preservedStorage

function preservedStorage()
  local result = companionVanillaPreservedStorage()
  result.companionInventory = storage.companionInventory
  result.playersMemory = storage.playersMemory
  -- Keep the autonomous NPC's long-term identity across vanilla NPC recreation.
  result.aicMemoryV1 = storage.aicMemoryV1
  result.aicPersonalityV1 = storage.aicPersonalityV1
  return result
end


-- Drop the companion's actual inventory and equipment on death.
local companionDropSlots = {
  "primary", "sheathedprimary", "alt", "sheathedalt",
  "head", "chest", "legs", "back"
}

local function companionDropOneItem(item, position)
  if type(item) == "string" then
    item = { name = item, count = 1 }
  end

  if type(item) ~= "table" or type(item.name) ~= "string" then
    return false
  end

  local count = math.max(1, math.floor(tonumber(item.count) or 1))
  world.spawnItem(item.name, position, count, item.parameters)

  sb.logInfo(
    "[AICompanion] DEATH DROP | " .. item.name .. " x" .. tostring(count)
  )
  return true
end


local companionVanillaDie = die

function die()
  if companionVanillaDie then
    companionVanillaDie()
  end

  if self.companionDeathDropsSpawned then
    return
  end
  self.companionDeathDropsSpawned = true

  local position = mcontroller.position()
  local inventory = storage.companionInventory

  if type(inventory) == "table" and type(inventory.slots) == "table" then
    for _, item in ipairs(inventory.slots) do
      companionDropOneItem(item, position)
    end
    inventory.slots = {}
  end

  for _, slot in ipairs(companionDropSlots) do
    local item = companionGetEquipmentSlotItem(slot)
    if companionDropOneItem(item, position) then
      if type(setNpcItemSlot) == "function" then
        setNpcItemSlot(slot, nil)
      else
        npc.setItemSlot(slot, nil)
        storage.itemSlots = storage.itemSlots or {}
        storage.itemSlots[string.lower(slot)] = nil
      end
    end
  end

  sb.logInfo("[AICompanion] DEATH DROP COMPLETE")
end


local companionOriginalExtraInit = extraInit

function extraInit()

  companionBrain.init(
  companionMemory,
  companionPersonality,
  companionGoals
)
  companionOriginalExtraInit()
  companionMining.init()
  companionWorld.init(companionMining)
  companionInstallLootMessageHandlers()
  companionInstallMiningMessageHandlers()
  companionWorld.installMessageHandlers()

  if not self.companionPickupInstalled then

    local originalUpdate = update

    if type(originalUpdate) == "function" then

      update = function(dt)
        originalUpdate(dt)
        companionAutoEquipmentUpdate(dt)
        companionCombatTacticsUpdate(dt)
        companionPickupUpdate(dt)
        companionMining.update(dt)
        companionWorld.update(dt)
      end

      self.companionPickupInstalled = true

      sb.logInfo(
        "[AICompanion] ITEM PICKUP / EQUIPMENT / LOOT SYSTEMS INSTALLED"
      )

    else
      sb.logInfo(
        "[AICompanion] ERROR: ORIGINAL UPDATE NOT FOUND"
      )
    end
  end
end

-- Public task API for the first-stage mining prototype.
function companionSetMiningTarget(position, layer)
  return companionMining.setTarget(position, layer)
end

function companionStopMining()
  return companionMining.clearTarget("stopped by command")
end

function companionGetMiningApproach()
  return companionMining.getApproachPosition()
end

function companionIsMiningActive()
  return companionMining.isActive()
end

function companionMiningPathFailed()
  return companionMining.pathFailed()
end

function companionMiningPathRetryRemaining()
  return companionMining.pathRetryRemaining()
end

function companionMiningIsInReach()
  return companionMining.isInReach()
end

function companionGetMiningStatus()
  return companionMining.getStatus()
end

-- Stable AI-facing world API. These functions use structured observations,
-- named actions and pollable results instead of direct game-specific calls.
function companionWorldObserve(options)
  return companionWorld.observe(options)
end

function companionWorldRequest(actionName, args)
  return companionWorld.request(actionName, args)
end

function companionWorldPoll(actionId)
  return companionWorld.poll(actionId)
end
require "/npc/scripts/companion_ai_integration.lua"