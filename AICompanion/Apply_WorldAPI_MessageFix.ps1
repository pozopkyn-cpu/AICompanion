$ErrorActionPreference = 'Stop'

$worldFile = Join-Path $PSScriptRoot 'npc\scripts\companion_world.lua'
if (-not (Test-Path -LiteralPath $worldFile)) {
    throw "Не найден файл: $worldFile. Запусти скрипт из корня мода AICompanion."
}

$source = [System.IO.File]::ReadAllText($worldFile)
$expected = @'
  message.setHandler("companionWorldObserve", function(_, senderId, options)
    if not WorldInterface.authorizedPlayer(senderId) then return { ok = false, error = "unauthorized" } end
    return { ok = true, observation = WorldInterface.observe(options) }
  end)

  message.setHandler("companionWorldRequest", function(_, senderId, actionName, args)
    if not WorldInterface.authorizedPlayer(senderId) then return { accepted = false, error = "unauthorized" } end
    return WorldInterface.request(actionName, args)
  end)

  message.setHandler("companionWorldPoll", function(_, senderId, actionId)
    if not WorldInterface.authorizedPlayer(senderId) then return { found = false, error = "unauthorized" } end
    return WorldInterface.poll(actionId)
  end)
'@

if (-not $source.Contains($expected)) {
    throw "Блок обработчиков отличается от ожидаемого. Ничего не изменено. Пришли актуальный companion_world.lua, чтобы я подготовил точечное обновление под него."
}

$replacement = @'
  -- Starbound message handler signature: (messageName, isLocal, ...).
  -- The player entity ID is supplied explicitly in the message payload.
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
'@

$authOld = @'
function WorldInterface.authorizedPlayer(senderId)
  if senderId == nil or type(world) ~= "table" or
     type(world.entityExists) ~= "function" or
     not world.entityExists(senderId) or
     world.entityType(senderId) ~= "player" then
'@
$authNew = @'
function WorldInterface.authorizedPlayer(senderId)
  if type(senderId) ~= "number" or type(world) ~= "table" or
     type(world.entityExists) ~= "function" or
     not world.entityExists(senderId) or
     world.entityType(senderId) ~= "player" then
'@
if (-not $source.Contains($authOld)) {
    throw "Функция authorizedPlayer отличается от ожидаемой. Ничего не изменено."
}

$backup = "$worldFile.before_message_signature_fix_$(Get-Date -Format 'yyyyMMdd_HHmmss').bak"
[System.IO.File]::Copy($worldFile, $backup, $false)
$updated = $source.Replace($expected, $replacement).Replace($authOld, $authNew)
[System.IO.File]::WriteAllText($worldFile, $updated, [System.Text.UTF8Encoding]::new($false))

Write-Host "Исправление применено." -ForegroundColor Green
Write-Host "Резервная копия: $backup"
Write-Host "Изменены только три message handler и проверка типа senderId."
