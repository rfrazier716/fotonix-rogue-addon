-- FotonixGather 0.1.0
-- rfrazier716's herbalism spawn-point pins for WoW Forever.
--
-- Spawn data comes from the TrepDB addon (optional dependency, read-only,
-- never bundled here). A pin marks a spot where a herb CAN spawn; it is
-- not a guarantee the node is up right now. Addons cannot ask the game
-- where live nodes are, and since Nov 2026 Forever hides minimap node
-- identity from addons, so this never reads minimap dots.
--
-- Commands: /fg help

local ADDON, FG = ...
local Logic = FG.Logic

local SUPPORTED_SCHEMA = 1
local MAX_PINS = 500

local BAND_COLORS = {
    red     = { 1.0, 0.25, 0.25 },
    orange  = { 1.0, 0.55, 0.10 },
    yellow  = { 1.0, 0.95, 0.20 },
    green   = { 0.35, 0.95, 0.35 },
    grey    = { 0.65, 0.65, 0.65 },
    unknown = { 0.85, 0.85, 0.85 },
}

local defaults = {
    enabled = true,
    showWorld = true,
    showMinimap = true,
    showNearest = true,
    hideGrey = false,
    hideRed = true,
    herb = nil,          -- exact node-name filter, nil = all herbs
    dimMinutes = 15,     -- dim pins near a spot you gathered this recently
    gathers = {},        -- own records { mapID=, x=, y=, t= }
    minimapAngle = 215,  -- degrees around the minimap
}

local db
local trepStatus, trepData, trepVersion = "missing", nil, nil
local currentMapID, currentNodes = nil, {}
local worldPins, minimapPins = {}, {}
local nearestFrame, nearestText
local warned = false

local function print_(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff7fd67fFotonixGather|r: " .. msg)
end

----------------------------------------------------------------------
-- TrepDB loading (pattern from TrepDB docs/API.md section 5)
----------------------------------------------------------------------

local function validate(d)
    return type(d) == "table"
        and type(d.kinds) == "table"
        and type(d.routes) == "table"
end

local function loadTrepDB()
    local tdb = rawget(_G, "TrepDB")
    if type(tdb) ~= "table" then
        trepStatus = "missing"
    elseif type(tdb.schema) ~= "number" or type(tdb.Data) ~= "function" then
        trepStatus = "broken"
    elseif tdb.schema < SUPPORTED_SCHEMA then
        trepStatus = "old"
    elseif tdb.schema > SUPPORTED_SCHEMA then
        trepStatus = "new"
    else
        local ok, d = pcall(tdb.Data)
        if ok and validate(d) then
            trepStatus, trepData = "ok", d
            trepVersion = tdb.version
        else
            trepStatus = "broken"
        end
    end
    if trepStatus ~= "ok" and not warned then
        warned = true
        local msgs = {
            missing = "TrepDB not found. Install and enable TrepDB "
                .. "(CurseForge: TrepDB) to get herb spawn pins. "
                .. "Without it FotonixGather has no spawn data.",
            old = "your TrepDB is too old for FotonixGather. Update TrepDB.",
            new = "TrepDB data format is newer than FotonixGather understands. "
                .. "Update FotonixGather.",
            broken = "TrepDB data could not be read. Try updating TrepDB.",
        }
        print_(msgs[trepStatus] or msgs.broken)
    end
end

----------------------------------------------------------------------
-- Player state helpers (guarded: Forever API surface is not Classic's)
----------------------------------------------------------------------

local function herbalismSkill()
    -- Retail-style profession API.
    if GetProfessions and GetProfessionInfo then
        local profs = { GetProfessions() }
        for _, idx in ipairs(profs) do
            if idx then
                local name, _, rank = GetProfessionInfo(idx)
                if name and name:find("Herbalism") then return rank end
            end
        end
    end
    -- Classic-style skill lines.
    if GetNumSkillLines and GetSkillLineInfo then
        for i = 1, GetNumSkillLines() do
            local name, _, _, rank = GetSkillLineInfo(i)
            if name and name:find("Herbalism") then return rank end
        end
    end
    return nil
end

local function playerMapID()
    if C_Map and C_Map.GetBestMapForUnit then
        return C_Map.GetBestMapForUnit("player")
    end
    return nil
end

local function playerMapPos(mapID)
    if C_Map and C_Map.GetPlayerMapPosition and mapID then
        local pos = C_Map.GetPlayerMapPosition(mapID, "player")
        if pos then return pos.x, pos.y end
    end
    return nil, nil
end

-- Zone size in yards from TrepDB frames[uiMapID] =
-- { continent, left, right, top, bottom } (Era bounds, world yards).
local function zoneYards(mapID)
    local f = trepData and trepData.frames and trepData.frames[mapID]
    if type(f) == "table" and f[2] and f[3] and f[4] and f[5] then
        return math.abs(f[3] - f[2]), math.abs(f[5] - f[4])
    end
    return nil, nil
end

----------------------------------------------------------------------
-- Node cache
----------------------------------------------------------------------

local function refreshNodes()
    currentMapID = playerMapID()
    if trepStatus ~= "ok" or not currentMapID then
        currentNodes = {}
        return
    end
    currentNodes = Logic.collectZoneNodes(trepData, currentMapID, {
        skill = herbalismSkill(),
        hideGrey = db.hideGrey,
        hideRed = db.hideRed,
        herb = db.herb,
    })
end

----------------------------------------------------------------------
-- Pins
----------------------------------------------------------------------

local function makePin(parent, size)
    local pin = CreateFrame("Button", nil, parent)
    pin:SetSize(size, size)
    pin:SetFrameStrata("HIGH")
    local tex = pin:CreateTexture(nil, "OVERLAY")
    tex:SetAllPoints()
    tex:SetTexture("Interface\\Minimap\\Tracking\\Herbs")
    pin.tex = tex
    pin:SetScript("OnEnter", function(self)
        if not self.node then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.node.name)
        GameTooltip:AddLine("Band: " .. self.node.band
            .. " (your Herbalism skill)", 1, 1, 1)
        GameTooltip:AddLine("Possible spawn point; may not be up now.",
            0.8, 0.8, 0.8)
        if self.dimMinutesAgo then
            GameTooltip:AddLine(string.format(
                "You gathered near here %.0f min ago.", self.dimMinutesAgo),
                1, 0.8, 0.4)
        end
        GameTooltip:Show()
    end)
    pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
    pin:Hide()
    return pin
end

local function stylePin(pin, node, mapID)
    pin.node = node
    local c = BAND_COLORS[node.band] or BAND_COLORS.unknown
    pin.tex:SetVertexColor(c[1], c[2], c[3])
    pin.dimMinutesAgo = Logic.recentGatherMinutes(
        node, mapID, db.gathers, time(), db.dimMinutes)
    pin:SetAlpha(pin.dimMinutesAgo and 0.35 or 1)
end

local function worldMapCanvas()
    if not WorldMapFrame then return nil, nil end
    local mapID = nil
    if WorldMapFrame.GetMapID then
        local ok, id = pcall(WorldMapFrame.GetMapID, WorldMapFrame)
        if ok then mapID = id end
    end
    mapID = mapID or currentMapID
    local canvas = WorldMapFrame
    if WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.Child then
        canvas = WorldMapFrame.ScrollContainer.Child
    end
    return canvas, mapID
end

local function refreshWorldPins()
    for _, pin in ipairs(worldPins) do pin:Hide() end
    if not (db.enabled and db.showWorld) or trepStatus ~= "ok" then return end
    if not (WorldMapFrame and WorldMapFrame:IsShown()) then return end
    local canvas, mapID = worldMapCanvas()
    if not canvas or not mapID then return end
    local nodes = Logic.collectZoneNodes(trepData, mapID, {
        skill = herbalismSkill(),
        hideGrey = db.hideGrey, hideRed = db.hideRed, herb = db.herb,
    })
    local w, h = canvas:GetWidth(), canvas:GetHeight()
    if not w or w == 0 then return end
    for i, node in ipairs(nodes) do
        if i > MAX_PINS then break end
        local pin = worldPins[i]
        if not pin then
            pin = makePin(canvas, 14)
            worldPins[i] = pin
        end
        pin:SetParent(canvas)
        pin:ClearAllPoints()
        pin:SetPoint("CENTER", canvas, "TOPLEFT", node.x * w, -node.y * h)
        stylePin(pin, node, mapID)
        pin:Show()
    end
end

-- Minimap diameter in yards by zoom level (Classic values; approximate).
local MINIMAP_DIAMETER = {
    [0] = 466.7, [1] = 400, [2] = 333.3, [3] = 266.7, [4] = 200, [5] = 133.3,
}

local function refreshMinimapPins()
    for _, pin in ipairs(minimapPins) do pin:Hide() end
    if not (db.enabled and db.showMinimap) or trepStatus ~= "ok" then return end
    if not Minimap then return end
    local px, py = playerMapPos(currentMapID)
    if not px then return end
    local zoneW, zoneH = zoneYards(currentMapID)
    if not zoneW then return end -- no frame data (Forever-only zone): skip
    local diameter = MINIMAP_DIAMETER[Minimap:GetZoom()] or 400
    local radiusYards = diameter / 2
    local minimapRadius = Minimap:GetWidth() / 2
    local rotate = GetCVar and GetCVar("rotateMinimap") == "1"
    local facing = rotate and GetPlayerFacing and GetPlayerFacing() or 0
    local cosF, sinF = math.cos(facing), math.sin(facing)
    local shown = 0
    for _, node in ipairs(currentNodes) do
        -- East = +x on the map, north = -y. Convert to yards.
        local east = (node.x - px) * zoneW
        local north = (py - node.y) * zoneH
        local dist = math.sqrt(east * east + north * north)
        if dist <= radiusYards then
            shown = shown + 1
            if shown > MAX_PINS then break end
            local pin = minimapPins[shown]
            if not pin then
                pin = makePin(Minimap, 12)
                minimapPins[shown] = pin
            end
            local rx, ry = east, north
            if rotate then
                rx = east * cosF - north * sinF
                ry = east * sinF + north * cosF
            end
            local scale = minimapRadius / radiusYards
            pin:ClearAllPoints()
            pin:SetPoint("CENTER", Minimap, "CENTER", rx * scale, ry * scale)
            stylePin(pin, node, currentMapID)
            pin:Show()
        end
    end
end

----------------------------------------------------------------------
-- Nearest-node readout
----------------------------------------------------------------------

local function refreshNearest()
    if not nearestFrame then return end
    if not (db.enabled and db.showNearest) or trepStatus ~= "ok" then
        nearestFrame:Hide()
        return
    end
    local px, py = playerMapPos(currentMapID)
    if not px then nearestFrame:Hide() return end
    local node, distFrac = Logic.nearest(currentNodes, px, py, true)
    if not node then
        nearestText:SetText("FotonixGather: no useful herbs in this zone")
        nearestFrame:Show()
        return
    end
    local zoneW = zoneYards(currentMapID)
    local distText
    if zoneW then
        distText = string.format("~%.0f yd", distFrac * zoneW)
    else
        distText = string.format("%.1f%% of zone", distFrac * 100)
    end
    local dx, dy = node.x - px, py - node.y
    local compass = ""
    if math.abs(dx) > 0.001 or math.abs(dy) > 0.001 then
        local ns = dy > 0.001 and "N" or (dy < -0.001 and "S" or "")
        local ew = dx > 0.001 and "E" or (dx < -0.001 and "W" or "")
        compass = " " .. ns .. ew
    end
    nearestText:SetText(string.format("Nearest: %s (%s) %s%s",
        node.name, node.band, distText, compass))
    nearestFrame:Show()
end

local function refreshAll()
    refreshNodes()
    refreshWorldPins()
    refreshMinimapPins()
    refreshNearest()
end

----------------------------------------------------------------------
-- Learning own gathers
----------------------------------------------------------------------

local function recordGather()
    local mapID = playerMapID()
    local x, y = playerMapPos(mapID)
    if not (mapID and x) then return end
    db.gathers[#db.gathers + 1] = { mapID = mapID, x = x, y = y, t = time() }
    -- Keep the last 200 records; older ones stop mattering for dimming.
    while #db.gathers > 200 do table.remove(db.gathers, 1) end
end

----------------------------------------------------------------------
-- Minimap button
----------------------------------------------------------------------

local function createMinimapButton()
    if not Minimap then return end
    local btn = CreateFrame("Button", "FotonixGatherMinimapButton", Minimap)
    btn:SetSize(31, 31)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(8)
    local icon = btn:CreateTexture(nil, "BACKGROUND")
    icon:SetSize(20, 20)
    icon:SetPoint("CENTER")
    icon:SetTexture("Interface\\Minimap\\Tracking\\Herbs")
    local border = btn:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    local function place()
        local angle = math.rad(db.minimapAngle or 215)
        local r = Minimap:GetWidth() / 2 + 5
        btn:ClearAllPoints()
        btn:SetPoint("CENTER", Minimap, "CENTER",
            math.cos(angle) * r, math.sin(angle) * r)
    end
    place()
    btn:RegisterForDrag("LeftButton")
    btn:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            db.minimapAngle = math.deg(math.atan2(
                cy / scale - my, cx / scale - mx))
            place()
        end)
    end)
    btn:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
    end)
    btn:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            -- Cycle herb filter through this zone's herbs, then all.
            local herbs = Logic.zoneHerbs(trepData, currentMapID)
            local nextHerb = nil
            for i, name in ipairs(herbs) do
                if db.herb == name then nextHerb = herbs[i + 1] end
            end
            if not db.herb then nextHerb = herbs[1] end
            db.herb = nextHerb
            print_("herb filter: " .. (db.herb or "all herbs"))
        else
            db.enabled = not db.enabled
            print_(db.enabled and "pins on" or "pins off")
        end
        refreshAll()
    end)
    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("FotonixGather")
        GameTooltip:AddLine("Left-click: toggle pins", 1, 1, 1)
        GameTooltip:AddLine("Right-click: cycle herb filter", 1, 1, 1)
        GameTooltip:AddLine("Drag: move button", 1, 1, 1)
        GameTooltip:AddLine("Pins are possible spawns, not live nodes.",
            0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
end

----------------------------------------------------------------------
-- Slash commands
----------------------------------------------------------------------

local function status()
    print_(string.format(
        "TrepDB %s%s, Herbalism %s, zone nodes shown %d, filter %s, "
        .. "hideGrey %s, hideRed %s, dim %d min",
        trepStatus,
        trepVersion and (" v" .. trepVersion) or "",
        tostring(herbalismSkill() or "?"),
        #currentNodes,
        db.herb or "all herbs",
        tostring(db.hideGrey), tostring(db.hideRed), db.dimMinutes))
end

SLASH_FOTONIXGATHER1 = "/fg"
SLASH_FOTONIXGATHER2 = "/fotonixgather"
SlashCmdList["FOTONIXGATHER"] = function(msg)
    msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    local cmd, arg = msg:match("^(%S+)%s*(.-)$")
    cmd = cmd or "help"
    if cmd == "on" then db.enabled = true
    elseif cmd == "off" then db.enabled = false
    elseif cmd == "world" then db.showWorld = not db.showWorld
    elseif cmd == "minimap" then db.showMinimap = not db.showMinimap
    elseif cmd == "nearest" then db.showNearest = not db.showNearest
    elseif cmd == "grey" or cmd == "gray" then db.hideGrey = not db.hideGrey
    elseif cmd == "red" then db.hideRed = not db.hideRed
    elseif cmd == "herb" then
        if arg == "" or arg == "all" then
            db.herb = nil
        else
            -- Match case-insensitively against this zone's herbs.
            local found = nil
            for _, name in ipairs(Logic.zoneHerbs(trepData, currentMapID)) do
                if name:lower() == arg then found = name end
            end
            if found then db.herb = found
            else print_("no herb '" .. arg .. "' in this zone; "
                .. "filter unchanged") return end
        end
        print_("herb filter: " .. (db.herb or "all herbs"))
    elseif cmd == "dim" then
        local mins = tonumber(arg)
        if mins and mins >= 0 then db.dimMinutes = mins end
    elseif cmd == "mark" then
        recordGather()
        print_("marked this spot as gathered")
    elseif cmd == "clear" then
        db.gathers = {}
        print_("cleared gathered-spot records")
    elseif cmd == "status" then
        status()
        return
    else
        print_("commands: on | off | world | minimap | nearest | grey | red "
            .. "| herb <name|all> | dim <minutes> | mark | clear | status")
        print_("pins are possible spawn points, not guaranteed live nodes")
        return
    end
    refreshAll()
end

----------------------------------------------------------------------
-- Init / events
----------------------------------------------------------------------

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
frame:RegisterEvent("SKILL_LINES_CHANGED")
frame:RegisterEvent("CHAT_MSG_LOOT")

local throttle = 0
frame:SetScript("OnUpdate", function(_, elapsed)
    throttle = throttle + elapsed
    if throttle < 0.25 then return end
    throttle = 0
    if not db then return end
    local mapID = playerMapID()
    if mapID ~= currentMapID then refreshNodes() end
    refreshMinimapPins()
    refreshNearest()
    if WorldMapFrame and WorldMapFrame:IsShown() then
        refreshWorldPins()
    end
end)

frame:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        if ... ~= ADDON then return end
        FotonixGatherDB = FotonixGatherDB or {}
        db = FotonixGatherDB
        for k, v in pairs(defaults) do
            if db[k] == nil then db[k] = v end
        end
        loadTrepDB()
        nearestFrame = CreateFrame("Frame", "FotonixGatherNearest", UIParent)
        nearestFrame:SetSize(320, 20)
        nearestFrame:SetPoint("TOP", UIParent, "TOP", 0, -120)
        nearestFrame:SetMovable(true)
        nearestFrame:EnableMouse(true)
        nearestFrame:RegisterForDrag("LeftButton")
        nearestFrame:SetScript("OnDragStart", nearestFrame.StartMoving)
        nearestFrame:SetScript("OnDragStop", nearestFrame.StopMovingOrSizing)
        nearestText = nearestFrame:CreateFontString(nil, "OVERLAY",
            "GameFontNormal")
        nearestText:SetAllPoints()
        nearestText:SetJustifyH("CENTER")
        createMinimapButton()
        refreshAll()
    elseif not db then
        return
    elseif event == "CHAT_MSG_LOOT" then
        -- Learn spots where we actually gathered a known herb node item.
        local msg = ...
        local itemName = msg and msg:match("%[(.-)%]")
        if itemName and trepData and trepData.kinds
            and trepData.kinds[itemName]
            and trepData.kinds[itemName].p == "h" then
            recordGather()
            refreshAll()
        end
    else
        refreshAll()
    end
end)
