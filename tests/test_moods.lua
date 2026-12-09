-- tests/test_moods.lua
--
-- The list of moods the photographer can choose from, and the mood table the
-- engine carries through a run. Pure data: no dialog, no catalog.

local Moods = require 'VenzAIMoods'

local function endsWith(text, suffix)
    return text:sub(-#suffix) == suffix
end

local function startsWith(text, prefix)
    return text:sub(1, #prefix) == prefix
end

return {
    { "ids are the seven, in order", function()
        local expected = { "natural", "dark", "golden", "cinematic", "film", "bw", "custom" }
        assert(#Moods.LIST == #expected, "got " .. #Moods.LIST .. " moods")
        for i, id in ipairs(expected) do
            assert(Moods.LIST[i].id == id,
                string.format("position %d: expected %s, got %s", i, id, tostring(Moods.LIST[i].id)))
        end
    end },

    { "every fixed mood except natural has a brief", function()
        for _, id in ipairs({ "dark", "golden", "cinematic", "film", "bw" }) do
            local entry = Moods.byId(id)
            assert(type(entry.brief) == "string" and entry.brief ~= "", id .. " has no brief")
        end
        assert(Moods.byId("natural").brief == nil, "natural must carry no brief")
        assert(Moods.byId("custom").brief == nil, "custom builds its brief from the text")
    end },

    { "every mood has a label and a summary to show", function()
        for _, entry in ipairs(Moods.LIST) do
            assert(entry.label:find("^%$%$%$/VenzAI/Mood/"), entry.id .. ": label is not a LOC key")
            assert(entry.summary:find("^%$%$%$/VenzAI/Mood/"), entry.id .. ": summary is not a LOC key")
        end
    end },

    { "natural makes a mood with no brief", function()
        local mood = Moods.make("natural")
        assert(mood.id == "natural")
        assert(mood.brief == nil, "natural must leave the prompts as they are")
        assert(mood.label == "Natural", "got " .. tostring(mood.label))
    end },

    { "a fixed mood carries its brief and the common rule last", function()
        local mood = Moods.make("dark")
        assert(startsWith(mood.brief, Moods.byId("dark").brief), "the brief must come first")
        assert(endsWith(mood.brief, Moods.COMMON_RULE), "the invariants must have the last word")
        assert(mood.label == "Dark & Moody", "got " .. tostring(mood.label))
    end },

    { "custom quotes the text and ends with the common rule", function()
        local mood = Moods.make("custom", "  moody teal  ")
        assert(mood.id == "custom")
        assert(mood.text == "moody teal", "got '" .. tostring(mood.text) .. "'")
        assert(mood.brief:find('"moody teal"', 1, true), "the text must be quoted:\n" .. mood.brief)
        assert(endsWith(mood.brief, Moods.COMMON_RULE), "the invariants must come after the text")
    end },

    { "custom keeps quotes, backslashes and newlines verbatim", function()
        -- Escaping for the wire is the drivers' job (Json.escape). Doing it
        -- here too would send the model a doubled backslash.
        local text = 'Make it "noir"\\nwith\ngrit'
        local mood = Moods.make("custom", text)
        assert(mood.brief:find(text, 1, true), "the text was altered:\n" .. mood.brief)
    end },

    { "empty or blank custom is refused", function()
        for _, text in ipairs({ "", "   \n ", false }) do
            local mood, reason = Moods.make("custom", text or nil)
            assert(mood == nil, "an empty custom mood was accepted")
            assert(reason == "empty_custom", "got " .. tostring(reason))
        end
    end },

    { "custom is cut at 500 without splitting a character", function()
        harness.reset()
        local text = string.rep("a", 499) .. "\195\168" .. "bbb"   -- 499 x a, then e-grave
        local mood = Moods.make("custom", text)
        assert(#mood.text <= Moods.CUSTOM_MAX_CHARS, "got " .. #mood.text .. " bytes")
        local last = mood.text:byte(-1)
        assert(last < 0x80, "the cut left a partial UTF-8 sequence")
        local logged = false
        for _, line in ipairs(harness.logLines) do
            if line:find("cut", 1, true) then logged = true end
        end
        assert(logged, "the cut must be logged")
    end },

    { "a custom text within the limit is not cut", function()
        local text = string.rep("b", 498) .. "\195\168"   -- exactly 500 bytes
        assert(Moods.make("custom", text).text == text)
    end },

    { "unknown id normalizes to natural", function()
        assert(Moods.normalizeId("sepia") == "natural")
        assert(Moods.normalizeId(nil) == "natural")
        assert(Moods.normalizeId("bw") == "bw")
        assert(Moods.make("sepia").id == "natural", "make must not fail on an unknown id")
    end },

    { "without the dialog, custom with an empty default falls back to natural", function()
        assert(Moods.resolveWithoutDialog("custom", "").id == "natural")
        assert(Moods.resolveWithoutDialog("custom", nil).id == "natural")
        assert(Moods.resolveWithoutDialog("custom", "warm").text == "warm")
        assert(Moods.resolveWithoutDialog("gone", "").id == "natural")
        assert(Moods.resolveWithoutDialog("golden", "").id == "golden")
    end },

    --------------------------------------------------------------------------
    -- Change mood, in the reference preview
    --------------------------------------------------------------------------
    -- The button asks for another image from the provider; with the mood
    -- untouched it would spend that request on the look already on screen.
    { "change mood is off while the mood is untouched", function()
        local dark = Moods.make("dark")
        assert(not Moods.isDifferent(dark, "dark", ""), "same fixed mood")
        assert(not Moods.isDifferent(dark, "dark", "anything"), "custom text is irrelevant to a fixed mood")
        local custom = Moods.make("custom", "teal night")
        assert(not Moods.isDifferent(custom, "custom", "teal night"), "same custom text")
        assert(not Moods.isDifferent(custom, "custom", "  teal night \n"), "only whitespace changed")
    end },

    { "change mood is on for another mood or another custom text", function()
        assert(Moods.isDifferent(Moods.make("dark"), "golden", ""))
        assert(Moods.isDifferent(Moods.make("natural"), "custom", "warm"))
        assert(Moods.isDifferent(Moods.make("custom", "teal night"), "custom", "red night"))
        assert(Moods.isDifferent(nil, "bw", ""), "no mood reads as natural")
    end },

    { "change mood is off for a custom mood with nothing written", function()
        assert(not Moods.isDifferent(Moods.make("dark"), "custom", ""))
        assert(not Moods.isDifferent(Moods.make("dark"), "custom", "   "))
    end },
}
