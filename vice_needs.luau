-- Vice Needs - hunger and thirst survival system for GTA VI (VISE / VI Script Extender).
-- Main script. Keep vice_needs_settings.luau and the vice_needs_sounds folder beside this script.
-- All user-facing text, settings documentation, and log messages are English.
-- Settings are reloaded while the game is running through the VISE export vice_needs.settings.



local MOD_NAME = "Vice Needs"
local VERSION = "0.1.1"
local LOG_TAG = MOD_NAME .. ": "   

local CONFIG = {
	enabled = true,
	text_language = "en",        
	
	notifications = true,   
	text_hunger = "",        
	text_thirst = "",
	text_alcohol = "",
	
	stamina_effect = true,   
	threshold = 33,             
	stamina_extra_cost = 0.5,  
	stamina_slow_recovery = 0.5,    
	
	game_items = true,
	items = {},
	
	gauges = "with_map",  
	map_seconds = 10,        
	position = "stamina", 
	x = 0,                  
	y = 0,                  
	size = 1.0,           
	opacity = 1.0,          
	low_end_mode = false,
	style = "thin_style",          
	key_place = "F6",   
	map_keys = "DOWN Z",   
	key_gauges = "END",  
	sounds = true,            
	speed = 1.0,        
	zero_mode = "dead",        
	zero_delay = 60,        
	deadly = true,          
	missions = true,        
	thirst_minutes = 40,      
	hunger_minutes = 55,
	addiction_minutes = 120,
	show_overdose = false,
	overdose_test = false,
	overdose_luck = false,
	run_multiplier = 1.4,
	sprint_multiplier = 2.0,
	swim_thirst_multiplier = 1.6,
	swim_hunger_multiplier = 1.3,
	key_food_points = 35,
	food_thirst_points = 5,
	key_drink_points = 40,
	key_wait = 15,           
	health_restore = 0.05,
	damage_interval = 5,
	damage = 0.02,          
	health_floor = 0.6,
	after_death = 60,
	key_eat = "PAGEUP",   
	key_drink = "PAGEDOWN",
	gamepad = true,         
}

local DEFAULTS = {}
for k, v in pairs(CONFIG) do
	DEFAULTS[k] = v
end
local config_loaded = false
local config_signature = nil

local KEY_SETTINGS = { key_eat = true, key_drink = true, key_gauges = true, key_place = true }
local SETTING_ALIASES = {
	show_notifications = "notifications",
	at_zero = "zero_mode",
}

local function normalize_settings(received_settings)
	local normalized_settings, accepted_count, ignored_settings = {}, 0, {}
	for name, value in pairs(received_settings) do
		local key = SETTING_ALIASES[name] or name
		local default = DEFAULTS[key]
		local is_key_setting = KEY_SETTINGS[key] == true and (type(value) == "string" or type(value) == "number")
		if default ~= nil and (type(value) == type(default) or is_key_setting) then
			if value ~= default or normalized_settings[key] == nil then
				normalized_settings[key] = value
			end
			accepted_count = accepted_count + 1
		else
			table.insert(ignored_settings, tostring(name))
		end
	end
	if received_settings.zero_mode ~= nil or received_settings.at_zero ~= nil then
		normalized_settings.deadly = true
	end
	normalized_settings.text_language = "en"
	return normalized_settings, accepted_count, ignored_settings
end

local CACHED_SETTINGS = { run_multiplier = true, sprint_multiplier = true, swim_thirst_multiplier = true, swim_hunger_multiplier = true, food_thirst_points = true, health_restore = true, damage_interval = true }

local request_settings
do
	local function request_export(name)
		local ex = vise.exports
		if type(ex) ~= "table" or type(ex.has) ~= "function" or type(ex.call) ~= "function" then
			return "unavailable", nil, "vise.exports.has/call unavailable"
		end
		local ok, available = pcall(ex.has, name)
		if not ok then
			return "error", nil, name .. " has failed: " .. tostring(available)
		end
		if available ~= true then
			return "unavailable", nil, name .. " not registered (has returned " .. tostring(available) .. ")"
		end
		local called, result, detail = pcall(ex.call, name)
		if not called then
			return "error", nil, name .. " call failed: " .. tostring(result)
		end
		if type(result) ~= "table" then
			return "error", nil, name .. " returned " .. type(result) .. ": "
				.. string.sub(tostring(detail ~= nil and detail or result), 1, 400)
		end
		return "loaded", result, nil
	end
	local last_good, cached_revision, cached_items, cached_count, cached_pages

	local function fingerprint(text)
		local a, b = 5381, 0
		for i = 1, #text do
			local byte = string.byte(text, i)
			a = (a * 33 + byte) % 4294967296
			b = (b * 65599 + byte) % 4294967296
		end
		return tostring(#text) .. ":" .. tostring(a) .. ":" .. tostring(b)
	end

	local function failure(status, detail)
		if last_good ~= nil then
			return "cached", last_good, detail
		end
		return status, nil, detail
	end

	local function decode_registry(payload, expected_count, record_fields)
		local pos, items, count = 1, {}, 0
		local function field()
			local colon = string.find(payload, ":", pos, true)
			if colon == nil then return nil end
			local length_text = string.sub(payload, pos, colon - 1)
			if not string.match(length_text, "^%d+$") then return nil end
			local length = tonumber(length_text)
			if length == nil or length > #payload - colon then return nil end
			local value = string.sub(payload, colon + 1, colon + length)
			pos = colon + length + 1
			return value
		end
		while pos <= #payload do
			local values = {}
			for i = 1, record_fields do
				local value = field()
				if value == nil then return nil, "invalid item record " .. tostring(count + 1) end
				values[i] = value
			end
			local hash, enabled, name, category = values[1], values[2], values[3], values[4]
			local hunger, thirst, points = tonumber(values[5]), tonumber(values[6]), tonumber(values[8])
			local overdose_points = record_fields == 9 and tonumber(values[9]) or 0
			if record_fields == 9 and (tonumber(values[9]) == nil or overdose_points ~= overdose_points
				or overdose_points < 0 or overdose_points > 100) then
				return nil, "invalid overdose points: " .. hash
			end
			if items[hash] ~= nil or (enabled ~= "0" and enabled ~= "1")
				or hunger == nil or thirst == nil or points == nil then
				return nil, "invalid or duplicate item record: " .. hash
			end
			items[hash] = {
				enabled = enabled == "1", name = name, category = category,
				effects = { hunger = hunger, thirst = thirst },
				addiction = { substance = values[7], points = points },
				overdose_points = overdose_points,
			}
			count = count + 1
		end
		if count ~= expected_count then
			return nil, "expected " .. tostring(expected_count) .. " items, decoded " .. tostring(count)
		end
		return items, nil
	end

	request_settings = function()
		local status, manifest, detail = request_export("vice_needs.settings_v2")
		if status == "unavailable" then
			-- An older settings file remains supported; report its real export error.
			local legacy_status, result, legacy_detail = request_export("vice_needs.settings")
			if legacy_status == "loaded" then
				if type(result.items) ~= "table" then
					return failure("error", "legacy settings response did not contain an item registry")
				end
				last_good = result
				return "loaded", result, nil
			end
			return failure(legacy_status, tostring(detail) .. "; legacy: " .. tostring(legacy_detail))
		elseif status ~= "loaded" then
			return failure(status, detail)
		end

		local revision, page_count, count = manifest.__registry_revision, manifest.__registry_pages, manifest.__registry_count
		local record_fields = manifest.__registry_fields or 8
		if record_fields ~= 8 and record_fields ~= 9 then
			return failure("error", "unsupported item registry record format")
		end
		if type(revision) ~= "string" or type(page_count) ~= "number" or type(count) ~= "number"
			or page_count < 0 or count < 0 or page_count % 1 ~= 0 or count % 1 ~= 0
			or page_count > 10000 or count > 100000 then
			return failure("error", "settings_v2 returned an invalid item registry manifest")
		end
		if cached_items == nil or revision ~= cached_revision or count ~= cached_count or page_count ~= cached_pages then
			local pages = {}
			for index = 1, page_count do
				local page_status, page, page_detail = request_export("vice_needs.items_page." .. tostring(index))
				if page_status ~= "loaded" then return failure(page_status, page_detail) end
				if page.revision ~= revision or type(page.data) ~= "string" or #page.data > 1200 then
					return failure("error", "invalid or mismatched item registry page " .. tostring(index))
				end
				pages[index] = page.data
			end
			local payload = table.concat(pages)
			if fingerprint(payload) ~= revision then
				return failure("error", "item registry checksum mismatch")
			end
			local items, decode_error = decode_registry(payload, count, record_fields)
			if items == nil then return failure("error", decode_error) end
			cached_items, cached_revision, cached_count, cached_pages = items, revision, count, page_count
			pcall(vise.log, LOG_TAG .. "Item registry loaded: " .. tostring(count) .. " items (" .. tostring(page_count) .. " pages)")
		end

		local settings = {}
		for key, value in pairs(manifest) do
			if key ~= "__registry_revision" and key ~= "__registry_pages" and key ~= "__registry_count" and key ~= "__registry_fields" then
				settings[key] = value
			end
		end
		settings.items = cached_items
		last_good = settings
		return "loaded", settings, nil
	end
end

local migrated_settings, migration_signature = {}, ""
migrated_settings.__ui_settings = {}
migrated_settings.__ui_source = {}
-- Store the external value observed when a menu setting is changed. Polling an
-- unchanged file must not undo the menu; an actual edit to that field takes over.
local file_source = {}
function file_source.signature(key)
	if file_source.values == nil then return "pending" end
	local function encode(value)
		if type(value) == "number" then return "number:" .. string.format("%.17g", value) end
		return type(value) .. ":" .. tostring(value)
	end
	local signature = encode(file_source.values[key])
	-- These fields are changed together through the survival menu.
	if key == "deadly" then
		signature = signature .. "|" .. encode(file_source.values.zero_mode)
	end
	return signature
end
local function save_migrated_settings()
	local ok, result = pcall(vise.storage.set, "migrated_settings", { signature = migration_signature, values = migrated_settings })
	if not ok or result == false then
		pcall(vise.log, LOG_TAG .. "Could not save menu settings: " .. tostring(result))
	end
end
do
	local ok, r = pcall(vise.storage.get, "migrated_settings")
	if ok and type(r) == "table" and type(r.values) == "table" then
		migration_signature = tostring(r.signature or "")
		for k, v in pairs(r.values) do
			if k == "__ui_settings" and type(v) == "table" then
				for setting, value in pairs(v) do
					local default = DEFAULTS[setting]
					if default ~= nil and type(value) == type(default) then
						migrated_settings.__ui_settings[setting] = value
					end
				end
			elseif k == "__ui_source" and type(v) == "table" then
				for setting, signature in pairs(v) do
					if DEFAULTS[setting] ~= nil and type(signature) == "string" then
						migrated_settings.__ui_source[setting] = signature
					end
				end
			elseif DEFAULTS[k] ~= nil and (type(v) == type(DEFAULTS[k]) or KEY_SETTINGS[k]) then
				migrated_settings[k] = v
			end
		end
	end
end
local function load_config()
	local export_status, received_settings, export_detail = request_settings()
	config_loaded = export_status == "loaded" or export_status == "cached"
	local normalized_settings, accepted_count, ignored_settings = normalize_settings(received_settings or {})
	local changed = false
	local enabled_before = CONFIG.enabled
	if export_status == "loaded" then
		file_source.values = normalized_settings
		for k in pairs(migrated_settings.__ui_settings) do
			local current_source = file_source.signature(k)
			local previous_source = migrated_settings.__ui_source[k]
			if previous_source == nil then
				-- Pre-fix saves have no file baseline. Preserve settings that
				-- actually applied before the update (e.g. Low End Mode), not
				-- formerly ignored conflicting values from old menu attempts.
				if normalized_settings[k] ~= nil then
					migrated_settings.__ui_settings[k] = nil
				else
					migrated_settings.__ui_source[k] = current_source
				end
				changed = true
			elseif previous_source == "pending" then
				migrated_settings.__ui_source[k] = current_source
				changed = true
			elseif previous_source ~= current_source then
				migrated_settings.__ui_settings[k] = nil
				migrated_settings.__ui_source[k] = nil
				changed = true
				pcall(vise.log, LOG_TAG .. "File setting changed; cleared menu override for " .. k)
			end
		end
	end
	for k in pairs(migrated_settings) do
		if k ~= "__ui_settings" and k ~= "__ui_source" then
			local v = normalized_settings[k]
			if config_loaded and ((v == nil and not CACHED_SETTINGS[k]) or (v ~= nil and v ~= DEFAULTS[k])) then
				migrated_settings[k] = nil
				changed = true
			end
		end
	end
	if changed then
		save_migrated_settings()
	end
	for k, v in pairs(DEFAULTS) do
		CONFIG[k] = v
	end
	for k, v in pairs(normalized_settings) do
		CONFIG[k] = v
	end
	for k, v in pairs(migrated_settings) do
		if k ~= "__ui_settings" and k ~= "__ui_source" then
			CONFIG[k] = v
		end
	end
	for k, v in pairs(migrated_settings.__ui_settings) do
		CONFIG[k] = v
	end
	if CONFIG.enabled ~= enabled_before then
		pcall(vise.log, LOG_TAG .. "Survival system " .. (CONFIG.enabled and "enabled" or "disabled") .. " (configuration loaded)")
	end
	local summary = export_status .. "|" .. accepted_count .. "|" .. table.concat(ignored_settings, ",") .. "|" .. tostring(export_detail or "")
	if summary ~= config_signature then
		config_signature = summary
		if export_status == "loaded" then
			pcall(vise.log, LOG_TAG .. "Settings loaded from vice_needs_settings.luau (" .. accepted_count .. " settings)"
				.. (#ignored_settings > 0 and ("; ignored unknown names or types: " .. table.concat(ignored_settings, ", ")) or ""))
		elseif export_status == "cached" then
			pcall(vise.log, LOG_TAG .. "Settings reload failed; retaining last valid settings: " .. tostring(export_detail))
		else
			pcall(vise.log, LOG_TAG .. "Settings load failed; using defaults: " .. tostring(export_detail))
		end
	end
end

local dit_log = {}
local function log(key, text)
	if dit_log[key] ~= text then
		dit_log[key] = text
		pcall(vise.log, LOG_TAG .. text)
	end
end

local text_language = "en"
local function read_language()
    text_language = "en"
    log("text_language", "English text is enabled")
end

local NATIVES = {
	ped = { { "PLAYER::PLAYER_PED_ID", "->h" } },
	hp = { { "ENTITY::GET_ENTITY_HEALTH", "h->i32" } },
	max = { { "ENTITY::GET_ENTITY_MAX_HEALTH", "h,b->i32" } },
	sethp = { { "ENTITY::SET_ENTITY_HEALTH", "h,i32,h,b,b->" } },
	dead = { { "ENTITY::IS_ENTITY_DEAD", "h->b" } },
	sprint_multiplier = { { "TASK::IS_PED_SPRINTING", "h->b" }, { "PED::IS_PED_SPRINTING", "h->b" } },
	run = { { "TASK::IS_PED_RUNNING", "h->b" }, { "PED::IS_PED_RUNNING", "h->b" } },
	swim = { { "PED::IS_PED_SWIMMING", "h->b" } },
	faded = { { "CAMERA::IS_SCREEN_FADED_OUT", "->b" }, { "CAM::IS_SCREEN_FADED_OUT", "->b" } },
	timer = { { "MISC::GET_GAME_TIMER", "->i32" } },

	stam = { { "PED::_GET_PED_STAMINA", "h->f32" } },
	stam_max = { { "PED::_GET_PED_MAX_STAMINA", "h->f32" } },
	stam_change = { { "PED::CHANGE_PED_STAMINA", "h,f32->b" }, { "0x3F1794613C2B48AB", "h,f32->b" } },

	right = { { "ENTITY::_GET_ENTITY_ATTACHED_TO_PED_RIGHT_HAND", "h->h" } },
	left = { { "ENTITY::_GET_ENTITY_ATTACHED_TO_PED_LEFT_HAND", "h->h" } },
	model = { { "ENTITY::GET_ENTITY_MODEL", "h->u32" } },
	item_id = { { "TASK::GET_ITEM_INTERACTION_ITEM_ID", "h,b->u32" } },
	needs_state = { { "TASK::GET_ITEM_INTERACTION_STATE", "h->u32" } },
	use_count = { { "OBJECT::_GET_ENTITY_ITEM_USE_COUNT", "h->i32" } },
	use_limit = { { "OBJECT::_GET_ENTITY_ITEM_USE_LIMIT", "h->i32" } },
	disable_control = { { "PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->" } },   
	drunkness = { { "PED::_HOW_DRUNK_IS_PED", "h->f32" } },   
}
local selected_native = {}
local function N(item_type, ...)
	local items_list = NATIVES[item_type]
	if selected_native[item_type] == false then
		return nil
	end
	if selected_native[item_type] ~= nil then
		local n = items_list[selected_native[item_type]]
		local ok, r = pcall(vise.native.call, n[1], n[2], ...)
		if ok then
			return r
		end
		return nil
	end
	for i, n in ipairs(items_list) do
		local ok, r = pcall(vise.native.call, n[1], n[2], ...)
		if ok then
			selected_native[item_type] = i
			return r
		end
		log("n_" .. item_type .. i, n[1] .. " is unavailable: " .. tostring(r))
	end
	selected_native[item_type] = false
	log("n_" .. item_type, "No native available for " .. item_type .. "; the mod will continue without it")
	return nil
end

local EMPTY_ENTITY = string.rep("\0", 16)

local function is_valid_handle(h)
	if h == nil then
		return false
	end
	local ok, v = pcall(vise.native.handle_valid, h)
	return ok and v == true
end

local function zero_mode()
	local m = CONFIG.zero_mode
	if m == "weak" or m == "stamina" then
		return m
	end
	return CONFIG.deadly and "dead" or "weak"
end

local needs_state = { hunger = 100, thirst = 100, addiction = 0, overdose = 0 }
local overdose = {}
local function clamp_percent(v)
	if v < 0 then
		return 0
	end
	if v > 100 then
		return 100
	end
	return v
end
do
	local ok, text = pcall(vise.storage.get, "needs_state")
	if ok and type(text) == "string" then
		local f, s, a = string.match(text, "^([%d%.]+)|([%d%.]+)|([%d%.]+)$")
		if f ~= nil then
			needs_state.hunger, needs_state.thirst, needs_state.addiction =
				clamp_percent(tonumber(f)), clamp_percent(tonumber(s)), clamp_percent(tonumber(a))
		else
			f, s = string.match(text, "^([%d%.]+)|([%d%.]+)$")
			if f ~= nil then
				needs_state.hunger, needs_state.thirst = clamp_percent(tonumber(f)), clamp_percent(tonumber(s))
			end
		end
	end
end
local function save_needs_state()
	pcall(vise.storage.set, "needs_state", string.format("%.1f|%.1f|%.1f", needs_state.hunger, needs_state.thirst, needs_state.addiction))
	if overdose.save ~= nil then overdose.save() end
end

-- Timing correction against the native GTA HUD (visibility only; fade remains unchanged).
local HUD_OPEN_DELAY_SECONDS = 0.20
-- Keep the custom HUD visible 2 seconds longer than the previous package.
-- Relative to the configured duration, this version closes 1 second after it.
local HUD_CLOSE_ADJUSTMENT_SECONDS = -1.00
local gauge_timer = math.max(0, (tonumber(CONFIG.map_seconds) or 10) - HUD_CLOSE_ADJUSTMENT_SECONDS)
local gauges_pinned = false
-- Track map-triggered visibility independently of item/notification HUD timers.
local map_hud = { remaining = 0, down = false, manually_closed = false }
local function show_gauges()
	-- A new consumption/notification or map-open request may show the HUD again.
	map_hud.manually_closed = false
	local d = math.max(0, (tonumber(CONFIG.map_seconds) or 10) - HUD_CLOSE_ADJUSTMENT_SECONDS)
	if d > gauge_timer then
		gauge_timer = d
	end
end

local TEXTS = {
	en = {
		hunger = "Hunger", thirst = "Thirst", addiction = "Addiction", overdose = "Overdose",
		text_hunger = "You need to eat, or you will starve to death.",
		text_thirst = "You need to drink, or you will die of thirst.",
		text_hunger_weak = "You need to eat, you are getting weak.",
		text_thirst_weak = "You need to drink, you are getting weak.",
		text_alcohol = "Alcohol does not quench your thirst.",
	},
}
local function T(key)
	local custom_text = CONFIG[key]   
	if type(custom_text) == "string" and custom_text ~= "" and custom_text ~= TEXTS.en[key] then
		return custom_text
	end
	local texts = TEXTS.en
	return zero_mode() ~= "dead" and texts[key .. "_weak"] or texts[key]
end

local NOTIFICATION_DURATION = 8
local already_notified = {}            
local notification_queue, notification_elapsed = {}, 0  

local function session_started_at()
	local ok, t = pcall(function()
		return math.floor(vise.time.now() - vise.stats().uptime_ms / 1000 + 0.5)
	end)
	return ok and t or nil
end
do
	local ok, text = pcall(vise.storage.get, "already_notified")
	local timestamp, saved_keys = string.match(ok and type(text) == "string" and text or "", "^(%d+)|(.*)$")
	local start_time = session_started_at()
	if timestamp ~= nil and start_time ~= nil and math.abs(start_time - tonumber(timestamp)) <= 20 then
		for key in string.gmatch(saved_keys, "[%w_]+") do
			already_notified[key] = true
		end
	end
end
local notified_keys = {}
for key in pairs(already_notified) do
	table.insert(notified_keys, key)
end

local function show_help_notice(text, duration)
	local g = vise.gameui
	if type(g) ~= "table" or type(g.notice) ~= "function" then
		return false, "vise.gameui is unavailable"
	end
	local ok, id, reason = pcall(g.notice, "tip", "", text, nil, duration or NOTIFICATION_DURATION)
	if ok and type(id) == "number" then
		return true
	end
	return false, tostring(ok and reason or id)
end
local function queue_notification(key)
	if not CONFIG.notifications or already_notified[key] then
		return
	end
	already_notified[key] = true
	table.insert(notification_queue, key)
end
local function update_notifications(dt)
	if not CONFIG.notifications then
		notification_queue = {}
	end
	notification_elapsed = math.max(0, notification_elapsed - dt)
	if notification_elapsed <= 0 and #notification_queue > 0 then
		local text = T(notification_queue[1])
		notification_elapsed = NOTIFICATION_DURATION
		local ok, reason = show_help_notice(text)
		if ok then
			table.insert(notified_keys, table.remove(notification_queue, 1))
			pcall(vise.log, LOG_TAG .. "notification: " .. text)
			pcall(vise.storage.set, "already_notified", (session_started_at() or 0) .. "|" .. table.concat(notified_keys, " "))
		else   
			log("help_notice", "Game help notification failed: " .. reason)
		end
	end
end

local previous_needs = { hunger = needs_state.hunger, thirst = needs_state.thirst, addiction = needs_state.addiction }
local threshold_times = {}          
local instant              
local active_play_time = 0             
local function check_threshold_notifications(item_type)
	local v = needs_state[item_type]
	for _, p in ipairs({ CONFIG.threshold, 10, 0 }) do
		if v <= p and previous_needs[item_type] > p then
			show_gauges()
			threshold_times[item_type] = instant()
		end
	end
	previous_needs[item_type] = v
	if v < 10 and active_play_time >= 5 then
		queue_notification("text_" .. item_type)
	end
end

local function real_time()
	local tm = vise.time
	if type(tm) ~= "table" or type(tm.clock) ~= "function" then
		return nil
	end
	local ok, c = pcall(tm.clock)
	if ok and type(c) == "number" then
		return c
	end
	return nil
end
local elapsed_time = 0           
instant = function()
	return real_time() or elapsed_time
end
local RISE_DURATION, FADE_DURATION = 1.0, 0.5

local BITE_PARTICLES = { { 0, 0.34, 0.5 }, { 0.27, 0.34, 0.3 }, { 0.56, 0.44, 0.2 } }
local CRUMB_PARTICLES = { { -10, -38, 2.6 }, { 8, -46, 2.2 }, { 24, -30, 1.8 } }   
local animations = {}            

local function unit_interval(p)
	return p < 0 and 0 or p > 1 and 1 or p
end
local function ease_out(p)
	return 1 - (1 - unit_interval(p)) ^ 3   
end

local function animation_progress(style, t)
	if t >= RISE_DURATION then
		return 1
	end
	if style ~= "eat" then
		return ease_out(t / RISE_DURATION)
	end
	local total = 0
	for _, m in ipairs(BITE_PARTICLES) do
		total = total + m[3] * ease_out((t - m[1]) / m[2])
	end
	return math.min(1, total)
end

local function animation_state(item_type, a, c)
	local t = math.max(0, c - a.start_time)
	local f = unit_interval((t - RISE_DURATION) / FADE_DURATION)
	if CONFIG.low_end_mode then
		local missing = 1 - ease_out(t / RISE_DURATION)
		return clamp_percent(needs_state[item_type] - a.gap * missing), 0, 0, 0, missing, f
	end
	local missing = 1 - animation_progress(a.style, t)
	local recovery = 1 - unit_interval(t / 0.15)   
	local glow = (a.glow0 + (1 - a.glow0) * unit_interval(t / 0.12)) * (1 - f) ^ 2
	local wave, pulse = a.wave0 * recovery, a.pulse0 * recovery
	if a.style == "eat" then
		for _, m in ipairs(BITE_PARTICLES) do
			local q = unit_interval((t - m[1]) / 0.24)
			pulse = pulse + 3 * m[3] * math.sin(math.pi * q) * (1 - q)
		end
		pulse = pulse + 3 * math.sin(3 * math.pi * f) * (1 - f) ^ 2   
	else
		wave = wave + 4 * unit_interval(t / 0.15) * (1 - unit_interval(t / (RISE_DURATION + 0.2))) ^ 0.7
		pulse = pulse + 2.2 * math.sin(math.pi * f) * (1 - f)         
	end
	return clamp_percent(needs_state[item_type] - a.gap * missing), glow, wave, pulse, missing, f
end

local function animate_gauge(item_type, before, style)
	local gain = needs_state[item_type] - before
	if gain < 0 then
		animations[item_type] = nil
	end
	if gain <= 0 or before >= 99.5 then
		return
	end
	local c, a = instant(), animations[item_type]
	local n = { style = style, start_time = c, gap = gain, base = before, glow0 = 0, wave0 = 0, pulse0 = 0, particles = {} }
	if a ~= nil and c - a.start_time < RISE_DURATION + FADE_DURATION then
		local current_value, glow, wave, pulse = animation_state(item_type, a, c)   
		n.gap = gain + needs_state[item_type] - current_value
		n.base, n.glow0, n.wave0, n.pulse0 = a.base, glow, wave, pulse
		if not CONFIG.low_end_mode then
			for _, m in ipairs(a.particles) do
				if m.v ~= nil then
					table.insert(n.particles, m)
				end
			end
		end
	end
	if style == "eat" and not CONFIG.low_end_mode then
		for i, m in ipairs(BITE_PARTICLES) do
			table.insert(n.particles, { time = c + m[1], particle_index = i })
		end
	end
	animations[item_type] = n
end

local SOUND_FILES = {
	eat = { "vice_needs_sounds/eat_1.wav", "vice_needs_sounds/eat_2.wav" },
	drink = { "vice_needs_sounds/drink_1.wav", "vice_needs_sounds/drink_2.wav" },
}
local SOUND_VOLUME = 0.55
local sound_state = { timestamp = -1, index = 0 }
local function play_sound(item_type)
	if not CONFIG.sounds then
		return
	end
	local audio_api, c = vise.audio, instant()
	if type(audio_api) ~= "table" or type(audio_api.play_at) ~= "function" then
		log("sound_state", "vise.audio.play_at is unavailable; sound effects are disabled")
		return
	end
	if c - sound_state.timestamp < 0.1 and c >= sound_state.timestamp then
		return   
	end
	if sound_state.id ~= nil and type(audio_api.stop) == "function" then
		pcall(audio_api.stop, sound_state.id)
	end
	sound_state.timestamp, sound_state.index = c, sound_state.index % 2 + 1
	local ok, id = pcall(audio_api.play_at, SOUND_FILES[item_type][sound_state.index], 0, 0, 0, { volume = SOUND_VOLUME })
	sound_state.id = ok and type(id) == "number" and id or nil
	if sound_state.id == nil then
		log("sound_state", "sound was not played (" .. SOUND_FILES[item_type][sound_state.index] .. " is missing from the scripts folder?): " .. tostring(id))
	end
end

-- Low-hunger stomach sounds have their own playback handle and countdown,
-- so they never stop or change the existing eating/drinking sound sequence.
local hunger_audio = {}
do
	local remaining, playback_id, last_pitch = nil, nil, nil

	local function stop_playback()
		local audio_api = vise.audio
		if playback_id ~= nil and type(audio_api) == "table" and type(audio_api.stop) == "function" then
			pcall(audio_api.stop, playback_id)
		end
		playback_id = nil
	end

	function hunger_audio.reset(reason)
		if remaining ~= nil and reason ~= nil then
			pcall(vise.log, LOG_TAG .. "Stomach sound timer reset: " .. reason)
		end
		remaining = nil
		stop_playback()
	end

	function hunger_audio.update(dt, active)
		-- The requested threshold is strictly below 33%, regardless of thirst.
		if not CONFIG.enabled or not CONFIG.sounds or needs_state.hunger >= 33 then
			local reason = not CONFIG.enabled and "mod disabled" or (not CONFIG.sounds and "sounds disabled" or "hunger recovered")
			hunger_audio.reset(reason)
			return
		end
		-- A single unchanged game-timer frame is not a pause; still allow recovery
		-- to cancel a growl, but do not start or interrupt one on that frame.
		if active == nil then return end
		if not active then
			-- Freeze the countdown while normal needs processing is suspended.
			stop_playback()
			return
		end

		if remaining ~= nil then
			remaining = remaining - dt
			if remaining > 0 then return end
		end
		-- First growl is immediate; each subsequent interval is independently random.
		remaining = math.random(30, 60)

		local audio_api = vise.audio
		if type(audio_api) ~= "table" or type(audio_api.play_at) ~= "function" then
			log("hunger_audio", "vise.audio.play_at is unavailable; stomach sounds are disabled")
			return
		end

		local clip = math.random(1, 8)
		-- Four subtly shifted WAV variants per clip, using the existing VISE WAV API.
		-- Exclude the last pitch so successive growls always have a different pitch.
		local pitch = math.random(1, last_pitch == nil and 4 or 3)
		if last_pitch ~= nil and pitch >= last_pitch then pitch = pitch + 1 end
		last_pitch = pitch
		local path = string.format("vice_needs_sounds/empty_belly_%d_p%d.wav", clip, pitch)
		stop_playback()
		local ok, id, reason = pcall(audio_api.play_at, path, 0, 0, 0, { volume = SOUND_VOLUME })
		playback_id = ok and type(id) == "number" and id or nil
		if playback_id == nil then
			log("hunger_audio", "Stomach sound could not be played: " .. path .. " (" .. tostring(reason or id) .. ")")
		else
			pcall(vise.log, LOG_TAG .. string.format("Stomach sound played: %s, hunger %.1f%%, next in %d active gameplay seconds, id %s",
				path, needs_state.hunger, remaining, tostring(playback_id)))
		end
	end
end

local game_clock = 0         
local last_action = { hunger = -1000, thirst = -1000 }

local function restore_health()
	local me = N("ped")
	if not is_valid_handle(me) then
		return
	end
	local hp, max = N("hp", me), N("max", me, false)
	if type(hp) == "number" and type(max) == "number" and hp > 0 and hp < max then
		N("sethp", me, math.floor(math.min(max, hp + max * CONFIG.health_restore)), EMPTY_ENTITY, false, false)
	end
end

local function eat()
	if game_clock - last_action.hunger < CONFIG.key_wait then
		show_gauges()
		return
	end
	last_action.hunger = game_clock
	local f, s = needs_state.hunger, needs_state.thirst
	needs_state.hunger = clamp_percent(needs_state.hunger + CONFIG.key_food_points)
	needs_state.thirst = clamp_percent(needs_state.thirst + CONFIG.food_thirst_points)
	previous_needs.hunger, previous_needs.thirst = needs_state.hunger, needs_state.thirst
	animate_gauge("hunger", f, "eat")
	animate_gauge("thirst", s, "eat")
	play_sound("eat")
	restore_health()
	show_gauges()
	save_needs_state()
end

local function drink()
	if game_clock - last_action.thirst < CONFIG.key_wait then
		show_gauges()
		return
	end
	last_action.thirst = game_clock
	local s = needs_state.thirst
	needs_state.thirst = clamp_percent(needs_state.thirst + CONFIG.key_drink_points)
	previous_needs.thirst = needs_state.thirst
	animate_gauge("thirst", s, "drink")
	play_sound("drink")
	restore_health()
	show_gauges()
	save_needs_state()
end

local previous_key_state = {}
local function is_key_down(key)
	local inp = vise.input
	local ok, down
	if type(key) == "string" and type(inp.is_down) == "function" then
		ok, down = pcall(inp.is_down, key)
	else
		ok, down = pcall(inp.is_key_down, key)
	end
	return ok and down == true
end
local function key_pressed(key)
	if key == "" then
		return false   
	end
	local down = is_key_down(key)
	local just_pressed = down and not previous_key_state[key]
	previous_key_state[key] = down
	return just_pressed
end
local function gamepad_pressed(gamepad_button)
	local inp = vise.input
	if type(inp.pad_is_down) ~= "function" then
		return false
	end
	local ok, down = pcall(inp.pad_is_down, gamepad_button)
	return ok and down == true
end

local function is_mission_active()
	if not CONFIG.missions or type(vise.story) ~= "table" or type(vise.story.is_mission_active) ~= "function" then
		return false
	end
	local ok, result = pcall(vise.story.is_mission_active)
	return ok and result == true
end

local function normalize_hash(v)
	return string.format("0x%08X", math.floor(v) % 4294967296)
end
local function is_phone_open()
	local g = vise.gameui
	local ph = type(g) == "table" and g.phone or nil
	if type(ph) ~= "table" or type(ph.is_open) ~= "function" then
		return false
	end
	local ok, result = pcall(ph.is_open)
	return ok and result == true
end

-- Strict manual whitelist. No built-in item hashes or automatic category inference.
local function get_registered_item(m)
	local items = type(CONFIG.items) == "table" and CONFIG.items or nil
	if items == nil then
		return nil, nil
	end
	local item_id = type(m.item_id) == "number" and normalize_hash(m.item_id) or nil
	local model = type(m.model) == "number" and normalize_hash(m.model) or nil
	local function find_entry(hash)
		if hash == nil then return nil end
		local direct = items[hash] or items[string.lower(hash)]
		if type(direct) == "table" then return direct, hash end
		for key, value in pairs(items) do
			if type(value) == "table" and type(key) == "string" then
				if string.lower(key) == string.lower(hash) then return value, hash end
			end
		end
		return nil, nil
	end
	local entry, matched_hash = find_entry(item_id)
	if entry == nil then
		entry, matched_hash = find_entry(model)
	end
	return entry, matched_hash
end

-- Temporary protection against native health drain during registered drug use.
-- Adapted from the user-supplied no_cig_damage.luau: same bounded refund,
-- gameplay/hazard and damager guards, but restricted to our item registry.
local drug_health = {}
do
	local MAX_TICK_REFUND, MAX_SESSION_REFUND, POST_CONTEXT_GRACE = 25, 60, 1.0
	local NULL_U64 = "0x0000000000000000"
	local registry, protected_items, known_items = nil, {}, {}
	local tracked_ped, last_hp, session_key, session_name = nil, nil, nil, nil
	local refunded, clock, grace_until = 0, 0, 0
	local fallback_key, fallback_id, fallback_delay = nil, nil, 0
	local last_block_reason = nil

	local function finite(v)
		return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
	end

	local function call(name, signature, ...)
		local ok, result = pcall(vise.native.call, name, signature, ...)
		if not ok then
			log("drug_health_native_" .. name, "Drug health protection: " .. name .. " failed: " .. tostring(result))
		end
		return ok, result
	end

	local function refresh_registry()
		if registry == CONFIG.items then return end
		registry = CONFIG.items
		protected_items, known_items = {}, {}
		fallback_key, fallback_id, fallback_delay = nil, nil, 0
		if type(registry) ~= "table" then return end
		for hash, entry in pairs(registry) do
			if type(hash) == "string" and type(entry) == "table" then
				local key = string.upper(hash)
				known_items[key] = true
				local category = type(entry.category) == "string" and string.lower(entry.category) or ""
				local substance = type(entry.addiction) == "table" and type(entry.addiction.substance) == "string"
					and string.lower(entry.addiction.substance) or ""
				if entry.enabled == true and category ~= "alcohol" and substance ~= "alcohol"
					and (category == "nicotine" or category == "cannabis" or substance == "nicotine"
						or substance == "cannabis" or substance == "drug" or substance == "stimulant") then
					protected_items[key] = tostring(entry.name or key)
				end
			end
		end
	end

	local function finish_session()
		if session_key ~= nil and refunded > 0 then
			pcall(vise.log, LOG_TAG .. string.format("Drug health protection: %s (%s), restored %d HP this session",
				session_name or session_key, session_key, refunded))
		end
		session_key, session_name, grace_until, refunded, last_block_reason = nil, nil, 0, 0, nil
	end

	function drug_health.reset()
		finish_session()
		tracked_ped, last_hp = nil, nil
		fallback_key, fallback_id, fallback_delay = nil, nil, 0
	end

	-- Do not refund our own hunger/thirst damage on the following tick.
	-- Use the requested lower health as baseline even if the native fails:
	-- that is conservative and cannot accidentally heal starvation damage.
	function drug_health.note_needs_damage(me, target)
		if tracked_ped == me and finite(last_hp) and finite(target) then
			last_hp = math.min(last_hp, target)
		end
	end

	local function item_task_active(me)
		local state = N("needs_state", me)
		if finite(state) and state ~= 0 then return true end
		local ok, result = call("TASK::IS_PED_RUNNING_TASK_ITEM_INTERACTION", "h,b->b", me, false)
		if ok and result == true then return true end
		ok, result = call("TASK::_IS_PED_RUNNING_ITEM_USE_TASK", "h,b->b", me, false)
		return ok and result == true
	end

	local function interaction_key(me, dt, drop)
		local id = N("item_id", me, true)
		local key = finite(id) and id ~= 0 and string.upper(normalize_hash(id)) or nil
		if key ~= nil and known_items[key] then
			fallback_key, fallback_id, fallback_delay = nil, nil, 0
			if protected_items[key] == nil then return nil, true end
			if item_task_active(me) then return key, false end
			-- A just-ended known drug task may still have a final native HP tick.
			return nil, key ~= session_key
		end

		-- Item IDs are primary. Only probe a held model when the ID is missing
		-- or unknown; cache this fallback for 0.1s, or refresh on a real HP drop.
		fallback_delay = fallback_delay - dt
		if fallback_id ~= key or fallback_delay <= 0 or drop > 0 then
			fallback_key, fallback_id, fallback_delay = nil, key, 0.1
			if item_task_active(me) then
				local ok, prop = call("TASK::_GET_ITEM_INTERACTION_PROP_ENTITY", "h,i32->h", me, 0)
				if ok and is_valid_handle(prop) then
					local model = N("model", prop)
					if finite(model) and model ~= 0 then
						local model_key = string.upper(normalize_hash(model))
						if protected_items[model_key] ~= nil then fallback_key = model_key end
					end
				end
			end
		end
		if fallback_key ~= nil then return fallback_key, false end
		-- A different nonzero/unknown item must never inherit drug protection.
		return nil, key ~= nil and key ~= session_key
	end

	local hazards = {
		{ "FIRE::_IS_ENTITY_BEING_DAMAGED_BY_FIRE", "h->b" },
		{ "FIRE::_IS_ENTITY_CONSUMED_BY_FIRE", "h->b" },
		{ "PED::IS_PED_IN_MELEE_COMBAT", "h->b" },
		{ "PED::IS_PED_SHOOTING", "h->b" },
		{ "PED::IS_PED_FALLING", "h->b" },
		{ "PED::IS_PED_FALLING_OVER", "h->b" },
		{ "PED::IS_PED_RAGDOLL", "h->b" },
		{ "PED::IS_PED_SWIMMING", "h->b" },
		{ "PED::IS_PED_SWIMMING_UNDER_WATER", "h->b" },
		{ "ENTITY::IS_ENTITY_IN_WATER", "h->b" },
	}
	local function false_result(name, signature, ...)
		local ok, value = call(name, signature, ...)
		return ok and value == false
	end
	local function true_result(name, signature, ...)
		local ok, value = call(name, signature, ...)
		return ok and value == true
	end

	-- These expensive checks run only on a new protected session or a possible
	-- refund, not for every frame of ordinary gameplay.
	local function safe_gameplay(me)
		if not false_result("DLC::GET_IS_LOADING_SCREEN_ACTIVE", "->b")
			or not false_result("STREAMING::IS_PLAYER_SWITCH_IN_PROGRESS", "->b")
			or not false_result("ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b") then
			return false, "loading/switch/cutscene"
		end
		local ok_index, index = call("PLAYER::GET_PLAYER_INDEX", "->i32")
		if not ok_index or not finite(index) or not true_result("PLAYER::IS_PLAYER_PLAYING", "i32->b", index)
			or not true_result("ENTITY::DOES_ENTITY_EXIST", "h->b", me)
			or not false_result("ENTITY::IS_ENTITY_DEAD", "h->b", me)
			or not false_result("PED::IS_PED_DEAD_OR_DYING", "h->b", me)
			or not false_result("PED::IS_PED_FATALLY_INJURED", "h->b", me) then
			return false, "player invalid/dead/dying"
		end
		if not false_result("PED::IS_PED_IN_COMBAT", "h,u64,u64->b", me, NULL_U64, NULL_U64)
			or not false_result("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", me, false, false, false) then
			return false, "combat/vehicle"
		end
		for _, hazard in ipairs(hazards) do
			if not false_result(hazard[1], hazard[2], me) then
				return false, hazard[1]
			end
		end
		return true, nil
	end

	local function safe_damager(me)
		-- Keep the source mod's separate recent-damager check, so another mod
		-- clearing damage flags cannot accidentally make an external hit refundable.
		if not false_result("ENTITY::HAS_ENTITY_BEEN_DAMAGED_BY_ANY_VEHICLE", "h->b", me) then
			return false, false, "vehicle damager"
		end
		local ok_ped, by_ped = call("ENTITY::HAS_ENTITY_BEEN_DAMAGED_BY_ANY_PED", "h->b", me)
		local ok_obj, by_obj = call("ENTITY::HAS_ENTITY_BEEN_DAMAGED_BY_ANY_OBJECT", "h->b", me)
		local ok_any, by_any = call("ENTITY::_HAS_ENTITY_BEEN_DAMAGED_BY_ANY_ENTITY", "h->b", me)
		if not ok_ped or not ok_obj or not ok_any or type(by_ped) ~= "boolean"
			or type(by_obj) ~= "boolean" or type(by_any) ~= "boolean" then
			return false, false, "damage flags unavailable"
		end

		local prop, prop_read = nil, false
		local function is_held_prop(handle)
			if not prop_read then
				prop_read = true
				local ok, value = call("TASK::_GET_ITEM_INTERACTION_PROP_ENTITY", "h,i32->h", me, 0)
				if ok and is_valid_handle(value) then prop = value end
			end
			return prop ~= nil and handle == prop
		end
		local ok_recent, recent = call("ENTITY::_GET_ENTITY_MOST_RECENT_DAMAGER", "h->h", me)
		if not ok_recent then return false, false, "recent damager unavailable" end
		if is_valid_handle(recent) and recent ~= me and not is_held_prop(recent) then
			if not false_result("ENTITY::_HAS_ENTITY_BEEN_DAMAGED_BY_ENTITY_RECENTLY", "h,h,i32,f32->b", me, recent, 0, 2.0) then
				return false, false, "recent external damager"
			end
		end
		if not by_ped and not by_obj and not by_any then return true, false, nil end
		local ok_last, last = call("ENTITY::GET_LAST_ENTITY_TO_DAMAGE_ENTITY", "h->h", me)
		if ok_last and is_valid_handle(last) and (last == me or is_held_prop(last)) then
			return true, true, nil
		end
		return false, false, "external or unknown damager"
	end

	local function blocked(reason, drop)
		if last_block_reason ~= reason then
			last_block_reason = reason
			pcall(vise.log, LOG_TAG .. string.format("Drug health protection: no refund for %s (%s), %d HP drop: %s",
				session_name or session_key or "unknown", session_key or "-", drop, reason))
		end
	end

	function drug_health.update(me, dt)
		if not CONFIG.enabled or not CONFIG.game_items then drug_health.reset(); return end
		refresh_registry()
		if next(protected_items) == nil then drug_health.reset(); return end
		clock = clock + math.min(math.max(dt, 0), 0.25)
		local hp = N("hp", me)
		if not finite(hp) or hp <= 0 then drug_health.reset(); return end
		hp = math.floor(hp)
		if tracked_ped ~= me then
			drug_health.reset()
			tracked_ped, last_hp = me, hp
		end
		local previous_hp = last_hp or hp
		local drop = previous_hp - hp
		last_hp = hp

		local key, other_item = interaction_key(me, dt, drop)
		if session_key ~= nil and protected_items[session_key] == nil then finish_session() end
		if key ~= nil then
			if key ~= session_key then
				finish_session()
				session_key, session_name = key, protected_items[key]
				-- As in the supplied mod, clear stale damage flags only at clean,
				-- non-hazardous entry, never when health dropped on this tick.
				if drop <= 0 and safe_gameplay(me) then
					call("ENTITY::CLEAR_ENTITY_LAST_DAMAGE_ENTITY", "h->", me)
				end
			end
			grace_until = clock + POST_CONTEXT_GRACE
		elseif other_item or clock > grace_until then
			finish_session()
		end
		if session_key == nil or drop <= 0 then return end
		if drop > MAX_TICK_REFUND then blocked("single-tick refund cap", drop); return end
		if refunded >= MAX_SESSION_REFUND then blocked("session refund cap", drop); return end
		local safe, reason = safe_gameplay(me)
		if not safe then
			grace_until = 0
			blocked(reason, drop)
			return
		end
		local allowed, clear_self, damager_reason = safe_damager(me)
		if not allowed then
			grace_until = 0
			blocked(damager_reason, drop)
			return
		end
		local ok_max, max_hp = call("ENTITY::GET_ENTITY_MAX_HEALTH", "h->i32", me)
		if not ok_max or not finite(max_hp) or max_hp <= 0 then blocked("max health unavailable", drop); return end
		local target = math.min(previous_hp, hp + math.min(drop, MAX_SESSION_REFUND - refunded), math.floor(max_hp))
		if target <= hp then return end
		local ok_set = call("ENTITY::SET_ENTITY_HEALTH", "h,i32,u64,u64,b,b->", me, target, NULL_U64, NULL_U64, false, false)
		if not ok_set then blocked("health write failed", drop); return end
		local actual = N("hp", me)
		if not finite(actual) or actual <= hp then blocked("health write not confirmed", drop); return end
		last_hp = math.floor(actual)
		local restored = math.min(target - hp, last_hp - hp)
		if restored <= 0 then return end
		if clear_self then call("ENTITY::CLEAR_ENTITY_LAST_DAMAGE_ENTITY", "h->", me) end
		if refunded == 0 then
			pcall(vise.log, LOG_TAG .. string.format("Drug health protection: refunded %d HP from %s (%s), %d->%d",
				restored, session_name or session_key, session_key, hp, last_hp))
		end
		refunded = refunded + restored
		last_block_reason = nil
	end
end


-- Overdose is an independent fictional gameplay risk, never tied to addiction.
-- A pending overdose persists through reload and cannot be cancelled by decay.
do
	local DRAIN_SECONDS, DAMAGE_SECONDS, CHECK_SECONDS = 20 * 60, 6, 3
	local phase, remaining, damage_elapsed, initial_hp = "idle", 0, 0, 0
	local gained, just_triggered, save_elapsed = false, false, 0
	local spared, initial_delay, luck_armed = false, 0, false
	local status_text, status_left = nil, 0
	local audio_id, audio_remaining, audio_intro, audio_failed = nil, 0, true, false

	local function finite(n)
		return type(n) == "number" and n == n and n > -math.huge and n < math.huge
	end

	-- Actual engine lens post-processing. These are the two documented
	-- chromatic-aberration timecycle names, not a colored HUD overlay.
	-- The VISE API is global per variable: never touch other timecycle keys.
	-- The conservative strength caps are starting points for in-game tuning.
	local lens_fields = {
		{ name = "chrom_aberration_coeff", cap = 0.025 },
		{ name = "chrom_aberration_coeff2", cap = 0.012 },
	}
	local lens_probed, lens_active, lens_elapsed = false, false, 0
	local lens_logged_unavailable = false

	local function lens_api_ready()
		if type(vise.native) ~= "table" or type(vise.native.call) ~= "function" or type(vise.joaat) ~= "function" then return false end
		if type(vise.native.available) == "function" then
			local ok, ready = pcall(vise.native.available)
			return ok and ready == true
		end
		return true
	end

	local function release_lens_field(field, force)
		if not field.held then return end
		if (field.clear_failures or 0) >= 3 and not force then return end
		if not lens_api_ready() then return end
		local ok = pcall(vise.native.call, "VISE::_CLEAR_TIMECYCLE_VAR_OVERRIDE", "u32->b", field.hash)
		if ok then
			-- A false result means this slot was already clear.
			field.held, field.last, field.clear_failures = false, nil, 0
			pcall(vise.log, LOG_TAG .. "Overdose native lens released: " .. field.name)
		else
			field.clear_failures = (field.clear_failures or 0) + 1
			if field.clear_failures == 1 then
				pcall(vise.log, LOG_TAG .. "Overdose native lens clear failed; will retry: " .. field.name)
			end
		end
	end

	function overdose.lens_clear(force)
		lens_elapsed = 0
		if not lens_active then return end
		local remains = false
		for _, field in ipairs(lens_fields) do
			release_lens_field(field, force)
			remains = remains or field.held == true
		end
		lens_active = remains
	end

	function overdose.lens_update(dt, active)
		if not active or not CONFIG.enabled or CONFIG.low_end_mode
			or (phase ~= "pending" and phase ~= "draining")
			or (phase == "draining" and damage_elapsed >= DAMAGE_SECONDS) then
			overdose.lens_clear()
			return
		end
		-- Native values persist on the engine side; update at most 10 Hz,
		-- not per HUD draw or frame. GET is the game's pre-override value.
		lens_elapsed = lens_elapsed - dt
		if lens_elapsed > 0 then return end
		lens_elapsed = 0.10
		if not lens_api_ready() then
			if not lens_logged_unavailable then
				lens_logged_unavailable = true
				pcall(vise.log, LOG_TAG .. "Overdose native lens unavailable; using monochrome vignette only")
			end
			return
		end
		if not lens_probed then
			lens_probed = true
			local count = 0
			for _, field in ipairs(lens_fields) do
				local ok_hash, hash = pcall(vise.joaat, field.name)
				if ok_hash and type(hash) == "number" then
					local ok, value = pcall(vise.native.call, "VISE::_GET_TIMECYCLE_VAR", "u32->f32", hash)
					-- The documented native returns NaN for an unknown name.
					if ok and finite(value) then
						field.hash, field.supported = hash, true
						count = count + 1
						pcall(vise.log, LOG_TAG .. string.format("Overdose native lens discovered: %s (game value %.5f)", field.name, value))
					end
				end
			end
			if count == 0 then
				lens_logged_unavailable = true
				pcall(vise.log, LOG_TAG .. "Overdose native lens variables unavailable; using monochrome vignette only")
			end
		end
		local p = phase == "draining" and 1 or math.max(0, math.min(1, 1 - remaining / math.max(1, initial_delay)))
		local intensity = 0.06 + 0.94 * p ^ 1.35
		for _, field in ipairs(lens_fields) do
			if field.supported then
				local ok, original = pcall(vise.native.call, "VISE::_GET_TIMECYCLE_VAR", "u32->f32", field.hash)
				if ok and finite(original) then
					-- Preserve any stronger effect already supplied by the
					-- game, and never write outside the conservative cap.
					if math.abs(original) >= field.cap then
						release_lens_field(field, false)
					else
						local sign = original < 0 and -1 or 1
						local target = sign * math.min(field.cap, math.abs(original) + field.cap * intensity)
						if field.last == nil or math.abs(target - field.last) >= 0.00015 then
							local set_ok, set = pcall(vise.native.call, "VISE::_SET_TIMECYCLE_VAR_OVERRIDE", "u32,f32->b", field.hash, target)
							if set_ok and set == true then
								if not field.held then
									pcall(vise.log, LOG_TAG .. "Overdose native lens active: " .. field.name)
								end
								field.held, field.last, field.clear_failures = true, target, 0
								lens_active = true
							else
								-- No recurring retries on a rejected variable or
								-- full override table. Clear only a slot we set.
								release_lens_field(field, false)
								field.supported = false
								pcall(vise.log, LOG_TAG .. "Overdose native lens rejected: " .. field.name .. "; keeping monochrome vignette")
							end
						end
					end
				else
					release_lens_field(field, false)
					field.supported = false
				end
			end
		end
		-- A failed clear is retried in inactive ticks, never at render rate.
	end

	function overdose.audio_stop()
		if audio_id ~= nil and type(vise.audio) == "table" and type(vise.audio.stop) == "function" then
			pcall(vise.audio.stop, audio_id)
		end
		audio_id, audio_remaining, audio_intro = nil, 0, true
	end
	function overdose.audio_update(dt, active)
		-- The confirmed VISE API provides a playback handle, stop, and volume
		-- at creation. Use short softly enveloped heartbeats, not an unverified
		-- per-frame gain native. Each successive beat segment rises in level.
		if not active or not CONFIG.enabled or not CONFIG.sounds
			or (phase ~= "pending" and phase ~= "draining")
			or (phase == "draining" and damage_elapsed >= DAMAGE_SECONDS) then
			overdose.audio_stop()
			return
		end
		if audio_failed then return end
		audio_remaining = math.max(0, audio_remaining - dt)
		if audio_remaining > 0 then return end
		local api = vise.audio
		if type(api) ~= "table" or type(api.play_at) ~= "function" or type(api.stop) ~= "function" then
			audio_failed = true
			pcall(vise.log, LOG_TAG .. "Overdose heartbeat unavailable: audio playback/stop API missing")
			return
		end
		if audio_id ~= nil then pcall(api.stop, audio_id); audio_id = nil end
		local p = phase == "draining" and 1 or math.max(0, math.min(1, 1 - remaining / math.max(1, initial_delay)))
		local volume = phase == "draining" and (0.55 + 0.35 * math.min(1, damage_elapsed / DAMAGE_SECONDS))
			or (0.08 + 0.47 * p)
		local path = audio_intro and "vice_needs_sounds/overdose_heartbeat_intro.wav"
			or "vice_needs_sounds/overdose_heartbeat_loop.wav"
		local ok, id, reason = pcall(api.play_at, path, 0, 0, 0, { volume = volume })
		if not ok or type(id) ~= "number" then
			audio_failed = true
			pcall(vise.log, LOG_TAG .. "Overdose heartbeat playback failed: " .. tostring(reason or id))
			return
		end
		audio_id, audio_remaining = id, 2.5
		if audio_intro then pcall(vise.log, LOG_TAG .. "Overdose heartbeat started") end
		audio_intro = false
	end
	function overdose.save()
		save_elapsed = 0
		pcall(vise.storage.set, "overdose_state", string.format("3|%.6f|%s|%.6f|%.6f|%.0f|%d|%.6f|%d",
			needs_state.overdose, phase, remaining, damage_elapsed, initial_hp, spared and 1 or 0, initial_delay, luck_armed and 1 or 0))
	end
	do
		local ok, stored = pcall(vise.storage.get, "overdose_state")
		if ok and type(stored) == "string" then
			local risk, p, left, duration, hp, saved_spared, saved_delay, saved_luck = string.match(stored,
				"^3|([%d%.]+)|(%a+)|([%d%.]+)|([%d%.]+)|([%d%.]+)|([01])|([%d%.]+)|([01])$")
			if risk == nil then
				risk, p, left, duration, hp, saved_spared, saved_delay = string.match(stored,
					"^2|([%d%.]+)|(%a+)|([%d%.]+)|([%d%.]+)|([%d%.]+)|([01])|([%d%.]+)$")
			end
			if risk == nil then
				risk, p, left, duration, hp = string.match(stored,
					"^1|([%d%.]+)|(%a+)|([%d%.]+)|([%d%.]+)|([%d%.]+)$")
			end
			risk, left, duration, hp = tonumber(risk), tonumber(left), tonumber(duration), tonumber(hp)
			if finite(risk) and finite(left) and finite(duration) and finite(hp)
				and (p == "idle" or p == "checking" or p == "pending" or (p == "draining" and hp > 0)) then
				needs_state.overdose = p == "checking" and 100 or clamp_percent(risk)
				phase = p
				remaining = p == "pending" and math.min(600, math.max(0, left))
					or (p == "checking" and math.min(CHECK_SECONDS, math.max(0, left)) or 0)
				damage_elapsed = p == "draining" and math.min(DAMAGE_SECONDS, duration) or 0
				initial_hp = p == "draining" and hp or 0
				spared = p == "idle" and needs_state.overdose > 0 and saved_spared == "1"
				initial_delay = (p == "pending" or p == "draining") and math.min(600, math.max(remaining, tonumber(saved_delay) or remaining, 1)) or 0
				luck_armed = p == "checking" and saved_luck == "1"
			end
		end
	end
	function overdose.reset()
		overdose.lens_clear()
		overdose.audio_stop()
		audio_failed = false
		status_text, status_left = nil, 0
		if phase == "idle" and needs_state.overdose == 0 and not spared then return end
		phase, remaining, damage_elapsed, initial_hp = "idle", 0, 0, 0
		spared, initial_delay, luck_armed = false, 0, false
		needs_state.overdose = 0
		gained, just_triggered = false, false
		overdose.save()
	end
	function overdose.is_damaging()
		return phase == "draining"
	end
	function overdose.status()
		if phase == "checking" then return "CHECKING..." end
		return status_left > 0 and status_text or nil
	end
	local function set_status(label)
		status_text, status_left = label, 3
	end
	local function trigger(reason, from_consumption)
		phase = "pending"
		spared, luck_armed = false, false
		needs_state.overdose = 100
		remaining = CONFIG.overdose_test and 5 or math.random(300, 600)
		initial_delay = remaining
		just_triggered = from_consumption == true
		audio_failed = false
		set_status("FATAL OVERDOSE")
		pcall(vise.log, LOG_TAG .. string.format("Overdose triggered: %s; fatal health drain in %.0f seconds%s",
			reason, remaining, CONFIG.overdose_test and " (Dev Mode test)" or ""))
	end
	local function resolve_check()
		if luck_armed then
			if math.random(1, 2) == 1 then
				-- One decision, one saved result. No fatal countdown or audio
				-- survives a successful roll. Only a NEW use can cause death.
				phase, remaining, damage_elapsed, initial_hp = "idle", 0, 0, 0
				spared, initial_delay, luck_armed = true, 0, false
				needs_state.overdose = 95
				overdose.lens_clear()
				overdose.audio_stop()
				set_status("SURVIVED")
				pcall(vise.log, LOG_TAG .. "Overdose: 50/50 roll PASSED; risk reduced to 95%. Further risk consumption is fatal until risk clears.")
			else
				trigger("50/50 roll FAILED", false)
			end
		else
			trigger("50/50 luck OFF", false)
		end
		overdose.save()
	end
	function overdose.consume(entry, fraction, action)
		local points = tonumber(entry.overdose_points) or 0
		if not finite(points) or points <= 0 or not finite(fraction) or fraction <= 0 then return 0 end
		-- Same-item callbacks (including those arriving during the decision)
		-- can never accidentally kill a character after a successful roll.
		if action ~= nil and action.overdose_spared then return 0 end
		if phase == "checking" then
			if action ~= nil then action.overdose_spared = true end
			return 0
		end
		local before = needs_state.overdose
		gained = true
		needs_state.overdose = clamp_percent(before + math.min(100, points) * math.min(1, fraction))
		if phase == "idle" then
			if spared then
				trigger("new risk item after lucky survival", true)
			elseif needs_state.overdose >= 100 then
				phase, remaining = "checking", CHECK_SECONDS
				needs_state.overdose = 100
				luck_armed = CONFIG.overdose_luck == true
				just_triggered = true
				if action ~= nil then action.overdose_spared = true end
				pcall(vise.log, LOG_TAG .. "Overdose: 100% risk; checking in 3 seconds (50/50 luck " .. (luck_armed and "ON" or "OFF") .. ")")
			end
		end
		overdose.save()
		return needs_state.overdose - before
	end
	function overdose.effect()
		if phase ~= "pending" and phase ~= "draining" then return nil end
		local p = phase == "draining" and 1 or math.max(0, math.min(1, 1 - remaining / math.max(1, initial_delay)))
		local fade = phase == "draining" and math.min(1, damage_elapsed / DAMAGE_SECONDS) or 0
		-- Exactly the old static vignette and fade in Low End Mode.
		if CONFIG.low_end_mode then return 0.18 + 0.66 * p, 0, fade, 1 end
		local elapsed = phase == "draining" and (initial_delay + damage_elapsed) or initial_delay - remaining
		-- Expand and contract the transparent aperture, not just its alpha.
		-- Overscan is always >= 1 so the black mask never exposes its borders.
		-- The resting aperture narrows over time and the pulse excursion grows.
		local beat = 0.5 - 0.5 * math.cos(elapsed * (2 * math.pi * 0.95))
		local relaxed = 2.35 - 0.70 * p
		local excursion = 0.12 + 0.53 * p
		local scale = math.max(1, relaxed - excursion * beat)
		local base = 0.12 + 0.20 * p
		local tunnel = math.min(0.98, 0.42 + 0.50 * p + 0.06 * p * beat)
		return base, tunnel, fade, scale
	end
	function overdose.update(s, me)
		if not finite(s) or s <= 0 then return end
		status_left = math.max(0, status_left - s)
		if phase ~= "checking" and not gained and needs_state.overdose > 0 then
			needs_state.overdose = clamp_percent(needs_state.overdose - s * 100 / DRAIN_SECONDS)
			if needs_state.overdose < 0.000001 then
				needs_state.overdose = 0
				spared = false
				overdose.save()
			end
		end
		gained = false
		save_elapsed = save_elapsed + s
		if just_triggered then
			just_triggered = false
			return
		end
		if phase == "checking" then
			needs_state.overdose = 100
			remaining = math.max(0, remaining - s)
			if remaining <= 0 then resolve_check()
			elseif save_elapsed >= 1 then overdose.save() end
			return
		elseif phase == "pending" then
			remaining = math.max(0, remaining - s)
			if remaining <= 0 then
				local hp = N("hp", me)
				if finite(hp) and hp > 0 then
					phase, damage_elapsed, initial_hp = "draining", 0, math.floor(hp)
					drug_health.reset()
					pcall(vise.log, LOG_TAG .. "Overdose: fatal six-second health drain started")
					overdose.save()
				end
			end
		elseif phase == "draining" then
			damage_elapsed = math.min(DAMAGE_SECONDS, damage_elapsed + s)
			local hp = N("hp", me)
			if finite(hp) and hp > 0 then
				local target = damage_elapsed >= DAMAGE_SECONDS and 0
					or math.max(1, math.ceil(initial_hp * (DAMAGE_SECONDS - damage_elapsed) / DAMAGE_SECONDS))
				if target < hp then
					N("sethp", me, target, EMPTY_ENTITY, false, false)
					drug_health.note_needs_damage(me, target)
				end
			end
			if damage_elapsed >= DAMAGE_SECONDS then
				overdose.lens_clear()
				overdose.audio_stop()
			end
		end
		if (phase == "pending" and save_elapsed >= 5) or (phase == "draining" and save_elapsed >= 1)
			or (phase == "idle" and save_elapsed >= 30 and needs_state.overdose > 0) then
			overdose.save()
		end
	end
end

local function on_alcohol_consumed()
	queue_notification("text_alcohol")
end

local held_items = {}           
local consumption_action = nil          
local game_item_progress = 0

local function forget_held_item()
	held_items, consumption_action = {}, nil
end

local function apply_consumption(m, part)
	local entry = get_registered_item(m)
	m.accepted_count = m.accepted_count + part
	if entry == nil then
		m.item_type = "unregistered"
		return
	end
	if entry.enabled ~= true then
		m.item_type = "disabled"
		return
	end
	local category = type(entry.category) == "string" and string.lower(entry.category) or ""
	local supported_categories = {
		food = true, drink = true, alcohol = true,
		nicotine = true, cannabis = true, other = true,
	}
	if not supported_categories[category] then
		m.item_type = "invalid_category"
		return
	end
	m.item_type = category
	m.item_name = tostring(entry.name or "")
	m.addiction_data = type(entry.addiction) == "table" and entry.addiction or nil
	local effects = type(entry.effects) == "table" and entry.effects or {}
	local hunger_points = type(effects.hunger) == "number" and effects.hunger or 0
	local thirst_points = type(effects.thirst) == "number" and effects.thirst or 0
	local addiction_substance = type(m.addiction_data) == "table" and type(m.addiction_data.substance) == "string"
		and string.lower(m.addiction_data.substance) or "none"
	local addiction_points = type(m.addiction_data) == "table" and type(m.addiction_data.points) == "number"
		and m.addiction_data.points or 0
	if addiction_substance == "" or addiction_substance == "none" then
		addiction_points = 0
	end
	m.addiction_substance = addiction_substance
	local overdose_gain = overdose.consume(entry, part, m)
	m.overdose = (m.overdose or 0) + overdose_gain
	local f, t, a = needs_state.hunger, needs_state.thirst, needs_state.addiction
	needs_state.hunger = clamp_percent(needs_state.hunger + hunger_points * part)
	needs_state.thirst = clamp_percent(needs_state.thirst + thirst_points * part)
	needs_state.addiction = clamp_percent(needs_state.addiction + addiction_points * part)
	m.hunger = (m.hunger or 0) + needs_state.hunger - f
	m.thirst = (m.thirst or 0) + needs_state.thirst - t
	m.addiction = (m.addiction or 0) + needs_state.addiction - a
	previous_needs.hunger, previous_needs.thirst, previous_needs.addiction =
		needs_state.hunger, needs_state.thirst, needs_state.addiction
	if category == "alcohol" then
		on_alcohol_consumed()
	end
	if needs_state.hunger == f and needs_state.thirst == t and needs_state.addiction == a then
		return
	end
	local style = (category == "drink" or category == "alcohol") and "drink" or "eat"
	if category == "food" or category == "drink" or category == "alcohol" then
		animate_gauge("hunger", f, style)
		animate_gauge("thirst", t, style)
		play_sound(style)
	end
	if needs_state.addiction ~= a then
		animate_gauge("addiction", a, "addiction")
	end
	show_gauges()
end

local function finish_consumption(m)
	if m == nil or m.is_logged or m.accepted_count <= 0 then
		return   
	end
	m.is_logged = true
	if (m.hunger or 0) ~= 0 or (m.thirst or 0) ~= 0 or (m.addiction or 0) ~= 0 then
		show_gauges()
	end
	local states = {}
	for e in pairs(m.states) do
		table.insert(states, e)
	end
	table.sort(states)
	pcall(vise.log, LOG_TAG .. string.format("Game consumption: item %s, model %s, type %s, consumed %d%%, hunger %+.1f, thirst %+.1f, addiction %+.1f (%s), states %s",
		m.item_id and normalize_hash(m.item_id) or "-", normalize_hash(m.model), m.item_type,
		math.floor(m.accepted_count * 100 + 0.5), m.hunger or 0, m.thirst or 0, m.addiction or 0,
		m.addiction_substance or "none", table.concat(states, " ")))
	if (m.overdose or 0) > 0 then
		pcall(vise.log, LOG_TAG .. string.format("Overdose risk: %s +%.1f (now %.1f%%)",
			m.item_name or "registered item", m.overdose, needs_state.overdose))
	end
	save_needs_state()
end

local function get_held_item(side, me)
	local h = N(side, me)
	local use_limit = is_valid_handle(h) and N("use_limit", h) or nil
	if type(use_limit) ~= "number" or use_limit <= 0 then
		held_items[side] = nil   
		return 0
	end
	local model, use_count = N("model", h), N("use_count", h)
	model = type(model) == "number" and model or 0
	use_count = type(use_count) == "number" and use_count or 0
	local before = held_items[side]
	held_items[side] = { model = model, use_count = use_count }
	if before == nil or before.model ~= model or use_count <= before.use_count then
		return 0
	end
	return math.min(1, (use_count - before.use_count) / use_limit), model, use_count >= use_limit
end

local function process_game_consumption(me, s)
	if not CONFIG.game_items then
		forget_held_item()
		return
	end
	game_item_progress = game_item_progress + s
	if game_item_progress < 0.1 then
		return
	end
	local step = game_item_progress
	game_item_progress = 0
	local d, md, fd = get_held_item("right", me)
	local g, mg, fg = get_held_item("left", me)
	if d > 0 and g > 0 and md == mg then
		g = 0   
	end
	local part, model, completed = d + g, md or mg, fd or fg

	local item_id = N("item_id", me, true)
	item_id = type(item_id) == "number" and item_id ~= 0 and item_id or nil
	if consumption_action ~= nil then
		
		local empty_hands = held_items.right == nil and held_items.left == nil
		consumption_action.absent = (item_id == nil or empty_hands) and consumption_action.absent + step or 0
		if (item_id ~= nil and item_id ~= consumption_action.item_id) or consumption_action.absent > (item_id == nil and 1 or 3) then
			finish_consumption(consumption_action)
			consumption_action = nil
		end
	end
	if consumption_action == nil and (item_id ~= nil or part > 0) or (consumption_action ~= nil and consumption_action.is_logged and part > 0) then
		consumption_action = { item_id = item_id, accepted_count = 0, states = {}, absent = 0 }
	end
	if consumption_action == nil then
		return
	end
	local item_state_hash = N("needs_state", me)
	if type(item_state_hash) == "number" and item_state_hash ~= 0 then
		local e = normalize_hash(item_state_hash)
		consumption_action.states[e] = true
	end
	if part > 0 then
		consumption_action.model = model
		apply_consumption(consumption_action, part)
		if completed then
			finish_consumption(consumption_action)
		end
	end
end

local paused_time, last_advance = 0, nil
local black_screen = false
local function is_paused()
	if paused_time >= 0.25 or black_screen then
		return true
	end
	if last_advance ~= nil then
		local c = real_time()
		if c ~= nil and c - last_advance > 0.5 then
			return true
		end
	end
	return false
end
local function update_map_visibility(dt)
	-- Use the same automatic timeout as before; only fresh presses can toggle.
	map_hud.remaining = math.max(0, map_hud.remaining - dt)
	local down = gamepad_pressed("DPAD_DOWN")
	if type(CONFIG.map_keys) == "string" then
		for name in string.gmatch(CONFIG.map_keys, "%S+") do
			down = down or is_key_down(name)
		end
	end
	local pressed = down and not map_hud.down
	map_hud.down = down
	-- Sample keys even when input is blocked, so holding Z or D-pad while
	-- leaving a phone/menu or bumper combo doesn't create a false new press.
	if gamepad_pressed("LB") or gamepad_pressed("RB") or is_paused() or is_phone_open() or not pressed then
		return
	end
	if map_hud.remaining > 0 then
		map_hud.remaining = 0
		-- A manual native HUD close only dismisses our with-map mode.
		-- The renderer uses its existing fade-out, including during an animation.
		if CONFIG.gauges == "with_map" and not gauges_pinned then
			gauge_timer = 0
			map_hud.manually_closed = true
		end
	else
		map_hud.remaining = math.max(0, (tonumber(CONFIG.map_seconds) or 10) - HUD_CLOSE_ADJUSTMENT_SECONDS)
		show_gauges()
	end
end

local previous_timer = nil
local damage_accumulator, health_accumulator = 0, 0
local health_reference = nil       
local time_at_zero = 0     
local dead = false

local function get_activity_multipliers(me)
	if N("swim", me) == true then
		return CONFIG.swim_hunger_multiplier, CONFIG.swim_thirst_multiplier
	end
	if N("sprint_multiplier", me) == true then
		return CONFIG.sprint_multiplier, CONFIG.sprint_multiplier
	end
	if N("run", me) == true then
		return CONFIG.run_multiplier, CONFIG.run_multiplier
	end
	return 1, 1
end

local frame_counter = 0
local previous_stamina, previous_stamina_frame = nil, -1

local function force()
	local v, s = math.min(needs_state.hunger, needs_state.thirst), CONFIG.threshold
	if s <= 0 then return 0 end
	local plein = math.min(10, s / 2)
	local physical = 0
	if v < s then
		if v < plein and zero_mode() == "stamina" then
			physical = 2 - v / plein
		else
			physical = unit_interval((s - v) / (s - plein))
		end
	end
	-- Addiction uses the same normal stamina curve but cannot cause starvation
	-- damage or the extra starvation-only stamina mode. Use the strongest
	-- penalty instead of stacking the effects of three gauges.
	local withdrawal = unit_interval((s - needs_state.addiction) / (s - plein))
	return math.max(physical, withdrawal)
end

local function update_stamina_effect(me)
	local f = CONFIG.stamina_effect and force() or 0
	if f <= 0 then
		previous_stamina = nil
		return
	end
	local cur = N("stam", me)
	if type(cur) ~= "number" then
		previous_stamina = nil
		return
	end
	local before, is_continuous = previous_stamina, previous_stamina_frame == frame_counter - 1
	previous_stamina, previous_stamina_frame = cur, frame_counter
	if before == nil or not is_continuous then
		return
	end
	local d = cur - before
	local max = N("stam_max", me)
	if type(max) ~= "number" or max <= 0 then
		max = 100
	end
	
	if d == 0 or math.abs(d) > max * 0.2 then
		return
	end
	
	local recovery_slowdown = math.min(CONFIG.stamina_slow_recovery * f, math.max(CONFIG.stamina_slow_recovery, 0.9))
	local changed = d < 0 and d * CONFIG.stamina_extra_cost * f or -d * recovery_slowdown
	N("stam_change", me, changed)

	previous_stamina = math.max(0, math.min(max, cur + changed))
end

local function update_needs(s, me)
	local movement_multiplier, thirst_multiplier = get_activity_multipliers(me)
	needs_state.hunger = clamp_percent(needs_state.hunger - s * CONFIG.speed * movement_multiplier * 100 / (CONFIG.hunger_minutes * 60))
	needs_state.thirst = clamp_percent(needs_state.thirst - s * CONFIG.speed * thirst_multiplier * 100 / (CONFIG.thirst_minutes * 60))
	local addiction_minutes = math.max(1, tonumber(CONFIG.addiction_minutes) or 120)
	needs_state.addiction = clamp_percent(needs_state.addiction - s * CONFIG.speed * 100 / (addiction_minutes * 60))
	active_play_time = active_play_time + s
	check_threshold_notifications("hunger")
	check_threshold_notifications("thirst")

	local empty_hands = (needs_state.hunger <= 0 and 1 or 0) + (needs_state.thirst <= 0 and 1 or 0)
	if empty_hands == 0 then
		time_at_zero = 0
	end
	if empty_hands == 0 or zero_mode() == "stamina" then
		damage_accumulator, health_reference = 0, nil
		return
	end
	
	time_at_zero = time_at_zero + s
	local delay = math.max(0, CONFIG.zero_delay)
	if time_at_zero <= delay then
		return
	end
	local part = delay > 0 and unit_interval((time_at_zero - delay) / delay) or 1
	
	damage_accumulator = damage_accumulator + s
	if damage_accumulator < 1 then
		return
	end
	part = part * damage_accumulator / math.max(0.1, CONFIG.damage_interval)
	damage_accumulator = 0
	local hp, max = N("hp", me), N("max", me, false)
	if type(hp) ~= "number" or type(max) ~= "number" or hp <= 0 or max <= 0 then
		return
	end

	local base = hp
	if health_reference ~= nil and hp > health_reference - 1 and hp - health_reference < max * 0.08 then
		base = health_reference
	end
	local target_health = base - max * CONFIG.damage * empty_hands * part
	if zero_mode() ~= "dead" then
		target_health = math.max(target_health, max * CONFIG.health_floor)
	end
	if target_health < hp then
		health_reference = math.max(0, target_health)
		N("sethp", me, math.floor(health_reference), EMPTY_ENTITY, false, false)
		drug_health.note_needs_damage(me, math.floor(health_reference))
	end
end

local hud_since, hud_callback_missing = 0, false
local function update_draw_state(dt)
	if is_paused() then
		return
	end
	hud_since = hud_since + dt
	if hud_since > 10 and not hud_callback_missing then
		hud_callback_missing = true
		pcall(vise.log, LOG_TAG .. "VISE HUD callback not observed for 10 seconds: check the external HUD fallback and script registration."
			.. " Frame Generation settings are not changed by Vice Needs.")
	elseif hud_since < 1 and hud_callback_missing then
		hud_callback_missing = false
		pcall(vise.log, LOG_TAG .. "VISE HUD callback resumed: gauges are visible.")
	end
end

local screen_width, screen_height = 1920, 1080
local place = nil          
local hud_edit = nil        
do
	local ok, text = pcall(vise.storage.get, "place")
	local x, y, t, ref = string.match(ok and type(text) == "string" and text or "", "^([%-%d%.]+) ([%-%d%.]+) ([%d%.]+) (.+)$")
	if x ~= nil and tonumber(x) and tonumber(y) and tonumber(t) then
		place = { x = tonumber(x), y = tonumber(y), size = tonumber(t), ref = ref }
	end
end
local function get_hud_anchor()
	return string.format("%s %.2f %.2f %.2f", tostring(CONFIG.position), CONFIG.x, CONFIG.y, CONFIG.size)
end
local function save_hud_anchor()
	local ok, text = place ~= nil, nil
	if ok then
		text = string.format("%.0f %.0f %.2f %s", place.x, place.y, place.size, place.ref)
	end
	pcall(vise.storage.set, "place", text or "")
end
local function clamp_hud_size(t)
	return math.max(0.5, math.min(3, t))
end
local function get_hud_offset()
	if hud_edit ~= nil then
		return hud_edit.x, hud_edit.y, hud_edit.size
	end
	if place ~= nil and place.ref == get_hud_anchor() then
		return place.x, place.y, clamp_hud_size(place.size)
	end
	return CONFIG.x, CONFIG.y, clamp_hud_size(CONFIG.size)
end

local function get_hud_frame()
	local dx, dy, size = get_hud_offset()
	local e = math.max(0.5, math.min(screen_width / 1920, screen_height / 1080))
	local u = e * size
	local thin_style = CONFIG.style ~= "panel"
	-- Always anchor the original three rows using their original dimensions.
	local w, h = (thin_style and 234 or 278) * u, (thin_style and 86 or 120) * u
	local anchor_position = type(CONFIG.position) == "string" and CONFIG.position or "stamina"
	local x, y
	if anchor_position == "map" then
		x, y = 352 * e, screen_height - 29 * e - h
	elseif string.find(anchor_position, "^down_") or string.find(anchor_position, "^up_") then
		x = string.find(anchor_position, "right") and (screen_width - w - 24 * e) or 24 * e
		y = string.find(anchor_position, "^down_") and (screen_height - h - 32 * e) or 32 * e
	else
		x, y = 31 * e, 112 * e
	end
	local vx = math.max(0, math.min(screen_width - w, x + dx * e))
	local vy = math.max(0, math.min(screen_height - h, y + dy * e))
	return vx, vy, w, h, u, thin_style, (vx - x) / e, (vy - y) / e
end

-- Keep the skull at its own row position even when the regular HUD is hidden.
-- If an offset/low anchor leaves no room below, put only the skull above it.
function overdose.gauge_y(y, h, u, thin_style)
	local stride = (thin_style and 30 or 36) * u
	local height = (thin_style and 30 or 42) * u
	local top = y + (thin_style and 3 * stride or h)
	if top + height > screen_height then
		top = math.max(0, y - height)
	end
	-- Existing row-4 renderer expects a three-row offset from its origin.
	return top - 3 * stride, top, height
end

local BLOCKED_CONTROLS = {}
if type(vise.joaat) == "function" then
	for _, name in ipairs({ "PHONE", "CHARACTER_WHEEL", "MULTIPLAYER_INFO", "HUD_SPECIAL", "OPEN_WHEEL_MENU" }) do
		local ok, h = pcall(vise.joaat, "INPUT_" .. name)
		if ok and type(h) == "number" then
			table.insert(BLOCKED_CONTROLS, h)
		end
	end
	table.insert(BLOCKED_CONTROLS, 0x0F39B3D4)   
end
local ARROW_DIRECTIONS = { LEFT = { -1, 0, 0 }, RIGHT = { 1, 0, 0 }, UP = { 0, -1, 0 }, DOWN = { 0, 1, 0 },
	PAGEUP = { 0, 0, 1 }, PAGEDOWN = { 0, 0, -1 } }
local function finish_hud_edit()
	local e = hud_edit
	if e == nil then
		return
	end
	hud_edit = nil
	if e.reset_requested then
		place = nil
	elseif e.has_moved then
		place = { x = math.floor(e.x + 0.5), y = math.floor(e.y + 0.5), size = math.floor(e.size * 100 + 0.5) / 100, ref = get_hud_anchor() }
	else
		return show_gauges()
	end
	save_hud_anchor()
	pcall(vise.log, LOG_TAG .. string.format("HUD gauge position : x = %.0f, y = %.0f, size = %.2f", get_hud_offset()))
	show_gauges()
end
local function update_hud_placement(dt)
	if place ~= nil and config_loaded and place.ref ~= get_hud_anchor() then
		place = nil   
		save_hud_anchor()
	end
	-- F6 is reserved for the Vice Needs settings window; it no longer starts HUD placement mode.
	local e = hud_edit
	if e == nil then
		return
	end
	e.idle_time = e.idle_time + dt
	if e.idle_time > 60 or not CONFIG.enabled then
		return finish_hud_edit()   
	end
	for _, c in ipairs(BLOCKED_CONTROLS) do
		N("disable_control", 0, c, false)
	end
	if is_key_down("DELETE") then   
		e.x, e.y, e.size = CONFIG.x, CONFIG.y, clamp_hud_size(CONFIG.size)
		e.reset_requested, e.has_moved, e.idle_time = true, false, 0
	end
	
	for name, sens in pairs(ARROW_DIRECTIONS) do
		if is_key_down(name) then
			local since = e.key_hold_times[name]
			local step, t = 0, 0
			if since == nil then
				step, t = 2, 0.02
			elseif since > 0.3 then
				step, t = math.min(700, 120 + 500 * (since - 0.3)) * dt, 0.6 * dt
			end
			e.key_hold_times[name] = (since or 0) + dt
			if step > 0 then
				e.x, e.y, e.size = e.x + sens[1] * step, e.y + sens[2] * step, clamp_hud_size(e.size + sens[3] * t)
				e.reset_requested, e.has_moved, e.idle_time = false, true, 0
			end
		else
			e.key_hold_times[name] = nil
		end
	end
	local _, _, _, _, _, _, x, y = get_hud_frame()
	if e.has_moved then
		e.x, e.y = x, y
	end
end

do -- Isolate UI locals from the main chunk register budget.
-- Live settings state. Every editable value is read from CONFIG and persisted
-- through the existing VISE storage override table; no preview-only setting is used.
local preview_hunger = tonumber(needs_state.hunger) or 100
local preview_thirst = tonumber(needs_state.thirst) or 100
local preview_addiction = tonumber(needs_state.addiction) or 0

local function settings_refresh_from_config()
	preview_hunger = tonumber(needs_state.hunger) or 100
	preview_thirst = tonumber(needs_state.thirst) or 100
	preview_addiction = tonumber(needs_state.addiction) or 0
end

local function settings_change_addiction(delta)
	local before = needs_state.addiction
	needs_state.addiction = clamp_percent(before + delta)
	preview_addiction = needs_state.addiction
	animate_gauge("addiction", before, "dev")
	save_needs_state()
	show_gauges()
end

local function settings_save_config_value(key, value)
	local default = DEFAULTS[key]
	if default == nil or type(value) ~= type(default) then
		return false
	end
	if type(migrated_settings.__ui_settings) ~= "table" then
		migrated_settings.__ui_settings = {}
	end
	migrated_settings.__ui_settings[key] = value
	migrated_settings.__ui_source[key] = file_source.signature(key)
	local previous = CONFIG[key]
	CONFIG[key] = value
	save_migrated_settings()
	if key == "enabled" and value ~= previous then
		pcall(vise.log, LOG_TAG .. "Survival system " .. (value and "enabled" or "disabled") .. " (menu)")
	end
	return true
end

local config_reload_timer = 0
vise.on_tick(function(dt)
	dt = type(dt) == "number" and dt or 1 / 60
	elapsed_time = elapsed_time + dt
	config_reload_timer = config_reload_timer - dt
	if config_reload_timer <= 0 then
		config_reload_timer = 2
		load_config()
		read_language()
	end
	if not CONFIG.enabled then
		map_hud.remaining, map_hud.down, map_hud.manually_closed = 0, false, false
		drug_health.reset()
		hunger_audio.reset("mod disabled")
		overdose.audio_stop()
		overdose.lens_clear()
		return
	end
	frame_counter = frame_counter + 1

	update_hud_placement(dt)
	local eat_pressed, drink_pressed = key_pressed(CONFIG.key_eat), key_pressed(CONFIG.key_drink)
	if eat_pressed and hud_edit == nil then
		eat()
	end
	if drink_pressed and hud_edit == nil then
		drink()
	end
	if CONFIG.gamepad then
		local combo = gamepad_pressed("LB") and gamepad_pressed("RB")
		local up, down = combo and gamepad_pressed("DPAD_UP"), combo and gamepad_pressed("DPAD_DOWN")
		if up and not previous_key_state.pad_up then
			eat()
		end
		if down and not previous_key_state.pad_down then
			drink()
		end
		previous_key_state.pad_up, previous_key_state.pad_down = up, down
	end
	gauge_timer = math.max(0, gauge_timer - dt)
	if key_pressed(CONFIG.key_gauges) then
		gauges_pinned = not gauges_pinned
		show_gauges()
	end

	local t = N("timer")
	local s
	if type(t) == "number" then
		if previous_timer ~= nil and t == previous_timer then
			paused_time = paused_time + dt
		else
			paused_time, last_advance = 0, real_time()
		end
		s = previous_timer and (t - previous_timer) / 1000 or 0
		previous_timer = t
	else
		s = dt
	end
	black_screen = N("faded") == true
	update_map_visibility(dt)
	update_draw_state(dt)
	if s <= 0 then
		if is_paused() then
			drug_health.reset()
			hunger_audio.update(0, false)
			overdose.audio_stop()
			overdose.lens_clear()
		else
			hunger_audio.update(0, nil)
		end
		return
	end
	if s > 1 then
		s = 1
	end
	game_clock = game_clock + s

	local me = N("ped")
	if not is_valid_handle(me) then
		drug_health.reset()
		hunger_audio.update(0, false)
		overdose.audio_stop()
		overdose.lens_clear()
		return
	end
	if N("dead", me) == true then
		drug_health.reset()
		overdose.reset()
		hunger_audio.reset("player dead")
		dead, health_reference, damage_accumulator, time_at_zero = true, nil, 0, 0
		forget_held_item()
		return
	end
	if dead then
		dead = false
		needs_state.hunger = math.max(needs_state.hunger, CONFIG.after_death)
		needs_state.thirst = math.max(needs_state.thirst, CONFIG.after_death)
		previous_needs.hunger, previous_needs.thirst = needs_state.hunger, needs_state.thirst
		animations = {}
		save_needs_state()
	end
	if black_screen then
		drug_health.reset()
		hunger_audio.update(0, false)
		overdose.audio_stop()
		overdose.lens_clear()
		return
	end
	update_notifications(s)
	if overdose.is_damaging() then drug_health.reset() else drug_health.update(me, s) end
	process_game_consumption(me, s)   
	if is_mission_active() then
		hunger_audio.update(0, false)
		overdose.audio_stop()
		overdose.lens_clear()
		return
	end

	overdose.update(s, me)
	overdose.audio_update(s, not is_paused())
	overdose.lens_update(s, not is_paused())
	update_needs(s, me)
	update_stamina_effect(me)
	hunger_audio.update(s, not is_paused())

	health_accumulator = health_accumulator + s
	if health_accumulator >= 30 then
		health_accumulator = 0
		save_needs_state()
	end
end)

-- Vice Needs custom neon UI.
-- The UI Kit is only the screen/focus/input host. All controls below edit the
-- existing CONFIG fields, persist through VISE storage, and never replace the
-- F6 open/close mechanism or the mod's HUD callbacks.
local ui_kit_ok, UI_KIT = pcall(require, "ui_kit")
local settings_screen = nil
local settings_key_was_down = false
local settings_ui_error_logged = nil

local NEON_PINK      = { 255,  61, 209, 1.00 }
local NEON_CYAN      = {  56, 224, 255, 1.00 }
local NEON_PURPLE    = { 179, 107, 255, 1.00 }
local NEON_ADDICTION = { 230,  31, 140, 1.00 }
local NEON_DARK   = {   8,   3,  19, 0.99 }
local NEON_PANEL  = {  17,   8,  31, 0.99 }
local NEON_CARD   = {  25,  13,  43, 0.99 }
local NEON_CARD_2 = {  33,  15,  51, 0.99 }
local NEON_TEXT   = { 238, 235, 249, 1.00 }
local NEON_MUTED  = { 157, 145, 177, 1.00 }
local NEON_TRACK  = {  55,  39,  68, 1.00 }
local NEON_GREEN  = {  61, 220, 126, 1.00 }
local NEON_RED    = { 245,  77, 104, 1.00 }

local SETTINGS_TABS = { "GENERAL", "NEEDS", "ITEMS", "SURVIVAL", "STAMINA", "HUD", "CONTROLS", "DEV MODE" }
local settings_tab = "GENERAL"
local settings_selection = {
	GENERAL = 1, NEEDS = 1, ITEMS = 1, SURVIVAL = 1, STAMINA = 1, HUD = 1, CONTROLS = 1, ["DEV MODE"] = 1,
}
local SETTINGS_FIELDS = {
	GENERAL = {
		{ key = "enabled", label = "ENABLE VICE NEEDS", desc = "Turn the complete survival system on or off.", kind = "bool" },
		{ key = "text_language", label = "TEXT LANGUAGE", desc = "All notifications are displayed in English.", kind = "enum", options = {{"en", "ENGLISH"}} },
		{ key = "notifications", label = "SHOW NOTIFICATIONS", desc = "Show the three one-time session notifications.", kind = "bool" },
		{ key = "text_hunger", label = "HUNGER NOTIFICATION TEXT", desc = "Empty uses the mod's built-in hunger message.", kind = "text", max = 180 },
		{ key = "text_thirst", label = "THIRST NOTIFICATION TEXT", desc = "Empty uses the mod's built-in thirst message.", kind = "text", max = 180 },
		{ key = "text_alcohol", label = "FIRST ALCOHOL TEXT", desc = "Empty uses the mod's built-in alcohol message.", kind = "text", max = 180 },
		{ key = "sounds", label = "CONSUMPTION SOUNDS", desc = "Play the small sound for each bite or sip.", kind = "bool" },
	},
	NEEDS = {
		{ key = "speed", label = "NEED DRAIN SPEED", desc = "Global hunger, thirst and addiction drain multiplier.", kind = "number", min = 0.10, max = 5.00, step = 0.05, decimals = 2, suffix = "x" },
		{ key = "hunger_minutes", label = "HUNGER TO EMPTY", desc = "Minutes from 100% to 0% while resting, before the speed multiplier.", kind = "number", min = 1, max = 1440, step = 1, suffix = " min" },
		{ key = "thirst_minutes", label = "THIRST TO EMPTY", desc = "Minutes from 100% to 0% while resting, before the speed multiplier.", kind = "number", min = 1, max = 1440, step = 1, suffix = " min" },
		{ key = "addiction_minutes", label = "ADDICTION TO EMPTY", desc = "Minutes from 100% to 0% without another addictive substance, before the speed multiplier.", kind = "number", min = 1, max = 1440, step = 1, suffix = " min" },
		{ key = "key_food_points", label = "KEY FOOD POINTS", desc = "Hunger points restored by the eat key.", kind = "number", min = 0, max = 100, step = 1, suffix = " pts" },
		{ key = "key_drink_points", label = "KEY DRINK POINTS", desc = "Thirst points restored by the drink key.", kind = "number", min = 0, max = 100, step = 1, suffix = " pts" },
		{ key = "key_wait", label = "KEY USE COOLDOWN", desc = "Seconds between two key-based meals or drinks.", kind = "number", min = 0, max = 3600, step = 1, suffix = " sec" },
		{ key = "game_items", label = "CONSUME GAME ITEMS", desc = "Apply effects only to items registered in the manual whitelist.", kind = "bool" },
	},
	ITEMS = {},
	SURVIVAL = {
		{ key = "zero_mode", label = "WHEN A NEED REACHES ZERO", desc = "Death, health loss with a floor, or stamina-only penalty.", kind = "enum", options = { {"dead", "DEATH"}, {"weak", "WEAK (HEALTH FLOOR)"}, {"stamina", "STAMINA ONLY"} } },
		{ key = "zero_delay", label = "ZERO NEED DELAY", desc = "Seconds at 0% before health loss begins.", kind = "number", min = 0, max = 3600, step = 1, suffix = " sec" },
		{ key = "damage", label = "HEALTH LOSS", desc = "Fraction of max health lost per 5 seconds at full penalty.", kind = "number", min = 0, max = 1, step = 0.005, decimals = 3 },
		{ key = "health_floor", label = "HEALTH FLOOR", desc = "Lowest health fraction allowed in WEAK mode.", kind = "number", min = 0, max = 1, step = 0.01, decimals = 2 },
		{ key = "after_death", label = "GAUGES AFTER DEATH", desc = "Minimum hunger and thirst restored after respawning.", kind = "number", min = 0, max = 100, step = 1, suffix = "%" },
		{ key = "missions", label = "PAUSE DURING STORY MISSIONS", desc = "Pause hunger and thirst drain during story missions.", kind = "bool" },
	},
	STAMINA = {
		{ key = "stamina_effect", label = "ENABLE STAMINA EFFECTS", desc = "Apply stamina penalties when hunger, thirst or addiction is low.", kind = "bool" },
		{ key = "threshold", label = "STAMINA EFFECT THRESHOLD", desc = "Percentage below which the stamina penalty starts.", kind = "number", min = 0, max = 100, step = 1, suffix = "%" },
		{ key = "stamina_extra_cost", label = "EXTRA STAMINA COST", desc = "Extra stamina cost while running or sprinting (0.5 = +50%).", kind = "number", min = 0, max = 5, step = 0.05, decimals = 2 },
		{ key = "stamina_slow_recovery", label = "SLOW STAMINA RECOVERY", desc = "Recovery reduction while resting (0.5 = half speed).", kind = "number", min = 0, max = 1, step = 0.05, decimals = 2 },
	},
	HUD = {
		{ key = "gauges", label = "GAUGE VISIBILITY", desc = "Choose when hunger and thirst gauges appear.", kind = "enum", options = { {"with_map", "WITH MAP"}, {"always", "ALWAYS"}, {"low", "ONLY BELOW 50%"}, {"never", "NEVER"} } },
		{ key = "map_seconds", label = "MAP DISPLAY DURATION", desc = "Seconds gauges stay visible after opening the map.", kind = "number", min = 0, max = 300, step = 1, suffix = " sec" },
		{ key = "style", label = "GAUGE STYLE", desc = "Thin game-like bars or a labelled panel.", kind = "enum", options = { {"thin_style", "THIN"}, {"panel", "PANEL"} } },
		{ key = "low_end_mode", label = "LOW END MODE", desc = "Simplify gauge animations for lower-end PCs.", kind = "bool" },
		{ key = "position", label = "GAUGE POSITION", desc = "Screen anchor used before X/Y offsets are applied.", kind = "enum", options = { {"stamina", "UNDER HEALTH / STAMINA"}, {"map", "RIGHT OF MINIMAP"}, {"bottom_right", "BOTTOM RIGHT"}, {"bottom_left", "BOTTOM LEFT"}, {"top_right", "TOP RIGHT"}, {"top_left", "TOP LEFT"} } },
		{ key = "x", label = "HORIZONTAL OFFSET", desc = "Pixels at 1080p: positive right, negative left.", kind = "number", min = -1920, max = 1920, step = 1, suffix = " px" },
		{ key = "y", label = "VERTICAL OFFSET", desc = "Pixels at 1080p: positive down, negative up.", kind = "number", min = -1080, max = 1080, step = 1, suffix = " px" },
		{ key = "size", label = "GAUGE SIZE", desc = "Scale from half size to three times the normal size.", kind = "number", min = 0.5, max = 3, step = 0.05, decimals = 2, suffix = "x" },
		{ key = "opacity", label = "GAUGE OPACITY", desc = "HUD gauge opacity: 1.0 is fully opaque.", kind = "number", min = 0.1, max = 1, step = 0.05, decimals = 2 },
	},
	CONTROLS = {
		{ key = "key_eat", label = "EAT KEY", desc = "Keyboard key used to eat; empty disables it.", kind = "text", max = 32 },
		{ key = "key_drink", label = "DRINK KEY", desc = "Keyboard key used to drink; empty disables it.", kind = "text", max = 32 },
		{ key = "gamepad", label = "GAMEPAD SUPPORT", desc = "LB + RB + D-pad up to eat, down to drink.", kind = "bool" },
		{ key = "key_place", label = "HUD MOVE KEY", desc = "Configured key for the HUD placement control.", kind = "text", max = 32 },
		{ key = "map_keys", label = "MAP KEYS", desc = "Space-separated keyboard keys that show the map.", kind = "text", max = 64 },
		{ key = "key_gauges", label = "PIN GAUGES KEY", desc = "Keep gauges visible or hide them again.", kind = "text", max = 32 },
	},
}
local DEV_ITEMS = { "add_hunger", "add_thirst", "add_addiction", "remove_hunger", "remove_thirst", "remove_addiction", "show_overdose", "overdose_test", "overdose_luck", "close" }
local DEV_OVERDOSE_FIELDS = {
	{ key = "overdose_luck", label = "OVERDOSE LUCK (50/50)", desc = "ON: 50% survival chance at full risk. OFF: always fatal.", kind = "bool" },
	{ key = "show_overdose", label = "SHOW SKULL GAUGE", desc = "Keep the black skull gauge visible independently of the normal HUD.", kind = "bool" },
	{ key = "overdose_test", label = "TEST DELAY (5 SEC)", desc = "After the 3-second check, use a 5-second fatal countdown.", kind = "bool" },
}
local SETTINGS_VISIBLE_ROWS = 4
local SETTINGS_ROW_HEIGHT = 66
local settings_scroll = {}

local function settings_clamp(value, low, high)
	return math.max(low, math.min(high, value))
end

local function settings_tab_step(direction)
	local current = 1
	for i, name in ipairs(SETTINGS_TABS) do
		if name == settings_tab then current = i break end
	end
	current = ((current - 1 + direction) % #SETTINGS_TABS) + 1
	settings_tab = SETTINGS_TABS[current]
end

local function settings_items_for_tab()
	if settings_tab == "DEV MODE" then return DEV_ITEMS end
	return SETTINGS_FIELDS[settings_tab] or SETTINGS_FIELDS.GENERAL
end

local function settings_selected_item()
	local items = settings_items_for_tab()
	local index = settings_clamp(settings_selection[settings_tab] or 1, 1, #items)
	settings_selection[settings_tab] = index
	return items[index], index, #items
end

local function settings_field_value(field)
	local value = CONFIG[field.key]
	if field.kind == "bool" then return value == true and "ON" or "OFF" end
	if field.kind == "enum" then
		for _, option in ipairs(field.options) do
			if option[1] == value then return option[2] end
		end
		return tostring(value)
	end
	if field.kind == "number" then
		local number = tonumber(value) or 0
		local formatted = field.decimals and string.format("%0." .. tostring(field.decimals) .. "f", number) or tostring(math.floor(number + 0.5))
		return formatted .. (field.suffix or "")
	end
	local text = tostring(value or "")
	if text == "" then return "<DEFAULT / EMPTY>" end
	text = string.gsub(text, "%s+", " ")
	if #text > 30 then text = string.sub(text, 1, 27) .. "..." end
	return text
end

local function settings_save_field(field, value)
	if not settings_save_config_value(field.key, value) then return false end
	if field.key == "zero_mode" then
		settings_save_config_value("deadly", value == "dead")
	elseif field.key == "text_language" then
		read_language()
	elseif field.key == "overdose_luck" then
		pcall(vise.log, LOG_TAG .. "Overdose luck setting: " .. (value and "ON (50/50)" or "OFF"))
	end
	return true
end

local function settings_adjust_field(field, direction)
	if field.kind == "bool" then
		settings_save_field(field, CONFIG[field.key] ~= true)
	elseif field.kind == "enum" then
		local current = 1
		for i, option in ipairs(field.options) do
			if option[1] == CONFIG[field.key] then current = i break end
		end
		current = ((current - 1 + direction) % #field.options) + 1
		settings_save_field(field, field.options[current][1])
	elseif field.kind == "number" then
		local current = tonumber(CONFIG[field.key]) or 0
		local next_value = settings_clamp(current + direction * field.step, field.min, field.max)
		if field.decimals then
			local factor = 10 ^ field.decimals
			next_value = math.floor(next_value * factor + (next_value >= 0 and 0.5 or -0.5)) / factor
		end
		settings_save_field(field, next_value)
	end
end

local function settings_open_editor(field)
	if type(UI_KIT) ~= "table" or type(UI_KIT.keyboard) ~= "function" then
		pcall(vise.log, LOG_TAG .. "Text entry unavailable: UI Kit keyboard API missing")
		return
	end
	local current = CONFIG[field.key]
	local keyboard_ok, keyboard = pcall(UI_KIT.keyboard, {
		title = "EDIT " .. field.label,
		value = tostring(current == nil and "" or current),
		max = field.max or 32,
		on_done = function(value)
			if field.kind == "number" then
				local parsed = tonumber(value)
				if parsed == nil then
					pcall(vise.log, LOG_TAG .. "Invalid number for " .. field.label)
					return
				end
				parsed = settings_clamp(parsed, field.min, field.max)
				if field.decimals then
					local factor = 10 ^ field.decimals
					parsed = math.floor(parsed * factor + (parsed >= 0 and 0.5 or -0.5)) / factor
				end
				settings_save_field(field, parsed)
			else
				local entered = tostring(value or "")
				if field.key == "key_eat" or field.key == "key_drink" or field.key == "key_place"
					or field.key == "map_keys" or field.key == "key_gauges" then
					entered = string.upper(entered)
				end
				settings_save_field(field, entered)
			end
		end,
	})
	if not keyboard_ok or type(keyboard) ~= "table" or type(keyboard.open) ~= "function" then
		pcall(vise.log, LOG_TAG .. "Could not open settings editor: " .. tostring(keyboard))
		return
	end
	local opened, open_error = pcall(function() keyboard:open() end)
	if not opened then pcall(vise.log, LOG_TAG .. "Could not open settings editor: " .. tostring(open_error)) end
end

local function settings_activate_selected()
	local item = settings_selected_item()
	if settings_tab == "DEV MODE" then
		if item == "add_hunger" then
			needs_state.hunger = math.min(100, needs_state.hunger + 30); previous_needs.hunger = needs_state.hunger; preview_hunger = needs_state.hunger; save_needs_state(); show_gauges()
		elseif item == "add_thirst" then
			needs_state.thirst = math.min(100, needs_state.thirst + 30); previous_needs.thirst = needs_state.thirst; preview_thirst = needs_state.thirst; save_needs_state(); show_gauges()
		elseif item == "remove_hunger" then
			needs_state.hunger = math.max(0, needs_state.hunger - 30); previous_needs.hunger = needs_state.hunger; preview_hunger = needs_state.hunger; save_needs_state(); show_gauges()
		elseif item == "remove_thirst" then
			needs_state.thirst = math.max(0, needs_state.thirst - 30); previous_needs.thirst = needs_state.thirst; preview_thirst = needs_state.thirst; save_needs_state(); show_gauges()
		elseif item == "add_addiction" then
			settings_change_addiction(30)
		elseif item == "remove_addiction" then
			settings_change_addiction(-30)
		elseif item == "show_overdose" or item == "overdose_test" or item == "overdose_luck" then
			settings_save_config_value(item, not CONFIG[item])
		elseif item == "close" then return false end
		return true
	end
	if item.kind == "bool" then
		settings_adjust_field(item, 1)
	elseif item.kind == "enum" then
		settings_adjust_field(item, 1)
	elseif item.kind == "number" or item.kind == "text" then
		settings_open_editor(item)
	end
	return true
end

local function settings_screen_update(self, dt)
	if settings_tab == "DEV MODE" then settings_refresh_from_config() end
	local input = UI_KIT.input
	if type(input) ~= "table" or type(input.pressed) ~= "function" then return true end
	if input.pressed("back") then return false end
	if input.pressed("tab_left") then settings_tab_step(-1)
	elseif input.pressed("tab_right") then settings_tab_step(1) end
	if settings_tab == "ITEMS" then return true end
	local item, index, count = settings_selected_item()
	if input.pressed("up") then
		settings_selection[settings_tab] = math.max(1, index - 1)
	elseif input.pressed("down") then
		settings_selection[settings_tab] = math.min(count, index + 1)
	end
	if input.pressed("left") then
		if settings_tab ~= "DEV MODE" and item.kind ~= "text" then settings_adjust_field(item, -1) end
	elseif input.pressed("right") then
		if settings_tab ~= "DEV MODE" and item.kind ~= "text" then settings_adjust_field(item, 1) end
	end
	if input.pressed("accept") then return settings_activate_selected() end
	return true
end

local function settings_draw_text(draw, text, x, y, size, color, face, align)
	draw.text(text, x, y, {
		size = size or 18,
		face = face or "plain",
		color = color or NEON_TEXT,
		align = align or "left",
		-- Text shadows duplicate every glyph as another game sprite. The game
		-- shares a strict 360-sprite budget across all scripts, so keep settings
		-- text single-pass to prevent the editor from starving other UI.
		shadow = false,
	})
end

local function settings_draw_section(draw, title, x, y, width, accent)
	settings_draw_text(draw, title, x, y, 16, accent, "condensed")
	draw.rect(x, y + 22, width, 1.5, { accent[1], accent[2], accent[3], 0.65 })
end

local function settings_draw_button(draw, label, x, y, width, height, accent, selected)
	local bg = selected and NEON_CARD_2 or NEON_CARD
	if selected then draw.shadow(x, y, width, height, 7, { accent[1], accent[2], accent[3], 0.20 }) end
	draw.round_rect(x, y, width, height, 8, bg)
	draw.frame(x, y, width, height, selected and 2 or 1, selected and accent or { 77, 54, 91, 1 })
	settings_draw_text(draw, label, x + width / 2, y + (height - 18) / 2, 15, NEON_TEXT, "condensed", "center")
end

local function settings_draw_switch(draw, x, y, active)
	settings_draw_text(draw, "MOD STATUS", x, y, 13, NEON_MUTED, "condensed")
	local pill_x, pill_y, pill_w, pill_h = x + 1, y + 20, 118, 32
	local accent = active and NEON_GREEN or NEON_RED
	draw.round_rect(pill_x, pill_y, pill_w, pill_h, 16, active and { 18, 83, 49, 1 } or { 88, 25, 42, 1 })
	draw.frame(pill_x, pill_y, pill_w, pill_h, 1, accent)
	draw.shape("circle", active and pill_x + pill_w - 27 or pill_x + 5, pill_y + 5, 22, 22, accent)
	settings_draw_text(draw, active and "ACTIVE" or "DISABLED", pill_x + pill_w / 2, pill_y + 9, 12, NEON_TEXT, "condensed", "center")
end

local function settings_draw_tabs(draw, x, y, width)
	local gap, columns, tab_h, row_gap = 7, 4, 36, 6
	local tab_w = (width - gap * (columns - 1)) / columns
	for i, name in ipairs(SETTINGS_TABS) do
		local row = math.floor((i - 1) / columns)
		local col = (i - 1) % columns
		local tx, ty = x + col * (tab_w + gap), y + row * (tab_h + row_gap)
		local accent = if name == "GENERAL" or name == "NEEDS" then NEON_PINK elseif name == "HUD" or name == "CONTROLS" then NEON_CYAN elseif name == "DEV MODE" then NEON_PURPLE else NEON_GREEN
		local selected = settings_tab == name
		draw.round_rect(tx, ty, tab_w, tab_h, 7, selected and { 42, 18, 53, 1 } or NEON_CARD)
		draw.frame(tx, ty, tab_w, tab_h, selected and 2 or 1, selected and accent or { 64, 47, 78, 1 })
		settings_draw_text(draw, name, tx + tab_w / 2, ty + 10, 14, selected and accent or NEON_TEXT, "condensed", "center")
	end
end

local function settings_draw_field(draw, field, x, y, width, selected)
	local accent = selected and NEON_PINK or NEON_PURPLE
	local bg = selected and NEON_CARD_2 or NEON_CARD
	if selected then draw.shadow(x, y, width, 59, 6, { accent[1], accent[2], accent[3], 0.18 }) end
	draw.round_rect(x, y, width, 59, 7, bg)
	draw.frame(x, y, width, 59, selected and 2 or 1, selected and accent or { 67, 49, 83, 1 })
	settings_draw_text(draw, field.label, x + 12, y + 7, 14, NEON_TEXT, "condensed")
	local value = settings_field_value(field)
	local value_color = field.kind == "bool" and (CONFIG[field.key] and NEON_GREEN or NEON_RED)
		or (field.key == "opacity" and NEON_CYAN) or NEON_CYAN
	if #value > 40 then value = string.sub(value, 1, 37) .. "..." end
	settings_draw_text(draw, value, x + width - 12, y + 7, 13, value_color, "condensed", "right")
	-- Keep the full explanation for the selected row only. Drawing every
	-- description on every frame consumed most of the shared sprite budget.
	if selected then
		local desc = field.desc or ""
		if #desc > 72 then desc = string.sub(desc, 1, 69) .. "..." end
		settings_draw_text(draw, desc, x + 12, y + 32, 11, NEON_MUTED, "plain")
	else
		local hint = if field.kind == "bool" then "ENTER: TOGGLE"
			elseif field.kind == "number" or field.kind == "enum" then "LEFT / RIGHT: CHANGE"
			else "ENTER: EDIT"
		settings_draw_text(draw, hint, x + 12, y + 34, 10, NEON_MUTED, "plain")
	end
	if field.kind == "number" then
		local current = tonumber(CONFIG[field.key]) or 0
		local ratio = settings_clamp((current - field.min) / math.max(0.0001, field.max - field.min), 0, 1)
		local bar_x, bar_y, bar_w = x + 12, y + 51, width - 24
		draw.round_rect(bar_x, bar_y, bar_w, 3, 2, NEON_TRACK)
		if ratio > 0 then draw.round_rect(bar_x, bar_y, bar_w * ratio, 3, 2, selected and accent or NEON_CYAN) end
	end
end

local function settings_draw_setting_list(draw, x, y, width)
	local fields = settings_items_for_tab()
	local _, selected_index, count = settings_selected_item()
	local first = math.max(1, math.min(selected_index - 3, math.max(1, count - SETTINGS_VISIBLE_ROWS + 1)))
	settings_scroll[settings_tab] = first
	settings_draw_section(draw, settings_tab .. " SETTINGS", x, y, width, settings_tab == "HUD" and NEON_CYAN or NEON_PINK)
	local visible = math.min(SETTINGS_VISIBLE_ROWS, count - first + 1)
	for offset = 0, visible - 1 do
		local i = first + offset
		settings_draw_field(draw, fields[i], x, y + 31 + offset * SETTINGS_ROW_HEIGHT, width, i == selected_index)
	end
	local last = math.min(count, first + SETTINGS_VISIBLE_ROWS - 1)
	settings_draw_text(draw, string.format("SHOWING %d-%d OF %d  |  UP / DOWN", first, last, count),
		x + width, y + 31 + visible * SETTINGS_ROW_HEIGHT + 3, 10, NEON_MUTED, "plain", "right")
end

local function settings_draw_value_card(draw, label, value, x, y, width, accent)
	draw.round_rect(x, y, width, 58, 8, NEON_CARD)
	draw.frame(x, y, width, 58, 1, { 69, 49, 85, 1 })
	settings_draw_text(draw, label, x + 12, y + 8, 13, NEON_MUTED, "condensed")
	settings_draw_text(draw, tostring(math.floor(value)) .. " / 100", x + 12, y + 29, 21, accent, "heavy")
	local bar_x, bar_y, bar_w = x + width - 112, y + 37, 98
	draw.round_rect(bar_x, bar_y, bar_w, 6, 3, NEON_TRACK)
	local fill_w = bar_w * settings_clamp(value / 100, 0, 1)
	if fill_w > 0 then draw.round_rect(bar_x, bar_y, fill_w, 6, 3, accent) end
end

local function settings_draw_dev(draw, x, y, width)
	local selected = settings_selected_item()
	settings_draw_section(draw, "LIVE NEED VALUES", x, y, width, NEON_PURPLE)
	local gap, third = 8, (width - 16) / 3
	settings_draw_value_card(draw, "CURRENT HUNGER", preview_hunger, x, y + 29, third, NEON_PINK)
	settings_draw_value_card(draw, "CURRENT THIRST", preview_thirst, x + third + gap, y + 29, third, NEON_CYAN)
	settings_draw_value_card(draw, "CURRENT ADDICTION", preview_addiction, x + (third + gap) * 2, y + 29, third, NEON_ADDICTION)
	settings_draw_section(draw, "INCREASE NEEDS", x, y + 101, width, NEON_GREEN)
	settings_draw_button(draw, "+  ADD HUNGER  +30", x, y + 129, third, 38, NEON_GREEN, selected == "add_hunger")
	settings_draw_button(draw, "+  ADD THIRST  +30", x + third + gap, y + 129, third, 38, NEON_GREEN, selected == "add_thirst")
	settings_draw_button(draw, "+  ADD ADDICTION  +30", x + (third + gap) * 2, y + 129, third, 38, NEON_ADDICTION, selected == "add_addiction")
	settings_draw_section(draw, "DECREASE NEEDS", x, y + 178, width, NEON_RED)
	settings_draw_button(draw, "-  REMOVE HUNGER  -30", x, y + 206, third, 38, NEON_RED, selected == "remove_hunger")
	settings_draw_button(draw, "-  REMOVE THIRST  -30", x + third + gap, y + 206, third, 38, NEON_RED, selected == "remove_thirst")
	settings_draw_button(draw, "-  REMOVE ADDICTION  -30", x + (third + gap) * 2, y + 206, third, 38, NEON_ADDICTION, selected == "remove_addiction")
	settings_draw_button(draw, "SHOW OVERDOSE GAUGE: " .. (CONFIG.show_overdose and "ON" or "OFF"), x, y + 260, width, 36, NEON_PURPLE, selected == "show_overdose")
	settings_draw_button(draw, "OVERDOSE TEST DELAY (5 SEC): " .. (CONFIG.overdose_test and "ON" or "OFF"), x, y + 304, width, 36, NEON_PURPLE, selected == "overdose_test")
	settings_draw_button(draw, "OVERDOSE LUCK (50/50): " .. (CONFIG.overdose_luck and "ON" or "OFF"), x, y + 348, width, 36, NEON_PURPLE, selected == "overdose_luck")
	settings_draw_button(draw, "CLOSE SETTINGS", x, y + 399, width, 36, NEON_PINK, selected == "close")
end

local function settings_screen_draw(self, on_top)
	if on_top ~= true then return end
	local draw = UI_KIT.draw
	if type(draw) ~= "table" or type(draw.rect) ~= "function" or type(draw.round_rect) ~= "function"
		or type(draw.text) ~= "function" or type(draw.frame) ~= "function" then return end
	-- UI Kit drawing uses virtual UI units (1080 units high), not physical pixels.
	-- Using vise.ui.viewport_size() here mixes pixel dimensions with UI units and
	-- pushes the lower settings rows off-screen on non-1080p displays.
	local viewport_w, viewport_h = 1920, 1080
	if type(draw.width) == "function" and type(draw.height) == "function" then
		local ok_size, current_w, current_h = pcall(function()
			return draw.width(), draw.height()
		end)
		if ok_size and type(current_w) == "number" and type(current_h) == "number"
			and current_w > 0 and current_h > 0 then
			viewport_w, viewport_h = current_w, current_h
		end
	end
	local panel_w, panel_h = math.min(820, viewport_w - 32), math.min(860, viewport_h - 32)
	local panel_x, panel_y = math.floor((viewport_w - panel_w) / 2), math.floor((viewport_h - panel_h) / 2)
	local main_background = NEON_DARK
	local inner_background = NEON_PANEL
	draw.shadow(panel_x, panel_y, panel_w, panel_h, 16, { NEON_PINK[1], NEON_PINK[2], NEON_PINK[3], 0.20 })
	draw.round_rect(panel_x, panel_y, panel_w, panel_h, 14, main_background)
	draw.frame(panel_x, panel_y, panel_w, panel_h, 2, { 133, 48, 174, 1 })
	draw.round_rect(panel_x + 5, panel_y + 5, panel_w - 10, panel_h - 10, 11, inner_background)
	settings_draw_text(draw, "VICE NEEDS", panel_x + 24, panel_y + 18, 29, NEON_PINK, "heavy")
	settings_draw_text(draw, "SETTINGS", panel_x + 24, panel_y + 52, 25, NEON_CYAN, "heavy")
	settings_draw_switch(draw, panel_x + panel_w - 145, panel_y + 19, CONFIG.enabled == true)
	draw.rect(panel_x + 22, panel_y + 96, panel_w - 44, 1.5, { 121, 55, 153, 0.85 })
	settings_draw_tabs(draw, panel_x + 22, panel_y + 110, panel_w - 44)
	local content_x, content_y, content_w = panel_x + 24, panel_y + 202, panel_w - 48
	if settings_tab == "DEV MODE" then
		settings_draw_dev(draw, content_x, content_y, content_w)
	elseif settings_tab == "ITEMS" then
		settings_draw_section(draw, "MANUAL ITEM WHITELIST", content_x, content_y, content_w, NEON_PURPLE)
		settings_draw_text(draw, "Register every consumable manually in", content_x + 8, content_y + 42, 14, NEON_TEXT, "plain")
		settings_draw_text(draw, "vice_needs_settings.luau under SETTINGS.items.", content_x + 8, content_y + 64, 14, NEON_CYAN, "plain")
		settings_draw_text(draw, "Unknown items always have zero effects.", content_x + 8, content_y + 100, 14, NEON_MUTED, "plain")
		settings_draw_text(draw, "Addictive items fill the Addiction bar using their configured points.", content_x + 8, content_y + 122, 14, NEON_MUTED, "plain")
	else
		settings_draw_setting_list(draw, content_x, content_y, content_w)
	end
	draw.rect(panel_x + 22, panel_y + panel_h - 48, panel_w - 44, 1.5, { 105, 54, 130, 0.70 })
	settings_draw_text(draw, "LIVE CONFIG  |  AUTO-SAVED", panel_x + 24, panel_y + panel_h - 34, 11, { 164, 135, 183, 1 }, "condensed")
	settings_draw_text(draw, "Q / E: TABS    ARROWS: SELECT / CHANGE    ENTER: EDIT    BACKSPACE: CLOSE",
		panel_x + panel_w - 24, panel_y + panel_h - 34, 10, NEON_MUTED, "plain", "right")
end

local function settings_native_field_row(field)
	local label = field.label
	if field.kind == "bool" then
		return UI_KIT.toggle(label, CONFIG[field.key] == true, function(value)
			settings_save_field(field, value)
		end, { desc = field.desc })
	elseif field.kind == "enum" then
		local options, selected = {}, 1
		for i, option in ipairs(field.options) do
			table.insert(options, option[2])
			if option[1] == CONFIG[field.key] then selected = i end
		end
		return UI_KIT.choice(label, options, selected, function(_, index)
			local option = field.options[index]
			if option then settings_save_field(field, option[1]) end
		end, { desc = field.desc })
	elseif field.kind == "number" then
		return UI_KIT.slider(label, {
			min = field.min, max = field.max, step = field.step,
			value = settings_clamp(tonumber(CONFIG[field.key]) or field.min, field.min, field.max),
			format = field.decimals and ("%." .. tostring(field.decimals) .. "f") or "%d",
		}, function(value)
			if field.decimals then
				local factor = 10 ^ field.decimals
				value = math.floor(value * factor + 0.5) / factor
			end
			settings_save_field(field, value)
		end)
	else
		return UI_KIT.action(label .. ": " .. settings_field_value(field), function()
			settings_open_editor(field)
		end, { desc = field.desc })
	end
end

local function settings_build_native_screen()
	local page_tabs = {}
	local tab_lists = {}
	for _, tab_name in ipairs(SETTINGS_TABS) do
		local rows = {}
		if tab_name == "ITEMS" then
			table.insert(rows, UI_KIT.info("MANUAL ITEM WHITELIST", "Register each item in vice_needs_settings.luau under SETTINGS.items. Unregistered items have no effects. Addictive items fill the Addiction bar using their configured points."))
		elseif tab_name == "DEV MODE" then
			-- The native UI sprite cap clipped the bottom rows. Place the three
			-- overdose controls first and use compact labels for all dev actions.
			for _, field in ipairs(DEV_OVERDOSE_FIELDS) do
				table.insert(rows, settings_native_field_row(field))
			end
			table.insert(rows, UI_KIT.action("HUNGER +30", function()
				needs_state.hunger = math.min(100, needs_state.hunger + 30); previous_needs.hunger = needs_state.hunger; preview_hunger = needs_state.hunger; save_needs_state(); show_gauges()
			end))
			table.insert(rows, UI_KIT.action("THIRST +30", function()
				needs_state.thirst = math.min(100, needs_state.thirst + 30); previous_needs.thirst = needs_state.thirst; preview_thirst = needs_state.thirst; save_needs_state(); show_gauges()
			end))
			table.insert(rows, UI_KIT.action("HUNGER -30", function()
				needs_state.hunger = math.max(0, needs_state.hunger - 30); previous_needs.hunger = needs_state.hunger; preview_hunger = needs_state.hunger; save_needs_state(); show_gauges()
			end))
			table.insert(rows, UI_KIT.action("THIRST -30", function()
				needs_state.thirst = math.max(0, needs_state.thirst - 30); previous_needs.thirst = needs_state.thirst; preview_thirst = needs_state.thirst; save_needs_state(); show_gauges()
			end))
			table.insert(rows, UI_KIT.action("ADDICTION +30", function()
				settings_change_addiction(30)
			end))
			table.insert(rows, UI_KIT.action("ADDICTION -30", function()
				settings_change_addiction(-30)
			end))
		else
			for _, field in ipairs(SETTINGS_FIELDS[tab_name] or {}) do
				table.insert(rows, settings_native_field_row(field))
			end
		end
		table.insert(page_tabs, { name = tab_name, rows = rows })
	end
	local page
	page = UI_KIT.page({
		title = "VICE NEEDS",
		tabs = page_tabs,
		hints = { { "back", "Close" } },
		on_open = function()
			settings_refresh_from_config()
			if page == nil then return end
			-- Refresh displayed controls from CONFIG whenever F6 opens the page.
			for i, tab_name in ipairs(SETTINGS_TABS) do
				local tab = page.tabs[i]
				local fields = tab_name == "DEV MODE" and DEV_OVERDOSE_FIELDS or SETTINGS_FIELDS[tab_name]
				local offset = 0
				if tab and tab.list and fields then
					for row_index, field in ipairs(fields) do
						local row = tab.list.rows[row_index + offset]
						if row then
							if field.kind == "bool" then row.value = CONFIG[field.key] == true
							elseif field.kind == "number" then row.value = settings_clamp(tonumber(CONFIG[field.key]) or field.min, field.min, field.max)
							elseif field.kind == "enum" then
								for option_index, option in ipairs(field.options) do
									if option[1] == CONFIG[field.key] then row.index = option_index; break end
								end
							end
						end
					end
				end
			end
			pcall(vise.log, LOG_TAG .. "full-screen settings page focused through UI Kit (F6); overdose luck " .. (CONFIG.overdose_luck and "ON (50/50)" or "OFF"))
		end,
	})
	return page
end

if ui_kit_ok and type(UI_KIT) == "table"
	and type(UI_KIT.toggle_open) == "function" and type(UI_KIT.unfocus) == "function"
	and type(UI_KIT.tick) == "function" and type(UI_KIT.page) == "function" then
	settings_screen = settings_build_native_screen()
	local function settings_ui_tick(dt)
		local ok_key, key_down = pcall(vise.input.is_key_down, 0x75) -- F6
		if ok_key then
			if key_down == true and not settings_key_was_down and settings_screen ~= nil then
				local ok_toggle, toggle_error = pcall(UI_KIT.toggle_open, settings_screen)
				if not ok_toggle then pcall(vise.log, LOG_TAG .. "F6 screen toggle failed: " .. tostring(toggle_error)) end
			end
			settings_key_was_down = key_down == true
		end
		local step = if type(dt) == "number" and dt > 0 then math.min(dt, 0.5) else (1 / 60)
		local ok_tick, tick_error = pcall(UI_KIT.tick, step)
		if not ok_tick and tostring(tick_error) ~= settings_ui_error_logged then
			settings_ui_error_logged = tostring(tick_error)
			pcall(vise.log, LOG_TAG .. "UI Kit tick failed: " .. tostring(tick_error))
		end
	end
	local ok_register, register_error = pcall(vise.on_tick, settings_ui_tick)
	if ok_register then
		pcall(vise.log, LOG_TAG .. "Vice Needs full-screen settings page registered; all settings remain CONFIG-bound")
	else
		pcall(vise.log, LOG_TAG .. "settings UI tick registration failed: " .. tostring(register_error))
	end
else
	pcall(vise.log, LOG_TAG .. "settings UI unavailable: UI Kit menu API missing; load error=" .. tostring(UI_KIT))
end

-- Keep unload cleanup in this scope so it can still access the private screen object.
if type(vise.on_unload) == "function" then
	pcall(vise.on_unload, function()
		drug_health.reset()
		hunger_audio.reset("script unload")
		overdose.audio_stop()
		overdose.lens_clear(true)
		if settings_screen ~= nil and UI_KIT ~= nil and type(UI_KIT.unfocus) == "function" then
			pcall(UI_KIT.unfocus, settings_screen)
		end
		save_needs_state()
	end)
end
end -- settings UI scope

local opacity = 1
local function rect(x, y, w, h, r, g, b, a, arrondi)
	vise.ui.draw_rect(x, y, w, h, r, g, b, a * opacity, arrondi)
end
local function mix(a, b, p)
	return a + (b - a) * p
end

local ORANGE, ROUGE = { 1.0, 0.5, 0.12 }, { 0.9, 0.28, 0.3 }
local FONDU = 4            
local function get_gauge_color(v, r, g, b)
	local s = CONFIG.threshold
	if v <= 10 then
		return ROUGE[1], ROUGE[2], ROUGE[3], 1
	end
	if v <= s then
		local p = (v - 10) / (s - 10)
		return mix(ROUGE[1], ORANGE[1], p), mix(ROUGE[2], ORANGE[2], p), mix(ROUGE[3], ORANGE[3], p), 1
	end
	local k = 1 - unit_interval((v - s) / FONDU)
	if k <= 0 then
		return r, g, b, 0
	end
	local e = 0.3 * math.sin(math.pi * k)   
	return mix(mix(r, ORANGE[1], k), 1, e), mix(mix(g, ORANGE[2], k), 1, e), mix(mix(b, ORANGE[3], k), 1, e), k
end

local function read_gauge(item_type, r, g, b, c)
	local a = animations[item_type]
	local j = { item_type = item_type, a = a, v = needs_state[item_type], glow = 0, wave = 0, pulse = 0, missing = 0, f = 0, bat = 0 }
	if a ~= nil then
		j.v, j.glow, j.wave, j.pulse, j.missing, j.f = animation_state(item_type, a, c)
	end
	if item_type == "addiction" or item_type == "overdose" then
		j.r, j.g, j.b, j.k = r, g, b, 0
	else
		j.r, j.g, j.b, j.k = get_gauge_color(j.v, r, g, b)
	end
	local q = threshold_times[item_type] and (c - threshold_times[item_type]) / 1.4 or 1
	if not CONFIG.low_end_mode and a == nil and q >= 0 and q < 1 then
		j.bat = math.abs(math.sin(2 * math.pi * q)) * (1 - q) ^ 0.5
		j.pulse = 2.4 * j.bat
	end
	return j
end

local function draw_gauge_bar(x, by, w, h, u, radius, thin_style, j, c)
	local a, v, r, g, b = j.a, j.v, j.r, j.g, j.b
	by, h = by - j.pulse * u / 2, h + j.pulse * u
	if not thin_style then
		radius = h / 2
	end
	local x0, x1 = x + w * math.min(a and a.base or v, v) / 100, x + w * v / 100   
	local cr, cg, cb = mix(r, 1, 0.55), mix(g, 1, 0.55), mix(b, 1, 0.55)
	local glow, missing, f = j.glow, j.missing, j.f
	if thin_style then
		rect(x - 1.5 * u, by - 1.5 * u, w + 3 * u, h + 3 * u, 0.07, 0.08, 0.1, 0.8, 2 * u)
	end
	rect(x, by, w, h, 1, 1, 1, thin_style and 0.28 or 0.14, radius)
	local function draw_marker()
		local s = CONFIG.threshold
		if j.item_type ~= "overdose" and thin_style and s > 0 and s < 100 then
			rect(x + w * s / 100 - 0.75 * u, by, 1.5 * u, h, 0.07, 0.08, 0.1, 0.65, 0)
		end
	end
	if a == nil or CONFIG.low_end_mode then
		if not CONFIG.low_end_mode and j.bat > 0 then   
			for i = 1, 4 do
				local d = i * 1.4 * u
				rect(x - d, by - d, w + 2 * d, h + 2 * d, r, g, b, 0.095 * j.bat, radius + d)
			end
		end
		if v > 0 then
			rect(x, by, x1 - x, h, r, g, b, 1, radius)
		end
		draw_marker()
		return
	end

	local pulse_beat = math.sin(math.pi * f) * (1 - f)
	for i = 1, 4 do
		local d = i * 1.3 * u
		rect(x0 - d, by - d, x1 - x0 + 2 * d, h + 2 * d, cr, cg, cb, 0.085 * glow, radius + d)
		if pulse_beat > 0 then
			rect(x - d, by - d, x1 - x + 2 * d, h + 2 * d, cr, cg, cb, 0.08 * pulse_beat, radius + d)
		end
	end
	
	rect(x, by, x1 - x, h, r, g, b, 1, radius)
	local function draw_gradient_segment(segment_start_x, segment_end_x, lr, lg, lb, alpha)
		if segment_end_x - segment_start_x > 0.1 and alpha > 0.01 and type(vise.ui.push_clip_rect) == "function" then
			
			vise.ui.push_clip_rect(segment_start_x, by - 1, segment_end_x - segment_start_x + (segment_end_x >= x1 and 1 or 0), h + 2)
			rect(x, by, x1 - x, h, lr, lg, lb, alpha, radius)
			vise.ui.pop_clip_rect()
		end
	end
	local brightness = 0.8 * glow
	local lr, lg, lb = mix(r, cr, brightness), mix(g, cg, brightness), mix(b, cb, brightness)
	local fade = math.min(24 * u, (x1 - x0) / 2)   
	for i = 1, 8 do
		draw_gradient_segment(x0 + fade * (i - 1) / 8, x0 + fade * i / 8, lr, lg, lb, i / 9)
	end
	draw_gradient_segment(x0 + fade, x1, lr, lg, lb, 1)
	if j.wave > 0.05 then   
		local step, end_x = 2 * u, x1 - radius
		local start_time = math.max(x0 + fade, x + radius)
		local px = start_time
		while px < end_x do
			local l = math.min(step, end_x - px)
			local edge = unit_interval((end_x - px) / (10 * u)) * unit_interval((px - start_time) / (14 * u)) * math.exp(-(end_x - px) / (70 * u))
			local up = j.wave * u * edge * (0.5 + 0.5 * math.sin(px / (6.5 * u) - c * 15))
			if up > 0.2 then
				rect(px, by - up, l, up + h / 2, lr, lg, lb, 1, 0)
			end
			px = px + step
		end
	end
	draw_gradient_segment(math.max(x, x1 - 3 * u), x1, 1, 1, 1, 0.85 * glow * missing ^ 0.5)   
	if a.style ~= "eat" and f > 0 and f < 1 then   
		local m = mix(x - 20 * u, x1 + 20 * u, ease_out(f))
		for i = 1, 6 do
			local d = (24 - 3.5 * i) * u
			draw_gradient_segment(math.max(x, m - d), math.min(x1, m + d), 1, 1, 1, 0.09 * (1 - f))
		end
	end
	draw_marker()
	for _, m in ipairs(a.particles) do   
		local q = c - m.time
		if q >= 0 and q < 0.45 then
			m.v = m.v or v
			for i, e in ipairs(CRUMB_PARTICLES) do
				local side = (m.particle_index + i) % 2 == 0 and 0.7 or 1
				local d = e[3] * u
				rect(x + w * m.v / 100 + e[1] * side * q * u - d / 2, by + (e[2] * side * q + 75 * q * q) * u - d / 2,
					d, d, cr, cg, cb, 0.9 * (1 - q / 0.45), d / 3)
			end
		end
	end
end

-- Exact PNG icons extracted from the user's reference image.
-- Loaded by VISE's UI kit and drawn with the game's own script-sprite renderer.
-- This avoids the DX12-only canvas path and keeps frame generation enabled.
local ICON_ASSETS = {
	hunger = { path = "vice needs icons/hunger.png", texture = "vice_needs_hunger_icon" },
	thirst = { path = "vice needs icons/thirst.png", texture = "vice_needs_thirst_icon" },
	addiction = { path = "vice needs icons/addiction.png", texture = "vice_needs_addiction_icon" },
	overdose = { path = "vice needs icons/overdose.png", texture = "vice_needs_overdose_icon" },
}

local GAUGE_DEFINITIONS = {
	{ item_type = "hunger", r = 0.91, g = 0.64, b = 0.24 },
	{ item_type = "thirst", r = 0.24, g = 0.65, b = 0.91 },
	{ item_type = "addiction", r = 0.90, g = 0.12, b = 0.55 },
	{ item_type = "overdose", r = 0.0, g = 0.0, b = 0.0 },
}
local function draw_gauge_row(n, x, y, u, thin_style, c)
	local def = GAUGE_DEFINITIONS[n]
	local j = read_gauge(def.item_type, def.r, def.g, def.b, c)
	if not thin_style then
		local jx, jy = x + 14 * u, y + (10 + 36 * (n - 1)) * u
		vise.ui.draw_text(jx, jy, string.format("%s  %d %%", T(def.item_type), math.floor(j.v + 0.5)),
			mix(0.95, j.r, j.k), mix(0.95, j.g, j.k), mix(0.95, j.b, j.k), opacity)
		draw_gauge_bar(jx, jy + 20 * u, 250 * u, 8 * u, u, 4 * u, false, j, c)
		return
	end
	local d, cy = 25.2 * u, y + (13 + 30 * (n - 1)) * u   
	local cx = x + 13 * u
	draw_gauge_bar(x + 31 * u, cy - 6 * u, 201 * u, 12 * u, u, u, true, j, c)
end

local HELP_PLACE = {
	en = { "Move the gauges: x = %.0f, y = %.0f, size = %.2f", "Arrows: move.  Page Up, Page Down: size.",
		"Delete: return to the settings menu.  %s: keep." },
}
local function draw_placement_help(x, y, w, h)
	local e = math.max(0.5, screen_height / 1080)
	vise.ui.draw_rect(x - 6 * e, y - 6 * e, w + 12 * e, h + 12 * e, 1, 1, 1, 0.16, 6 * e)
	local models, lines = HELP_PLACE[text_language], { MOD_NAME .. " " .. VERSION }
	lines[2] = string.format(models[1], math.floor(hud_edit.x + 0.5), math.floor(hud_edit.y + 0.5), hud_edit.size)
	lines[3] = models[2]
	lines[4] = string.format(models[3], tostring(CONFIG.key_place))
	local lw, lh = 0, 16
	for _, l in ipairs(lines) do
		local ok, a, b = pcall(vise.ui.measure_text, l)
		if ok and type(a) == "number" and a > 0 then
			lw, lh = math.max(lw, a), math.max(lh, b or 0)
		else
			lw = math.max(lw, #l * 8)
		end
	end
	local pw, ph = lw + 24, #lines * (lh + 5) + 15
	local px = math.max(0, math.min(screen_width - pw, x - 6 * e))
	local py = y + h + 14 * e
	if py + ph > screen_height then
		py = y - ph - 14 * e
	end
	vise.ui.draw_rect(px, py, pw, ph, 0.04, 0.05, 0.07, 0.86, 6 * e)
	for i, l in ipairs(lines) do
		vise.ui.draw_text(px + 12, py + 10 + (i - 1) * (lh + 5), l, 0.95, 0.95, 0.95, 1)
	end
end

-- Native in-game sprite rendering for the badges.
-- VISE's ui_kit uses picture_load + GRAPHICS::_DRAW_SCRIPT_SPRITE_WITH_UV.
-- The VISE log already confirms this game-sprite backend is available here.
local hud_ui_ok, HUD_UI = pcall(require, "ui_kit")
local hud_ui_icons = nil
local hud_ui_backend_logged = false

-- A short GTA-like fade shared by the custom bars and native HUD badge sprites.
-- Keep the game-map display duration independent from this visual transition.
local HUD_FADE_IN_SECONDS = 0.18
local HUD_FADE_OUT_SECONDS = 0.18
local hud_fade_alpha = 0
local hud_fade_target = nil
local hud_fade_from = 0
local hud_fade_started = 0
local hud_fade_duration = HUD_FADE_IN_SECONDS

local hud_visible_since = nil
local function hud_should_be_visible()
	local desired = true
	if not CONFIG.enabled or is_paused()
		or (CONFIG.gauges == "never" and hud_edit == nil) then
		desired = false
	end
	local c = instant()
	local is_animated = false
	for _, a in pairs(animations) do
		if c - a.start_time < RISE_DURATION + FADE_DURATION then
			is_animated = true
			break
		end
	end
	if hud_edit == nil and CONFIG.gauges == "with_map" and not gauges_pinned and map_hud.manually_closed then
		desired = false
	end
	if hud_edit == nil and not is_animated then
		if CONFIG.gauges == "with_map" and not gauges_pinned and gauge_timer <= 0 then
			desired = false
		end
		if CONFIG.gauges == "low" and needs_state.hunger > 50 and needs_state.thirst > 50 and needs_state.addiction > 50 then
			desired = false
		end
	end
	if not desired then
		hud_visible_since = nil
		return false
	end
	if hud_visible_since == nil then
		hud_visible_since = c
	end
	return c - hud_visible_since >= HUD_OPEN_DELAY_SECONDS
end

local function hud_fade(now, visible)
	if hud_fade_target == nil or visible ~= hud_fade_target then
		hud_fade_target = visible
		hud_fade_from = hud_fade_alpha
		hud_fade_started = now
		hud_fade_duration = visible and HUD_FADE_IN_SECONDS or HUD_FADE_OUT_SECONDS
	end
	local progress = hud_fade_duration > 0
		and unit_interval((now - hud_fade_started) / hud_fade_duration) or 1
	local eased = progress * progress * (3 - 2 * progress)
	local target_alpha = visible and 1 or 0
	hud_fade_alpha = hud_fade_from + (target_alpha - hud_fade_from) * eased
	if progress >= 1 then
		hud_fade_alpha = target_alpha
	end
	return unit_interval(hud_fade_alpha)
end

local function hud_icons_visible()
	return hud_should_be_visible()
end

-- Independent Dev Mode display: never reads gauge timers, Z, or HUD style
-- visibility modes. Respect the master mod switch and the normal pause gate.
function overdose.gauge_visible()
	return CONFIG.enabled and CONFIG.show_overdose and not is_paused()
end

do
	local pictures, attempted
	overdose.native_fx = false
	function overdose.visible_effect()
		local base, tunnel, fade, scale = overdose.effect()
		if base == nil or not CONFIG.enabled or dead or is_paused() or is_mission_active() then return nil end
		return base, tunnel, fade, scale
	end
	function overdose.draw_native(base, tunnel, fade, scale)
		if not attempted then
			attempted = true
			local ok, pics = pcall(function()
				return {
					base = HUD_UI.draw.picture("vice needs icons/overdose_vignette.png", "vice_needs_od_vignette"),
					tunnel = HUD_UI.draw.picture("vice needs icons/overdose_aperture.png", "vice_needs_od_aperture_v2"),
					black = HUD_UI.draw.picture("vice needs icons/overdose_black.png", "vice_needs_od_black"),
				}
			end)
			if ok and pics.base and pics.tunnel and pics.black then pictures = pics end
			pcall(vise.log, LOG_TAG .. "Overdose screen effects: " .. (pictures and "native textures loaded" or "using basic edge-darkening fallback"))
		end
		if not pictures then return false end
		local ok = pcall(function()
			local w, h = HUD_UI.width(), HUD_UI.height()
			if w <= 0 or h <= 0 then error("invalid HUD dimensions") end
			HUD_UI.draw.image(pictures.base, 0, 0, w, h, {255,255,255,base})
			if tunnel > 0 then
				local magnify = math.max(1, scale or 1)
				local tw, th = w * magnify, h * magnify
				-- The screen-sized base stays put; the center of the black
				-- tunnel stays fixed as its transparent opening beats inward.
				HUD_UI.draw.image(pictures.tunnel, (w - tw) / 2, (h - th) / 2, tw, th, {255,255,255,tunnel})
			end
			if fade > 0 then HUD_UI.draw.image(pictures.black, 0, 0, w, h, {255,255,255,fade}) end
		end)
		if not ok then
			pictures = nil
			pcall(vise.log, LOG_TAG .. "Overdose screen effect draw failed; switching to basic edge-darkening fallback")
		end
		return ok
	end
	function overdose.draw_fallback(w, h, base, tunnel, fade, scale)
		-- No extra sprite or post-processing API required; four soft-inward
		-- edge bands per step, with a final full-screen black fade.
		local low = CONFIG.low_end_mode
		local bands = low and 2 or 5
		local inward = math.max(0, math.min(1, (2.35 - (scale or 1)) / 1.35))
		local depth = low and 0.12 or (0.10 + 0.34 * inward)
		for i = 1, bands do
			local size = depth * i / bands
			local a = low and (base * 0.32 / bands) or math.min(0.45, (base * 0.35 + tunnel * 1.45) / bands)
			vise.ui.draw_rect(0, 0, w * size, h, 0, 0, 0, a, 0)
			vise.ui.draw_rect(w * (1-size), 0, w * size, h, 0, 0, 0, a, 0)
			vise.ui.draw_rect(0, 0, w, h * size, 0, 0, 0, a, 0)
			vise.ui.draw_rect(0, h * (1-size), w, h * size, 0, 0, 0, a, 0)
		end
		if fade > 0 then vise.ui.draw_rect(0, 0, w, h, 0, 0, 0, fade, 0) end
	end
end

if hud_ui_ok and type(HUD_UI) == "table" and type(HUD_UI.hud) == "function"
	and type(HUD_UI.tick) == "function" and type(HUD_UI.draw) == "table"
	and type(HUD_UI.draw.backend) == "function" and type(HUD_UI.draw.picture) == "function"
	and type(HUD_UI.draw.image) == "function" and type(HUD_UI.draw.shape) == "function" then
	HUD_UI.hud(function()
		local now = instant()
		local fade_alpha = hud_fade(now, hud_icons_visible())
		local skull_visible = overdose.gauge_visible()
		local base, tunnel, fade, scale = overdose.visible_effect()
		overdose.native_fx = false
		if fade_alpha <= 0.001 and not skull_visible and base == nil then return end
		local backend = HUD_UI.draw.backend()
		if backend == "game" and not hud_ui_backend_logged then
			hud_ui_backend_logged = true
			pcall(vise.log, LOG_TAG .. "HUD badge renderer: native game sprites (frame generation remains enabled)")
		end
		if backend ~= "game" then
			if not hud_ui_backend_logged then
				hud_ui_backend_logged = true
				pcall(vise.log, LOG_TAG .. "HUD icons not drawn: ui_kit backend is " .. tostring(backend)
					.. " (native game-sprite backend required; frame generation is unchanged)")
			end
			return
		end
		if base ~= nil then overdose.native_fx = overdose.draw_native(base, tunnel, fade, scale) end
		if fade_alpha <= 0.001 and not skull_visible then return end
		local ok_size, sw, sh = pcall(vise.ui.viewport_size)
		if ok_size and type(sw) == "number" and type(sh) == "number" and sw > 0 and sh > 0 then
			screen_width, screen_height = sw, sh
		end
		local x, y, _, h, u, thin_style = get_hud_frame()
		if not thin_style then
			return
		end
		if hud_ui_icons == nil then hud_ui_icons = {} end
		if fade_alpha > 0.001 and not hud_ui_icons.regular_attempted then
			hud_ui_icons.hunger = HUD_UI.draw.picture(ICON_ASSETS.hunger.path, ICON_ASSETS.hunger.texture)
			hud_ui_icons.thirst = HUD_UI.draw.picture(ICON_ASSETS.thirst.path, ICON_ASSETS.thirst.texture)
			hud_ui_icons.addiction = HUD_UI.draw.picture(ICON_ASSETS.addiction.path, ICON_ASSETS.addiction.texture)
			hud_ui_icons.regular_attempted = true
			local loaded = (hud_ui_icons.hunger ~= nil) and (hud_ui_icons.thirst ~= nil) and (hud_ui_icons.addiction ~= nil)
			pcall(vise.log, LOG_TAG .. "HUD icon PNG load: " .. (loaded and "all three reference images loaded into the game's texture store" or "one or more PNGs failed; see ui_kit picture diagnostics"))
		end
		if skull_visible and hud_ui_icons.overdose == nil and not hud_ui_icons.overdose_attempted then
			hud_ui_icons.overdose_attempted = true
			hud_ui_icons.overdose = HUD_UI.draw.picture(ICON_ASSETS.overdose.path, ICON_ASSETS.overdose.texture)
			pcall(vise.log, LOG_TAG .. "HUD skull icon: " .. (hud_ui_icons.overdose ~= nil and "loaded" or "unavailable"))
		end
		local sx, sy = HUD_UI.width() / screen_width, HUD_UI.height() / screen_height
		local d = 25.2 * u
		local icon_size = d * 0.64
		local configured_alpha = hud_edit ~= nil and 1 or math.max(0.1, math.min(1, tonumber(CONFIG.opacity) or 1))
		for i, key in ipairs({ "hunger", "thirst", "addiction", "overdose" }) do
			if (i < 4 and fade_alpha > 0.001) or (i == 4 and skull_visible) then
				local alpha = configured_alpha * (i == 4 and 1 or fade_alpha)
				local row_y = i == 4 and overdose.gauge_y(y, h, u, thin_style) or y
				local cx = x + 13 * u
				local cy = row_y + (13 + 30 * (i - 1)) * u
				local bx, by = (cx - d / 2) * sx, (cy - d / 2) * sy
				local bw, bh = d * sx, d * sy
				-- Match the native GTA HUD badge: a subtle near-black rim and charcoal fill.
				local rim = 1.35 * u
				HUD_UI.draw.shape("circle", bx, by, bw, bh, { 18, 21, 27, alpha })
				HUD_UI.draw.shape("circle", bx + rim * sx, by + rim * sy,
					bw - 2 * rim * sx, bh - 2 * rim * sy, { 58, 57, 62, alpha })
				local pic = hud_ui_icons and hud_ui_icons[key]
				if pic ~= nil then
					local iw, ih = icon_size * sx, icon_size * sy
					HUD_UI.draw.image(pic, (cx - icon_size / 2) * sx, (cy - icon_size / 2) * sy,
						iw, ih, { 255, 255, 255, alpha })
				end
			end
		end
	end)
	-- HUD icons share the ui_kit.tick registered with the settings screen above.
else
	pcall(vise.log, LOG_TAG .. "HUD icons unavailable: VISE ui_kit missing a required native-sprite function (" .. tostring(HUD_UI) .. ")")
end

local previous_hud_frame_time = nil    
pcall(vise.ui.on_hud, function()
	hud_since = 0
	local c = instant()
		local dt = math.max(0, c - (previous_hud_frame_time or c))
	previous_hud_frame_time = c
	local is_stopped, is_animated = is_paused(), false
	for item_type, a in pairs(animations) do
		if is_stopped then
			a.start_time = a.start_time + dt   
			for _, m in ipairs(a.particles) do
				m.time = m.time + dt
			end
		elseif c - a.start_time >= RISE_DURATION + FADE_DURATION then
			animations[item_type] = nil
		else
			is_animated = true   
		end
	end
	local fade_alpha = hud_fade(c, hud_should_be_visible())
	local skull_visible = overdose.gauge_visible()
	local base, tunnel, fade, scale = overdose.visible_effect()
	if fade_alpha <= 0.001 and not skull_visible and (base == nil or overdose.native_fx) then return end
	local ok, w, h = pcall(vise.ui.viewport_size)
	if ok and type(w) == "number" and type(h) == "number" and w > 0 and h > 0 then
		screen_width, screen_height = w, h
	end
	if base ~= nil and not overdose.native_fx then
		pcall(overdose.draw_fallback, screen_width, screen_height, base, tunnel, fade, scale)
	end
	if fade_alpha <= 0.001 and not skull_visible then return end
	local x, y, bw, bh, u, thin_style = get_hud_frame()
	local configured_alpha = hud_edit ~= nil and 1 or math.max(0.1, math.min(1, CONFIG.opacity))
	if fade_alpha > 0.001 then
		opacity = configured_alpha * fade_alpha
		if hud_edit ~= nil then
			draw_placement_help(x, y, bw, bh)
		end
		if not thin_style then
			rect(x, y, bw, bh, 0.04, 0.05, 0.07, 0.69, 6 * u)
		end
		draw_gauge_row(1, x, y, u, thin_style, c)
		draw_gauge_row(2, x, y, u, thin_style, c)
		draw_gauge_row(3, x, y, u, thin_style, c)
	end
	if skull_visible then
		opacity = configured_alpha
		local skull_y, skull_top, skull_h = overdose.gauge_y(y, bh, u, thin_style)
		if not thin_style then
			rect(x, skull_top, bw, skull_h, 0.04, 0.05, 0.07, 0.69, 6 * u)
		end
		draw_gauge_row(4, x, skull_y, u, thin_style, c)
		local status = overdose.status()
		if status ~= nil then
			-- A short result label belongs only to the independently enabled
			-- Dev skull gauge; it does not open or affect the three normal rows.
			local tx = x + bw + 8 * u
			if tx + 160 * u > screen_width then tx = math.max(0, x - 160 * u) end
			vise.ui.draw_text(tx, skull_top + 5 * u, status, 1, 1, 1, configured_alpha)
		end
	end
end)

-- The custom Vice Needs screen is drawn by settings_screen_draw through UI Kit.

if type(vise.exports) == "table" and type(vise.exports.provide) == "function" then
	pcall(vise.exports.provide, "vice_needs.state", function()
		return { hunger = needs_state.hunger, thirst = needs_state.thirst, addiction = needs_state.addiction, version = VERSION }
	end)
	pcall(vise.exports.provide, "vice_needs.add", function(f, s)
		needs_state.hunger = clamp_percent(needs_state.hunger + (tonumber(f) or 0))
		needs_state.thirst = clamp_percent(needs_state.thirst + (tonumber(s) or 0))
		save_needs_state()
		return { hunger = needs_state.hunger, thirst = needs_state.thirst }
	end)
end

pcall(vise.log, LOG_TAG .. string.format("Version " .. VERSION .. " loaded (hunger %d%%, thirst %d%%)", math.floor(needs_state.hunger), math.floor(needs_state.thirst)))
