-- FotonixGather pure logic: no WoW API calls in this file, so it can be
-- unit-tested outside the game (see tests/test_logic.lua).
--
-- Data shapes follow the TrepDB schema 1 developer guide
-- (https://github.com/TrepGaming/TrepDB/blob/main/docs/API.md):
--   kinds[nodeName] = { p = "h"|"m", r = {orange, yellow, green, grey}|nil,
--                       n = spawns, y = { [itemID] = perNode } }
--   routes[i] = { k = nodeName, z = uiMapID, c = part, up =, sp =, rs =,
--                 pts = "xxxyyy..." }  -- 6 digits per point, tenths of a
--                                      -- map percent, loop order
-- Everything read from TrepDB is treated as read-only.

local _, FG = ...
FG = FG or {}
local Logic = {}
FG.Logic = Logic

--- Skill band for a node at a given Herbalism skill.
-- r = {orange, yellow, green, grey} thresholds from TrepDB kinds[].r.
-- Below r[1] the node is red (cannot gather). nil r means unknown.
function Logic.band(skill, r)
    if type(r) ~= "table" or type(r[1]) ~= "number" then
        return "unknown"
    end
    if type(skill) ~= "number" then
        return "unknown"
    end
    if skill < r[1] then return "red" end
    if r[2] and skill < r[2] then return "orange" end
    if r[3] and skill < r[3] then return "yellow" end
    if r[4] and skill < r[4] then return "green" end
    return "grey"
end

--- Decode a TrepDB routes[].pts string into { {x=0..1, y=0..1}, ... }.
function Logic.decodePts(pts)
    local out = {}
    if type(pts) ~= "string" then return out end
    for i = 1, #pts - 5, 6 do
        local x = tonumber(pts:sub(i, i + 2))
        local y = tonumber(pts:sub(i + 3, i + 5))
        if x and y then
            out[#out + 1] = { x = x / 1000, y = y / 1000 }
        end
    end
    return out
end

--- Collect herb spawn nodes for one zone from TrepDB data.
-- data: TrepDB.Data() root table. mapID: uiMapID.
-- opts: { skill = number|nil, hideGrey = bool, hideRed = bool,
--         herb = nodeName|nil (exact filter) }
-- Returns array of { name=, x=, y=, band=, respawn=seconds|nil }.
-- Only whole-zone routes (c == 0) are used when present, because the
-- sub-area loops (c = 1..3) repeat the same spawn points.
function Logic.collectZoneNodes(data, mapID, opts)
    opts = opts or {}
    local nodes = {}
    if type(data) ~= "table" or type(data.routes) ~= "table"
        or type(data.kinds) ~= "table" then
        return nodes
    end

    local function consider(route)
        local kind = data.kinds[route.k]
        if type(kind) ~= "table" or kind.p ~= "h" then return end
        if opts.herb and route.k ~= opts.herb then return end
        local band = Logic.band(opts.skill, kind.r)
        if opts.hideGrey and band == "grey" then return end
        if opts.hideRed and band == "red" then return end
        for _, pt in ipairs(Logic.decodePts(route.pts)) do
            nodes[#nodes + 1] = {
                name = route.k, x = pt.x, y = pt.y,
                band = band, respawn = route.rs,
            }
        end
    end

    local whole = {}
    for _, route in ipairs(data.routes) do
        if route.z == mapID and (route.c or 0) == 0 then
            whole[#whole + 1] = route
        end
    end
    local source = #whole > 0 and whole or data.routes
    for _, route in ipairs(source) do
        if route.z == mapID then consider(route) end
    end
    return nodes
end

--- Herb node names present in a zone, sorted. For filter cycling.
function Logic.zoneHerbs(data, mapID)
    local seen, out = {}, {}
    if type(data) ~= "table" or type(data.routes) ~= "table"
        or type(data.kinds) ~= "table" then
        return out
    end
    for _, route in ipairs(data.routes) do
        local kind = data.kinds[route.k]
        if route.z == mapID and type(kind) == "table" and kind.p == "h"
            and not seen[route.k] then
            seen[route.k] = true
            out[#out + 1] = route.k
        end
    end
    table.sort(out)
    return out
end

--- Is this node near a spot the player gathered recently?
-- gathers: array of { mapID=, x=, y=, t=epochSeconds } (own records).
-- Returns minutes-ago of the closest recent gather, or nil.
-- radius is in map-fraction units (0.006 = 0.6% of zone width).
function Logic.recentGatherMinutes(node, mapID, gathers, now, windowMinutes, radius)
    if type(gathers) ~= "table" then return nil end
    radius = radius or 0.006
    local best = nil
    for _, g in ipairs(gathers) do
        if g.mapID == mapID and g.t and now - g.t <= windowMinutes * 60 then
            local dx, dy = node.x - g.x, node.y - g.y
            if dx * dx + dy * dy <= radius * radius then
                local mins = (now - g.t) / 60
                if not best or mins < best then best = mins end
            end
        end
    end
    return best
end

--- Nearest node to a map position. Positions are map fractions.
-- Skips grey/red bands when skipBands is set. Returns node, distFraction.
function Logic.nearest(nodes, px, py, skipBands)
    local best, bestD2 = nil, nil
    for _, node in ipairs(nodes or {}) do
        if not (skipBands and (node.band == "grey" or node.band == "red")) then
            local dx, dy = node.x - px, node.y - py
            local d2 = dx * dx + dy * dy
            if not bestD2 or d2 < bestD2 then
                best, bestD2 = node, d2
            end
        end
    end
    if best then return best, math.sqrt(bestD2) end
    return nil, nil
end

return Logic
