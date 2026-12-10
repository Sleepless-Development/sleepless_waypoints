local utils = require 'client.modules.utils'
local DuiPool = require 'client.modules.duiPool'
local config = require 'config'

---@class WaypointManager
local WaypointManager = {}

---@type table<number, WaypointInstance>
local waypointsById = {}
local idToIndex = {} -- maps waypoint id -> array index
local waypointArray = {}
local waypointId = 0

---@type table<string, table<number, true>>
local waypointsByResource = {}

---@param id number
---@param resource? string
---@return string?
local function trackResource(id, resource)
    if type(resource) ~= 'string' or resource == '' then return end

    local owned = waypointsByResource[resource]
    if not owned then
        owned = {}
        waypointsByResource[resource] = owned
    end

    owned[id] = true
    return resource
end

---@param id number
---@param resource? string
local function untrackResource(id, resource)
    if not resource then return end

    local owned = waypointsByResource[resource]
    if not owned then return end

    owned[id] = nil
    if not next(owned) then
        waypointsByResource[resource] = nil
    end
end

local waypointPool = DuiPool.create({
    name = 'waypoint',
    url = ('nui://%s/web/index.html'):format(cache.resource),
    width = config.dui.width,
    height = config.dui.height,
})

print('Sleepless Waypoints - Client started')

AddEventHandler('onResourceStop', function(resourceName)
    if resourceName == cache.resource then
        waypointPool.cleanup()
    end
end)

--- Configures a DUI with waypoint data
---@param dui table The DUI object
---@param data table The waypoint data
local function configureDui(dui, data)
    dui:sendMessage({ action = 'setType', type = data.type })
    dui:sendMessage({ action = 'setColor', color = data.color })
    dui:sendMessage({ action = 'setLabel', text = data.label })
    dui:sendMessage({ action = 'showDistance', show = data.displayDistance })

    if data.icon then
        dui:sendMessage({ action = 'setIcon', icon = data.icon, iconColor = data.iconColor })
    end

    if data.image then
        dui:sendMessage({ action = 'setImage', url = data.image })
    end
end

---@param data table
---@param resource? string Resource that called the create export
function WaypointManager.create(data, resource)
    waypointId = waypointId + 1
    local id = waypointId
    resource = trackResource(id, resource)

    local waypointType = data.type or 'small'

    if data.displayDistance == nil then
        data.displayDistance = true
    end

    local drawDist = data.drawDistance or config.defaults.drawDistance
    local fadeDist = data.fadeDistance or config.defaults.fadeDistance
    local removeDist = data.removeDistance

    local waypoint = {
        id = id,
        data = {
            coords = data.coords,
            type = waypointType,
            color = data.color or GetUiPrimaryColor() or config.defaults.color,
            label = data.label or config.defaults.label,
            icon = data.icon,
            iconColor = data.iconColor,
            image = data.image,
            size = data.size or config.defaults.size,
            drawDistance = drawDist,
            drawDistanceSq = drawDist * drawDist,
            fadeDistance = fadeDist,
            fadeDistanceSq = fadeDist * fadeDist,
            minHeight = data.minHeight or config.defaults.minHeight,
            maxHeight = data.maxHeight or config.defaults.maxHeight,
            groundZ = data.groundZ or (data.coords.z + config.defaults.groundZOffset),
            removeDistance = removeDist,
            removeDistanceSq = removeDist and (removeDist * removeDist) or nil,
            displayDistance = data.displayDistance,
        },
        dui = nil,
        duiId = nil,
        active = true,
        isRendering = false,
        resource = resource,
    }

    local index = #waypointArray + 1
    waypointArray[index] = waypoint
    waypointsById[id] = waypoint
    idToIndex[id] = index

    lib.print.debug(('[WAYPOINT #%d] Created (no DUI yet - will acquire when visible) | Total waypoints: %d'):format(id,
        #waypointArray))

    return id
end

function WaypointManager.update(id, data)
    local waypoint = waypointsById[id]
    if not waypoint then return end

    if data.coords then
        waypoint.data.coords = data.coords
    end

    if data.type then
        waypoint.data.type = data.type
        if waypoint.dui then
            waypoint.dui:sendMessage({ action = 'setType', type = data.type })
        end
    end

    if data.color then
        waypoint.data.color = data.color
        if waypoint.dui then
            waypoint.dui:sendMessage({ action = 'setColor', color = data.color })
        end
    end

    if data.label then
        waypoint.data.label = data.label
        if waypoint.dui then
            waypoint.dui:sendMessage({ action = 'setLabel', text = data.label })
        end
    end

    if data.icon ~= nil or data.iconColor ~= nil then
        if data.icon ~= nil then
            waypoint.data.icon = data.icon
        end
        if data.iconColor ~= nil then
            waypoint.data.iconColor = data.iconColor
        end
        if waypoint.dui then
            waypoint.dui:sendMessage({
                action = 'setIcon',
                icon = waypoint.data.icon,
                iconColor = waypoint.data
                    .iconColor
            })
        end
    end

    if data.image then
        waypoint.data.image = data.image
        if waypoint.dui then
            waypoint.dui:sendMessage({ action = 'setImage', url = data.image })
        end
    end

    if data.displayDistance ~= nil then
        waypoint.data.displayDistance = data.displayDistance
        if waypoint.dui then
            waypoint.dui:sendMessage({ action = 'showDistance', show = data.displayDistance })
        end
    end

    if data.size then waypoint.data.size = data.size end

    if data.drawDistance then
        waypoint.data.drawDistance = data.drawDistance
        waypoint.data.drawDistanceSq = data.drawDistance * data.drawDistance
    end

    if data.fadeDistance then
        waypoint.data.fadeDistance = data.fadeDistance
        waypoint.data.fadeDistanceSq = data.fadeDistance * data.fadeDistance
    end

    if data.minHeight then waypoint.data.minHeight = data.minHeight end
    if data.maxHeight then waypoint.data.maxHeight = data.maxHeight end
    if data.groundZ then waypoint.data.groundZ = data.groundZ end

    if data.removeDistance then
        waypoint.data.removeDistance = data.removeDistance
        waypoint.data.removeDistanceSq = data.removeDistance * data.removeDistance
    end
end

--- Acquires a DUI for a waypoint when it becomes visible
---@param waypoint WaypointInstance
---@return boolean success Whether the DUI was acquired successfully
function WaypointManager.acquireForRendering(waypoint)
    if waypoint.isRendering and waypoint.dui then
        return true
    end

    lib.print.debug(('[WAYPOINT #%d] Acquiring DUI - waypoint became visible'):format(waypoint.id))
    local duiWrapper, duiId = waypointPool.acquire()
    if not duiWrapper then
        lib.print.error(('[WAYPOINT #%d] FAILED to acquire DUI from pool!'):format(waypoint.id))
        return false
    end

    waypoint.dui = duiWrapper.dui
    waypoint.duiId = duiId
    waypoint.isRendering = true

    configureDui(waypoint.dui, waypoint.data)
    lib.print.debug(('[WAYPOINT #%d] Now rendering with DUI #%d'):format(waypoint.id, duiId))

    return true
end

--- Releases a DUI when a waypoint is no longer visible
---@param waypoint WaypointInstance
function WaypointManager.releaseFromRendering(waypoint)
    if not waypoint.isRendering then
        return
    end

    lib.print.debug(('[WAYPOINT #%d] Releasing DUI #%d - waypoint no longer visible'):format(waypoint.id,
        waypoint.duiId or -1))

    if waypoint.duiId then
        waypointPool.release(waypoint.duiId)
    end

    waypoint.dui = nil
    waypoint.duiId = nil
    waypoint.isRendering = false
    waypoint.lastDistance = nil
    waypoint.nextDistanceUpdate = nil
end

function WaypointManager.remove(id)
    local waypoint = waypointsById[id]
    if not waypoint then return end
    waypoint.active = false
    untrackResource(id, waypoint.resource)

    lib.print.debug(('[WAYPOINT #%d] Removing (wasRendering: %s)'):format(id, tostring(waypoint.isRendering)))

    if waypoint.isRendering and waypoint.duiId then
        waypointPool.release(waypoint.duiId)
    end

    local index = idToIndex[id]
    local lastIndex = #waypointArray

    if index ~= lastIndex then
        local lastWaypoint = waypointArray[lastIndex]
        waypointArray[index] = lastWaypoint
        idToIndex[lastWaypoint.id] = index
    end

    waypointArray[lastIndex] = nil
    waypointsById[id] = nil
    idToIndex[id] = nil

    lib.print.debug(('[WAYPOINT #%d] Removed | Remaining waypoints: %d'):format(id, #waypointArray))
end

function WaypointManager.removeAll()
    for i = #waypointArray, 1, -1 do
        local waypoint = waypointArray[i]
        if waypoint then
            WaypointManager.remove(waypoint.id)
        end
    end
end

---@param resource string
function WaypointManager.removeByResource(resource)
    local owned = waypointsByResource[resource]
    if not owned then return end

    local ids = {}
    local count = 0
    for id in pairs(owned) do
        count = count + 1
        ids[count] = id
    end

    for i = 1, count do
        WaypointManager.remove(ids[i])
    end
end

function WaypointManager.get(id)
    return waypointsById[id]
end

function WaypointManager.getAll()
    return waypointsById
end

function WaypointManager.getArray()
    return waypointArray
end

---@param basePos vector3 The base/bottom position of the triangle
---@param width number The width of the triangle
---@param height number The height of the triangle
---@param camPos vector3 The camera position (for billboard orientation)
---@return boolean onScreen Whether any corner is visible
local function isTriangleOnScreen(basePos, width, height, camPos)
    local halfW = width / 2

    local up = vec3(0.0, 0.0, 1.0)
    local toCamera = camPos - basePos
    local forward = norm(vec3(toCamera.x, toCamera.y, 0.0))
    local right = norm(cross(up, forward))

    local bottom = basePos
    local topLeft = basePos - (right * halfW) + (up * height)
    local topRight = basePos + (right * halfW) + (up * height)

    local onScreen = GetScreenCoordFromWorldCoord(bottom.x, bottom.y, bottom.z)
    if onScreen == 1 then return true end

    onScreen = GetScreenCoordFromWorldCoord(topLeft.x, topLeft.y, topLeft.z)
    if onScreen == 1 then return true end

    onScreen = GetScreenCoordFromWorldCoord(topRight.x, topRight.y, topRight.z)
    if onScreen == 1 then return true end

    local center = vec3(basePos.x, basePos.y, basePos.z + (height * 0.5))
    onScreen = GetScreenCoordFromWorldCoord(center.x, center.y, center.z)
    if onScreen == 1 then return true end

    return false
end

function WaypointManager.shouldRender(waypoint, camPos)
    if not waypoint.active then
        lib.print.debug('Waypoint inactive:', waypoint.id)
        return false
    end

    local data = waypoint.data
    local diff = camPos - data.coords
    local camDistSq = diff.x * diff.x + diff.y * diff.y + diff.z * diff.z

    if camDistSq > data.drawDistanceSq then
        lib.print.debug('Waypoint too far:', waypoint.id, camDistSq, data.drawDistanceSq)
        return false
    end

    local camDist = math.sqrt(camDistSq)
    local baseSize = data.size * config.rendering.checkpointBaseMultiplier
    local perspectiveScale = camDist / config.rendering.perspectiveDivisor

    local width, height, basePos

    if data.type == "checkpoint" then
        local size = baseSize * math.max(config.rendering.checkpointMinScale, perspectiveScale)
        local unclamped = size * config.rendering.checkpointAspectRatio
        height = math.max(data.minHeight, math.min(data.maxHeight, unclamped))
        -- Scale width proportionally to maintain aspect ratio when height is clamped
        width = size * (height / unclamped)
        basePos = vec3(data.coords.x, data.coords.y, data.groundZ)
    else
        local size = baseSize * math.max(config.rendering.smallMinScale, perspectiveScale)
        width = size
        height = size * config.rendering.smallAspectRatio
        basePos = vec3(data.coords.x, data.coords.y, data.coords.z - (height / 2))
    end

    if not isTriangleOnScreen(basePos, width, height, camPos) then
        return false
    end

    return true
end

function WaypointManager.render(waypoint, camPos, playerPos)
    if not waypoint.active or not waypoint.dui then return false end

    local success = pcall(IsDuiAvailable, waypoint.dui.duiObject)

    if not success then return false end

    local data = waypoint.data
    local diff = camPos - data.coords
    local camDistSq = diff.x * diff.x + diff.y * diff.y + diff.z * diff.z
    local playerDiff = playerPos - data.coords
    local playerDistSq = playerDiff.x * playerDiff.x + playerDiff.y * playerDiff.y + playerDiff.z * playerDiff.z
    local camDist = math.sqrt(camDistSq)

    local alpha = 255
    if camDist > data.fadeDistance then
        local fadeRange = data.drawDistance - data.fadeDistance
        local fadeDist = camDist - data.fadeDistance
        alpha = math.floor(255 * (1 - (fadeDist / fadeRange)))
    end

    if not waypoint.dui.dictName or not waypoint.dui.txtName then return false end

    if data.displayDistance and (not waypoint.nextDistanceUpdate or GetGameTimer() >= waypoint.nextDistanceUpdate) then
        local playerDist = math.sqrt(playerDistSq)
        local flooredDist = math.floor(playerDist)
        if waypoint.lastDistance ~= flooredDist then
            waypoint.nextDistanceUpdate = GetGameTimer() + config.rendering.distanceUpdateInterval
            waypoint.lastDistance = flooredDist

            waypoint.dui:sendMessage({
                action = 'setDistance',
                value = tostring(flooredDist),
                duration = config.rendering.distanceUpdateInterval
            })
        end
    end

    if data.type == 'checkpoint' then
        local baseSize = data.size * config.rendering.checkpointBaseMultiplier
        local perspectiveScale = camDist / config.rendering.perspectiveDivisor
        local size = baseSize * math.max(config.rendering.checkpointMinScale, perspectiveScale)

        local unclampedHeight = size * config.rendering.checkpointAspectRatio
        local quadHeight = math.max(data.minHeight, math.min(data.maxHeight, unclampedHeight))
        -- Scale width proportionally to maintain aspect ratio when height is clamped
        local quadWidth = size * (quadHeight / unclampedHeight)

        local markerPos = vec3(data.coords.x, data.coords.y, data.groundZ)

        utils.drawTexturedTriangle(
            markerPos,
            quadWidth,
            quadHeight,
            255, 255, 255, alpha,
            waypoint.dui.dictName,
            waypoint.dui.txtName
        )
    else
        local baseSize = data.size * config.rendering.checkpointBaseMultiplier
        local perspectiveScale = camDist / config.rendering.perspectiveDivisor
        local size = baseSize * math.max(config.rendering.smallMinScale, perspectiveScale)
        local height = size * config.rendering.smallAspectRatio

        local markerPos = vec3(data.coords.x, data.coords.y, data.coords.z - (height / 2))

        utils.drawTexturedTriangle(
            markerPos,
            size,
            height,
            255, 255, 255, alpha,
            waypoint.dui.dictName,
            waypoint.dui.txtName
        )
    end

    if data.removeDistanceSq and playerDistSq <= data.removeDistanceSq then
        WaypointManager.remove(waypoint.id)
        lib.print.debug('Removed waypoint for being close:', waypoint.id)
        return false
    end

    return true
end

return WaypointManager
