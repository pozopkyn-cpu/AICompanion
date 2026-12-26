-- AICompanion: persistent traits, mood and gradual character development
-- Version: 0.3.2

local Personality = {}
local STORAGE_KEY = "aicPersonalityV1"

local TRAITS = {
  "curiosity", "sociability", "loyalty", "courage", "independence",
  "patience", "caution", "generosity", "discipline"
}

local EVENT_EFFECTS = {
  new_area_discovered = { curiosity = 0.45, independence = 0.08 },
  unfamiliar_object_seen = { curiosity = 0.25 },
  item_picked_up = { curiosity = 0.08, independence = 0.04 },
  player_helped = { loyalty = 0.35, sociability = 0.18, generosity = 0.18 },
  player_gifted = { loyalty = 0.18, generosity = 0.30 },
  player_attacked = { caution = 0.25, sociability = -0.12 },
  combat_survived = { courage = 0.20, caution = 0.08 },
  retreated_from_danger = { caution = 0.22, patience = 0.05 },
  task_completed = { discipline = 0.22, patience = 0.12 },
  task_failed = { patience = 0.08, caution = 0.08 },
  waited_for_player = { loyalty = 0.10, patience = 0.10 },
  abandoned_by_player = { sociability = -0.08, independence = 0.08 },
  player_interaction = { sociability = 0.08, loyalty = 0.04 },
  protected_player = { loyalty = 0.25, courage = 0.12 },
  discovered_safe_route = { curiosity = 0.08, caution = 0.06 },
  goal_completed = { discipline = 0.05 },
  goal_failed = { patience = 0.04 }
}

-- Short-lived emotional responses. Traits remain long-term; mood changes decay
-- through Personality.update() and never permanently overwrite the trait profile.
local MOOD_EFFECTS = {
  new_area_discovered = { mood = "curious", duration = 35 },
  unfamiliar_object_seen = { mood = "curious", duration = 20 },
  player_helped = { mood = "grateful", duration = 45 },
  player_gifted = { mood = "happy", duration = 45 },
  player_attacked = { mood = "wary", duration = 50 },
  combat_survived = { mood = "confident", duration = 30 },
  retreated_from_danger = { mood = "wary", duration = 25 },
  task_completed = { mood = "satisfied", duration = 30 },
  task_failed = { mood = "frustrated", duration = 25 },
  abandoned_by_player = { mood = "lonely", duration = 45 },
  player_interaction = { mood = "happy", duration = 12 },
  protected_player = { mood = "proud", duration = 40 },
  discovered_safe_route = { mood = "confident", duration = 25 }
}

local function clamp(value, minimum, maximum)
  value = tonumber(value) or 0
  if value < minimum then return minimum end
  if value > maximum then return maximum end
  return value
end

local function getProfile()
  if type(storage) ~= "table" then return nil end
  if type(storage[STORAGE_KEY]) ~= "table" then
    local traits, baseTraits = {}, {}
    for _, name in ipairs(TRAITS) do
      local value = type(math.random) == "function" and math.random(35, 65) or 50
      traits[name], baseTraits[name] = value, value
    end
    storage[STORAGE_KEY] = {
      version = 3,
      traits = traits,
      baseTraits = baseTraits,
      experience = {},
      mood = "neutral",
      moodStrength = 0,
      moodTime = 0,
      eventsLearned = 0,
      needs = { discovery = 20, social = 18, autonomy = 22 }
    }
  end

  local profile = storage[STORAGE_KEY]
  profile.version = 3
  if type(profile.traits) ~= "table" then profile.traits = {} end
  if type(profile.baseTraits) ~= "table" then profile.baseTraits = {} end
  if type(profile.experience) ~= "table" then profile.experience = {} end
  if type(profile.needs) ~= "table" then
    profile.needs = { discovery = 20, social = 18, autonomy = 22 }
  end
  profile.needs.discovery = clamp(profile.needs.discovery or 20, 0, 100)
  profile.needs.social = clamp(profile.needs.social or 18, 0, 100)
  profile.needs.autonomy = clamp(profile.needs.autonomy or 22, 0, 100)
  for _, name in ipairs(TRAITS) do
    if type(profile.traits[name]) ~= "number" then profile.traits[name] = 50 end
    if type(profile.baseTraits[name]) ~= "number" then profile.baseTraits[name] = profile.traits[name] end
    profile.traits[name] = clamp(profile.traits[name], 0, 100)
  end
  profile.mood = type(profile.mood) == "string" and profile.mood or "neutral"
  profile.moodStrength = clamp(profile.moodStrength or 0, 0, 1)
  profile.moodTime = math.max(0, tonumber(profile.moodTime) or 0)
  profile.eventsLearned = math.max(0, tonumber(profile.eventsLearned) or 0)
  return profile
end

function Personality.init()
  return getProfile() ~= nil
end

function Personality.getTrait(name)
  local profile = getProfile()
  return profile and profile.traits[name] or 50
end

function Personality.getTraits()
  local profile = getProfile()
  local result = {}
  if not profile then return result end
  for _, name in ipairs(TRAITS) do result[name] = profile.traits[name] end
  return result
end

-- Persistent motivational drives. They rise slowly with time and are reduced
-- only after the corresponding activity is actually confirmed as completed.
function Personality.getNeeds()
  local profile = getProfile()
  if not profile then return { discovery = 0, social = 0, autonomy = 0 } end
  return {
    discovery = profile.needs.discovery,
    social = profile.needs.social,
    autonomy = profile.needs.autonomy
  }
end

function Personality.satisfyNeed(name, amount)
  local profile = getProfile()
  if not profile or profile.needs[name] == nil then return false end
  amount = clamp(amount or 0, 0, 100)
  profile.needs[name] = clamp(profile.needs[name] - amount, 0, 100)
  return true
end

function Personality.applyExperience(eventName, intensity)
  local profile = getProfile()
  local effects = EVENT_EFFECTS[eventName]
  if not profile or type(effects) ~= "table" then return false end
  intensity = clamp(intensity or 1, 0, 3)
  if intensity == 0 then return true end

  local count = (tonumber(profile.experience[eventName]) or 0) + 1
  profile.experience[eventName] = count
  profile.eventsLearned = profile.eventsLearned + 1
  local diminishing = 1 / math.sqrt(1 + (count - 1) * 0.35)
  for trait, change in pairs(effects) do
    if profile.traits[trait] ~= nil then
      profile.traits[trait] = clamp(profile.traits[trait] + change * intensity * diminishing, 0, 100)
    end
  end

  local moodEffect = MOOD_EFFECTS[eventName]
  if moodEffect then
    profile.mood = moodEffect.mood
    profile.moodStrength = clamp(0.30 + intensity * 0.18, 0.25, 0.9)
    profile.moodTime = moodEffect.duration
  end

  local dominant = "balanced"
  local highest = 55
  -- Only inspect the canonical trait names. Older or externally extended
  -- profiles may contain metadata keys with string values.
  for _, name in ipairs(TRAITS) do
    local value = profile.traits[name]
    if type(value) == "number" and value > highest then
      highest, dominant = value, name
    end
  end
  if type(sb) == "table" and type(sb.logInfo) == "function" then
    sb.logInfo(string.format(
      "[AICompanion][Personality] EXPERIENCE | event=%s | dominantTrait=%s | mood=%s | strength=%.2f | duration=%.1f | learned=%d",
      tostring(eventName), tostring(dominant), tostring(profile.mood),
      tonumber(profile.moodStrength) or 0, tonumber(profile.moodTime) or 0,
      tonumber(profile.eventsLearned) or 0
    ))
  end
  return true
end

function Personality.setMood(mood, strength, duration)
  local profile = getProfile()
  if not profile then return false end
  profile.mood = type(mood) == "string" and string.sub(mood, 1, 32) or "neutral"
  profile.moodStrength = clamp(strength or 0.5, 0, 1)
  profile.moodTime = math.max(0, tonumber(duration) or 30)
  return true
end

function Personality.update(dt)
  local profile = getProfile()
  if not profile then return end
  -- Clamp a single update step so a lag spike cannot fill every drive at once.
  dt = clamp(dt or 0, 0, 10)
  local curiosity = profile.traits.curiosity or 50
  local sociability = profile.traits.sociability or 50
  local loyalty = profile.traits.loyalty or 50
  local independence = profile.traits.independence or 50
  local discipline = profile.traits.discipline or 50

  profile.needs.discovery = clamp(profile.needs.discovery
    + (0.025 + curiosity * 0.00045 + independence * 0.00012) * dt, 0, 100)
  profile.needs.social = clamp(profile.needs.social
    + (0.020 + sociability * 0.00040 + loyalty * 0.00015) * dt, 0, 100)
  profile.needs.autonomy = clamp(profile.needs.autonomy
    + (0.018 + independence * 0.00042 + discipline * 0.00012) * dt, 0, 100)

  profile.moodTime = math.max(0, profile.moodTime - dt)
  if profile.moodTime <= 0 then
    profile.mood = "neutral"
    profile.moodStrength = 0
  end
end

function Personality.getMood()
  local profile = getProfile()
  return profile and profile.mood or "neutral", profile and profile.moodStrength or 0
end

function Personality.getProfileSummary()
  local profile = getProfile()
  if not profile then return { available = false } end
  local traits = Personality.getTraits()
  local labels = {
    curiosity = "curious", sociability = "sociable", loyalty = "loyal",
    courage = "brave", independence = "independent", patience = "patient",
    caution = "cautious", generosity = "generous", discipline = "disciplined"
  }
  local dominant, highest = "balanced", 55
  for name, value in pairs(traits) do
    if value > highest then highest, dominant = value, labels[name] or name end
  end
  return {
    available = true,
    traits = traits,
    dominantTrait = dominant,
    mood = profile.mood,
    moodStrength = profile.moodStrength,
    eventsLearned = profile.eventsLearned,
    needs = Personality.getNeeds()
  }
end

Personality.version = "0.3.3"
CompanionPersonality = Personality
return Personality
