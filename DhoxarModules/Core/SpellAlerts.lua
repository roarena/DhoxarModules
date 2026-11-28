-- Dhoxar Modules - spell alerts
--
-- Large glowing art around the middle of the screen, like the game's own
-- spell activation overlays (the arcs at the sides of, or above, the
-- character when a proc is up). Each alert fades in when shown and then
-- pulses until hidden. They never take the mouse.
--
--   local alert = ns.SpellAlerts.New({
--       texture = 449493,                -- file id: this client doesn't
--                                        -- resolve the overlay art by name
--       position = "sides", "top" or "bottom", -- "sides": mirrored left and right
--       color = { r, g, b },            -- optional tint
--   })
--   alert:SetShown(true / false)
--   ns.SpellAlerts.SetScale(1)          -- size of every alert (0.5 - 1.5)
--
-- The art is the game's side texture (128 x 256 at scale 1): on the left
-- as is, mirrored on the right, and turned a quarter for "top" or "bottom"
-- so its outer edge faces away from the character.

local _, ns = ...

local SpellAlerts = {}
SpellAlerts.__index = SpellAlerts
ns.SpellAlerts = SpellAlerts

local BASE = 256      -- the square the alerts are arranged around
local SIDE_W, SIDE_H = 128, 256
local FADE_IN = 0.25

local holder          -- shared frame in the middle of the screen
local scale = 1
local all = {}

local function Holder()
    if holder then return holder end
    holder = CreateFrame("Frame", "DhoxarModulesSpellAlerts", UIParent)
    holder:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    holder:SetSize(BASE, BASE)
    holder:SetFrameStrata("LOW")
    holder:EnableMouse(false)
    return holder
end

local function SetRotatedQuarter(tex)
    -- Clockwise quarter turn: the source's left edge ends up on top.
    tex:SetTexCoord(0, 1, 1, 1, 0, 0, 1, 0)
end

local function SetRotatedQuarterBack(tex)
    -- Counter-clockwise quarter turn: the source's left edge ends up below.
    tex:SetTexCoord(1, 0, 0, 0, 1, 1, 0, 1)
end

function SpellAlerts.New(opts)
    local self = setmetatable({}, SpellAlerts)
    local parent = Holder()
    local f = CreateFrame("Frame", nil, parent)
    f:SetAllPoints(parent)
    f:EnableMouse(false)
    f:Hide()
    self.frame = f
    self.position = opts.position or "sides"
    self.textures = {}

    local c = opts.color or { 1, 1, 1 }
    local function NewTexture()
        local t = f:CreateTexture(nil, "OVERLAY")
        self.loaded = t:SetTexture(opts.texture)
        self.texturePath = opts.texture
        t:SetBlendMode("ADD")
        t:SetVertexColor(c[1], c[2], c[3])
        self.textures[#self.textures + 1] = t
        return t
    end
    if self.position == "top" then
        self.top = NewTexture()
        SetRotatedQuarter(self.top)
    elseif self.position == "bottom" then
        self.bottom = NewTexture()
        SetRotatedQuarterBack(self.bottom)
    else
        self.left = NewTexture()
        self.right = NewTexture()
        self.right:SetTexCoord(1, 0, 0, 1) -- mirrored
    end

    -- Fade in, then a slow pulse (bigger and a little dimmer, and back).
    self.intro = f:CreateAnimationGroup()
    local fade = self.intro:CreateAnimation("Alpha")
    fade:SetFromAlpha(0)
    fade:SetToAlpha(1)
    fade:SetDuration(FADE_IN)
    self.intro:SetScript("OnFinished", function()
        f:SetAlpha(1)
        self.pulse:Play()
    end)

    self.pulse = f:CreateAnimationGroup()
    self.pulse:SetLooping("BOUNCE")
    local grow = self.pulse:CreateAnimation("Scale")
    if grow.SetScaleFrom then
        grow:SetScaleFrom(1, 1)
        grow:SetScaleTo(1.08, 1.08)
    else
        grow:SetScale(1.08, 1.08)
    end
    grow:SetDuration(0.5)
    grow:SetSmoothing("IN_OUT")
    local dim = self.pulse:CreateAnimation("Alpha")
    dim:SetFromAlpha(1)
    dim:SetToAlpha(0.75)
    dim:SetDuration(0.5)
    dim:SetSmoothing("IN_OUT")

    self:Layout()
    all[#all + 1] = self
    return self
end

function SpellAlerts:Layout()
    local h = Holder()
    h:SetSize(BASE * scale, BASE * scale)
    local w, ht = SIDE_W * scale, SIDE_H * scale
    if self.top then
        -- Turned a quarter: as wide as the side art is tall.
        self.top:ClearAllPoints()
        self.top:SetSize(ht, w)
        self.top:SetPoint("BOTTOM", h, "TOP", 0, 0)
    elseif self.bottom then
        self.bottom:ClearAllPoints()
        self.bottom:SetSize(ht, w)
        self.bottom:SetPoint("TOP", h, "BOTTOM", 0, 0)
    else
        self.left:ClearAllPoints()
        self.left:SetSize(w, ht)
        self.left:SetPoint("RIGHT", h, "LEFT", 0, 0)
        self.right:ClearAllPoints()
        self.right:SetSize(w, ht)
        self.right:SetPoint("LEFT", h, "RIGHT", 0, 0)
    end
end

function SpellAlerts:SetShown(show)
    local f = self.frame
    if show then
        if f:IsShown() then return end
        f:SetAlpha(0)
        f:Show()
        self.intro:Play()
    elseif f:IsShown() then
        self.intro:Stop()
        self.pulse:Stop()
        f:Hide()
    end
end

function SpellAlerts:IsShown()
    return self.frame:IsShown()
end

-- One line for debug info: whether the art loaded and the frame's state.
function SpellAlerts:Describe()
    local t = self.textures[1]
    local fileID = t and t.GetTextureFileID and t:GetTextureFileID()
    local w, h = 0, 0
    if t then w, h = t:GetSize() end
    return ("texture %s: setTexture=%s, fileID=%s, shown=%s, visible=%s, alpha=%.2f, size=%dx%d, strata=%s"):format(
        tostring(self.texturePath), tostring(self.loaded), tostring(fileID), tostring(self.frame:IsShown()),
        tostring(self.frame:IsVisible()), self.frame:GetEffectiveAlpha(), w, h, Holder():GetFrameStrata())
end

-- Size of every alert, 0.5 to 1.5 (1 = the game's own size).
function SpellAlerts.SetScale(value)
    scale = math.max(0.5, math.min(1.5, tonumber(value) or 1))
    for _, a in ipairs(all) do a:Layout() end
end
