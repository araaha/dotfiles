local M = {}

M.pairs = {
    ["enabled"] = "disabled",
    ["disabled"] = "enabled",
    ["true"] = "false",
    ["false"] = "true",
    ["yes"] = "no",
    ["no"] = "yes"
}

-- Add custom pairs
function M.add_pair(a, b)
    M.pairs[a] = b
    M.pairs[b] = a
end

-- Replace word or fallback to real <C-a> or <C-x>
local function toggle_or_fallback(is_increment)
    -- Find the keyword under or after the cursor (same as <cword>), with its position
    local cursor = vim.api.nvim_win_get_cursor(0)
    local row, col = cursor[1], cursor[2]
    local line = vim.api.nvim_get_current_line()
    local word, s, e
    local start = 0
    while true do
        local m = vim.fn.matchstrpos(line, [[\k\+]], start)
        if m[2] == -1 then break end
        if m[3] > col then
            word, s, e = m[1], m[2], m[3]
            break
        end
        start = m[3]
    end
    local replacement = word and M.pairs[word]
    if replacement then
        vim.api.nvim_buf_set_text(0, row - 1, s, row - 1, e, { replacement })
        vim.api.nvim_win_set_cursor(0, { row, s })
    else
        local key = is_increment and "<C-a>" or "<C-x>"
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(key, true, false, true), "n", false)
    end
end

function M.toggle_word() toggle_or_fallback(true) end

function M.toggle_word_reverse() toggle_or_fallback(false) end

M.add_pair("sh", "bash")
M.add_pair("on", "off")

return M
