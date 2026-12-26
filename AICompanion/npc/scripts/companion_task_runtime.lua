-- AICompanion task runtime v0.4.1
-- Persistent lifecycle for bounded, interruptible companion tasks.
-- Stores only plain data in Starbound storage; no entity handles or functions.

local Runtime = {}
local STORAGE_KEY = "companionTaskRuntime"
local MAX_HISTORY = 12
local state = { version = 1, sequence = 0, active = nil, history = {} }
local clock = 0

local function copyData(value, depth)
  depth = depth or 0
  if depth > 5 then return nil end
  local kind = type(value)
  if kind == "nil" or kind == "boolean" or kind == "number" or kind == "string" then
    return value
  end
  if kind ~= "table" then return nil end
  local out = {}
  local count = 0
  for key, item in pairs(value) do
    if (type(key) == "string" or type(key) == "number") and count < 64 then
      local copied = copyData(item, depth + 1)
      if copied ~= nil then out[key] = copied; count = count + 1 end
    end
  end
  return out
end

local function log(message)
  if type(sb) == "table" and type(sb.logInfo) == "function" then
    sb.logInfo("[AICompanion][Tasks] " .. tostring(message))
  end
end

local function persist()
  if type(storage) ~= "table" then return false end
  storage[STORAGE_KEY] = copyData(state)
  return true
end

local function archiveActive()
  if not state.active then return end
  table.insert(state.history, 1, copyData(state.active))
  while #state.history > MAX_HISTORY do table.remove(state.history) end
  state.active = nil
end

local function findHistory(id)
  for index, task in ipairs(state.history) do
    if task.id == id then return index, task end
  end
  return nil, nil
end

function Runtime.init()
  if type(storage) == "table" and type(storage[STORAGE_KEY]) == "table" then
    local saved = storage[STORAGE_KEY]
    if tonumber(saved.version) == 1 then
      state.sequence = math.max(0, tonumber(saved.sequence) or 0)
      state.active = copyData(saved.active)
      state.history = type(saved.history) == "table" and copyData(saved.history) or {}
    end
  end
  if state.active and state.active.status == "running" then
    state.active.status = "paused"
    state.active.pauseReason = "npc_reinitialized"
    state.active.updatedAt = clock
    log("RESTORED AS PAUSED | id=" .. tostring(state.active.id) .. " | kind=" .. tostring(state.active.kind))
  end
  persist()
  return true
end

function Runtime.begin(kind, target, metadata)
  if type(kind) ~= "string" or kind == "" then return false, "invalid_task_kind" end
  if state.active then
    if state.active.status == "running" then
      state.active.status = "paused"
      state.active.pauseReason = "superseded_by_new_task"
      state.active.updatedAt = clock
    end
    archiveActive()
  end
  state.sequence = state.sequence + 1
  local npcId = "npc"
  if type(entity) == "table" and type(entity.id) == "function" then
    local ok, value = pcall(entity.id)
    if ok and value ~= nil then npcId = tostring(value) end
  end
  local id = "task-" .. npcId .. "-" .. tostring(state.sequence)
  state.active = {
    id = id,
    kind = kind,
    status = "running",
    stage = "started",
    progress = 0,
    attempts = 1,
    target = copyData(target),
    metadata = copyData(metadata) or {},
    createdAt = clock,
    updatedAt = clock,
    pauseReason = nil,
    failureReason = nil
  }
  persist()
  log("START | id=" .. id .. " | kind=" .. kind)
  return true, id
end

function Runtime.progress(id, stage, progress, details)
  local task = state.active
  if not task or (id ~= nil and task.id ~= id) or task.status ~= "running" then
    return false, "task_not_running"
  end
  if type(stage) == "string" and stage ~= "" then task.stage = stage end
  if type(progress) == "number" then task.progress = math.max(0, math.min(1, progress)) end
  if type(details) == "table" then task.details = copyData(details) end
  task.updatedAt = clock
  persist()
  return true
end

function Runtime.pause(id, reason)
  local task = state.active
  if not task or (id ~= nil and task.id ~= id) then return false, "task_not_found" end
  if task.status ~= "running" then return false, "task_not_running" end
  task.status = "paused"
  task.pauseReason = tostring(reason or "interrupted")
  task.updatedAt = clock
  persist()
  log("PAUSED | id=" .. task.id .. " | reason=" .. task.pauseReason)
  return true
end

function Runtime.resume(id)
  if state.active and state.active.status == "paused" and (id == nil or state.active.id == id) then
    state.active.status = "running"
    state.active.pauseReason = nil
    state.active.attempts = (tonumber(state.active.attempts) or 1) + 1
    state.active.updatedAt = clock
    persist()
    log("RESUMED | id=" .. state.active.id)
    return true, state.active.id
  end
  if state.active and state.active.status == "running" then return false, "another_task_running" end
  local index, task = findHistory(id)
  if not task or task.status ~= "paused" then return false, "paused_task_not_found" end
  table.remove(state.history, index)
  state.active = task
  state.active.status = "running"
  state.active.pauseReason = nil
  state.active.attempts = (tonumber(state.active.attempts) or 1) + 1
  state.active.updatedAt = clock
  persist()
  log("RESUMED | id=" .. state.active.id)
  return true, state.active.id
end

local function finish(status, reason, details)
  local task = state.active
  if not task then return false, "task_not_found" end
  task.status = status
  task.stage = status
  task.updatedAt = clock
  if status == "completed" then
    task.progress = 1
  elseif status == "failed" then
    task.failureReason = tostring(reason or "unspecified_failure")
  elseif status == "cancelled" then
    task.failureReason = tostring(reason or "cancelled")
  end
  if type(details) == "table" then task.result = copyData(details) end
  local completed = copyData(task)
  archiveActive()
  persist()
  log(string.upper(status) .. " | id=" .. completed.id .. (reason and (" | " .. tostring(reason)) or ""))
  return true, completed
end

function Runtime.complete(details) return finish("completed", nil, details) end
function Runtime.fail(reason, details) return finish("failed", reason, details) end
function Runtime.cancel(reason, details) return finish("cancelled", reason, details) end

function Runtime.getActive()
  return copyData(state.active)
end

function Runtime.getTask(id)
  if state.active and state.active.id == id then return copyData(state.active) end
  local _, task = findHistory(id)
  return copyData(task)
end

function Runtime.getHistory()
  return copyData(state.history) or {}
end

function Runtime.update(dt)
  clock = clock + math.max(0, tonumber(dt) or 0)
  if state.active and state.active.status == "running" then
    state.active.updatedAt = clock
  end
end

Runtime.version = "0.4.1"
Runtime.init()
CompanionTaskRuntime = Runtime
return Runtime
