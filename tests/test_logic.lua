-- Unit tests for FotonixGather/Logic.lua. Run outside the game:
--   lua5.1 tests/test_logic.lua
-- Exits nonzero on the first failure count > 0.

local FG = {}
local chunk = assert(loadfile("FotonixGather/Logic.lua"))
-- Logic.lua expects (addonName, addonTable) varargs like WoW passes.
chunk("FotonixGather", FG)
local Logic = FG.Logic
assert(Logic, "Logic table missing")

local failures = 0
local function eq(got, want, label)
    if got ~= want then
        failures = failures + 1
        print(string.format("FAIL %s: got %s want %s",
            label, tostring(got), tostring(want)))
    end
end

-- Skill bands: r = {orange, yellow, green, grey}
local r = { 70, 95, 120, 170 } -- e.g. Briarthorn-shaped thresholds
eq(Logic.band(69, r), "red", "band below orange")
eq(Logic.band(70, r), "orange", "band at orange")
eq(Logic.band(94, r), "orange", "band orange top")
eq(Logic.band(95, r), "yellow", "band at yellow")
eq(Logic.band(119, r), "yellow", "band yellow top")
eq(Logic.band(120, r), "green", "band at green")
eq(Logic.band(169, r), "green", "band green top")
eq(Logic.band(170, r), "grey", "band at grey")
eq(Logic.band(300, r), "grey", "band grey top")
eq(Logic.band(100, nil), "unknown", "band nil thresholds")
eq(Logic.band(nil, r), "unknown", "band nil skill")

-- pts decoding: tenths of a map percent, 6 digits per point
local pts = Logic.decodePts("461500" .. "000999" .. "999001")
eq(#pts, 3, "decode count")
eq(pts[1].x, 0.461, "decode x1")
eq(pts[1].y, 0.500, "decode y1")
eq(pts[2].x, 0, "decode x2")
eq(pts[2].y, 0.999, "decode y2 (999 tenths = 99.9%, max encodable)")
eq(#Logic.decodePts(""), 0, "decode empty")
eq(#Logic.decodePts(nil), 0, "decode nil")
eq(#Logic.decodePts("12345"), 0, "decode truncated")

-- Zone collection with a fake TrepDB-shaped dataset
local data = {
    kinds = {
        Briarthorn = { p = "h", r = { 70, 95, 120, 170 }, n = 3 },
        Bruiseweed = { p = "h", r = { 100, 125, 150, 200 }, n = 1 },
        ["Copper Vein"] = { p = "m", r = { 1, 25, 50, 100 }, n = 1 },
        Mystery = { p = "h", n = 1 }, -- no thresholds
    },
    routes = {
        { k = "Briarthorn", z = 1411, c = 0, rs = 300,
          pts = "100200" .. "300400" },
        -- sub-area loop repeating a point: must not double-count
        { k = "Briarthorn", z = 1411, c = 1, rs = 300, pts = "100200" },
        { k = "Bruiseweed", z = 1411, c = 0, rs = 300, pts = "500600" },
        { k = "Copper Vein", z = 1411, c = 0, rs = 300, pts = "700800" },
        { k = "Mystery", z = 1411, c = 0, pts = "900100" },
        { k = "Briarthorn", z = 9999, c = 0, pts = "111222" },
    },
}

local nodes = Logic.collectZoneNodes(data, 1411, { skill = 80 })
eq(#nodes, 4, "collect all herbs, no ore, no sub-loop dupes")
eq(nodes[1].band, "orange", "briarthorn band at 80")
eq(nodes[3].band, "red", "bruiseweed band at 80")

nodes = Logic.collectZoneNodes(data, 1411,
    { skill = 80, hideRed = true })
eq(#nodes, 3, "hideRed drops bruiseweed")

nodes = Logic.collectZoneNodes(data, 1411,
    { skill = 175, hideGrey = true })
eq(#nodes, 2, "hideGrey drops grey briarthorn, keeps green bruiseweed + unknown")

nodes = Logic.collectZoneNodes(data, 1411,
    { skill = 80, herb = "Bruiseweed" })
eq(#nodes, 1, "herb filter")
eq(nodes[1].name, "Bruiseweed", "herb filter name")

eq(#Logic.collectZoneNodes(nil, 1411, {}), 0, "collect nil data")
eq(#Logic.collectZoneNodes(data, 4242, { skill = 80 }), 0, "collect empty zone")

local herbs = Logic.zoneHerbs(data, 1411)
eq(table.concat(herbs, ","), "Briarthorn,Bruiseweed,Mystery", "zone herbs")

-- Recent-gather dimming
local node = { name = "Briarthorn", x = 0.100, y = 0.200, band = "orange" }
local gathers = {
    { mapID = 1411, x = 0.101, y = 0.200, t = 1000 },
    { mapID = 1411, x = 0.900, y = 0.900, t = 1000 },
    { mapID = 9999, x = 0.100, y = 0.200, t = 1000 },
}
eq(Logic.recentGatherMinutes(node, 1411, gathers, 1000 + 600, 15), 10,
    "recent gather minutes")
eq(Logic.recentGatherMinutes(node, 1411, gathers, 1000 + 3600, 15), nil,
    "gather outside window")
eq(Logic.recentGatherMinutes(node, 1411, {}, 1000, 15), nil, "no gathers")

-- Nearest
local near = {
    { name = "Far", x = 0.9, y = 0.9, band = "orange" },
    { name = "Near", x = 0.11, y = 0.10, band = "yellow" },
    { name = "GreyNear", x = 0.101, y = 0.10, band = "grey" },
}
local best = Logic.nearest(near, 0.10, 0.10, true)
eq(best.name, "Near", "nearest skips grey")
best = Logic.nearest(near, 0.10, 0.10, false)
eq(best.name, "GreyNear", "nearest includes grey when allowed")
eq(Logic.nearest({}, 0, 0, true), nil, "nearest empty")

if failures > 0 then
    print(failures .. " failure(s)")
    os.exit(1)
end
print("all tests passed")
