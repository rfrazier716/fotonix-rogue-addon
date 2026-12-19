-- FotonixRogue 0.3.1
-- rfrazier716's custom Combat Rogue alerts:
--  1. Interrupt window: watches target/focus casts, shows a cast bar with a
--     tick marking the late-interrupt window, flashes, and recommends Kick,
--     Gouge, Kidney Shot, or Blind based on cooldowns/energy/range/combo.
--  2. Riposte: flashes when Riposte becomes usable after a parry.
-- It only displays information. It never casts anything for you.
-- Tip: Riposte is off the GCD, so macroing /cast Riposte above
-- /cast Sinister Strike fires it automatically; this alert is the backup.

local ADDON = "FotonixRogue"

local defaults = {
    scale = 1.0,
    sound = true,
    locked = false,
    -- Kick in the last this-many seconds of the cast (capped at 30% of cast time).
    window = 0.6,
}

-- Rogue counters, in preference order. Energy costs are Classic values;
-- Forever may differ, edit here if so.
local COUNTERS = {
    { id = 1766, name = "Kick",        energy = 25, label = "KICK" },
    { id = 1776, name = "Gouge",       energy = 45, label = "GOUGE" },
    { id = 408,  name = "Kidney Shot", energy = 25, label = "KIDNEY", needsCombo = true },
    { id = 2094, name = "Blind",       energy = 30, label = "BLIND",  minLevel = 34 },
}

local db
local frame, bg, bar, tick, label, sublabel
local currentCastID, soundedFor

----------------------------------------------------------------------
-- API compatibility shims (Classic Era vs retail-based clients)
----------------------------------------------------------------------

local function spellCooldown(spellID)
    if C_Spell and C_Spell.GetSpellCooldown then
        local info = C_Spell.GetSpellCooldown(spellID)
        if info then return info.startTime, info.duration end
        return 0, 0
    end
    local start, duration = GetSpellCooldown(spellID)
    return start or 0, duration or 0
end

local function spellKnown(spellID)
    if C_Spell and C_Spell.IsSpellKnown then
        return C_Spell.IsSpellKnown(spellID)
    end
    if IsPlayerSpell then return IsPlayerSpell(spellID) end
    return true
end

local function spellInRange(spellID, unit)
    if C_Spell and C_Spell.IsSpellInRange then
        return C_Spell.IsSpellInRange(spellID, unit)
    end
    if IsSpellInRange then return IsSpellInRange(spellID, unit) end
    return nil
end

local function energy()
    return UnitPower("player", 3) or 0 -- 3 = Energy
end

local function comboPoints()
    if UnitPower then
        local cp = UnitPower("player", 4) -- 4 = Combo Points on newer clients
        if cp and cp > 0 then return cp end
    end
    if GetComboPoints then return GetComboPoints("player", "target") or 0 end
    return 0
end

----------------------------------------------------------------------
-- Recommendation logic
----------------------------------------------------------------------

local function recommend(unit, notInterruptible)
    if notInterruptible then
        return "UNINTERRUPTIBLE", "Kick will not stop this cast", 0.6, 0.6, 0.6
    end

    local now = GetTime()
    local waitingOn, waitingFor

    for _, c in ipairs(COUNTERS) do
        if spellKnown(c.id) and (not c.minLevel or UnitLevel("player") >= c.minLevel) then
            local start, duration = spellCooldown(c.id)
            local cdLeft = (start + duration) - now
            local inRange = spellInRange(c.id, unit)
            local hasEnergy = energy() >= c.energy
            local hasCombo = (not c.needsCombo) or comboPoints() > 0

            if cdLeft <= 0 and hasEnergy and hasCombo then
                if inRange == false then
                    return "GET IN RANGE", c.name .. " is ready but you are too far", 1, 0.6, 0.1
                end
                local note = c.name .. " ready"
                if c.name == "Gouge" then
                    note = "Gouge ready (breaks on damage, incl. poison ticks)"
                end
                return c.label, note, 1, 0.15, 0.15
            end

            if not waitingOn and cdLeft > 0 then
                waitingOn, waitingFor = c.name, cdLeft
            end
        end
    end

    if waitingOn then
        return "WAIT", string.format("%s in %.1fs", waitingOn, waitingFor), 1, 0.8, 0.2
    end
    return "NO COUNTER", "Nothing ready: check energy and combo points", 0.8, 0.8, 0.8
end

----------------------------------------------------------------------
-- Cast detection
----------------------------------------------------------------------

local function getCast(unit)
    local name, _, _, startMS, endMS, _, castID, notInterruptible = UnitCastingInfo(unit)
    if name then
        return name, startMS / 1000, endMS / 1000, castID, notInterruptible
    end
    name, _, _, startMS, endMS, _, notInterruptible = UnitChannelInfo(unit)
    if name then
        return name, startMS / 1000, endMS / 1000, "channel:" .. name, notInterruptible
    end
    return nil
end

local function findCast()
    if UnitExists("target") and UnitCanAttack("player", "target") then
        local name, s, e, id, ni = getCast("target")
        if name then return "target", name, s, e, id, ni end
    end
    if UnitExists("focus") and UnitCanAttack("player", "focus") then
        local name, s, e, id, ni = getCast("focus")
        if name then return "focus", name, s, e, id, ni end
    end
    return nil
end

----------------------------------------------------------------------
-- UI
----------------------------------------------------------------------

local function buildUI()
    frame = CreateFrame("Frame", "FotonixRogueFrame", UIParent)
    frame:SetSize(320, 74)
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 140)
    frame:SetScale(db.scale)
    frame:SetMovable(true)
    frame:EnableMouse(not db.locked)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self)
        if not db.locked then self:StartMoving() end
    end)
    frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    frame:Hide()

    bg = frame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0, 0, 0.55)

    label = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    label:SetPoint("TOP", frame, "TOP", 0, -6)
    label:SetText("KICK")

    sublabel = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    sublabel:SetPoint("TOP", label, "BOTTOM", 0, -2)
    sublabel:SetText("")

    local barBg = frame:CreateTexture(nil, "ARTWORK")
    barBg:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 10, 10)
    barBg:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -10, 10)
    barBg:SetHeight(14)
    barBg:SetColorTexture(0.15, 0.15, 0.15, 0.9)

    bar = frame:CreateTexture(nil, "OVERLAY")
    bar:SetPoint("BOTTOMLEFT", barBg, "BOTTOMLEFT", 0, 0)
    bar:SetHeight(14)
    bar:SetColorTexture(1, 0.7, 0.1, 1)

    tick = frame:CreateTexture(nil, "OVERLAY")
    tick:SetSize(3, 20)
    tick:SetColorTexture(1, 1, 1, 1)
    frame.barBg = barBg
end

local testUntil = 0

local function onUpdate()
    local now = GetTime()
    local unit, name, startT, endT, castID, notInterruptible

    if now < testUntil then
        unit, name = "target", "Test Cast"
        startT, endT, castID, notInterruptible = testUntil - 2.5, testUntil, "test", false
    else
        unit, name, startT, endT, castID, notInterruptible = findCast()
    end

    if not name then
        frame:Hide()
        frame:SetScript("OnUpdate", nil) -- back to sleep until an event wakes us
        currentCastID, soundedFor = nil, nil
        return
    end

    local duration = math.max(endT - startT, 0.01)
    local remaining = endT - now
    if remaining <= 0 then
        frame:Hide()
        frame:SetScript("OnUpdate", nil)
        return
    end

    local window = math.min(db.window, duration * 0.3)
    local inWindow = remaining <= window
    local frac = math.min(math.max((now - startT) / duration, 0), 1)

    frame:Show()

    local text, note, r, g, b = recommend(unit, notInterruptible)
    if not inWindow and not notInterruptible then
        -- Before the window: show the plan, but tell the player to hold.
        -- Kicking early is how you get fake-cast baited.
        label:SetText(text .. "?")
        sublabel:SetText(string.format("%s: hold... %.1fs", name, remaining))
        label:SetTextColor(1, 0.85, 0.3)
        bg:SetColorTexture(0, 0, 0, 0.55)
        frame:SetScale(db.scale)
    else
        label:SetText(text .. "!")
        sublabel:SetText(string.format("%s: %s (%.1fs)", name, note, remaining))
        -- Flash: alternate bright red / white, pulse scale, faster as it ends.
        local rate = remaining < 0.3 and 18 or 10
        local phase = math.floor(now * rate) % 2
        if phase == 0 then
            label:SetTextColor(1, 0.1, 0.1)
            bg:SetColorTexture(0.55, 0, 0, 0.75)
        else
            label:SetTextColor(1, 1, 1)
            bg:SetColorTexture(0.9, 0.1, 0.1, 0.85)
        end
        frame:SetScale(db.scale * (1 + 0.06 * math.sin(now * rate)))
        if db.sound and soundedFor ~= castID then
            soundedFor = castID
            if PlaySound then PlaySound(8959) end -- raid warning sound
        end
    end

    local width = frame.barBg:GetWidth()
    bar:SetWidth(math.max(width * frac, 1))
    bar:SetColorTexture(inWindow and 1 or 1, inWindow and 0.15 or 0.7, 0.1, 1)

    local tickFrac = 1 - (window / duration)
    tick:ClearAllPoints()
    tick:SetPoint("BOTTOMLEFT", frame.barBg, "BOTTOMLEFT", width * tickFrac - 1, -3)

    currentCastID = castID
end

----------------------------------------------------------------------
-- Riposte alert
----------------------------------------------------------------------

local RIPOSTE_ID = 14251
local riposteFrame, riposteLabel, riposteSub, riposteBg
local riposteSince, riposteSounded
local riposteTestUntil = 0
-- IsUsableSpell's second return only says "not enough resource"; it does
-- not prove Riposte procced. Track the parry itself via the combat log so
-- the dim "procced but short on energy" state cannot false-fire whenever
-- energy dips under 10 in combat. Riposte stays usable ~5s after a parry.
local riposteProcUntil = 0

local function spellUsable(spellID)
    if C_Spell and C_Spell.IsSpellUsable then
        return C_Spell.IsSpellUsable(spellID)
    end
    if IsUsableSpell then return IsUsableSpell(spellID) end
    return false, false
end

local function buildRiposteUI()
    riposteFrame = CreateFrame("Frame", "FotonixRogueRiposteFrame", UIParent)
    riposteFrame:SetSize(300, 64)
    riposteFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    riposteFrame:SetScale(db.scale)
    riposteFrame:SetMovable(true)
    riposteFrame:EnableMouse(not db.locked)
    riposteFrame:RegisterForDrag("LeftButton")
    riposteFrame:SetScript("OnDragStart", function(self)
        if not db.locked then self:StartMoving() end
    end)
    riposteFrame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    riposteFrame:Hide()

    riposteBg = riposteFrame:CreateTexture(nil, "BACKGROUND")
    riposteBg:SetAllPoints()
    riposteBg:SetColorTexture(0, 0.4, 0, 0.7)

    riposteLabel = riposteFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    riposteLabel:SetPoint("TOP", riposteFrame, "TOP", 0, -6)
    riposteLabel:SetText("RIPOSTE!")

    riposteSub = riposteFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    riposteSub:SetPoint("TOP", riposteLabel, "BOTTOM", 0, -2)
    riposteSub:SetText("150% weapon damage, disarms 6s, off GCD")
end

local riposteElapsed = 0
local function riposteOnUpdate(_, dt)
    riposteElapsed = riposteElapsed + dt
    if riposteElapsed < 0.05 then return end -- 20Hz is plenty for a proc
    riposteElapsed = 0

    local now = GetTime()
    local testing = now < riposteTestUntil
    local usable, noEnergy = false, false
    if testing then
        usable = true
    elseif spellKnown(RIPOSTE_ID) and UnitAffectingCombat("player") then
        usable, noEnergy = spellUsable(RIPOSTE_ID)
        -- IsUsableSpell can report usable during cooldown on some clients;
        -- gate on the actual cooldown too.
        local start, duration = spellCooldown(RIPOSTE_ID)
        if start + duration - now > 0.05 then usable = false end
    end

    if usable then
        if not riposteSince then
            riposteSince = now
            riposteSounded = false
        end
        riposteFrame:Show()
        local phase = math.floor(now * 10) % 2
        if phase == 0 then
            riposteLabel:SetTextColor(0.3, 1, 0.3)
            riposteBg:SetColorTexture(0, 0.45, 0, 0.75)
        else
            riposteLabel:SetTextColor(1, 1, 1)
            riposteBg:SetColorTexture(0.1, 0.7, 0.1, 0.85)
        end
        riposteFrame:SetScale(db.scale * (1 + 0.05 * math.sin(now * 10)))
        if db.sound and not riposteSounded then
            riposteSounded = true
            if PlaySound then PlaySound(8959) end
        end
    elseif noEnergy and now < riposteProcUntil and spellKnown(RIPOSTE_ID)
        and UnitAffectingCombat("player") then
        -- Parried within the proc window, but short on the 10 energy, and
        -- Riposte is not on cooldown (i.e. not already spent). Show dim.
        local start, duration = spellCooldown(RIPOSTE_ID)
        if start + duration - now > 0.05 then
            riposteFrame:Hide()
            riposteSince = nil
            return
        end
        riposteFrame:Show()
        riposteLabel:SetTextColor(0.7, 0.7, 0.7)
        riposteBg:SetColorTexture(0, 0, 0, 0.55)
        riposteSub:SetText("Riposte procced: need 10 energy")
        riposteFrame:SetScale(db.scale)
    else
        riposteFrame:Hide()
        riposteSince = nil
        riposteSub:SetText("150% weapon damage, disarms 6s, off GCD")
        if not UnitAffectingCombat("player") and not testing then
            riposteFrame:SetScript("OnUpdate", nil) -- sleep out of combat
        end
    end
end

local function wakeRiposte()
    if riposteFrame and not riposteFrame:GetScript("OnUpdate") then
        riposteFrame:SetScript("OnUpdate", riposteOnUpdate)
    end
end

local function onCombatLog()
    if not CombatLogGetCurrentEventInfo then return end
    local _, subevent, _, _, _, _, _, destGUID, _, _, _, a, b, c =
        CombatLogGetCurrentEventInfo()
    if destGUID ~= UnitGUID("player") then return end
    -- SWING_MISSED: a = missType. SPELL/RANGE_MISSED: a/b/c = spell id,
    -- name, school, and missType follows, so re-read that position.
    local missType
    if subevent == "SWING_MISSED" then
        missType = a
    elseif subevent == "SPELL_MISSED" or subevent == "RANGE_MISSED" then
        missType = select(15, CombatLogGetCurrentEventInfo())
    else
        return
    end
    if missType == "PARRY" then
        riposteProcUntil = GetTime() + 5
        wakeRiposte()
    end
end

----------------------------------------------------------------------
-- Init and slash commands
----------------------------------------------------------------------

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(_, _, loadedAddon)
    if loadedAddon ~= ADDON then return end
    FotonixRogueDB = FotonixRogueDB or {}
    db = FotonixRogueDB
    for k, v in pairs(defaults) do
        if db[k] == nil then db[k] = v end
    end
    buildUI()
    buildRiposteUI()
    riposteFrame:RegisterEvent("PLAYER_REGEN_DISABLED") -- entered combat
    riposteFrame:RegisterEvent("PLAYER_REGEN_ENABLED") -- left combat
    -- Combat-log parry tracking is registered only in combat, so idle
    -- cost stays zero; in combat it is one GUID compare per log event.
    riposteFrame:SetScript("OnEvent", function(self, event)
        if event == "COMBAT_LOG_EVENT_UNFILTERED" then
            onCombatLog()
        elseif event == "PLAYER_REGEN_DISABLED" then
            self:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
            wakeRiposte()
        else -- PLAYER_REGEN_ENABLED
            self:UnregisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
            riposteProcUntil = 0
        end
    end)
    if UnitAffectingCombat("player") then
        riposteFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
        wakeRiposte()
    end

    -- Event-driven wake-up: OnUpdate only runs while a cast is actually in
    -- progress. Idle cost is zero; during a cast we poll per frame because
    -- the flash timing is the whole point.
    local function wake()
        if not frame:GetScript("OnUpdate") then
            frame:SetScript("OnUpdate", onUpdate)
        end
    end
    frame.wake = wake

    for _, unit in ipairs({ "target", "focus" }) do
        frame:RegisterUnitEvent("UNIT_SPELLCAST_START", unit)
        frame:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_START", unit)
        frame:RegisterUnitEvent("UNIT_SPELLCAST_STOP", unit)
        frame:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_STOP", unit)
        frame:RegisterUnitEvent("UNIT_SPELLCAST_FAILED", unit)
        frame:RegisterUnitEvent("UNIT_SPELLCAST_INTERRUPTED", unit)
        frame:RegisterUnitEvent("UNIT_SPELLCAST_DELAYED", unit)
    end
    frame:RegisterEvent("PLAYER_TARGET_CHANGED")
    frame:RegisterEvent("PLAYER_FOCUS_CHANGED")
    frame:SetScript("OnEvent", wake)

    print("|cff33ff99FotonixRogue|r loaded. /fr test, /fr lock, /fr scale 1.2, /fr sound, /fr window 0.6")
end)

SLASH_FOTONIXROGUE1 = "/fr"
SLASH_FOTONIXROGUE2 = "/fotonixrogue"
SlashCmdList["FOTONIXROGUE"] = function(msg)
    if not db then return end
    local cmd, arg = msg:match("^(%S*)%s*(.-)$")
    cmd = (cmd or ""):lower()

    if cmd == "test" then
        testUntil = GetTime() + 2.5
        riposteTestUntil = GetTime() + 2.5
        if frame.wake then frame.wake() end
        wakeRiposte()
    elseif cmd == "lock" then
        db.locked = not db.locked
        frame:EnableMouse(not db.locked)
        riposteFrame:EnableMouse(not db.locked)
        print("FotonixRogue " .. (db.locked and "locked." or "unlocked: drag to move."))
    elseif cmd == "scale" then
        local s = tonumber(arg)
        if s and s >= 0.5 and s <= 3 then
            db.scale = s
            frame:SetScale(s)
            riposteFrame:SetScale(s)
            print("FotonixRogue scale " .. s)
        else
            print("Usage: /fr scale 0.5 to 3")
        end
    elseif cmd == "sound" then
        db.sound = not db.sound
        print("FotonixRogue sound " .. (db.sound and "on." or "off."))
    elseif cmd == "window" then
        local w = tonumber(arg)
        if w and w >= 0.2 and w <= 1.5 then
            db.window = w
            print("FotonixRogue interrupt window: last " .. w .. "s of the cast.")
        else
            print("Usage: /fr window 0.2 to 1.5 (seconds before cast ends)")
        end
    else
        print("FotonixRogue: /fr test | lock | scale <n> | sound | window <seconds>")
    end
end
