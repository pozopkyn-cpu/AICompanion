
local function getPlayerMemory(playerId)
  storage.playersMemory = storage.playersMemory or {}

  local uniqueId = world.entityUniqueId(playerId)

  if uniqueId == nil then
    uniqueId = tostring(playerId)
  else
    uniqueId = tostring(uniqueId)
  end

  if storage.playersMemory[uniqueId] == nil then
    storage.playersMemory[uniqueId] = {
      name = world.entityName(playerId),
      interactions = 0,
      memories = {},
      recentEvents = {},
      aggression = 0
    }
  end

  local memory = storage.playersMemory[uniqueId]

  -- Совместимость со старыми сохранениями
  memory.interactions = memory.interactions or 0
  memory.memories = memory.memories or {}
  memory.recentEvents = memory.recentEvents or {}
  memory.aggression = memory.aggression or 0

  return memory
end


local function getRecentEvent(memory)
  if not memory.recentEvents then
    return nil
  end

  if #memory.recentEvents == 0 then
    return nil
  end

  return memory.recentEvents[#memory.recentEvents]
end


local function chooseAutonomousDialogue(memory, relationship)
  local dialogues = {}
  local bond = math.max(-100, math.min(100, tonumber(memory.bond) or 0))
  local sociability, curiosity = 50, 50
  if type(CompanionPersonality) == "table" and type(CompanionPersonality.getTrait) == "function" then
    sociability = tonumber(CompanionPersonality.getTrait("sociability")) or 50
    curiosity = tonumber(CompanionPersonality.getTrait("curiosity")) or 50
  end

  if relationship == "hostile" then
    dialogues = { "Я не собираюсь снова терпеть нападения.", "Не приближайся. Я тебе не доверяю.", "Лучше держись от меня подальше." }
  elseif relationship == "angry" then
    dialogues = { "Я пока не готов забыть случившееся.", "Надеюсь, сегодня обойдётся без неприятностей.", "Доверие ещё придётся заслужить." }
  elseif relationship == "cautious" or bond <= -20 then
    dialogues = { "Я пока присматриваюсь к тебе.", "Не торопись ждать от меня доверия.", "Посмотрим, как ты поведёшь себя дальше." }
  elseif bond >= 65 then
    dialogues = { "Рад тебя видеть. Хорошо, что ты заглянул.", "С тобой даже обычный день становится интереснее.", "Как твои дела? Есть что рассказать?" }
  elseif bond >= 30 then
    dialogues = { "Рад нашей встрече.", "Если понадобится помощь, можешь рассчитывать на меня.", "Как продвигается твоё путешествие?" }
  elseif sociability < 30 then
    dialogues = { "Привет. Я сейчас немного занят.", "Хорошо, что ты заглянул. Как дела?", "Надеюсь, у тебя всё спокойно." }
  elseif curiosity >= 70 then
    dialogues = { "Что интересного ты успел увидеть?", "Ты не находил здесь ничего необычного?", "Расскажешь, куда собираешься дальше?" }
  elseif memory.interactions >= 3 then
    dialogues = { "Опять ты. Уже начинаю привыкать.", "Давно тебя не видел. Как поживаешь?", "Есть какие-нибудь новости?" }
  elseif memory.interactions >= 1 then
    dialogues = { "О, снова ты.", "Рад тебя видеть.", "Как прошла твоя дорога?", "Ты надолго здесь?" }
  else
    dialogues = { "Привет. Ты здесь недавно?", "Здравствуй. Что привело тебя сюда?", "О, путешественник. Не каждый день здесь встречаю гостей.", "Привет. Хороший сегодня день, не так ли?" }
  end

  -- Avoid repeating a line; do not narrate stored meeting logs.
  local available = {}
  for _, dialogue in ipairs(dialogues) do
    if dialogue ~= memory.lastAutonomousDialogue then table.insert(available, dialogue) end
  end
  if #available == 0 then available = dialogues end
  local selected = available[math.random(#available)]
  memory.lastAutonomousDialogue = selected
  return selected
end

function companionAutonomousSpeech()
  local players = world.entityQuery(
    mcontroller.position(),
    12,
    {
      includedTypes = {"player"},
      order = "nearest"
    }
  )

  if #players == 0 then
    return false, "no_player_in_dialogue_range"
  end

  local playerId = players[1]

  if not world.entityExists(playerId) then
    return false, "player_entity_expired"
  end

  local memory = getPlayerMemory(playerId)
  local relationship = getRelationship(memory.aggression)

  local recentEvent = getRecentEvent(memory)
  local dialogue = chooseAutonomousDialogue(memory, relationship)

  if dialogue and dialogue ~= "" then
    npc.say(dialogue, {}, {})

    sb.logInfo(
      "[AICompanion] Autonomous speech | Player: " ..
      tostring(memory.name) ..
      " | Relationship: " ..
      relationship ..
      " | Interactions: " ..
      tostring(memory.interactions) ..
      " | Recent events: " ..
      tostring(#memory.recentEvents) ..
      " | Last event: " ..
      tostring(recentEvent and recentEvent.type or "none") ..
      " | Dialogue: " ..
      dialogue
    )
    return true
  end
  return false, "dialogue_unavailable"
end
