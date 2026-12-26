-- AICompanion navigation request state shared by Brain adapters and behavior nodes.
-- Movement itself is executed only by Starbound's behavior-tree moveToPosition action.
-- Native path calls may yield; this module measures long paths but does not
-- claim that a cancellation flag can interrupt an in-flight engine call.

local Navigation = {}
local taskRuntime = CompanionTaskRuntime
local nextId = 0
local activeRequest = nil
local lastResult = nil
local elapsed = 0

local function validPosition(position)
  return type(position) == "table"
    and type(position[1]) == "number"
    and type(position[2]) == "number"
    and position[1] == position[1]
    and position[2] == position[2]
end

function Navigation.begin(intent, position, metadata)
  if type(intent) ~= "string" or not validPosition(position) then
    return false, "invalid_navigation_request"
  end
  -- A replacement request may supersede a cancelled path. The old behavior
  -- coroutine will ignore its stale request id when it eventually returns.
  if activeRequest and activeRequest.cancelRequested then
    activeRequest = nil
  end
  if activeRequest then
    return false, "navigation_busy"
  end

  nextId = nextId + 1
  activeRequest = {
    id = "nav" .. tostring(nextId),
    intent = intent,
    position = { position[1], position[2] },
    metadata = type(metadata) == "table" and metadata or {},
    status = "queued",
    cancelRequested = false,
    startedAt = elapsed,
    lastWarningAt = 0
  }
  if type(taskRuntime) == "table" and type(taskRuntime.begin) == "function" then
    local taskOk, taskId = taskRuntime.begin(intent, position, metadata)
    if taskOk then activeRequest.taskId = taskId end
  end
  lastResult = nil

  if type(sb) == "table" and type(sb.logInfo) == "function" then
    sb.logInfo("[AICompanion][Navigation] REQUEST | id=" .. activeRequest.id ..
      " | intent=" .. intent ..
      " | task=" .. tostring(activeRequest.taskId or "untracked") ..
      " | target=" .. string.format("%.2f,%.2f", position[1], position[2]))
  end
  return true, activeRequest.id
end

function Navigation.getRequest()
  if not activeRequest then return nil end
  return {
    id = activeRequest.id,
    taskId = activeRequest.taskId,
    intent = activeRequest.intent,
    position = { activeRequest.position[1], activeRequest.position[2] },
    status = activeRequest.status,
    cancelRequested = activeRequest.cancelRequested,
    cancelReason = activeRequest.cancelReason,
    age = math.max(0, elapsed - (tonumber(activeRequest.startedAt) or elapsed))
  }
end

function Navigation.markRunning(id)
  if not activeRequest or activeRequest.id ~= id or activeRequest.cancelRequested then
    return false
  end
  activeRequest.status = "running"
  if type(taskRuntime) == "table" and activeRequest.taskId
    and type(taskRuntime.progress) == "function" then
    taskRuntime.progress(activeRequest.taskId, "pathfinding")
  end
  return true
end

function Navigation.cancel(reason)
  if not activeRequest then return false, "no_active_navigation" end
  activeRequest.cancelRequested = true
  activeRequest.cancelReason = tostring(reason or "goal_interrupted")
  activeRequest.status = "cancel_requested"
  if type(sb) == "table" and type(sb.logInfo) == "function" then
    sb.logInfo("[AICompanion][Navigation] CANCEL REQUESTED | id=" ..
      activeRequest.id .. " | reason=" .. activeRequest.cancelReason)
  end
  return true, "cancellation_requested"
end

function Navigation.finish(id, success, outcome)
  if not activeRequest or activeRequest.id ~= id then return false end
  local request = activeRequest
  local cancelled = request.cancelRequested
  local confirmedSuccess = success == true and not cancelled
  local finalOutcome = cancelled and ("cancelled:" .. tostring(request.cancelReason or "interrupted"))
    or tostring(outcome or (confirmedSuccess and "arrived" or "navigation_failed"))

  lastResult = {
    id = request.id,
    intent = request.intent,
    status = cancelled and "cancelled" or (confirmedSuccess and "completed" or "failed"),
    outcome = finalOutcome,
    position = { request.position[1], request.position[2] },
    age = math.max(0, elapsed - (tonumber(request.startedAt) or elapsed)),
    cancelReason = request.cancelReason
  }
  activeRequest = nil

  local deferCompletion = type(request.metadata) == "table"
    and request.metadata.deferCompletion == true

  if type(taskRuntime) == "table" and request.taskId then
    if cancelled and type(taskRuntime.pause) == "function" then
      taskRuntime.pause(request.taskId, request.cancelReason or "navigation_cancelled")
    elseif confirmedSuccess and deferCompletion and type(taskRuntime.progress) == "function" then
      -- Collection is not complete merely because the companion reached the drop.
      -- Keep the task open until inventory growth confirms the pickup.
      taskRuntime.progress(request.taskId, "awaiting_pickup_confirmation", 0.9, {
        navigationId = request.id,
        target = lastResult.position
      })
    elseif confirmedSuccess and type(taskRuntime.complete) == "function" then
      taskRuntime.complete({ navigationId = request.id, target = lastResult.position })
    elseif type(taskRuntime.fail) == "function" then
      taskRuntime.fail(finalOutcome, { navigationId = request.id, target = lastResult.position })
    end
  end

  if type(sb) == "table" and type(sb.logInfo) == "function" then
    sb.logInfo("[AICompanion][Navigation] RESULT | id=" .. request.id ..
      " | status=" .. lastResult.status .. " | " .. finalOutcome)
  end

  if not cancelled and confirmedSuccess and request.intent == "investigate"
    and type(CompanionBrain) == "table" then
    local metadata = type(request.metadata) == "table" and request.metadata or {}
    if type(metadata.pointOfInterestKey) == "string"
      and type(CompanionBrain.rememberFact) == "function" then
      CompanionBrain.rememberFact(metadata.pointOfInterestKey, {
        name = metadata.pointOfInterestName or "unknown_object",
        position = lastResult.position
      }, 0.75, "successful_investigation")
    end
    if type(CompanionBrain.reportEvent) == "function" then
      CompanionBrain.reportEvent("unfamiliar_object_seen", {
        name = metadata.pointOfInterestName or "unknown_object",
        position = lastResult.position
      }, 1, 1)
    end
  end

  if not cancelled and not (confirmedSuccess and deferCompletion)
    and type(CompanionBrain) == "table"
    and type(CompanionBrain.completeGoal) == "function" then
    CompanionBrain.completeGoal(confirmedSuccess, finalOutcome, {
      target = lastResult.position,
      navigationId = request.id,
      pointOfInterestName = request.metadata and request.metadata.pointOfInterestName
    })
  end
  return true
end

function Navigation.getLastResult()
  return lastResult
end

function Navigation.update(dt)
  local step = math.max(0, tonumber(dt) or 0)
  elapsed = elapsed + step
  if type(taskRuntime) == "table" and type(taskRuntime.update) == "function" then
    taskRuntime.update(step)
  end
  if not activeRequest then return end
  local age = math.max(0, elapsed - (tonumber(activeRequest.startedAt) or elapsed))
  local lastWarning = tonumber(activeRequest.lastWarningAt) or 0
  if age >= 15.0 and age - lastWarning >= 15.0 then
    activeRequest.lastWarningAt = age
    if type(sb) == "table" and type(sb.logInfo) == "function" then
      sb.logInfo("[AICompanion][Navigation] PATH STILL ACTIVE | id=" ..
        tostring(activeRequest.id) .. " | age=" .. string.format("%.1f", age) ..
        " | status=" .. tostring(activeRequest.status) ..
        " | cancelRequested=" .. tostring(activeRequest.cancelRequested))
    end
  end
end

Navigation.version = "0.4.3"
CompanionNavigation = Navigation
return Navigation
