-- AICompanion: autonomous desire and goal selection
-- Version: 0.5.1
-- This module selects intentions only. It never directly moves, attacks or mines.

local Goals = {}

local function clamp(value, minimum, maximum)
  value = tonumber(value) or 0
  if value < minimum then return minimum end
  if value > maximum then return maximum end
  return value
end

local function trait(personality, name)
  if type(personality) == "table" and type(personality.getTrait) == "function" then
    return clamp(personality.getTrait(name), 0, 100)
  end
  return 50
end

local function addCandidate(candidates, intent, score, reason, urgency)
  table.insert(candidates, {
    intent = intent,
    goal = intent,
    score = score,
    reason = reason,
    urgency = urgency or 0
  })
end

local function relationshipModifier(memory, identity)
  if not memory or type(memory.getPlayer) ~= "function" or identity == nil then return 0, "unknown" end
  local profile = memory.getPlayer(identity)
  if type(profile) ~= "table" then return 0, "unknown" end
  local aggression = math.max(0, tonumber(profile.aggression) or 0)
  local relationship
  if aggression <= 0 then relationship = "friendly"
  elseif aggression < 5 then relationship = "cautious"
  elseif aggression < 15 then relationship = "angry"
  else relationship = "hostile" end
  local modifier = 0
  if relationship == "friendly" then modifier = 6
  elseif relationship == "cautious" then modifier = 1
  elseif relationship == "angry" then modifier = -5
  elseif relationship == "hostile" then modifier = -10 end

  -- Player-specific bond subtly changes social/cooperative motivation while
  -- the legacy aggression tier remains authoritative for hostility.
  local bond = clamp(profile.bond or 0, -100, 100)
  modifier = modifier + clamp(bond * 0.10, -10, 10)
  return modifier, relationship
end

local function recentOutcomePenalty(memory, intent)
  if not memory or type(memory.getRecentEvents) ~= "function" then return 0 end
  local events = memory.getRecentEvents(24)
  local penalty = 0
  for index, event in ipairs(events) do
    if type(event) == "table" and type(event.details) == "table" and event.details.intent == intent then
      if event.kind == "goal_failed" then
        penalty = penalty + math.max(1, 7 - math.floor(index * 0.6))
      elseif event.kind == "goal_completed" then
        -- Avoid immediately repeating a successfully completed, still-visible goal.
        penalty = penalty + math.max(1, 8 - math.floor(index * 0.7))
      end
    end
  end
  return math.min(penalty, 18)
end

function Goals.getDesires(context, personality, memory)
  context = type(context) == "table" and context or {}
  local curiosity = trait(personality, "curiosity")
  local sociability = trait(personality, "sociability")
  local loyalty = trait(personality, "loyalty")
  local courage = trait(personality, "courage")
  local independence = trait(personality, "independence")
  local caution = trait(personality, "caution")
  local health = clamp(context.healthRatio or 1, 0, 1)
  local relationshipScore, relationship = relationshipModifier(memory, context.playerIdentity)
  local fear = clamp((1 - health) * 70 + (context.threatLevel or 0) * 35 + caution * 0.25 - courage * 0.12, 0, 100)

  return {
    survival = fear,
    companionship = clamp(18 + sociability * 0.38 + loyalty * 0.20 + relationshipScore * 0.9, 0, 100),
    discovery = clamp(12 + curiosity * 0.48 + independence * 0.24, 0, 100),
    autonomy = clamp(10 + independence * 0.55 - sociability * 0.10, 0, 100),
    cooperation = clamp(10 + loyalty * 0.50 + math.max(0, relationshipScore) * 1.5, 0, 100),
    caution = caution,
    relationship = relationship
  }
end

function Goals.evaluate(context, personality, memory)
  context = type(context) == "table" and context or {}
  local candidates = {}
  local curiosity = trait(personality, "curiosity")
  local sociability = trait(personality, "sociability")
  local loyalty = trait(personality, "loyalty")
  local courage = trait(personality, "courage")
  local independence = trait(personality, "independence")
  local patience = trait(personality, "patience")
  local caution = trait(personality, "caution")
  local discipline = trait(personality, "discipline")
  local threat = clamp(context.threatLevel or 0, 0, 1)
  local health = clamp(context.healthRatio or 1, 0, 1)
  local playerDistance = tonumber(context.playerDistance)
  local relationshipScore, relationship = relationshipModifier(memory, context.playerIdentity)
  local desires = Goals.getDesires(context, personality, memory)
  local needs = personality and type(personality.getNeeds) == "function"
    and personality.getNeeds() or { discovery = 0, social = 0, autonomy = 0 }

  -- Immediate survival must dominate social and exploration desires.
  if context.underAttack == true or (threat >= 0.65 and health <= 0.35) then
    addCandidate(candidates, "evade_threat",
      125 + (1 - health) * 25 + caution * 0.08 - courage * 0.03,
      "immediate_danger", 1)
  elseif threat >= 0.25 then
    addCandidate(candidates, "defend",
      78 + threat * 18 + courage * 0.16 - caution * 0.04,
      "nearby_threat", 0.8)
  end

  if context.playerNeedsHelp == true then
    addCandidate(candidates, "assist_player",
      88 + loyalty * 0.20 + courage * 0.06 + math.max(0, relationshipScore) * 0.05,
      "player_in_danger", 0.9)
  end

  if context.taskBlocked == true then
    addCandidate(candidates, "rethink_task",
      67 + patience * 0.16 + discipline * 0.08,
      "current_task_blocked", 0.65)
  elseif context.activeTask == true then
    addCandidate(candidates, "continue_task",
      61 + discipline * 0.18 + patience * 0.12,
      "active_task_in_progress", 0.55)
  end

  -- Autonomous gathering is restricted to ore tiles selected by the resource
  -- planner. The planner never proposes ordinary terrain or player-built blocks.
  if context.manualActionActive ~= true and context.resourceNearby == true
    and type(context.nearbyResource) == "table"
    and health > 0.35 and threat < 0.65 then
    addCandidate(candidates, "gather_resource",
      28 + independence * 0.25 + curiosity * 0.10
        + needs.autonomy * 0.18 - caution * threat * 0.20,
      "safe_ore_detected", 0.25)
  end

  if context.manualActionActive ~= true and context.usefulItemNearby == true then
    local miningToolNeeded = type(context.nearbyItem) == "table"
      and context.nearbyItem.itemRole == "mining_tool"
    addCandidate(candidates, "collect_item",
      34 + curiosity * 0.22 + independence * 0.10
        + (miningToolNeeded and 28 or 0) - caution * threat * 0.12,
      miningToolNeeded and "mining_tool_needed" or "useful_item_detected",
      miningToolNeeded and 0.45 or 0.25)
  end

  if context.manualActionActive ~= true and context.pointOfInterest == true then
    addCandidate(candidates, "investigate",
      30 + desires.discovery * 0.34 + needs.discovery * 0.08 - caution * threat * 0.18,
      "point_of_interest_detected", 0.2)
  end

  -- The legacy dialogue routine has a hard 12-tile range. Do not select
  -- socialize without a valid measured distance inside that range.
  local dialogueRange = math.max(1, tonumber(context.dialogueRange) or 12)
  local dialogueReachable = playerDistance ~= nil and playerDistance <= dialogueRange
  if context.manualActionActive ~= true and context.playerVisible == true then
    if relationship == "hostile" or relationship == "angry" then
      addCandidate(candidates, "keep_distance",
        26 + math.abs(math.min(relationshipScore, 0)) * 3 + caution * 0.15,
        "negative_player_relationship", 0.25)
    elseif dialogueReachable and context.speechReady ~= false then
      local distanceBonus = clamp((dialogueRange - playerDistance) * 0.7, -5, 7)
      addCandidate(candidates, "socialize",
        18 + desires.companionship * 0.30 + distanceBonus + needs.social * 0.10 - independence * 0.035,
        "player_in_dialogue_range", 0.15)
    end
  end

  -- Do not send the companion wandering merely because a nearby player is
  -- temporarily behind terrain or outside line of sight. Explore only after a
  -- successful player query confirms nobody is within the sensor radius.
  local noNearbyPlayers = context.sensorNoPlayersConfirmed == true
  if context.manualActionActive ~= true and context.explorationAllowed ~= false and noNearbyPlayers then
    addCandidate(candidates, "explore",
      18 + desires.discovery * 0.25 + desires.autonomy * 0.24
        + needs.discovery * 0.10 + needs.autonomy * 0.06 - caution * threat * 0.15,
      "no_player_detected", 0.1)
  end

  addCandidate(candidates, "idle", 10 + patience * 0.08, "no_higher_priority_goal", 0)

  -- A temporary mood biases choices without overriding urgent survival decisions.
  local mood, moodStrength = "neutral", 0
  if personality and type(personality.getMood) == "function" then
    mood, moodStrength = personality.getMood()
  end
  local moodWeight = clamp(moodStrength, 0, 1)
  for _, candidate in ipairs(candidates) do
    if mood == "curious" and (candidate.intent == "explore" or candidate.intent == "investigate") then
      candidate.score = candidate.score + 9 * moodWeight
    elseif (mood == "happy" or mood == "grateful" or mood == "lonely")
      and (candidate.intent == "socialize" ) then
      candidate.score = candidate.score + 8 * moodWeight
    elseif mood == "wary" and (candidate.intent == "keep_distance" or candidate.intent == "evade_threat") then
      candidate.score = candidate.score + 8 * moodWeight
    elseif (mood == "confident" or mood == "proud")
      and (candidate.intent == "defend" or candidate.intent == "assist_player") then
      candidate.score = candidate.score + 6 * moodWeight
    elseif mood == "frustrated" and candidate.intent == "rethink_task" then
      candidate.score = candidate.score + 7 * moodWeight
    elseif mood == "satisfied" and candidate.intent == "idle" then
      candidate.score = candidate.score + 3 * moodWeight
    end
    candidate.score = candidate.score - recentOutcomePenalty(memory, candidate.intent)
  end

  -- A rejected or unsupported action must not remain the top choice forever.
  -- Brain supplies these temporary blocks; idle is deliberately never filtered.
  for index = #candidates, 1, -1 do
    local candidate = candidates[index]
    local unavailable = type(context.unavailableIntents) == "table"
      and context.unavailableIntents[candidate.intent] == true
    local cooldown = type(context.intentCooldowns) == "table"
      and (tonumber(context.intentCooldowns[candidate.intent]) or 0) > 0
    if candidate.intent ~= "idle" and (unavailable or cooldown) then
      table.remove(candidates, index)
    end
  end

  table.sort(candidates, function(a, b)
    if a.score == b.score then return a.urgency > b.urgency end
    return a.score > b.score
  end)

  local selected = candidates[1]
  local alternatives = {}
  for index = 1, math.min(4, #candidates) do
    alternatives[index] = candidates[index]
  end

  return {
    intent = selected.intent,
    needs = needs,
    goal = selected.goal,
    score = selected.score,
    reason = selected.reason,
    urgency = selected.urgency,
    relationship = relationship,
    desires = desires,
    alternatives = alternatives
  }
end

Goals.version = "0.5.1"
CompanionGoals = Goals
return Goals
