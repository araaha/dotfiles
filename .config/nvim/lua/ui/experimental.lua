-- Private Neovim APIs are optional and may change between releases.
local ok_ui, ui2 = pcall(require, "vim._core.ui2")
local ok_msgs, msgs = pcall(require, "vim._core.ui2.messages")
if not ok_ui or not ok_msgs or type(ui2.enable) ~= "function" or type(msgs.set_pos) ~= "function" then
    return
end
local orig_set_pos = msgs.set_pos
msgs.set_pos = function(tgt, ...)
    orig_set_pos(tgt, ...) -- 0.13 passes a focus flag that makes g< enter the pager.
    if (tgt == "msg" or tgt == nil) and ui2.wins and ui2.wins.msg and vim.api.nvim_win_is_valid(ui2.wins.msg) then
        pcall(vim.api.nvim_win_set_config,
            ui2.wins.msg,
            {
                relative = "editor",
                anchor = "SE",
                row = vim.o.lines - 1,
                col = 0,
                border = require("ui.style").border,
            })
    end
end
-- nvim 0.13 moved msg.cmd.height / msg.msg.timeout into 'messagesopt'.
vim.opt.messagesopt:append({ "maxheight:50", "timeout:1000" })
local ok_enable, err = pcall(ui2.enable, {
    enable = true,          -- Whether to enable or disable the UI.
    msg = {                 -- Options related to the message module.
        targets = 'msg',
        dialog = {          -- Options related to dialog window.
            height = 0.5,   -- Maximum height.
        },
        msg = {             -- Options related to msg window.
            height = 0.5,   -- Maximum height.
        },
        pager = {           -- Options related to message window.
            height = 0.999, -- Maximum height (1 or more means rows).
        },
    },
})
if not ok_enable then
    vim.notify("ui2.enable failed: " .. tostring(err), vim.log.levels.WARN)
end
require("ui.cmdline").setup()
