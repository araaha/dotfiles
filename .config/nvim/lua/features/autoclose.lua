local M = {}

local pairs = { ["("] = ")", ["["] = "]", ["{"] = "}", ['"'] = '"', ["'"] = "'", ["`"] = "`" }
local closers = { [")"] = true, ["]"] = true, ["}"] = true, [">"] = true, ['"'] = true, ["'"] = true, ["`"] = true }

function M.handle(key, command)
    if vim.bo.filetype == "text" then return key end

    local line = command and vim.fn.getcmdline() or vim.api.nvim_get_current_line()
    local col = command and (vim.fn.getcmdpos() - 1) or vim.api.nvim_win_get_cursor(0)[2]
    local before, after = line:sub(col, col), line:sub(col + 1, col + 1)
    local paired = (pairs[before] == after and after ~= "") or (before == "<" and after == ">")
    local left = command and "<Left>" or "<C-G>U<Left>"
    local right = command and "<Right>" or "<C-G>U<Right>"

    if key == "<BS>" or key == "<C-H>" or key == "<C-W>" then
        return paired and "<BS><Del>" or key
    elseif key == "<CR>" or key == "<S-CR>" then
        -- Let the buffer's indent rules indent the new line between the pair.
        return paired and "<CR><Esc>O" or key
    elseif closers[key] and after == key then
        return right
    elseif key == " " then
        return "<C-]>" .. (paired and before ~= after and ("  " .. left) or " ")
    elseif pairs[key] and not after:match("[%w(%[{]") then
        return key .. pairs[key] .. left
    end
    return key
end

return M
