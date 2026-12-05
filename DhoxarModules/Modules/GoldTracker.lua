-- Module: Gold Tracker
--
-- A small text on the screen with the gold made (or lost) this session and
-- the gold per hour, e.g. "+12g 30s  5g/h". Hovering it shows the session's
-- time, start and current gold, and what came in and went out by source:
-- loot, quests, vendors, mail and auction house, trade, and everything else.
--
-- A session starts at login and carries on through /reload. With "Keep the
-- session until reset" it also carries on across logouts. Sessions are kept
-- per character. The gold per hour counts only time played.
--
-- The source of a money change is read from what is open when it happens
-- (merchant, mailbox, auction house, trade, quest reward, loot window) or
-- what just closed. A change with no source is looked at again a second
-- later, since the loot chat line can come after the money.

local _, ns = ...

local SafeCall = ns.Util.SafeCall
local IsSecret = ns.Util.IsSecret
local Money = ns.Util.FormatMoney

local M = ns:RegisterModule({
    key = "GoldTracker",
    title = "Gold Tracker",
    description = "Shows the gold you made this session and your gold per hour, with a breakdown by source when you hover it.",
    aliases = { "gold", "goldtracker" },
    defaults = { showPerHour = true, fontSize = 14, position = {}, keepSession = false, sessions = {} },
})

local TAG = "|cffc8aa88Gold Tracker|r: "
local UPDATE_INTERVAL = 1
local FONT_SIZES = { 10, 12, 14, 16, 18, 22 }
local DEFAULT_POSITION = { "TOP", "TOP", 0, -28 }
local RELOAD_WINDOW = 300 -- seconds: back this soon after leaving, the session carries on
local RECENT = 2          -- seconds a closed window still counts as the source
local MIN_RATE_TIME = 60  -- seconds played before the gold per hour shows

local SOURCES = {
    { key = "loot", label = "Loot" },
    { key = "quest", label = "Quests" },
    { key = "vendor", label = "Vendors and repairs" },
    { key = "mail", label = "Mail and auction house" },
    { key = "trade", label = "Trade" },
    { key = "other", label = "Other" },
}

local GREEN, RED, GREY = "|cff40ff40", "|cffff5050", "|cff999999"

---------------------------------------------------------------------------
-- Session
---------------------------------------------------------------------------

local session      -- the character's session table in M.db.sessions
local lastMoney    -- the money at the last change

local function ReadMoney()
    local m = SafeCall(GetMoney)
    if IsSecret(m) then return nil end
    return tonumber(m)
end

local function CharKey()
    local name = SafeCall(UnitName, "player")
    local realm = SafeCall(GetRealmName)
    if IsSecret(name) or IsSecret(realm) then return nil end
    return ("%s-%s"):format(tostring(name), tostring(realm))
end

local function NewSession()
    local money = ReadMoney() or 0
    local s = { startMoney = money, played = 0, income = {}, spent = {}, lastSeen = time() }
    local key = CharKey()
    if key then M.db.sessions[key] = s end
    lastMoney = money
    return s
end

-- The saved session if it carries on (a /reload, a quick relog, or kept
-- until reset), otherwise a new one.
local function LoadSession()
    if type(M.db.sessions) ~= "table" then M.db.sessions = {} end
    local key = CharKey()
    local s = key and M.db.sessions[key]
    if type(s) == "table" and tonumber(s.startMoney)
        and (M.db.keepSession or time() - (tonumber(s.lastSeen) or 0) <= RELOAD_WINDOW) then
        s.income, s.spent = s.income or {}, s.spent or {}
        s.played = tonumber(s.played) or 0
        lastMoney = ReadMoney()
        return s
    end
    return NewSession()
end

local function Net()
    local now = ReadMoney()
    if not session or not now then return nil end
    return now - session.startMoney
end

local function Book(source, amount)
    local t = amount > 0 and session.income or session.spent
    t[source] = (t[source] or 0) + math.abs(amount)
end

---------------------------------------------------------------------------
-- Where money comes from
---------------------------------------------------------------------------

local open = {}    -- source -> true while its window is open
local closed = {}  -- source -> GetTime() when its window closed

local function Recent(source)
    return open[source] or (closed[source] and GetTime() - closed[source] <= RECENT)
end

-- In order: the more specific places first.
local function CurrentSource()
    for _, key in ipairs({ "trade", "mail", "vendor", "quest", "loot" }) do
        if Recent(key) then return key end
    end
    return "other"
end

local function Open(source) open[source] = true end
local function Close(source)
    open[source] = nil
    closed[source] = GetTime()
end

local WINDOW_EVENTS = {
    MERCHANT_SHOW = { "vendor", true }, MERCHANT_CLOSED = { "vendor", false },
    MAIL_SHOW = { "mail", true }, MAIL_CLOSED = { "mail", false },
    AUCTION_HOUSE_SHOW = { "mail", true }, AUCTION_HOUSE_CLOSED = { "mail", false },
    TRADE_SHOW = { "trade", true }, TRADE_CLOSED = { "trade", false },
    QUEST_COMPLETE = { "quest", true }, QUEST_FINISHED = { "quest", false },
    LOOT_OPENED = { "loot", true }, LOOT_CLOSED = { "loot", false },
}

---------------------------------------------------------------------------
-- Display
---------------------------------------------------------------------------

local frame, text
local unlocked = false

local function Signed(amount)
    if amount > 0 then return GREEN .. "+|r" .. Money(amount) end
    if amount < 0 then return RED .. "-|r" .. Money(amount) end
    return Money(0)
end

local function PerHour()
    if not session or session.played < MIN_RATE_TIME then return nil end
    local net = Net()
    return net and math.floor(net * 3600 / session.played)
end

local function FormatDuration(seconds)
    seconds = math.floor(seconds)
    local h, m = math.floor(seconds / 3600), math.floor(seconds / 60) % 60
    if h > 0 then return ("%dh %02dm"):format(h, m) end
    return ("%dm %02ds"):format(m, seconds % 60)
end

local function ApplyPosition()
    local saved = M.db.position
    frame:ClearAllPoints()
    if type(saved) == "table" and saved.point then
        frame:SetPoint(saved.point, UIParent, saved.relativePoint, saved.x, saved.y)
    else
        local d = DEFAULT_POSITION
        frame:SetPoint(d[1], UIParent, d[2], d[3], d[4])
    end
end

local function ApplyFont()
    local file = (GameFontHighlight and GameFontHighlight:GetFont()) or STANDARD_TEXT_FONT
    text:SetFont(file, M.db.fontSize or 14, "OUTLINE")
end

local function Update()
    if not frame then return end
    local net = Net()
    local s = net and Signed(net) or "--"
    if M.db.showPerHour then
        local rate = PerHour()
        s = s .. "  " .. GREY .. (rate and ((rate < 0 and "-" or "") .. Money(rate) .. "/h") or "--/h") .. "|r"
    end
    text:SetText(s)
    frame:SetSize(math.max(text:GetStringWidth() + 12, 40), text:GetStringHeight() + 8)
end

local function ShowTooltip(self)
    if not session then return end
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Gold this session")
    local now = ReadMoney()
    GameTooltip:AddDoubleLine("Time played", FormatDuration(session.played), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine("Started with", Money(session.startMoney), 0.8, 0.8, 0.8, 1, 1, 1)
    if now then GameTooltip:AddDoubleLine("Now", Money(now), 0.8, 0.8, 0.8, 1, 1, 1) end
    local net, rate = Net(), PerHour()
    if net then GameTooltip:AddDoubleLine("Net", Signed(net), 0.8, 0.8, 0.8, 1, 1, 1) end
    GameTooltip:AddDoubleLine("Per hour", rate and ((rate < 0 and "-" or "") .. Money(rate)) or "after a minute",
        0.8, 0.8, 0.8, 1, 1, 1)

    local any = false
    for _, src in ipairs(SOURCES) do
        local inc, out = session.income[src.key] or 0, session.spent[src.key] or 0
        if inc > 0 or out > 0 then
            if not any then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("By source")
                any = true
            end
            local parts = {}
            if inc > 0 then parts[#parts + 1] = GREEN .. "+|r" .. Money(inc) end
            if out > 0 then parts[#parts + 1] = RED .. "-|r" .. Money(out) end
            GameTooltip:AddDoubleLine(src.label, table.concat(parts, "  "), 0.8, 0.8, 0.8, 1, 1, 1)
        end
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Reset the session on the module's page (/dhoxar).", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
end

local function CreateDisplay()
    frame = CreateFrame("Frame", "DhoxarModulesGoldTracker", UIParent)
    frame:SetFrameStrata("HIGH")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true) -- for the hover breakdown
    frame:RegisterForDrag("LeftButton")
    frame:Hide()

    -- Only shown while unlocked, to show what can be dragged.
    frame.bg = frame:CreateTexture(nil, "BACKGROUND")
    frame.bg:SetAllPoints(frame)
    frame.bg:SetColorTexture(0.08, 0.26, 0.5, 0.6)
    frame.bg:Hide()

    text = frame:CreateFontString(nil, "OVERLAY")
    text:SetPoint("CENTER", frame, "CENTER", 0, 0)
    text:SetTextColor(1, 1, 1)

    frame:SetScript("OnEnter", ShowTooltip)
    frame:SetScript("OnLeave", GameTooltip_Hide)
    frame:SetScript("OnDragStart", function(self)
        if unlocked then self:StartMoving() end
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        M.db.position = { point = p, relativePoint = rp, x = x, y = y }
    end)

    local elapsed = 0
    frame:SetScript("OnUpdate", function(_, dt)
        if session then session.played = session.played + dt end
        elapsed = elapsed + dt
        if elapsed >= UPDATE_INTERVAL then
            elapsed = 0
            if session then session.lastSeen = time() end
            Update()
        end
    end)

    ApplyFont()
    ApplyPosition()
end

local function SetUnlocked(value)
    unlocked = value and true or false
    if not frame then return end
    frame.bg:SetShown(unlocked)
    Update()
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local function OnMoney()
    local now = ReadMoney()
    if not session or not now then return end
    if not lastMoney then lastMoney = now return end
    local delta = now - lastMoney
    lastMoney = now
    if delta == 0 then return end
    local source = CurrentSource()
    Book(source, delta)
    -- The loot chat line or a window event can come just after the money:
    -- look again in a moment and move it if a source shows up.
    if source == "other" and C_Timer and C_Timer.After then
        local s = session
        C_Timer.After(1, function()
            local later = CurrentSource()
            if later ~= "other" and s == session then
                -- Take it out of "other" and book it where it belongs.
                local t = delta > 0 and s.income or s.spent
                t.other = math.max(0, (t.other or 0) - math.abs(delta))
                Book(later, delta)
            end
        end)
    end
    Update()
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, ...)
    if not M.active then return end
    if event == "PLAYER_MONEY" then
        OnMoney()
    elseif event == "CHAT_MSG_MONEY" or event == "QUEST_TURNED_IN" then
        -- Money looted (or a share of it) and quest rewards.
        closed[event == "CHAT_MSG_MONEY" and "loot" or "quest"] = GetTime()
    elseif WINDOW_EVENTS[event] then
        local w = WINDOW_EVENTS[event]
        if w[2] then Open(w[1]) else Close(w[1]) end
    end
end)

local EVENTS = { "PLAYER_MONEY", "CHAT_MSG_MONEY", "QUEST_TURNED_IN" }
for e in pairs(WINDOW_EVENTS) do EVENTS[#EVENTS + 1] = e end

---------------------------------------------------------------------------
-- Module interface
---------------------------------------------------------------------------

function M:OnEnable()
    session = LoadSession()
    if not frame then CreateDisplay() end
    for _, e in ipairs(EVENTS) do pcall(events.RegisterEvent, events, e) end
    ApplyFont()
    ApplyPosition()
    frame:Show()
    Update()
end

function M:OnDisable()
    events:UnregisterAllEvents()
    SetUnlocked(false)
    if frame then frame:Hide() end
    wipe(open)
    wipe(closed)
end

local function Refresh()
    if frame then
        ApplyFont()
        Update()
    end
end

function M:BuildOptions(page)
    page:Header("Display")
    page:Checkbox({
        label = "Show gold per hour",
        description = "Shows the gold made per hour played on the screen, after the session's gold (from the first minute on). Hovering the text always shows it, even with this off.",
        get = function() return M.db.showPerHour end,
        set = function(value) M.db.showPerHour = value and true or false; Refresh() end,
    })
    page:Button({
        label = "Text size",
        description = "Click to cycle through sizes.",
        text = function() return ("%d"):format(M.db.fontSize or 14) end,
        onClick = function()
            local nextSize = FONT_SIZES[1]
            for i, size in ipairs(FONT_SIZES) do
                if size == M.db.fontSize then nextSize = FONT_SIZES[i + 1] or FONT_SIZES[1] break end
            end
            M.db.fontSize = nextSize
            Refresh()
        end,
    })

    page:Header("Session")
    page:Text("Hover the text on the screen to see the session's time, start and current gold, and what came in and went out by source.")
    page:Checkbox({
        label = "Keep the session until reset",
        description = "Off: a new session starts each time you log in (a /reload or coming back within 5 minutes carries on). On: the session carries on across logouts until you reset it.",
        get = function() return M.db.keepSession end,
        set = function(value) M.db.keepSession = value and true or false end,
    })
    page:Button({
        label = "Reset the session",
        description = "Starts a new session from the gold you have now.",
        text = "Reset",
        onClick = function()
            if not M.active then
                print(TAG .. "the module is not running. Type /dhoxar list.")
                return
            end
            session = NewSession()
            Update()
            print(TAG .. "new session started.")
        end,
    })

    page:Header("Position")
    page:Button({
        label = "Move the text",
        description = "Unlocks the text so you can drag it. This window closes so it is not in the way; type /dhoxar and click Lock when done.",
        text = function() return unlocked and "Lock" or "Unlock" end,
        onClick = function()
            if unlocked then
                SetUnlocked(false)
                print(TAG .. "locked.")
            elseif not M.active then
                print(TAG .. "the module is not running. Type /dhoxar list.")
            else
                SetUnlocked(true)
                ns.Options:Close()
                print(TAG .. "unlocked, drag the text to move it. Type /dhoxar and click Lock when done.")
            end
        end,
    })
    page:Button({
        label = "Reset position",
        description = "Moves the text back to the top of the screen, under FPS & Latency.",
        text = "Reset",
        onClick = function()
            M.db.position = {}
            if frame then ApplyPosition() end
        end,
    })
end
