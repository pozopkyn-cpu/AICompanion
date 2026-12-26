-- AICompanion: central autonomous decision coordinator
-- Version: 0.4.3
-- The brain chooses and tracks goals; concrete game actions are delegated to adapters.

local Brain = {}
local memory, personality, goals
local registeredActions = {}
local registeredCancels = {}
local state = {
  initialized = false,
  updateAccumulator = 0,
  decisionInterval = 1.0,
  minimumCommitment = 3.0,
  lastDecision = nil,
  lastActionResult = nil,
  activeIntent = nil,
  currentGoalStarted = false,
  goalStartedAt = 0,
  elapsed = 0,
  lastDispatchIntent = nil,
  decisionDiagnosticElapsed = 0,
  nextDispatchAt = 0,
  dispatchRetryDelay = 3.0,
  unavailableIntents = {},
  intentCooldowns = {}
}

local function currentNpcId(context)
  if type(context) == "table" and context.sensorSelfId ~= nil then
    return tostring(context.sensorSelfId)
  end
  if type(entity) == "table" and type(entity.id) == "function" then
    local ok, id = pcall(entity.id)
    if ok and id ~= nil then return tostring(id) end
  end
  return "unknown"
end

local function safeCall(callback, ...)
  if type(callback) ~= "function" then return false, "adapter_missing" end
  local ok, accepted, detail = pcall(callback, ...)
  if not ok then return false, tostring(accepted) end
  return accepted ~= false, detail or (accepted == false and "adapter_rejected" or "accepted")
end

local function logInfo(message)
  if type(sb) == "table" and type(sb.logInfo) == "function" then
    sb.logInfo("[AICompanion][Brain] " .. tostring(message))
  end
end

local function recordEvent(kind, details, importance)
  if memory and type(memory.recordEvent) == "function" then
    memory.recordEvent(kind, details or {}, importance or 1)
  end
end

local function cancelActiveGoal(reason, context)
  local intent = state.activeIntent
  if not intent or not state.currentGoalStarted then return false end

  local cancel = registeredCancels[intent]
  if type(cancel) == "function" then
    local ok, detail = safeCall(cancel, state.lastDecision, context or {}, reason or "goal_changed")
    logInfo("GOAL_CANCEL | " .. tostring(intent) .. " | ok=" .. tostring(ok) .. " | " .. tostring(detail))
  end

  recordEvent("goal_interrupted", {
    intent = intent,
    reason = tostring(reason or "goal_changed")
  }, 1)
  -- Do not immediately reselect an excursion that was interrupted by a
  -- higher-priority goal; let the new situation settle first.
  if intent == "explore" then
    state.intentCooldowns[intent] = state.elapsed + 20.0
  elseif intent == "investigate" then
    state.intentCooldowns[intent] = state.elapsed + 10.0
  end
  state.currentGoalStarted = false
  state.activeIntent = nil
  return true
end

local function dispatchGoal(decision, context)
  local intent = decision and decision.intent
  if intent == "idle" then
    state.lastActionResult = {
      intent = intent,
      status = "idle",
      detail = tostring(decision.reason or "no_higher_priority_goal"),
      confirmed = true
    }
    state.lastDispatchIntent = intent
    state.nextDispatchAt = math.huge
    return true
  end
  local callback = intent and registeredActions[intent]
  if type(callback) ~= "function" then
    state.lastActionResult = {
      intent = intent,
      status = "not_connected",
      detail = "adapter_not_registered",
      confirmed = false
    }
    -- Keep unsupported goals out of the scorer until an adapter is registered.
    state.lastDispatchIntent = intent
    state.unavailableIntents[intent] = true
    state.nextDispatchAt = 0
    logInfo("NO_ACTION_ADAPTER | npcId=" .. currentNpcId(context) .. " | " .. tostring(intent) .. " | execution disabled until an adapter is registered")
    return false
  end

  -- Set the active state before invoking the adapter so an adapter may report
  -- an immediate/synchronous completion without racing this state transition.
  state.activeIntent = intent
  state.currentGoalStarted = true
  state.goalStartedAt = state.elapsed
  state.lastDispatchIntent = intent
  state.nextDispatchAt = 0

  local accepted, detail = safeCall(callback, decision, context or {})
  -- An adapter can complete the goal synchronously from inside its callback.
  if not accepted then
    if state.activeIntent == intent and state.currentGoalStarted then
      state.currentGoalStarted = false
      state.activeIntent = nil
    end
    local retryDelay = tostring(detail or ""):find("speech_cooldown", 1, true) and 25.0 or state.dispatchRetryDelay
    state.intentCooldowns[intent] = state.elapsed + retryDelay
    state.lastActionResult = {
      intent = intent,
      status = "adapter_rejected",
      detail = tostring(detail or "adapter_rejected"),
      confirmed = false,
      retryAt = state.elapsed + retryDelay
    }
    state.nextDispatchAt = state.elapsed + retryDelay
    logInfo("ACTION_ADAPTER_REJECTED | npcId=" .. currentNpcId(context) .. " | " .. tostring(intent) .. " | " .. tostring(detail) .. " | retryIn=" .. tostring(retryDelay))
    return false
  end

  if state.currentGoalStarted and state.activeIntent == intent then
    state.lastActionResult = {
      intent = intent,
      status = "started",
      detail = tostring(detail or "started"),
      confirmed = false
    }
    recordEvent("goal_started", { intent = intent, reason = decision.reason }, 1)
  end
  return true
end

function Brain.init(memoryModule, personalityModule, goalsModule)
  if state.initialized then return true end
  memory = memoryModule or CompanionMemory
  personality = personalityModule or CompanionPersonality
  goals = goalsModule or CompanionGoals

  if memory and type(memory.init) == "function" then memory.init() end
  if memory and type(memory.beginSession) == "function" then memory.beginSession() end
  if personality and type(personality.init) == "function" then personality.init() end

  state.updateAccumulator = 0
  state.lastDecision = nil
  state.lastActionResult = nil
  state.activeIntent = nil
  state.currentGoalStarted = false
  state.goalStartedAt = 0
  state.elapsed = 0
  state.lastDispatchIntent = nil
  state.decisionDiagnosticElapsed = 0
  state.nextDispatchAt = 0
  state.unavailableIntents = {}
  state.intentCooldowns = {}
  state.initialized = goals ~= nil and type(goals.evaluate) == "function"

  if state.initialized then
    recordEvent("brain_initialized", { version = "0.5.1" }, 1)
  end

  if personality and type(personality.getProfileSummary) == "function" then
    local profile = personality.getProfileSummary()
    logInfo("READY | version=0.5.0 | npcId=" .. currentNpcId(nil) .. " | dominantTrait=" .. tostring(profile.dominantTrait or "unknown"))
  end
  return state.initialized
end

function Brain.setActions(actions)
  registeredActions = {}
  registeredCancels = {}
  state.lastDispatchIntent = nil
  state.nextDispatchAt = 0
  state.unavailableIntents = {}
  if type(actions) ~= "table" then return true end
  for intent, entry in pairs(actions) do
    if type(intent) == "string" then
      if type(entry) == "function" then
        registeredActions[intent] = entry
      elseif type(entry) == "table" then
        if type(entry.start) == "function" then registeredActions[intent] = entry.start end
        if type(entry.cancel) == "function" then registeredCancels[intent] = entry.cancel end
      end
    end
  end
  return true
end

function Brain.registerAction(intent, callback, cancelCallback)
  if type(intent) ~= "string" or type(callback) ~= "function" then return false end
  registeredActions[intent] = callback
  state.unavailableIntents[intent] = nil
  state.intentCooldowns[intent] = nil
  if type(cancelCallback) == "function" then registeredCancels[intent] = cancelCallback end
  if not state.currentGoalStarted and state.lastDecision and state.lastDecision.intent == intent then
    state.lastDispatchIntent = nil
    state.nextDispatchAt = 0
  end
  return true
end

function Brain.reportEvent(eventName, details, importance, learningIntensity)
  if not state.initialized then Brain.init(memory, personality, goals) end
  recordEvent(eventName, details or {}, importance or 1)
  if personality and type(personality.applyExperience) == "function" then
    personality.applyExperience(eventName, learningIntensity or 1)
  end
  return true
end

function Brain.observePlayer(identity, displayName, entityId, stableIdentity)
  if not memory or type(memory.observePlayer) ~= "function" then return nil end
  return memory.observePlayer(identity, displayName, entityId, stableIdentity)
end

function Brain.rememberPlayerInteraction(identity, interaction, details, aggressionDelta, stableIdentity)
  if not memory or type(memory.recordPlayerInteraction) ~= "function" then return false end
  local ok = memory.recordPlayerInteraction(identity, interaction, details, aggressionDelta, stableIdentity)
  if ok and personality and type(personality.applyExperience) == "function" then
    local eventMap = {
      gave_gift = "player_gifted",
      helped_player = "player_helped",
      protected_player = "protected_player",
      attacked_companion = "player_attacked",
      abandoned_companion = "abandoned_by_player",
      interacted = "player_interaction"
    }
    local eventName = eventMap[interaction]
    if eventName then personality.applyExperience(eventName, 1) end
  end
  return ok
end

function Brain.rememberFact(key, value, confidence, source)
  if not memory or type(memory.rememberFact) ~= "function" then return false end
  return memory.rememberFact(key, value, confidence, source)
end

function Brain.setMood(mood, strength, duration)
  if not personality or type(personality.setMood) ~= "function" then return false end
  return personality.setMood(mood, strength, duration)
end

-- Only call after the connected game subsystem confirms the outcome.
function Brain.completeGoal(success, outcome, details)
  if not state.currentGoalStarted or not state.activeIntent then return false end
  local decision = state.lastDecision
  local intent = state.activeIntent
  details = type(details) == "table" and details or {}

  local eventName = success and "goal_completed" or "goal_failed"
  local payload = {
    intent = intent,
    reason = decision and decision.reason or "unknown",
    outcome = tostring(outcome or (success and "success" or "failed")),
    details = details
  }
  recordEvent(eventName, payload, success and 2 or 3)

  if personality and type(personality.applyExperience) == "function" then
    personality.applyExperience(eventName, success and 1 or 0.5)
    if type(details.learningEvent) == "string" then
      personality.applyExperience(details.learningEvent, 1)
    end
  end

  -- Satisfy motivational drives only after the executor confirms success.
  if success == true and personality and type(personality.satisfyNeed) == "function" then
    local rewards = {
      socialize = { social = 35 },
      explore = { discovery = 32, autonomy = 12 },
      investigate = { discovery = 24 },
      collect_item = { autonomy = 10 },
      gather_resource = { autonomy = 18, discovery = 6 },
      continue_task = { autonomy = 12 }
    }
    local reward = rewards[intent]
    if reward then
      for needName, amount in pairs(reward) do personality.satisfyNeed(needName, amount) end
    end
  end

  if success == true and intent == "socialize" then
    state.intentCooldowns[intent] = state.elapsed + 25.0
  elseif success == true and intent == "explore" then
    -- Longer recovery prevents repetitive random excursions.
    state.intentCooldowns[intent] = state.elapsed + 45.0
  elseif success == true and intent == "investigate" then
    state.intentCooldowns[intent] = state.elapsed + 18.0
  elseif success == true and intent == "collect_item" then
    state.intentCooldowns[intent] = state.elapsed + 5.0
  elseif success ~= true then
    local retry = (intent == "explore" and 20.0) or (intent == "investigate" and 15.0) or state.dispatchRetryDelay
    state.intentCooldowns[intent] = state.elapsed + retry
  end

  state.lastActionResult = {
    intent = intent,
    status = success == true and "completed" or "failed",
    success = success == true,
    detail = payload.outcome,
    confirmed = true
  }
  logInfo("GOAL_RESULT | " .. tostring(intent) .. " | success=" .. tostring(success == true) .. " | " .. payload.outcome)
  state.currentGoalStarted = false
  state.activeIntent = nil
  -- Force a fresh evaluation next tick; the just-completed event is available
  -- to the goal scorer and prevents blindly repeating stale intentions.
  state.lastDecision = nil
  return true
end

function Brain.getDecision()
  return state.lastDecision
end

function Brain.getStatus()
  return {
    initialized = state.initialized,
    activeIntent = state.activeIntent,
    currentGoalStarted = state.currentGoalStarted,
    decision = state.lastDecision,
    lastActionResult = state.lastActionResult,
    activeGoalAge = state.currentGoalStarted and math.max(0, state.elapsed - state.goalStartedAt) or 0,
    intentCooldowns = state.intentCooldowns,
    memory = memory and type(memory.getSummary) == "function" and memory.getSummary() or nil,
    personality = personality and type(personality.getProfileSummary) == "function" and personality.getProfileSummary() or nil
  }
end

function Brain.update(dt, context, actions)
  if not state.initialized then Brain.init(memory, personality, goals) end
  dt = math.max(0, tonumber(dt) or 0)
  state.elapsed = state.elapsed + dt
  state.updateAccumulator = state.updateAccumulator + dt
  state.decisionDiagnosticElapsed = state.decisionDiagnosticElapsed + dt

  if personality and type(personality.update) == "function" then personality.update(dt) end
  if state.updateAccumulator < state.decisionInterval then return state.lastDecision end
  state.updateAccumulator = state.updateAccumulator % state.decisionInterval

  if type(actions) == "table" then
    for intent, entry in pairs(actions) do
      if type(intent) == "string" then
        if type(entry) == "function" then
          registeredActions[intent] = entry
        elseif type(entry) == "table" then
          if type(entry.start) == "function" then registeredActions[intent] = entry.start end
          if type(entry.cancel) == "function" then registeredCancels[intent] = entry.cancel end
        end
      end
    end
  end

  context = type(context) == "table" and context or {}
  local goalContext = {}
  for key, value in pairs(context) do goalContext[key] = value end
  goalContext.unavailableIntents = state.unavailableIntents
  goalContext.intentCooldowns = {}
  for intent, untilAt in pairs(state.intentCooldowns) do
    local remaining = (tonumber(untilAt) or 0) - state.elapsed
    if remaining > 0 then
      goalContext.intentCooldowns[intent] = remaining
    else
      state.intentCooldowns[intent] = nil
    end
  end
  local evaluated = goals.evaluate(goalContext, personality, memory)
  local previous = state.lastDecision
  local decision = evaluated
  local changed = previous == nil or previous.intent ~= evaluated.intent

  -- Keep non-emergency goals stable briefly to avoid one-second oscillation.
  -- Threats, player danger, and blocked tasks can interrupt immediately.
  local urgent = context.underAttack == true
    or evaluated.intent == "evade_threat"
    or evaluated.intent == "assist_player"
    or context.taskBlocked == true
    or (tonumber(evaluated.urgency) or 0) >= 0.8
  local commitmentActive = state.currentGoalStarted
    and (state.elapsed - state.goalStartedAt) < state.minimumCommitment
  if changed and commitmentActive and not urgent then
    decision = previous
    changed = false
  end

  state.lastDecision = decision
  if state.decisionDiagnosticElapsed >= 10.0 then
    state.decisionDiagnosticElapsed = state.decisionDiagnosticElapsed % 10.0
    local distance = tonumber(context.playerDistance)
    logInfo(string.format(
      "STATE | npcId=%s | intent=%s | reason=%s | selfAvailable=%s | queryOk=%s | players=%s | visiblePlayers=%s | nearestVisible=%s | playerVisible=%s | distance=%s | identity=%s | relationship=%s | adapter=%s | resource=%s | oreCandidates=%s | scanTiles=%s | toolCount=%s | tool=%s",
      currentNpcId(context),
      tostring(decision.intent), tostring(decision.reason),
      tostring(context.sensorSelfAvailable == true),
      tostring(context.sensorPlayerQueryOk == true),
      tostring(context.sensorPlayerCount or 0),
      tostring(context.sensorVisiblePlayerCount or 0),
      tostring(context.sensorNearestPlayerVisible == true),
      tostring(context.playerVisible == true),
      distance and string.format("%.2f", distance) or "none",
      tostring(context.playerIdentity or context.sensorNearestPlayerIdentity or "none"),
      tostring(context.playerRelationship or "unknown"),
      decision.intent == "idle" and "not_required"
        or (type(registeredActions[decision.intent]) == "function" and "connected" or "missing"),
      tostring(context.resourceScanReason or "unknown"),
      tostring(context.resourceOreCandidates or 0),
      tostring(context.resourceScanTiles or 0),
      tostring(context.resourceToolCount or 0),
      tostring(context.resourceSelectedTool or "none")
    ))
  end

  if changed then
    if state.currentGoalStarted then cancelActiveGoal("higher_priority_goal", context) end
    local needs = personality and type(personality.getNeeds) == "function"
      and personality.getNeeds() or { discovery = 0, social = 0, autonomy = 0 }
    logInfo(string.format("INTENT | npcId=%s | %s | score=%.2f | reason=%s | relationship=%s | playerVisible=%s | distance=%s | needs=discovery:%.1f,social:%.1f,autonomy:%.1f",
      currentNpcId(context), tostring(decision.intent), tonumber(decision.score) or 0,
      tostring(decision.reason), tostring(decision.relationship or "unknown"),
      tostring(context.playerVisible == true),
      tonumber(context.playerDistance) and string.format("%.2f", tonumber(context.playerDistance)) or "none",
      tonumber(needs.discovery) or 0, tonumber(needs.social) or 0, tonumber(needs.autonomy) or 0))
    dispatchGoal(decision, context)
  else
    -- An adapter may be registered after the intent was first selected.
    -- Retry only when an adapter now exists and no action is running.
    if not state.currentGoalStarted and type(registeredActions[decision.intent]) == "function"
      and (state.lastDispatchIntent ~= decision.intent or state.elapsed >= state.nextDispatchAt) then
      dispatchGoal(decision, context)
    elseif not state.currentGoalStarted and state.lastDispatchIntent == decision.intent
      and state.elapsed >= state.nextDispatchAt then
      dispatchGoal(decision, context)
    end
  end

  return decision
end

Brain.version = "0.5.1"
CompanionBrain = Brain
return Brain
