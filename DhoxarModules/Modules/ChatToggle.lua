-- Module: Chat Toggle
--
-- Hides the whole chat panel (every chat window, its tabs, the dock and the
-- chat buttons) and puts a square chat button in its place; clicking it
-- brings the chat back. While the chat is open, a small hide button sits at
-- its top-right corner. Off by default.
--
-- Hiding moves the chat's frames into one hidden holder frame and back
-- (their anchors are on UIParent, so they come back where they were). Chat
-- frames are not protected, so this works in combat too.
--
-- Pressing Enter (or /) to type opens the chat. Whispers that arrive while
-- it is hidden are counted on the button. The open/hidden state is kept
-- across sessions; the button can be dragged.

local _, ns = ...

local M = ns:RegisterModule({
    key = "ChatToggle",
    title = "Chat Toggle",
    description = "Hides the chat panel behind a square chat button: click it to open the chat, and the button beside the open chat hides it again.",
    aliases = { "chat", "chattoggle" },
    enabledByDefault = false,
    defaults = { hidden = true, position = {} },
})

local BUTTON_SIZE = 32
local HIDE_SIZE = 22

local holder              -- hidden frame the chat lives in while hidden
local saved = {}          -- frame -> { parent, strata, level } while hidden
local chatHidden = false
local unread = 0
local toggleButton, hideButton

---------------------------------------------------------------------------
-- The chat's frames
---------------------------------------------------------------------------

local function ChatFrames()
    local list, seen = {}, {}
    local function Add(f)
        if f and not seen[f] and type(f) == "table" and f.SetParent then
            seen[f] = true
            list[#list + 1] = f
        end
    end
    Add(GeneralDockManager)
    Add(ChatFrameMenuButton)
    Add(ChatFrameChannelButton)
    Add(ChatFrameToggleVoiceDeafenButton)
    Add(ChatFrameToggleVoiceMuteButton)
    Add(QuickJoinToastButton)
    local names = {}
    if type(CHAT_FRAMES) == "table" then
        for _, name in ipairs(CHAT_FRAMES) do names[#names + 1] = name end
    end
    for i = 1, (NUM_CHAT_WINDOWS or 10) do names[#names + 1] = "ChatFrame" .. i end
    for _, name in ipairs(names) do
        Add(_G[name])
        Add(_G[name .. "Tab"])
        Add(_G[name .. "ButtonFrame"])
        Add(_G[name .. "EditBox"])
    end
    return list
end

local function Holder()
    if not holder then
        holder = CreateFrame("Frame", "DhoxarModulesChatHolder", UIParent)
        holder:SetAllPoints(UIParent)
        holder:Hide()
    end
    return holder
end

local function Stash(f)
    if saved[f] then return end
    local okParent, parent = pcall(f.GetParent, f)
    if not okParent or parent == holder then return end
    saved[f] = { parent = parent, strata = f:GetFrameStrata(), level = f:GetFrameLevel() }
    pcall(f.SetParent, f, Holder())
end

local function Unstash(f, info)
    pcall(f.SetParent, f, info.parent)
    pcall(f.SetFrameStrata, f, info.strata)
    pcall(f.SetFrameLevel, f, info.level)
end

---------------------------------------------------------------------------
-- Buttons
---------------------------------------------------------------------------

local function SetUnread(n)
    unread = n
    if not toggleButton then return end
    toggleButton.badge:SetShown(n > 0)
    toggleButton.badgeText:SetText(n > 9 and "9+" or tostring(n))
end

local function PlaceToggleButton()
    local b = toggleButton
    b:ClearAllPoints()
    local p = M.db.position
    if type(p) == "table" and p.point then
        b:SetPoint(p.point, UIParent, p.relativePoint, p.x, p.y)
    elseif ChatFrame1 then
        -- Where the chat was: its bottom-left corner.
        b:SetPoint("BOTTOMLEFT", ChatFrame1, "BOTTOMLEFT", -4, -4)
    else
        b:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 32, 120)
    end
end

-- The chat window's own background color and opacity (Chat > Settings >
-- Background color / Opacity), so the buttons match the chat.
local function ChatBackground()
    local r, g, b, a = 0, 0, 0, DEFAULT_CHATFRAME_ALPHA or 0.25
    if type(GetChatWindowInfo) == "function" then
        local ok, _, _, cr, cg, cb, ca = pcall(GetChatWindowInfo, 1)
        if ok and tonumber(cr) and tonumber(cg) and tonumber(cb) then
            r, g, b = cr, cg, cb
            if tonumber(ca) then a = ca end
        end
    end
    return r, g, b, a
end

local function ApplyChatBackground()
    local r, g, b, a = ChatBackground()
    for _, btn in ipairs({ toggleButton, hideButton }) do
        if btn then btn.bg:SetColorTexture(r, g, b, a) end
    end
end

-- A texture by path, or the fallback when this client doesn't know the path.
local function SetTextureOr(tex, path, fallback)
    tex:SetTexture(path)
    if tex.GetTextureFileID and tex:GetTextureFileID() == nil then tex:SetTexture(fallback) end
end

local ShowChat, HideChat

local function CreateButtons()
    -- The chat button, shown while the chat is hidden.
    local b = CreateFrame("Button", "DhoxarModulesChatButton", UIParent)
    b:SetSize(BUTTON_SIZE, BUTTON_SIZE)
    b:SetFrameStrata("MEDIUM")
    b:SetClampedToScreen(true)
    b:SetMovable(true)
    b:RegisterForDrag("LeftButton")
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints(b)
    b.bg:SetColorTexture(0.05, 0.05, 0.06, 0.85)
    ns.Util.EdgeBorder(b, 0, 1, 0.78, 0.67, 0.5, 0.9)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", b, "TOPLEFT", 3, -3)
    b.icon:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -3, 3)
    SetTextureOr(b.icon, "Interface\\ChatFrame\\UI-ChatIcon-Chat-Up", "Interface\\Icons\\INV_Letter_15")
    b.hl = b:CreateTexture(nil, "HIGHLIGHT")
    b.hl:SetAllPoints(b)
    b.hl:SetColorTexture(1, 1, 1, 0.15)
    -- Whisper count while hidden.
    b.badge = b:CreateTexture(nil, "OVERLAY")
    b.badge:SetSize(14, 14)
    b.badge:SetPoint("TOPRIGHT", b, "TOPRIGHT", 5, 5)
    b.badge:SetColorTexture(0.85, 0.1, 0.1, 1)
    b.badgeText = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.badgeText:SetPoint("CENTER", b.badge, "CENTER", 0, 0)
    b.badge:Hide()
    b:SetScript("OnClick", function() ShowChat() end)
    b:SetScript("OnDragStart", function(self) self:StartMoving() end)
    b:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint()
        M.db.position = { point = p, relativePoint = rp, x = x, y = y }
    end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(CHAT or "Chat")
        GameTooltip:AddLine("Click to open the chat. Drag to move.", 1, 1, 1, true)
        if unread > 0 then GameTooltip:AddLine(("%d new whisper%s"):format(unread, unread == 1 and "" or "s"), 1, 0.5, 1) end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    b:Hide()
    toggleButton = b
    PlaceToggleButton()

    -- The hide button, beside the open chat.
    local h = CreateFrame("Button", "DhoxarModulesChatHideButton", UIParent)
    h:SetSize(HIDE_SIZE, HIDE_SIZE)
    h:SetFrameStrata("MEDIUM")
    h.bg = h:CreateTexture(nil, "BACKGROUND")
    h.bg:SetAllPoints(h)
    h.bg:SetColorTexture(0.05, 0.05, 0.06, 0.75)
    ns.Util.EdgeBorder(h, 0, 1, 0.78, 0.67, 0.5, 0.9)
    h.icon = h:CreateTexture(nil, "ARTWORK")
    h.icon:SetPoint("TOPLEFT", h, "TOPLEFT", 2, -2)
    h.icon:SetPoint("BOTTOMRIGHT", h, "BOTTOMRIGHT", -2, 2)
    SetTextureOr(h.icon, "Interface\\ChatFrame\\UI-ChatIcon-Minimize-Up", "Interface\\Buttons\\UI-MinusButton-Up")
    h.hl = h:CreateTexture(nil, "HIGHLIGHT")
    h.hl:SetAllPoints(h)
    h.hl:SetColorTexture(1, 1, 1, 0.15)
    h:SetScript("OnClick", function() HideChat() end)
    h:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Hide chat")
        GameTooltip:Show()
    end)
    h:SetScript("OnLeave", GameTooltip_Hide)
    if ChatFrame1 then
        h:SetPoint("TOPLEFT", ChatFrame1, "TOPRIGHT", 8, 2)
    else
        h:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 450, 300)
    end
    h:Hide()
    hideButton = h
    ApplyChatBackground()

    -- Follow changes made in the chat's settings.
    for _, fn in ipairs({ "FCF_SetWindowColor", "FCF_SetWindowAlpha" }) do
        if type(_G[fn]) == "function" then
            hooksecurefunc(fn, function() if M.active then ApplyChatBackground() end end)
        end
    end
end

---------------------------------------------------------------------------
-- Showing and hiding
---------------------------------------------------------------------------

function HideChat()
    for _, f in ipairs(ChatFrames()) do Stash(f) end
    chatHidden = true
    M.db.hidden = true
    if hideButton then hideButton:Hide() end
    if toggleButton then
        ApplyChatBackground()
        toggleButton:Show()
    end
end

function ShowChat()
    for f, info in pairs(saved) do Unstash(f, info) end
    wipe(saved)
    chatHidden = false
    M.db.hidden = false
    SetUnread(0)
    if toggleButton then toggleButton:Hide() end
    if hideButton and M.active then hideButton:Show() end
end

-- Typing opens the chat: Enter and / go through ChatEdit_ActivateChat.
local hooked = false
local function HookTyping()
    if hooked or type(ChatEdit_ActivateChat) ~= "function" then return end
    hooked = true
    hooksecurefunc("ChatEdit_ActivateChat", function(editBox)
        if not (M.active and chatHidden) then return end
        ShowChat()
        if editBox then
            editBox:Show()
            pcall(editBox.SetFocus, editBox)
        end
    end)
end

-- New chat windows (whisper windows) made while hidden go in the holder too.
local hookedTemp = false
local function HookNewWindows()
    if hookedTemp or type(FCF_OpenTemporaryWindow) ~= "function" then return end
    hookedTemp = true
    hooksecurefunc("FCF_OpenTemporaryWindow", function()
        if M.active and chatHidden then
            for _, f in ipairs(ChatFrames()) do Stash(f) end
        end
    end)
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
    if not (M.active and chatHidden) then return end
    if event == "CHAT_MSG_WHISPER" or event == "CHAT_MSG_BN_WHISPER" then
        SetUnread(unread + 1)
    end
end)

---------------------------------------------------------------------------
-- Module interface
---------------------------------------------------------------------------

function M:OnEnable()
    if not toggleButton then CreateButtons() end
    HookTyping()
    HookNewWindows()
    pcall(events.RegisterEvent, events, "CHAT_MSG_WHISPER")
    pcall(events.RegisterEvent, events, "CHAT_MSG_BN_WHISPER")
    if M.db.hidden ~= false then HideChat() else ShowChat() end
end

function M:OnDisable()
    events:UnregisterAllEvents()
    ShowChat()
    M.db.hidden = true -- next time it is turned on, it starts hidden
    if toggleButton then toggleButton:Hide() end
    if hideButton then hideButton:Hide() end
end

function M:BuildOptions(page)
    page:Header("Chat")
    page:Text("While this is on, the chat panel can be hidden behind a square chat button. Click the button to open the chat; click the small button at the chat's top-right corner to hide it again. Pressing Enter or / to type opens the chat, and whispers that arrive while it is hidden are counted on the button. Drag the button to move it.")
    page:Button({
        label = "Chat",
        description = "Hides or shows the chat now.",
        text = function() return chatHidden and "Show" or "Hide" end,
        onClick = function()
            if not M.active then
                print("|cffc8aa88Chat Toggle|r: the module is not running. Type /dhoxar list.")
            elseif chatHidden then
                ShowChat()
            else
                HideChat()
            end
        end,
    })
    page:Button({
        label = "Reset button position",
        description = "Moves the chat button back to the chat's bottom-left corner.",
        text = "Reset",
        onClick = function()
            M.db.position = {}
            if toggleButton then PlaceToggleButton() end
        end,
    })
end
