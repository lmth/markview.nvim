--[[
markview.editable — otter.nvim integration for editable code blocks.

Fenced code blocks tagged with "editable" in their info string get full LSP
support (completions, diagnostics, hover) via otter.nvim. otter works by
maintaining hidden shadow buffers — one per embedded language — and routing
LSP requests from the main buffer to those buffers.

This module sets up a User autocmd on MarkviewAttach to activate otter
whenever markview attaches to a new buffer. It also listens to TextChanged
so that newly-added editable blocks in a session get their LSP activated.

Usage: required automatically from markview's setup(). No user configuration
needed beyond having otter.nvim installed.
]]
local editable = {};

-- Track which buffers otter has already been activated on and with which
-- language set, so we avoid redundant re-activations.
---@type table<integer, string[]>
editable._activated = {};

-- Return a sorted list of unique languages from editable code blocks in
-- the buffer. Returns an empty list if none found.
---@param buffer integer
---@return string[]
editable.get_languages = function (buffer)
	local ok, parser = pcall(require, "markview.parser");
	if not ok then return {}; end

	local content = {};
	local ok2, result = pcall(function ()
		content = parser.parse(buffer, 0, -1, true);
	end);
	if not ok2 then return {}; end

	local seen   = {};
	local langs  = {};

	for _, item in ipairs(content) do
		if
			item.class == "markdown_code_block"
			and item.info_string
			and item.info_string:match("%f[%a]editable%f[%A]")
			and item.language
			and item.language ~= ""
		then
			if not seen[item.language] then
				seen[item.language] = true;
				table.insert(langs, item.language);
			end
		end
	end

	table.sort(langs);
	return langs;
end

-- Activate otter for the buffer if it has editable blocks and otter.nvim
-- is available. Does nothing when languages haven't changed since last call.
---@param buffer integer
editable.activate = function (buffer)
	if not vim.api.nvim_buf_is_valid(buffer) then return; end

	local ok, otter = pcall(require, "otter");
	if not ok then return; end

	local langs = editable.get_languages(buffer);
	if #langs == 0 then return; end

	-- Skip re-activation when language set is unchanged
	local prev = editable._activated[buffer] or {};
	local same = #prev == #langs;
	if same then
		for i, lang in ipairs(langs) do
			if prev[i] ~= lang then
				same = false;
				break;
			end
		end
	end
	if same then return; end

	editable._activated[buffer] = langs;
	pcall(otter.activate, langs, true, true, nil);
end

-- Wire up autocmds. Called once from markview.setup().
editable.setup = function ()
	local group = vim.api.nvim_create_augroup("markview_editable", { clear = true });

	-- Activate otter when markview attaches to a buffer
	vim.api.nvim_create_autocmd("User", {
		group   = group,
		pattern = "MarkviewAttach",
		callback = function (ev)
			local buffer = ev.data and ev.data.buffer or ev.buf;
			editable.activate(buffer);
		end,
	});

	-- Re-check on text changes (debounced via a timer to avoid hammering the
	-- parser on every keystroke)
	local timers = {};
	vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
		group    = group,
		callback = function (ev)
			local buffer = ev.buf;
			if not vim.api.nvim_buf_is_valid(buffer) then return; end

			-- Only run for markdown buffers that markview has attached to
			local state_ok, state = pcall(require, "markview.state");
			if not state_ok then return; end
			if not state.buf_attached(buffer) then return; end

			if timers[buffer] then
				timers[buffer]:stop();
			end

			timers[buffer] = vim.defer_fn(function ()
				timers[buffer] = nil;
				editable.activate(buffer);
			end, 1500);
		end,
	});
end

return editable;
