--[[----------------------------------------------------------------------------

VenzAIMoodDialog.lua
The dialog that asks for the mood of a run, before anything is exported.

The list itself, and everything that can be tested outside Lightroom, lives in
VenzAIMoods.lua. This file is only the window: one radio button per mood with
its one-line summary, a text field for the custom mood, Develop and Cancel.

The custom field opens pre-filled with the default from the settings panel.
What is typed here is for THIS run only and is never written back: the panel
holds the photographer's "house" description, and a quick edit for one frame
must not overwrite it.

Like the reference viewer in VenzAIProcess.lua, the whole dialog runs under
LrTasks.pcall. If the host will not draw it, the caller falls back to the last
mood used rather than failing the run.

------------------------------------------------------------------------------]]

local LrView = import 'LrView'
local LrDialogs = import 'LrDialogs'
local LrBinding = import 'LrBinding'
local LrFunctionContext = import 'LrFunctionContext'
local LrTasks = import 'LrTasks'

local VenzAILog = require 'VenzAILog'
local Moods = require 'VenzAIMoods'

local log = VenzAILog.scoped("Mood")

local M = {}

local function isBlank(text)
    return type(text) ~= "string" or text:match("^%s*$") ~= nil
end

local function buildContents(f, props)
    local column = {
        bind_to_object = props,
        spacing = f:control_spacing(),
        f:static_text {
            title = LOC "$$$/VenzAI/Mood/DialogIntro=How should this photograph look?",
            font = "<system/bold>",
        },
    }

    for _, entry in ipairs(Moods.LIST) do
        local option = {
            spacing = f:label_spacing(),
            f:radio_button {
                title = LOC(entry.label),
                value = LrView.bind "moodId",
                checked_value = entry.id,
                font = "<system/bold>",
            },
            f:static_text {
                title = LOC(entry.summary),
                font = "<system/small>",
            },
        }

        if entry.id == "custom" then
            table.insert(option, f:edit_field {
                value = LrView.bind "customText",
                height_in_lines = 3,
                width_in_chars = 50,
                -- Every keystroke reaches the binding, so Develop is enabled
                -- the moment there is something written, not on leaving the field.
                immediate = true,
                enabled = LrView.bind {
                    key = "moodId",
                    transform = function(value) return value == "custom" end,
                },
            })
        end

        table.insert(column, f:column(option))
    end

    return f:column(column)
end

-- The mood as a drop-down list, with the custom field below it, for a window
-- that has something else to show - the reference preview, where a column of
-- seven radio buttons would push the picture off the screen. Binds `moodId`
-- and `customText` on `props`; the caller owns both. `trailing`, if given, is
-- a control placed on the same row, after the list - the button that acts on
-- the choice belongs beside it.
function M.compactPicker(f, props, trailing)
    local items = {}
    for _, entry in ipairs(Moods.LIST) do
        table.insert(items, { title = LOC(entry.label), value = entry.id })
    end

    local row = {
        spacing = f:label_spacing(),
        f:static_text {
            title = LOC "$$$/VenzAI/Mood/PickerLabel=Mood:",
        },
        f:popup_menu {
            items = items,
            value = LrView.bind "moodId",
            width_in_chars = 24,
        },
    }
    if trailing then
        table.insert(row, trailing)
    end

    return f:column {
        bind_to_object = props,
        spacing = f:label_spacing(),
        f:row(row),
        f:edit_field {
            value = LrView.bind "customText",
            height_in_lines = 2,
            width_in_chars = 60,
            immediate = true,
            enabled = LrView.bind {
                key = "moodId",
                transform = function(value) return value == "custom" end,
            },
        },
    }
end

-- Returns mood, drawn.
--   mood, true   the photographer chose; `mood` is the table from Moods.make
--   nil,  true   the photographer cancelled
--   nil,  false  the host could not draw the dialog
-- Must be called from inside a task.
function M.ask(lastId, customDefault)
    local chosen, drawn = nil, false

    local ok, err = LrTasks.pcall(function()
        LrFunctionContext.callWithContext("VenzAIMoodDialog", function(context)
            local f = LrView.osFactory()
            local props = LrBinding.makePropertyTable(context)
            props.moodId = Moods.normalizeId(lastId)
            props.customText = type(customDefault) == "string" and customDefault or ""

            -- Develop is disabled while Custom is chosen with nothing written.
            local function updateCanDevelop()
                props.canDevelop = (props.moodId ~= "custom") or not isBlank(props.customText)
            end
            updateCanDevelop()
            props:addObserver("moodId", updateCanDevelop)
            props:addObserver("customText", updateCanDevelop)

            -- A host that ignores actionBinding lets Develop through with an
            -- empty custom mood; that is caught here and the dialog shown
            -- again, so a run never starts on an empty description. The view
            -- is rebuilt each time rather than reused: a control tree that
            -- already belonged to a closed window is not something to hand
            -- back to the host.
            while true do
                local answer = LrDialogs.presentModalDialog {
                    title = LOC "$$$/VenzAI/Mood/DialogTitle=Choose the mood",
                    contents = buildContents(f, props),
                    actionVerb = LOC "$$$/VenzAI/Mood/Develop=Develop",
                    actionBinding = {
                        enabled = { bind_to_object = props, key = "canDevelop" },
                    },
                }
                drawn = true

                if answer ~= "ok" then
                    return
                end

                local mood = Moods.make(props.moodId, props.customText)
                if mood then
                    chosen = mood
                    return
                end

                LrDialogs.message(
                    LOC "$$$/VenzAI/Mood/EmptyCustomTitle=The custom mood is empty",
                    LOC "$$$/VenzAI/Mood/EmptyCustom=Write a description for the custom mood, or choose another mood.",
                    "warning")
            end
        end)
    end)

    if not ok then
        log("The mood dialog could not be shown: " .. tostring(err))
        return nil, false
    end
    return chosen, drawn
end

return M
