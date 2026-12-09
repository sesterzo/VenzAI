--[[----------------------------------------------------------------------------

VenzAIMoods.lua
The moods a photographer can choose before a run, and the mood table the
engine carries through it.

Until this module, the plug-in alone decided what a photograph should look
like: the reference brief asked for open, natural light and restraint, and
the authoring prompt asked the model for "its own reading". The same frame can
legitimately be finished dark and moody, warm and golden, or like film, and
the photographer had no way to say which.

A mood is a BRIEF to the model, not a set of slider values. It goes into the
prompt that decides the look - the reference brief when there is a reference,
the authoring prompt when there is not - and nowhere else. "natural" carries
no brief at all: it means today's behaviour, unchanged, byte for byte.

Pure data plus small functions: no LrView, no catalog. The dialog that asks
for a mood lives in VenzAIMoodDialog.lua, so this file can be tested outside
Lightroom.

Labels and summaries are LOC keys, shown to the photographer. Briefs are
English and NOT localized: every word sent to a model is English, for the
reason given at the top of VenzAIPrompts.lua.

------------------------------------------------------------------------------]]

local VenzAILog = require 'VenzAILog'
local log = VenzAILog.scoped("Moods")

local M = {}

M.CUSTOM_MAX_CHARS = 500

-- Every non-natural mood ends with this, and for the custom mood it comes
-- AFTER the photographer's own words, so the invariants have the last word.
-- A mood applied to a scene that does not call for it - golden hour on a
-- midday portrait - is a legitimate stylistic choice, but it is made by
-- developing the light that is there, never by adding light that is not.
M.COMMON_RULE = "This look is a grade, not a relighting. Apply it even if the scene would not naturally call for it, but only by developing the light that is already in the frame: add no sun, no glow source, no light rays, no fog or haze that is not there, no object and no person. The framing, the content and the photorealism stay exactly as they are."

-- Ordered: this is the order the dialog shows them in. The ids are stored in
-- the preferences, so they never change once shipped.
M.LIST = {
    {
        id = "natural",
        label = "$$$/VenzAI/Mood/Natural/Label=Natural",
        summary = "$$$/VenzAI/Mood/Natural/Summary=Open light and believable colour: the finish VenzAI has always aimed for.",
        brief = nil,
    },
    {
        id = "dark",
        label = "$$$/VenzAI/Mood/Dark/Label=Dark & Moody",
        summary = "$$$/VenzAI/Mood/Dark/Summary=Low-key, deep shadows, muted cool colour, the subject emerging from darkness.",
        brief = "THE LOOK: DARK AND MOODY. A low-key rendering. Deep, dense shadows wherever the scene allows them, highlights held back, the subject emerging from the darkness around it. Colour muted and leaning cool, saturation pulled down rather than up. A heavy, quiet, intimate atmosphere. Darkness is the point of this picture, not a mistake to open up.",
    },
    {
        id = "golden",
        label = "$$$/VenzAI/Mood/Golden/Label=Golden Hour",
        summary = "$$$/VenzAI/Mood/Golden/Summary=Warm, soft, glowing light, as at sunrise or sunset.",
        brief = "THE LOOK: GOLDEN HOUR. Warm, soft, glowing light, as at sunrise or sunset. Golden highlights, warm midtones, gentle contrast, open shadows with a warm lift, and a slight bloom in the brightest areas. Skin and natural materials keep a believable warmth rather than turning orange.",
    },
    {
        id = "cinematic",
        label = "$$$/VenzAI/Mood/Cinematic/Label=Cinematic",
        summary = "$$$/VenzAI/Mood/Cinematic/Summary=A graded film look: teal shadows, warm skin, matte blacks.",
        brief = "THE LOOK: CINEMATIC. A graded motion-picture look. Shadows pushed toward teal or cyan, skin and highlights kept warm, so the two separate as complementary colours. Blacks slightly lifted and matte, highlights controlled with a soft roll-off, moderate contrast, a deliberate and coherent palette across the whole frame.",
    },
    {
        id = "film",
        label = "$$$/VenzAI/Mood/Film/Label=Vintage Film",
        summary = "$$$/VenzAI/Mood/Film/Summary=Analogue colour negative: faded blacks, pastel colour, fine grain.",
        brief = "THE LOOK: VINTAGE FILM. An analogue colour-negative rendering in the spirit of a portrait film stock. Faded, lifted blacks, softened contrast, pastel and slightly shifted colours - warm skin, muted or minty greens - visible but fine grain, and a gentle roll-off in the highlights.",
        -- With a reference, the measuring prompt judges grain on the
        -- photograph alone - the reference's texture is an artefact of how it
        -- was drawn - so the grain this look promises would never be set. This
        -- note is the one piece of a mood that reaches the measuring prompt.
        detailNote = "The look the photographer chose is an analogue film rendering, and it calls for visible but fine film grain: set GrainAmount, GrainSize and GrainFrequency for that, judged on the material in IMAGE 1, not on the reference.",
    },
    {
        id = "bw",
        label = "$$$/VenzAI/Mood/BW/Label=Dramatic Black & White",
        summary = "$$$/VenzAI/Mood/BW/Summary=Strong contrast, deep blacks, dark skies, a built conversion.",
        brief = "THE LOOK: DRAMATIC BLACK AND WHITE. A black and white photograph with strong contrast, deep blacks and bright, clean highlights. Skies rendered dark, the subject separated from the ground by tone. A built conversion, in which each original colour is placed deliberately on the grey scale - not a desaturation.",
    },
    {
        id = "custom",
        label = "$$$/VenzAI/Mood/Custom/Label=Custom",
        summary = "$$$/VenzAI/Mood/Custom/Summary=Describe the look you want in your own words.",
        brief = nil,
    },
}

local BY_ID = {}
for _, entry in ipairs(M.LIST) do
    BY_ID[entry.id] = entry
end

function M.byId(id)
    return BY_ID[id]
end

-- An id read from the preferences may be one a later version removed, or
-- anything at all if the file was edited by hand. It reads as natural, which
-- is the behaviour the plug-in had before moods existed.
function M.normalizeId(id)
    if type(id) == "string" and BY_ID[id] then
        return id
    end
    return "natural"
end

local function trim(text)
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Cuts to the limit without leaving half a character behind. A UTF-8
-- sequence cut in the middle makes the request body invalid, and Italian
-- text is full of two-byte characters.
local function cutUtf8(text, limit)
    if #text <= limit then
        return text, false
    end
    local cut = text:sub(1, limit)
    -- Walk back over continuation bytes to the lead byte of the last
    -- character, and drop that character if it is incomplete.
    local i = #cut
    while i > 0 do
        local byte = cut:byte(i)
        if byte < 0x80 then
            break                                   -- plain ASCII: complete
        elseif byte >= 0xC0 then
            local need = (byte >= 0xF0 and 4) or (byte >= 0xE0 and 3) or 2
            if #cut - i + 1 < need then
                cut = cut:sub(1, i - 1)
            end
            break
        end
        i = i - 1
    end
    return cut, true
end

-- The mood table carried through a run:
--   { id = string, label = string (localized), brief = string|nil, text = string|nil,
--     detailNote = string|nil }
-- `brief` is what goes into the prompt; nil means "change nothing".
-- `text` is the photographer's own words, for the custom mood only.
-- `detailNote` is what a look needs from the detail panel, which the measuring
-- prompt would otherwise never set (see the film entry).
-- Returns nil, "empty_custom" for a custom mood with nothing written.
function M.make(id, customText)
    id = M.normalizeId(id)
    local entry = BY_ID[id]
    local mood = { id = id, label = LOC(entry.label) }

    if id == "custom" then
        local text = trim(type(customText) == "string" and customText or "")
        if text == "" then
            return nil, "empty_custom"
        end
        local wasCut
        text, wasCut = cutUtf8(text, M.CUSTOM_MAX_CHARS)
        if wasCut then
            log(string.format("The custom mood was cut to %d bytes (limit %d).",
                #text, M.CUSTOM_MAX_CHARS))
            text = trim(text)
        end
        mood.text = text
        mood.brief = "The photographer has described the look they want for this photograph in their own words:\n\""
            .. text .. "\"\n\n" .. M.COMMON_RULE
    elseif entry.brief then
        mood.brief = entry.brief .. "\n\n" .. M.COMMON_RULE
        mood.detailNote = entry.detailNote
    end

    return mood
end

-- Whether a picker holding `moodId` and `customText` names a mood other than
-- `current` (a table from make, or nil for natural) - the only case in which
-- asking for a new reference means anything. A different id counts; so does
-- a different custom text under the custom id. A custom choice with nothing
-- written does not, since it could not be used.
function M.isDifferent(current, moodId, customText)
    local text = trim(type(customText) == "string" and customText or "")
    if moodId == "custom" and text == "" then
        return false
    end
    local currentId = current and current.id or "natural"
    if moodId ~= currentId then
        return true
    end
    return moodId == "custom" and text ~= ((current and current.text) or "")
end

-- The mood a run uses when nobody is asked: the dialog is switched off, or the
-- host could not draw it. Never nil, never an error - the photographer asked
-- not to be interrupted, so a custom mood with no text falls back to natural
-- and the log says why.
function M.resolveWithoutDialog(lastId, customDefault)
    local mood, reason = M.make(lastId, customDefault)
    if mood then
        return mood
    end
    log(string.format("The last mood was '%s' but it could not be used (%s); using natural.",
        tostring(lastId), tostring(reason)))
    return M.make("natural")
end

return M
