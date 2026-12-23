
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
  local recentEvent = getRecentEvent(memory)

  -- Реакции на отношения
  if relationship == "hostile" then
    dialogues = {
      "Я же сказал тебе не подходить.",
      "Убирайся. Я тебя прекрасно помню.",
      "Не заставляй меня снова защищаться."
    }

  elseif relationship == "angry" then
    dialogues = {
      "Я всё ещё помню, что ты сделал.",
      "Не думай, что я тебе уже простил.",
      "Надеюсь, ты пришёл не за новой дракой."
    }

  elseif relationship == "cautious" then
    dialogues = {
      "Я пока не уверен, что могу тебе доверять.",
      "Снова ты. Посмотрим, как всё сложится на этот раз.",
      "Я помню наши прошлые встречи."
    }

  else
    -- Контекст последнего события
if recentEvent and recentEvent.type == "interaction" then

  local meeting = recentEvent.meeting or 0
  local rememberedDialogue = recentEvent.dialogue

  -- Вспоминаем конкретную реплику из прошлой встречи
  if meeting > 0 and
     memory.lastMentionedMeeting ~= meeting then

    if rememberedDialogue and rememberedDialogue ~= "" then

      dialogues = {
        "В прошлый раз я сказал тебе: \"" ..
        rememberedDialogue .. "\"",

        "Помню нашу встречу №" ..
        tostring(meeting) ..
        ". Тогда я говорил: \"" ..
        rememberedDialogue .. "\"",

        "Интересно, помнишь ли ты? При нашей прошлой встрече я сказал: \"" ..
        rememberedDialogue .. "\""
      }

    else

      dialogues = {
        "Мы ведь уже встречались. Я это помню."
      }

    end

    memory.lastMentionedMeeting = meeting
  end
end

    -- Обычные реплики, если контекстная фраза не выбрана
    if #dialogues == 0 then

      if memory.interactions >= 3 then
        dialogues = {
          "Опять ты. Уже начинаю привыкать.",
          "Давно тебя не видел.",
          "Есть какие-нибудь новости?",
          "Рад, что ты заглянул.",
          "Как поживаешь?"
        }

      elseif memory.interactions >= 1 then
        dialogues = {
          "О, снова ты.",
          "Рад тебя видеть.",
          "Как прошла твоя дорога?",
          "Ты надолго здесь?",
          "Что нового?"
        }

      else
        dialogues = {
          "Привет. Ты здесь недавно?",
          "Здравствуй. Что привело тебя сюда?",
          "О, путешественник. Не каждый день здесь встречаю гостей.",
          "Привет. Хороший сегодня день, не так ли?"
        }
      end
    end
  end

  -- Не повторяем последнюю автономную фразу
  local available = {}

  for _, dialogue in ipairs(dialogues) do
    if dialogue ~= memory.lastAutonomousDialogue then
      table.insert(available, dialogue)
    end
  end

  if #available == 0 then
    available = dialogues
  end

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
    return
  end

  local playerId = players[1]

  if not world.entityExists(playerId) then
    return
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
  end
end
