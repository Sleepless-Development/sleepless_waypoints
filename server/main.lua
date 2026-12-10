local Waypoint = require 'server.modules.Waypoint'
local Timer = require 'server.modules.Timer'
local config = require 'config'

-- Cleanup
AddEventHandler('playerDropped', function()
    local playerId = source
    Waypoint.removeForPlayer(playerId)
    Timer.removeForPlayer(playerId)
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == cache.resource then return end
    Waypoint.removeByResource(resource)
    Timer.removeByResource(resource)
end)

CreateThread(function()
    while true do
        Wait(config.server.cleanupInterval)
        local seen = {}

        for playerId in pairs(Waypoint.getAllByPlayers()) do
            seen[playerId] = true
        end

        for playerId in pairs(Timer.getAllByPlayers()) do
            seen[playerId] = true
        end

        for playerId in pairs(seen) do
            if GetPlayerPing(playerId) == 0 then
                Waypoint.removeForPlayer(playerId)
                Timer.removeForPlayer(playerId)
            end
        end
    end
end)

-- Exports
exports('create', function(target, data)
    return Waypoint.create(target, data, GetInvokingResource())
end)
exports('update', Waypoint.update)
exports('remove', Waypoint.remove)
exports('removeAll', Waypoint.removeAll)
exports('removeForPlayer', Waypoint.removeForPlayer)
exports('get', Waypoint.get)
exports('getAll', Waypoint.getAll)
exports('getForPlayer', Waypoint.getForPlayer)

exports('createTimer', function(target, data)
    return Timer.create(target, data, GetInvokingResource())
end)
exports('updateTimer', Timer.update)
exports('removeTimer', Timer.remove)
exports('removeAllTimers', Timer.removeAll)
exports('getTimer', Timer.get)
exports('getAllTimers', Timer.getAll)
exports('getTimersForPlayer', Timer.getForPlayer)
