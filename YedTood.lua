local g = getgenv()
if g.RhythmV3Bot and type(g.RhythmV3Bot.Cleanup) == "function" then
	pcall(g.RhythmV3Bot.Cleanup)
end

local Players = cloneref(game:GetService("Players"))
local RS = cloneref(game:GetService("ReplicatedStorage"))
local RunService = cloneref(game:GetService("RunService"))
local UIS = cloneref(game:GetService("UserInputService"))
local CS = cloneref(game:GetService("CollectionService"))
local VU = cloneref(game:GetService("VirtualUser"))
local HS = cloneref(game:GetService("HttpService"))
local StarterGui = cloneref(game:GetService("StarterGui"))

local lp = Players.LocalPlayer
local Remotes = RS:WaitForChild("RemoteEvents")
local Modules = RS:WaitForChild("Modules")

local RhythmEngineConfig = require(Modules:WaitForChild("RhythmEngineConfig"))
local SongConfig = require(Modules:WaitForChild("SongConfig"))
local SkinConfig = require(Modules:WaitForChild("SkinConfig"))
local HighwaySkins = require(Modules:WaitForChild("HighwaySkins"))
local SettingsState = require(Modules:WaitForChild("SettingsState"))
local FreePlayController = require(Modules:WaitForChild("FreePlayController"))
local ModeManager = require(Modules:WaitForChild("ModeManager"))

local KEY_MAP = "1!2@34$5%6^78*9(0qQwWeErtTyYuiIoOpPasSdDfgGhHjJklLzZxcCvVbBnm"
local CONFIG_FILE = "RhythmV3Bot.json"
local SCRIPT_FILE = "RhythmV3Bot.luau"

local hub = {
	running = true,
	conns = {},
	threads = {},
	refreshers = {},
	midiThread = nil,
	sheetThread = nil,
	pianoPlaying = false,
	pianoPaused = false,
	pianoStatus = "READY",
	pianoProgress = "0 / 0",
	statusText = "Ready",
	fnPress = nil,
	fnRel = nil,
	fnSP = nil,
	fnAttemptSelect = nil,
	fnCloseResults = nil,
	fnRefreshReady = nil,
	needResultsClose = false,
	resultsOpenAt = 0,
	lastFinishAt = 0,
	lastFarmActionAt = 0,
	lastFarmSongId = nil,
	listeningKey = false,
	midiSongs = {},
	midiScanDone = false,
	live = {
		song = "Idle",
		inst = "None",
		elapsed = 0,
		noteIdx = 0,
		noteTotal = 0,
		combo = 0,
		score = 0,
		hits = 0,
		misses = 0,
		acc = 0,
		spMeter = 0,
		spActive = false,
		stars = 0,
		playing = false,
	},
	gui = nil,
}
g.RhythmV3Bot = hub

local cfg = {
	autoPlay = false,
	autoFarmStars = false,
	autoReloadOnTp = true,
	preset = "Perfect",
	jitterMs = 0,
	perfectPct = 80,
	greatPct = 18,
	goodPct = 2,
	missPct = 0,
	holdNotes = true,
	autoStarPower = true,
	spThreshold = 100,
	antiAfk = true,
	noShake = false,
	selectedKeyMode = 5,
	pianoBpm = 120,
	midiSpeed = 1.0,
	freePlayPedal = true,
	songSearch = "",
	songFilter = "MissingStars",
	toggleKeyName = "LeftControl",
	highwaySkin = nil,
	noteSpeedVal = nil,
}
hub.cfg = cfg

local CFG_KEYS = {
	"autoPlay",
	"autoFarmStars",
	"autoReloadOnTp",
	"preset",
	"jitterMs",
	"perfectPct",
	"greatPct",
	"goodPct",
	"missPct",
	"holdNotes",
	"autoStarPower",
	"spThreshold",
	"antiAfk",
	"noShake",
	"selectedKeyMode",
	"pianoBpm",
	"midiSpeed",
	"freePlayPedal",
	"songFilter",
	"toggleKeyName",
	"highwaySkin",
	"noteSpeedVal",
}

local lastSaveClock = 0
local function saveConfig(force)
	if not writefile then
		return false
	end
	local now = os.clock()
	if not force and now - lastSaveClock < 0.15 then
		return false
	end
	lastSaveClock = now
	local payload = {}
	for _, k in CFG_KEYS do
		if cfg[k] ~= nil then
			payload[k] = cfg[k]
		end
	end
	local ok, encoded = pcall(function()
		return HS:JSONEncode(payload)
	end)
	if not ok or type(encoded) ~= "string" then
		return false
	end
	local okW = pcall(writefile, CONFIG_FILE, encoded)
	return okW
end

local function loadSavedConfig()
	if not (isfile and readfile and isfile(CONFIG_FILE)) then
		return false
	end
	local okR, raw = pcall(readfile, CONFIG_FILE)
	if not okR or type(raw) ~= "string" or #raw == 0 then
		return false
	end
	local okD, decoded = pcall(function()
		return HS:JSONDecode(raw)
	end)
	if not okD or type(decoded) ~= "table" then
		return false
	end
	for _, k in CFG_KEYS do
		local v = decoded[k]
		if v ~= nil then
			if k == "toggleKeyName" then
				if type(v) == "string" and typeof(Enum.KeyCode[v]) == "EnumItem" then
					cfg[k] = v
				end
			elseif k == "highwaySkin" then
				if type(v) == "string" then
					cfg[k] = v
				end
			elseif k == "noteSpeedVal" then
				if type(v) == "number" then
					cfg[k] = math.clamp(v, 0.5, 2.5)
				end
			elseif cfg[k] == nil or type(v) == type(cfg[k]) then
				cfg[k] = v
			end
		end
	end
	return true
end
loadSavedConfig()
hub.saveConfig = saveConfig

local function getToggleKeyCode()
	local kc = cfg.toggleKeyName and Enum.KeyCode[cfg.toggleKeyName]
	if typeof(kc) == "EnumItem" then
		return kc
	end
	cfg.toggleKeyName = "LeftControl"
	return Enum.KeyCode.LeftControl
end

local function trackConn(c)
	table.insert(hub.conns, c)
	return c
end

local function trackThread(fn)
	local t = task.spawn(fn)
	table.insert(hub.threads, t)
	return t
end

local function runIsolated(fn)
	task.spawn(fn)
end

local function callSetting(fn, ...)
	if type(fn) ~= "function" then
		return
	end
	local args = table.pack(...)
	task.spawn(function()
		local sti = setthreadidentity or setidentity
		if type(sti) == "function" then
			pcall(sti, 2)
		end
		pcall(fn, table.unpack(args, 1, args.n))
	end)
end

local function stopFreePlayPlayback()
	hub.pianoPlaying = false
	hub.pianoPaused = false
	if hub.sheetThread then
		pcall(task.cancel, hub.sheetThread)
		hub.sheetThread = nil
	end
	if hub.midiThread then
		pcall(task.cancel, hub.midiThread)
		hub.midiThread = nil
	end
	hub.pianoStatus = "STOPPED"
	hub.pianoProgress = "0 / 0"
end

function hub.Cleanup()
	if not hub.running then
		return
	end
	hub.running = false
	pcall(saveConfig, true)
	stopFreePlayPlayback()
	for _, t in hub.threads do
		pcall(task.cancel, t)
	end
	table.clear(hub.threads)
	for _, c in hub.conns do
		pcall(function()
			c:Disconnect()
		end)
	end
	table.clear(hub.conns)
	table.clear(hub.refreshers)
	if hub.gui then
		pcall(function()
			hub.gui:Destroy()
		end)
		hub.gui = nil
	end
	if g.RhythmV3Bot == hub then
		g.RhythmV3Bot = nil
	end
end

local function locateEngineClosures()
	if not hub.fnPress then
		local f = filtergc("function", { Name = "pressLane", IgnoreExecutor = true }, true)
		if f and typeof(debug.getupvalue(f, 9)) == "function" then
			hub.fnPress = f
		end
	end
	if not hub.fnRel then
		local f = filtergc("function", { Name = "releaseLane", IgnoreExecutor = true }, true)
		if f and typeof(debug.getupvalue(f, 8)) == "function" then
			hub.fnRel = f
		end
	end
	if not hub.fnSP then
		local f = filtergc("function", { Name = "tryActivateStarPower", IgnoreExecutor = true }, true)
		if f and typeof(debug.getupvalue(f, 4)) == "function" then
			hub.fnSP = f
		end
	end
	return hub.fnPress ~= nil and hub.fnRel ~= nil
end

local function locateFarmClosures()
	if not hub.fnAttemptSelect then
		hub.fnAttemptSelect = filtergc("function", { Name = "attemptSelectSong", IgnoreExecutor = true }, true)
	end
	if not hub.fnCloseResults then
		hub.fnCloseResults = filtergc("function", { Name = "closeResults", IgnoreExecutor = true }, true)
	end
	if not hub.fnRefreshReady then
		hub.fnRefreshReady = filtergc("function", { Name = "refreshReadyButton", IgnoreExecutor = true }, true)
	end
end

local function pickHumanOffset(note)
	if cfg.preset == "Perfect" then
		local j = cfg.jitterMs / 1000
		if j <= 0 then
			return 0.008
		end
		return math.clamp((math.random() - 0.5) * 2 * j, -0.042, 0.042)
	elseif cfg.preset == "Legit Pro" then
		local r = math.random() * 100
		if r < 80 then
			return (math.random() * 0.07 - 0.035)
		elseif r < 98 then
			return (math.random() < 0.5 and -1 or 1) * (0.055 + math.random() * 0.036)
		else
			return (math.random() < 0.5 and -1 or 1) * (0.105 + math.random() * 0.035)
		end
	elseif cfg.preset == "Casual" then
		local r = math.random() * 100
		if r < 52 then
			return (math.random() * 0.08 - 0.04)
		elseif r < 84 then
			return (math.random() < 0.5 and -1 or 1) * (0.055 + math.random() * 0.04)
		elseif r < 97 then
			return (math.random() < 0.5 and -1 or 1) * (0.105 + math.random() * 0.04)
		else
			return 999
		end
	else
		local r = math.random() * 100
		if r < cfg.missPct then
			return 999
		elseif r < cfg.missPct + cfg.perfectPct then
			return (math.random() * 0.075 - 0.0375)
		elseif r < cfg.missPct + cfg.perfectPct + cfg.greatPct then
			return (math.random() < 0.5 and -1 or 1) * (0.055 + math.random() * 0.038)
		else
			return (math.random() < 0.5 and -1 or 1) * (0.105 + math.random() * 0.038)
		end
	end
end

local function charToPianoLane(ch)
	if not ch or #ch == 0 then
		return nil
	end
	local idx = string.find(KEY_MAP, ch, 1, true)
	if idx then
		return idx
	end
	return string.find(KEY_MAP, ch:lower(), 1, true)
end

local function cleanSheetAndDetectBpm(text)
	if not text or #text == 0 then
		return "", nil
	end
	local cleanLines = {}
	local detectedBpm = nil
	local nl = string.char(10)
	local cr = string.char(13)
	for line in string.gmatch(text .. nl, "([^" .. nl .. "]*)" .. nl) do
		local lineNoCr = string.gsub(line, cr, "")
		local trimmed = string.match(lineNoCr, "^%s*(.-)%s*$")
		local lower = trimmed:lower()
		if not detectedBpm then
			local b1 = string.match(lower, "bpm%s*[:=]?%s*(%d+)")
			local b2 = string.match(lower, "(%d+)%s*bpm")
			local b3 = string.match(lower, "tempo%s*[:=]?%s*(%d+)")
			local b4 = string.match(lower, "speed%s*[:=]?%s*(%d+)")
			local found = b1 or b2 or b3 or b4
			if found then
				detectedBpm = tonumber(found)
			end
		end
		local isMeta = string.find(lower, "^title:") or string.find(lower, "^artist:") or string.find(lower, "^bpm")
			or string.find(lower, "^tempo") or string.find(lower, "^key:") or string.find(lower, "^transcribed")
			or string.find(lower, "^arranger") or string.find(lower, "^difficulty") or string.find(lower, "^http")
		if not isMeta and #trimmed > 0 then
			table.insert(cleanLines, lineNoCr)
		end
	end
	return table.concat(cleanLines, nl), detectedBpm
end

local function ensureFreePlayPianoReady()
	if not ModeManager.IsFreePlay() then
		pcall(ModeManager.SetFreePlay)
	end
	local cur = FreePlayController.GetCurrentInstrumentType()
	if cur ~= "Piano" and cur ~= "Keyboard" then
		local eq = lp:GetAttribute("EquippedInstrumentType")
		if eq == "Piano" or eq == "Keyboard" then
			pcall(FreePlayController.SetInstrument, eq)
		else
			pcall(FreePlayController.SetInstrument, "Piano")
		end
	end
	pcall(FreePlayController.SetEnabled, true)
	pcall(FreePlayController.SetPedalLock, cfg.freePlayPedal)
end

local function tapFreePlayLane(lane, holdDur)
	if not lane or lane < 1 or lane > 61 then
		return
	end
	pcall(FreePlayController.Press, lane, false, false, false)
	task.delay(math.clamp(holdDur or 0.14, 0.05, 1.8), function()
		pcall(FreePlayController.Release, lane, false)
	end)
end

local function playPianoSheet(sheetText, customBpm)
	stopFreePlayPlayback()
	if not sheetText or #sheetText == 0 then
		return
	end
	local cleanText, detected = cleanSheetAndDetectBpm(sheetText)
	if #cleanText == 0 then
		return
	end
	hub.pianoPlaying = true
	hub.pianoPaused = false
	local speed = tonumber(customBpm) or detected or cfg.pianoBpm or 120
	local step = 60 / math.max(20, speed) / 4
	hub.pianoStatus = string.format("PLAYING SHEET (%d BPM)", math.floor(speed))

	hub.sheetThread = task.spawn(function()
		ensureFreePlayPianoReady()
		local idx = 1
		local len = #cleanText
		while idx <= len and hub.running and hub.pianoPlaying do
			while hub.pianoPaused and hub.running and hub.pianoPlaying do
				task.wait(0.05)
			end
			if not (hub.running and hub.pianoPlaying) then
				break
			end
			hub.pianoProgress = string.format("%d / %d chars", idx, len)
			local ch = string.sub(cleanText, idx, idx)
			if ch == "[" then
				local closeIdx = string.find(cleanText, "]", idx + 1, true)
				if closeIdx then
					local chordStr = string.sub(cleanText, idx + 1, closeIdx - 1)
					idx = closeIdx + 1
					local spaces = 0
					while idx <= len do
						local b = string.byte(cleanText, idx)
						if b == 32 then
							spaces += 1
						elseif b == 45 then
							spaces += 1.5
						elseif b == 124 or b == 10 then
							spaces += 2
						elseif b == 44 then
							spaces += 1
						elseif b == 13 or b == 9 then
							spaces += 0.5
						else
							break
						end
						idx += 1
					end
					local dur = (spaces == 0) and step or (step * spaces * 1.5)
					for c = 1, #chordStr do
						local nc = string.sub(chordStr, c, c)
						if nc ~= " " and nc ~= "|" then
							tapFreePlayLane(charToPianoLane(nc), dur * 0.9)
						end
					end
					task.wait(dur)
				else
					idx += 1
				end
			else
				local b = string.byte(cleanText, idx)
				if b == 32 or b == 45 or b == 124 or b == 10 or b == 13 or b == 9 or b == 44 then
					idx += 1
				else
					idx += 1
					local spaces = 0
					while idx <= len do
						local nb = string.byte(cleanText, idx)
						if nb == 32 then
							spaces += 1
						elseif nb == 45 then
							spaces += 1.5
						elseif nb == 124 or nb == 10 then
							spaces += 2
						elseif nb == 44 then
							spaces += 1
						elseif nb == 13 or nb == 9 then
							spaces += 0.5
						else
							break
						end
						idx += 1
					end
					local dur = (spaces == 0) and step or (step * spaces * 1.5)
					tapFreePlayLane(charToPianoLane(ch), dur * 0.9)
					task.wait(dur)
				end
			end
		end
		hub.pianoPlaying = false
		hub.pianoStatus = "FINISHED"
	end)
end

local function playBuiltInMidiSong(songId)
	stopFreePlayPlayback()
	local cd = Modules:FindFirstChild("ChartData")
	local mod = cd and cd:FindFirstChild(songId)
	if not mod then
		hub.statusText = "No ChartData for " .. tostring(songId)
		return
	end
	local ok, tbl = pcall(require, mod)
	local midi = ok and type(tbl) == "table" and tbl.PianoMIDI
	if type(midi) ~= "table" or #midi == 0 then
		hub.statusText = "No PianoMIDI in " .. tostring(songId)
		return
	end
	local notes = table.clone(midi)
	table.sort(notes, function(a, b)
		return (a.Time or 0) < (b.Time or 0)
	end)
	hub.pianoPlaying = true
	hub.pianoPaused = false
	hub.pianoStatus = "MIDI: " .. tostring(songId)

	hub.midiThread = task.spawn(function()
		ensureFreePlayPianoReady()
		local firstTime = math.max(0, (notes[1] and notes[1].Time or 0) - 0.1)
		local startClock = os.clock()
		local idx = 1
		local total = #notes
		while idx <= total and hub.running and hub.pianoPlaying do
			while hub.pianoPaused and hub.running and hub.pianoPlaying do
				local pauseStart = os.clock()
				task.wait(0.05)
				startClock += (os.clock() - pauseStart)
			end
			if not (hub.running and hub.pianoPlaying) then
				break
			end
			local spd = math.clamp(cfg.midiSpeed or 1, 0.25, 3)
			local songPos = firstTime + (os.clock() - startClock) * spd
			while idx <= total and (notes[idx].Time or 0) <= songPos do
				local n = notes[idx]
				local lane = (n.Note or 0) - 35
				if lane >= 1 and lane <= 61 then
					tapFreePlayLane(lane, (n.Duration or 0.18) / spd)
				end
				idx += 1
			end
			hub.pianoProgress = string.format("%d / %d notes", math.min(idx - 1, total), total)
			task.wait()
		end
		hub.pianoPlaying = false
		hub.pianoStatus = "FINISHED MIDI"
	end)
end

local function tpToNearestStand(instType)
	local chr = lp.Character
	local hrp = chr and chr:FindFirstChild("HumanoidRootPart")
	if not hrp then
		return false
	end
	local bestStand, bestPrompt, bestDist = nil, nil, math.huge
	for _, s in CS:GetTagged("InstrumentStand") do
		if s:GetAttribute("InstrumentType") == instType then
			local pr = s:FindFirstChildWhichIsA("ProximityPrompt", true)
			if pr then
				local pos = s:IsA("BasePart") and s.Position or s:GetPivot().Position
				local d = (pos - hrp.Position).Magnitude
				if d < bestDist then
					bestDist = d
					bestStand = s
					bestPrompt = pr
				end
			end
		end
	end
	if not bestStand or not bestPrompt then
		hub.statusText = "No active stand found for " .. instType
		return false
	end
	local cf = bestStand:IsA("BasePart") and bestStand.CFrame or bestStand:GetPivot()
	hrp.AssemblyLinearVelocity = Vector3.zero
	hrp.CFrame = cf * CFrame.new(0, 3.2, 3.5)
	task.wait(0.15)
	pcall(fireproximityprompt, bestPrompt)
	hub.statusText = "Triggered stand: " .. instType
	return true
end

trackThread(function()
	local cd = Modules:FindFirstChild("ChartData")
	if not cd then
		hub.midiScanDone = true
		return
	end
	local found = {}
	for i, child in cd:GetChildren() do
		if not hub.running then
			return
		end
		local ok, t = pcall(require, child)
		if ok and type(t) == "table" and t.PianoMIDI and #t.PianoMIDI > 0 then
			table.insert(found, { id = child.Name, count = #t.PianoMIDI })
		end
		if i % 6 == 0 then
			task.wait()
		end
	end
	table.sort(found, function(a, b)
		return a.id < b.id
	end)
	hub.midiSongs = found
	hub.midiScanDone = true
end)

trackThread(function()
	while hub.running do
		if cfg.antiAfk then
			local ping = Remotes:FindFirstChild("AfkActivityPing")
			if ping then
				pcall(function()
					ping:FireServer()
				end)
			end
		end
		task.wait(4.5)
	end
end)

trackConn(lp.Idled:Connect(function()
	if not cfg.antiAfk then
		return
	end
	pcall(function()
		VU:CaptureController()
		VU:ClickButton2(Vector2.zero)
	end)
end))

trackThread(function()
	while hub.running do
		local ready = locateEngineClosures()
		if ready and hub.fnPress then
			local preRoll = debug.getupvalue(hub.fnPress, 5)
			local notes = debug.getupvalue(hub.fnPress, 6)
			local snd = debug.getupvalue(hub.fnPress, 7)
			local getElapsed = debug.getupvalue(hub.fnPress, 9)
			local instType = debug.getupvalue(hub.fnPress, 14)
			local combo = debug.getupvalue(hub.fnPress, 18) or 0
			local score = debug.getupvalue(hub.fnPress, 19) or 0
			local spActive = debug.getupvalue(hub.fnPress, 22) == true
			local spMeter = debug.getupvalue(hub.fnPress, 24) or 0
			local misses = debug.getupvalue(hub.fnPress, 28) or 0
			local judged = debug.getupvalue(hub.fnPress, 29) or 0
			local accSum = debug.getupvalue(hub.fnPress, 30) or 0
			local hits = debug.getupvalue(hub.fnPress, 32) or 0
			local songName = hub.fnSP and debug.getupvalue(hub.fnSP, 25) or nil

			local totalNotes = type(notes) == "table" and #notes or 0
			local playing = (type(notes) == "table" and snd ~= nil and preRoll == nil)
			local elapsed = 0
			if playing and typeof(getElapsed) == "function" then
				local okE, val = pcall(getElapsed)
				if okE and type(val) == "number" then
					elapsed = val
				end
			end

			hub.live.song = tostring(songName or "Idle")
			hub.live.inst = tostring(instType or lp:GetAttribute("EquippedInstrumentType") or "None")
			hub.live.elapsed = elapsed
			hub.live.noteTotal = totalNotes
			hub.live.combo = combo
			hub.live.score = score
			hub.live.hits = hits
			hub.live.misses = misses
			hub.live.acc = judged > 0 and (accSum / judged) or 0
			hub.live.spMeter = spMeter
			hub.live.spActive = spActive
			hub.live.stars = lp:GetAttribute("TotalStars") or 0
			hub.live.playing = playing

			if cfg.autoPlay and playing then
				local heldNotes = debug.getupvalue(hub.fnPress, 8)
				for _, note in ipairs(notes) do
					if not note._judged then
						if note._holding then
							local dur = note.Duration or 0
							if dur > 0 then
								if not cfg.holdNotes then
									pcall(hub.fnRel, note.Lane)
								else
									local relOff = note._botRelOffset
									if relOff == nil then
										relOff = (cfg.preset == "Perfect") and 0.015 or (math.random() * 0.05 - 0.025)
										note._botRelOffset = relOff
									end
									if elapsed >= note.Time + dur + relOff then
										pcall(hub.fnRel, note.Lane)
									end
								end
							end
						elseif not note._hidden then
							if note._botOffset == nil then
								note._botOffset = pickHumanOffset(note)
							end
							if note._botOffset < 100 then
								local targetTime = note.Time + note._botOffset
								if elapsed >= targetTime and (elapsed - note.Time) <= RhythmEngineConfig.MissWindow then
									local isHeldLane = type(heldNotes) == "table" and heldNotes[note.Lane] ~= nil
									if not isHeldLane then
										pcall(hub.fnPress, note.Lane)
										if not note.Duration or note.Duration <= 0 then
											local tapDur = (cfg.preset == "Perfect") and 0.015 or (0.02 + math.random() * 0.03)
											local laneCopy = note.Lane
											task.delay(tapDur, function()
												if hub.running and hub.fnRel and hub.fnPress then
													local curHeld = debug.getupvalue(hub.fnPress, 8)
													if type(curHeld) ~= "table" or curHeld[laneCopy] == nil then
														pcall(hub.fnRel, laneCopy)
													end
												end
											end)
										end
									end
								end
							end
						end
					end
				end

				if cfg.autoStarPower and not spActive and hub.fnSP and spMeter >= cfg.spThreshold then
					local isWinFn = debug.getupvalue(hub.fnSP, 3)
					if typeof(isWinFn) == "function" then
						local okW, activeWin = pcall(isWinFn, elapsed)
						if okW and activeWin then
							pcall(hub.fnSP, true)
						end
					end
				end
			end
		else
			hub.live.inst = tostring(lp:GetAttribute("EquippedInstrumentType") or "None")
			hub.live.stars = lp:GetAttribute("TotalStars") or 0
			hub.live.playing = false
		end
		RunService.Heartbeat:Wait()
	end
end)

local guiParent = pcall(gethui) and gethui() or cloneref(game:GetService("CoreGui"))
local sg = Instance.new("ScreenGui")
sg.Name = "RhythmV3BotGui"
sg.ResetOnSpawn = false
sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
sg.DisplayOrder = 999
sg.Parent = guiParent
hub.gui = sg

local palette = {
	bg = Color3.fromRGB(13, 16, 23),
	panel = Color3.fromRGB(20, 25, 35),
	card = Color3.fromRGB(28, 35, 48),
	accent = Color3.fromRGB(0, 210, 255),
	good = Color3.fromRGB(45, 200, 120),
	warn = Color3.fromRGB(230, 80, 90),
	text = Color3.fromRGB(238, 244, 250),
	muted = Color3.fromRGB(145, 160, 180),
	stroke = Color3.fromRGB(48, 60, 82),
}

local function addCorner(obj, r)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r or 8)
	c.Parent = obj
	return c
end

local function addStroke(obj, col)
	local s = Instance.new("UIStroke")
	s.Color = col or palette.stroke
	s.Thickness = 1
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = obj
	return s
end

local main = Instance.new("Frame")
main.Name = "Main"
main.Size = UDim2.fromOffset(570, 445)
main.AnchorPoint = Vector2.new(0.5, 0.5)
main.Position = UDim2.fromScale(0.5, 0.5)
main.BackgroundColor3 = palette.bg
main.Active = true
main.Parent = sg
addCorner(main, 12)
addStroke(main, palette.accent)

local mainScale = Instance.new("UIScale")
mainScale.Parent = main

local pill = Instance.new("TextButton")
pill.Name = "MinPill"
pill.Size = UDim2.fromOffset(128, 34)
pill.Position = UDim2.new(0, 14, 0, 110)
pill.BackgroundColor3 = palette.panel
pill.TextColor3 = palette.text
pill.Font = Enum.Font.GothamBold
pill.TextSize = 12
pill.Text = "Hide UI [-]"
pill.Visible = true
pill.Active = true
pill.AutoButtonColor = true
pill.Parent = sg
addCorner(pill, 10)
local pillStroke = addStroke(pill, palette.stroke)

local topBar = Instance.new("Frame")
topBar.Size = UDim2.new(1, 0, 0, 38)
topBar.BackgroundColor3 = palette.panel
topBar.BorderSizePixel = 0
topBar.Active = true
topBar.Parent = main
addCorner(topBar, 12)

local topCover = Instance.new("Frame")
topCover.Size = UDim2.new(1, 0, 0, 10)
topCover.Position = UDim2.new(0, 0, 1, -10)
topCover.BackgroundColor3 = palette.panel
topCover.BorderSizePixel = 0
topCover.Parent = topBar

local titleLbl = Instance.new("TextLabel")
titleLbl.Size = UDim2.new(1, -100, 1, 0)
titleLbl.Position = UDim2.fromOffset(14, 0)
titleLbl.BackgroundTransparency = 1
titleLbl.Font = Enum.Font.GothamBold
titleLbl.TextSize = 14
titleLbl.TextXAlignment = Enum.TextXAlignment.Left
titleLbl.TextColor3 = palette.accent
titleLbl.Text = "RHYTHM V3 BOT  |  LEGIT EDITION"
titleLbl.Parent = topBar

local minBtn = Instance.new("TextButton")
minBtn.Size = UDim2.fromOffset(34, 26)
minBtn.Position = UDim2.new(1, -72, 0.5, -13)
minBtn.BackgroundColor3 = palette.card
minBtn.TextColor3 = palette.text
minBtn.Font = Enum.Font.GothamBold
minBtn.TextSize = 15
minBtn.Text = "-"
minBtn.Parent = topBar
addCorner(minBtn, 6)

local closeBtn = Instance.new("TextButton")
closeBtn.Size = UDim2.fromOffset(30, 26)
closeBtn.Position = UDim2.new(1, -34, 0.5, -13)
closeBtn.BackgroundColor3 = palette.warn
closeBtn.TextColor3 = palette.text
closeBtn.Font = Enum.Font.GothamBold
closeBtn.TextSize = 13
closeBtn.Text = "X"
closeBtn.Parent = topBar
addCorner(closeBtn, 6)

local topStats = Instance.new("TextLabel")
topStats.Size = UDim2.new(1, -20, 0, 24)
topStats.Position = UDim2.fromOffset(10, 44)
topStats.BackgroundColor3 = palette.panel
topStats.Font = Enum.Font.GothamMedium
topStats.TextSize = 11
topStats.TextColor3 = palette.text
topStats.Text = "Inst: None | Song: Idle | Score: 0 | Stars: 0"
topStats.Parent = main
addCorner(topStats, 7)
addStroke(topStats)

local sidebar = Instance.new("Frame")
sidebar.Size = UDim2.new(0, 118, 1, -108)
sidebar.Position = UDim2.fromOffset(10, 74)
sidebar.BackgroundColor3 = palette.panel
sidebar.Parent = main
addCorner(sidebar, 9)
addStroke(sidebar)

local sideLayout = Instance.new("UIListLayout")
sideLayout.Padding = UDim.new(0, 6)
sideLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
sideLayout.Parent = sidebar

local sidePad = Instance.new("UIPadding")
sidePad.PaddingTop = UDim.new(0, 8)
sidePad.PaddingLeft = UDim.new(0, 6)
sidePad.PaddingRight = UDim.new(0, 6)
sidePad.Parent = sidebar

local contentHost = Instance.new("Frame")
contentHost.Size = UDim2.new(1, -144, 1, -108)
contentHost.Position = UDim2.fromOffset(134, 74)
contentHost.BackgroundColor3 = palette.panel
contentHost.ClipsDescendants = true
contentHost.Parent = main
addCorner(contentHost, 9)
addStroke(contentHost)

local footer = Instance.new("TextLabel")
footer.Size = UDim2.new(1, -20, 0, 22)
footer.Position = UDim2.new(0, 10, 1, -26)
footer.BackgroundColor3 = palette.panel
footer.Font = Enum.Font.Gotham
footer.TextSize = 11
footer.TextColor3 = palette.muted
footer.TextXAlignment = Enum.TextXAlignment.Left
footer.Text = string.format("  Status: Ready (%s to toggle UI)", cfg.toggleKeyName)
footer.Parent = main
addCorner(footer, 6)

local pages = {}
local tabBtns = {}

local function selectTab(name)
	for n, f in pages do
		f.Visible = (n == name)
	end
	for n, b in tabBtns do
		b.BackgroundColor3 = (n == name) and palette.accent or palette.card
		b.TextColor3 = (n == name) and palette.bg or palette.text
	end
end

local function makePage(name)
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1, 0, 0, 32)
	b.BackgroundColor3 = palette.card
	b.Font = Enum.Font.GothamBold
	b.TextSize = 12
	b.TextColor3 = palette.text
	b.Text = name
	b.Parent = sidebar
	addCorner(b, 7)
	tabBtns[name] = b

	local sf = Instance.new("ScrollingFrame")
	sf.Size = UDim2.new(1, 0, 1, 0)
	sf.BackgroundTransparency = 1
	sf.BorderSizePixel = 0
	sf.ScrollBarThickness = 4
	sf.ScrollBarImageColor3 = palette.accent
	sf.CanvasSize = UDim2.new(0, 0, 0, 0)
	sf.AutomaticCanvasSize = Enum.AutomaticSize.Y
	sf.Visible = false
	sf.Parent = contentHost

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 8)
	pad.PaddingBottom = UDim.new(0, 8)
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 10)
	pad.Parent = sf

	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0, 6)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = sf

	pages[name] = sf
	b.Activated:Connect(function()
		selectTab(name)
	end)
	return sf
end

local function addSection(page, title)
	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.new(1, 0, 0, 20)
	lbl.BackgroundTransparency = 1
	lbl.Font = Enum.Font.GothamBold
	lbl.TextSize = 11
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextColor3 = palette.accent
	lbl.Text = title
	lbl.Parent = page
	return lbl
end

local function addToggle(page, label, key, onChange)
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, 0, 0, 32)
	row.BackgroundColor3 = palette.card
	row.Parent = page
	addCorner(row, 7)

	local txt = Instance.new("TextLabel")
	txt.Size = UDim2.new(1, -66, 1, 0)
	txt.Position = UDim2.fromOffset(10, 0)
	txt.BackgroundTransparency = 1
	txt.Font = Enum.Font.GothamMedium
	txt.TextSize = 12
	txt.TextXAlignment = Enum.TextXAlignment.Left
	txt.TextColor3 = palette.text
	txt.Text = label
	txt.Parent = row

	local btn = Instance.new("TextButton")
	btn.Size = UDim2.fromOffset(48, 22)
	btn.Position = UDim2.new(1, -56, 0.5, -11)
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 11
	btn.TextColor3 = palette.text
	btn.Parent = row
	addCorner(btn, 6)

	local function refresh()
		local val = cfg[key] == true
		btn.BackgroundColor3 = val and palette.good or palette.panel
		btn.Text = val and "ON" or "OFF"
	end
	refresh()
	hub.refreshers[key] = refresh

	btn.Activated:Connect(function()
		cfg[key] = not cfg[key]
		refresh()
		saveConfig(true)
		if onChange then
			runIsolated(function()
				onChange(cfg[key])
			end)
		end
	end)
	return row, refresh
end

local function addButton(page, label, fn, color)
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1, 0, 0, 30)
	btn.BackgroundColor3 = color or palette.card
	btn.Font = Enum.Font.GothamSemibold
	btn.TextSize = 12
	btn.TextColor3 = (color == palette.accent) and palette.bg or palette.text
	btn.Text = label
	btn.Parent = page
	addCorner(btn, 7)
	addStroke(btn)
	btn.Activated:Connect(function()
		runIsolated(fn)
	end)
	return btn
end

local function addStepper(page, label, key, step, minVal, maxVal, fmtFn, onStep)
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, 0, 0, 32)
	row.BackgroundColor3 = palette.card
	row.Parent = page
	addCorner(row, 7)

	local txt = Instance.new("TextLabel")
	txt.Size = UDim2.new(1, -130, 1, 0)
	txt.Position = UDim2.fromOffset(10, 0)
	txt.BackgroundTransparency = 1
	txt.Font = Enum.Font.GothamMedium
	txt.TextSize = 12
	txt.TextXAlignment = Enum.TextXAlignment.Left
	txt.TextColor3 = palette.text
	txt.Text = label
	txt.Parent = row

	local minus = Instance.new("TextButton")
	minus.Size = UDim2.fromOffset(26, 22)
	minus.Position = UDim2.new(1, -120, 0.5, -11)
	minus.BackgroundColor3 = palette.panel
	minus.Font = Enum.Font.GothamBold
	minus.TextSize = 13
	minus.TextColor3 = palette.text
	minus.Text = "-"
	minus.Parent = row
	addCorner(minus, 6)

	local valLbl = Instance.new("TextLabel")
	valLbl.Size = UDim2.fromOffset(54, 22)
	valLbl.Position = UDim2.new(1, -90, 0.5, -11)
	valLbl.BackgroundTransparency = 1
	valLbl.Font = Enum.Font.GothamBold
	valLbl.TextSize = 12
	valLbl.TextColor3 = palette.accent
	valLbl.Parent = row

	local plus = Instance.new("TextButton")
	plus.Size = UDim2.fromOffset(26, 22)
	plus.Position = UDim2.new(1, -34, 0.5, -11)
	plus.BackgroundColor3 = palette.panel
	plus.Font = Enum.Font.GothamBold
	plus.TextSize = 13
	plus.TextColor3 = palette.text
	plus.Text = "+"
	plus.Parent = row
	addCorner(plus, 6)

	local function refresh()
		local v = cfg[key]
		valLbl.Text = fmtFn and fmtFn(v) or tostring(v)
	end
	refresh()
	hub.refreshers[key] = refresh

	minus.Activated:Connect(function()
		cfg[key] = math.max(minVal, math.floor((cfg[key] - step) * 100 + 0.5) / 100)
		refresh()
		saveConfig(true)
		if onStep then
			runIsolated(function()
				onStep(cfg[key])
			end)
		end
	end)
	plus.Activated:Connect(function()
		cfg[key] = math.min(maxVal, math.floor((cfg[key] + step) * 100 + 0.5) / 100)
		refresh()
		saveConfig(true)
		if onStep then
			runIsolated(function()
				onStep(cfg[key])
			end)
		end
	end)
	return row
end

local function addCycler(page, label, opts, key, getDisplay, onCycle)
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, 0, 0, 32)
	row.BackgroundColor3 = palette.card
	row.Parent = page
	addCorner(row, 7)

	local txt = Instance.new("TextLabel")
	txt.Size = UDim2.new(0.48, 0, 1, 0)
	txt.Position = UDim2.fromOffset(10, 0)
	txt.BackgroundTransparency = 1
	txt.Font = Enum.Font.GothamMedium
	txt.TextSize = 12
	txt.TextXAlignment = Enum.TextXAlignment.Left
	txt.TextColor3 = palette.text
	txt.Text = label
	txt.Parent = row

	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(0.48, -14, 0, 22)
	btn.Position = UDim2.new(0.52, 4, 0.5, -11)
	btn.BackgroundColor3 = palette.panel
	btn.Font = Enum.Font.GothamSemibold
	btn.TextSize = 11
	btn.TextColor3 = palette.accent
	btn.Parent = row
	addCorner(btn, 6)

	local function refresh()
		local cur = cfg[key]
		btn.Text = getDisplay and getDisplay(cur) or tostring(cur)
	end
	refresh()
	hub.refreshers[key] = refresh

	btn.Activated:Connect(function()
		local list = type(opts) == "function" and opts() or opts
		if #list == 0 then
			return
		end
		local idx = table.find(list, cfg[key]) or 0
		cfg[key] = list[idx % #list + 1]
		refresh()
		saveConfig(true)
		if onCycle then
			runIsolated(function()
				onCycle(cfg[key])
			end)
		end
	end)
	return row
end

local function addKeybind(page, label, key)
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, 0, 0, 32)
	row.BackgroundColor3 = palette.card
	row.Parent = page
	addCorner(row, 7)

	local txt = Instance.new("TextLabel")
	txt.Size = UDim2.new(0.52, 0, 1, 0)
	txt.Position = UDim2.fromOffset(10, 0)
	txt.BackgroundTransparency = 1
	txt.Font = Enum.Font.GothamMedium
	txt.TextSize = 12
	txt.TextXAlignment = Enum.TextXAlignment.Left
	txt.TextColor3 = palette.text
	txt.Text = label
	txt.Parent = row

	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(0.44, -14, 0, 22)
	btn.Position = UDim2.new(0.56, 4, 0.5, -11)
	btn.BackgroundColor3 = palette.panel
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 11
	btn.TextColor3 = palette.accent
	btn.Parent = row
	addCorner(btn, 6)

	local function refresh()
		if hub.listeningKey == key then
			btn.Text = "Press Key... (Esc)"
			btn.BackgroundColor3 = palette.accent
			btn.TextColor3 = palette.bg
		else
			btn.Text = tostring(cfg[key] or "LeftControl")
			btn.BackgroundColor3 = palette.panel
			btn.TextColor3 = palette.accent
		end
	end
	refresh()
	hub.refreshers[key] = refresh

	btn.Activated:Connect(function()
		if hub.listeningKey == key then
			hub.listeningKey = false
			refresh()
			return
		end
		local prev = hub.listeningKey
		hub.listeningKey = key
		if prev and hub.refreshers[prev] then
			hub.refreshers[prev]()
		end
		refresh()
		hub.statusText = "Press any key for " .. label .. " (Esc to cancel)"
	end)
	return row, refresh
end

local controlPage = makePage("Control")
local hudPage = makePage("Live HUD")
local songsPage = makePage("Songs")
local pianoPage = makePage("FreePlay")
local cosmeticsPage = makePage("Cosmetics")

addSection(controlPage, "RHYTHM BOT ENGINE (LEGIT NON-FLAGGED)")
addToggle(controlPage, "Enable Rhythm Auto-Play", "autoPlay", function(v)
	hub.statusText = v and "Auto-Play ENABLED" or "Auto-Play DISABLED"
end)
addToggle(controlPage, "Auto-AFK Star Farm Loop", "autoFarmStars", function(v)
	if v and not cfg.autoPlay then
		cfg.autoPlay = true
		saveConfig(true)
	end
	hub.lastFarmActionAt = 0
	hub.statusText = v and "Auto-AFK Star Farm ON" or "Auto-AFK Star Farm OFF"
end)
addCycler(controlPage, "Timing / Accuracy Preset", { "Perfect", "Legit Pro", "Casual", "Custom" }, "preset")
addStepper(controlPage, "Perfect Jitter Window (ms)", "jitterMs", 5, 0, 45, function(v)
	return v .. " ms"
end)
addToggle(controlPage, "Auto Hold Sustain Notes", "holdNotes")
addToggle(controlPage, "Auto Activate Star Power", "autoStarPower")
addCycler(controlPage, "Star Power Trigger Level", { 33, 60, 90, 100 }, "spThreshold", function(v)
	return v .. "% Meter"
end)

addSection(controlPage, "CUSTOM ACCURACY WEIGHTS (PRESET: CUSTOM)")
addStepper(controlPage, "Perfect %", "perfectPct", 5, 0, 100, function(v) return v .. "%" end)
addStepper(controlPage, "Great %", "greatPct", 5, 0, 100, function(v) return v .. "%" end)
addStepper(controlPage, "Good %", "goodPct", 5, 0, 100, function(v) return v .. "%" end)
addStepper(controlPage, "Miss %", "missPct", 1, 0, 50, function(v) return v .. "%" end)

addSection(controlPage, "UI KEYBIND, CONFIG & TELEPORT")
addKeybind(controlPage, "UI Minimize Toggle Key", "toggleKeyName")
addToggle(controlPage, "Auto-Reload Hub on Teleport", "autoReloadOnTp")
addButton(controlPage, "Save Config JSON Now", function()
	local ok = saveConfig(true)
	hub.statusText = ok and ("Saved " .. CONFIG_FILE) or "Save failed"
end, palette.good)

addSection(controlPage, "MODE, ANTI-AFK & STANDS")
addCycler(controlPage, "Key Mode (Lanes)", { 2, 3, 4, 5 }, "selectedKeyMode", function(v)
	return v .. "-Key"
end, function(v)
	local r = Remotes:FindFirstChild("SetKeyMode")
	if r then
		r:FireServer(v)
		hub.statusText = "Requested KeyMode: " .. v
	end
end)
addToggle(controlPage, "Anti-AFK & Anti-Unequip (2m Bypass)", "antiAfk")
addToggle(controlPage, "Disable Screen Shake", "noShake", function(v)
	callSetting(SettingsState.SetShakeEnabled, not v)
end)

addSection(controlPage, "TP TO NEAREST INSTRUMENT STAND")
for _, iType in { "GuitarRhythm", "GuitarLead", "Bass", "Drum", "Keyboard", "Piano" } do
	addButton(controlPage, "TP & Join -> " .. iType, function()
		tpToNearestStand(iType)
	end)
end

addSection(hudPage, "REAL-TIME RHYTHM TELEMETRY")
local hudLines = {}
local hudLabelsDef = {
	{ k = "song", name = "Current Song" },
	{ k = "inst", name = "Instrument" },
	{ k = "state", name = "Engine State" },
	{ k = "score", name = "Score" },
	{ k = "combo", name = "Current Combo" },
	{ k = "acc", name = "Accuracy" },
	{ k = "hits", name = "Hits / Misses" },
	{ k = "sp", name = "Star Power" },
	{ k = "stars", name = "Total Stars" },
}
for _, item in hudLabelsDef do
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, 0, 0, 28)
	row.BackgroundColor3 = palette.card
	row.Parent = hudPage
	addCorner(row, 6)

	local l = Instance.new("TextLabel")
	l.Size = UDim2.new(0.45, 0, 1, 0)
	l.Position = UDim2.fromOffset(10, 0)
	l.BackgroundTransparency = 1
	l.Font = Enum.Font.GothamMedium
	l.TextSize = 11
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextColor3 = palette.muted
	l.Text = item.name
	l.Parent = row

	local v = Instance.new("TextLabel")
	v.Size = UDim2.new(0.52, -10, 1, 0)
	v.Position = UDim2.new(0.48, 0, 0, 0)
	v.BackgroundTransparency = 1
	v.Font = Enum.Font.GothamBold
	v.TextSize = 11
	v.TextXAlignment = Enum.TextXAlignment.Right
	v.TextColor3 = palette.accent
	v.Text = "-"
	v.Parent = row
	hudLines[item.k] = v
end

addSection(songsPage, "SONG BROWSER, FILTER & RANDOM")
local searchBox = Instance.new("TextBox")
searchBox.Size = UDim2.new(1, 0, 0, 30)
searchBox.BackgroundColor3 = palette.card
searchBox.PlaceholderText = "Search songs / artists..."
searchBox.PlaceholderColor3 = palette.muted
searchBox.TextColor3 = palette.text
searchBox.Font = Enum.Font.Gotham
searchBox.TextSize = 12
searchBox.Text = ""
searchBox.ClearTextOnFocus = false
searchBox.Parent = songsPage
addCorner(searchBox, 7)
addStroke(searchBox)

local FILTER_LABELS = {
	MissingStars = "Missing Stars (< 5)",
	HasTrack = "Has Track (Inst)",
	Unplayed = "Unplayed (0 Stars)",
	All = "All Songs",
}

local songCountLbl = Instance.new("TextLabel")
songCountLbl.Size = UDim2.new(1, 0, 0, 20)
songCountLbl.BackgroundTransparency = 1
songCountLbl.Font = Enum.Font.GothamSemibold
songCountLbl.TextSize = 11
songCountLbl.TextXAlignment = Enum.TextXAlignment.Left
songCountLbl.TextColor3 = palette.muted
songCountLbl.Text = "Songs: loading..."

local function decodeJsonAttr(attrName)
	local raw = lp:GetAttribute(attrName)
	if type(raw) ~= "string" or #raw == 0 then
		return {}
	end
	local ok, t = pcall(function()
		return HS:JSONDecode(raw)
	end)
	return (ok and type(t) == "table") and t or {}
end

local chartAvailCache = nil
local function getChartAvail()
	if chartAvailCache then
		return chartAvailCache
	end
	local sv = RS:FindFirstChild("ChartAvailability")
	if sv and sv:IsA("StringValue") and #sv.Value > 0 then
		local ok, t = pcall(function()
			return HS:JSONDecode(sv.Value)
		end)
		if ok and type(t) == "table" then
			chartAvailCache = t
			return t
		end
	end
	return {}
end

local allSongsSorted = {}
for rawKey, info in SongConfig.Songs do
	if type(info) == "table" then
		table.insert(allSongsSorted, {
			id = rawKey,
			songId = info.Id or rawKey,
			title = info.DisplayName or rawKey,
			artist = info.Artist or "",
			bpm = info.BPM or 0,
			dur = info.Duration or 0,
			stems = info.Stems,
		})
	end
end
table.sort(allSongsSorted, function(a, b)
	return a.title < b.title
end)

local function getEquippedInst()
	local inst = lp:GetAttribute("EquippedInstrumentType")
	if type(inst) == "string" and #inst > 0 and inst ~= "None" then
		return inst
	end
	return nil
end

local function songHasInstTrack(s, inst)
	local avail = getChartAvail()
	local entry = avail[s.songId]
	if entry == nil then
		entry = avail[s.id]
	end
	if entry == false then
		return false
	end
	if not inst then
		return true
	end
	if type(entry) == "table" then
		if type(entry[inst]) == "boolean" then
			return entry[inst]
		end
		if type(entry.Instruments) == "table" and type(entry.Instruments[inst]) == "boolean" then
			return entry.Instruments[inst]
		end
	end
	return type(s.stems) == "table" and s.stems[inst] ~= nil
end

local function getSongStarCount(s, inst, bestInst, bestGlobal)
	if inst then
		local byInst = bestInst[s.songId] or bestInst[s.id]
		if type(byInst) == "table" and byInst[inst] ~= nil then
			return tonumber(byInst[inst]) or 0
		end
		return 0
	end
	return tonumber(bestGlobal[s.songId] or bestGlobal[s.id]) or 0
end

local function getFilteredSongs(searchText, filterMode)
	local q = (searchText or ""):lower()
	local inst = getEquippedInst()
	local bestInst = decodeJsonAttr("SongBestInstrumentStars")
	local bestGlobal = decodeJsonAttr("SongBestStars")
	local mode = filterMode or cfg.songFilter or "MissingStars"
	local out = {}
	for _, s in allSongsSorted do
		local matchText = (q == "") or s.title:lower():find(q, 1, true) or s.artist:lower():find(q, 1, true)
		if matchText then
			local hasTrack = songHasInstTrack(s, inst)
			local stars = getSongStarCount(s, inst, bestInst, bestGlobal)
			local passFilter = true
			if mode == "MissingStars" then
				passFilter = hasTrack and stars < 5
			elseif mode == "HasTrack" then
				passFilter = hasTrack
			elseif mode == "Unplayed" then
				passFilter = hasTrack and stars == 0
			end
			if passFilter then
				table.insert(out, {
					song = s,
					stars = stars,
					hasTrack = hasTrack,
				})
			end
		end
	end
	return out, inst
end
hub.getFilteredSongs = getFilteredSongs

local function pickNextFarmSong()
	local inst = getEquippedInst()
	local bestInst = decodeJsonAttr("SongBestInstrumentStars")
	local bestGlobal = decodeJsonAttr("SongBestStars")
	local candidates = {}
	for _, s in allSongsSorted do
		if songHasInstTrack(s, inst) then
			local stars = getSongStarCount(s, inst, bestInst, bestGlobal)
			if stars < 5 then
				table.insert(candidates, {
					id = s.id,
					songId = s.songId,
					title = s.title,
					curStars = stars,
				})
			end
		end
	end
	if #candidates == 0 then
		return nil, inst
	end
	table.sort(candidates, function(a, b)
		if a.curStars ~= b.curStars then
			return a.curStars < b.curStars
		end
		return a.title < b.title
	end)
	for _, c in candidates do
		if c.id ~= hub.lastFarmSongId or #candidates == 1 then
			return c, inst
		end
	end
	return candidates[1], inst
end
hub.pickNextFarmSong = pickNextFarmSong

local function selectAndPlaySong(rawKey)
	locateFarmClosures()
	local isSolo = true
	if hub.fnRefreshReady then
		local okU, u109 = pcall(debug.getupvalue, hub.fnRefreshReady, 1)
		if okU and u109 ~= nil then
			isSolo = false
		end
	end
	if hub.fnAttemptSelect then
		local ok = pcall(hub.fnAttemptSelect, rawKey, isSolo)
		if ok then
			hub.statusText = "Selected: " .. tostring(rawKey)
			return true
		end
	end
	local r = Remotes:FindFirstChild("SelectSong")
	if r then
		r:FireServer(rawKey, isSolo)
		hub.statusText = "Selected: " .. tostring(rawKey)
		return true
	end
	return false
end

local songsListFrame = Instance.new("Frame")
local function buildSongRows(filterText)
	for _, ch in songsListFrame:GetChildren() do
		if ch:IsA("GuiObject") then
			ch:Destroy()
		end
	end
	local items, inst = getFilteredSongs(filterText ~= nil and filterText or searchBox.Text, cfg.songFilter)
	songCountLbl.Text = string.format("Showing %d / %d songs | Inst: %s", #items, #allSongsSorted, inst or "Any")
	for _, item in items do
		local s = item.song
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, 0, 0, 34)
		row.BackgroundColor3 = palette.card
		row.Parent = songsListFrame
		addCorner(row, 6)

		local lbl = Instance.new("TextLabel")
		lbl.Size = UDim2.new(1, -76, 1, 0)
		lbl.Position = UDim2.fromOffset(8, 0)
		lbl.BackgroundTransparency = 1
		lbl.Font = Enum.Font.Gotham
		lbl.TextSize = 11
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.TextTruncate = Enum.TextTruncate.AtEnd
		lbl.TextColor3 = item.hasTrack and (item.stars >= 5 and palette.good or palette.text) or palette.muted
		local art = s.artist ~= "" and (" - " .. s.artist) or ""
		local tag = item.hasTrack and "" or " [NO TRACK]"
		lbl.Text = string.format("[%d*] %s%s (%d BPM)%s", item.stars, s.title, art, s.bpm, tag)
		lbl.Parent = row

		local playB = Instance.new("TextButton")
		playB.Size = UDim2.fromOffset(60, 22)
		playB.Position = UDim2.new(1, -66, 0.5, -11)
		playB.BackgroundColor3 = palette.accent
		playB.Font = Enum.Font.GothamBold
		playB.TextSize = 11
		playB.TextColor3 = palette.bg
		playB.Text = "Select"
		playB.Parent = row
		addCorner(playB, 5)
		local songId = s.id
		playB.Activated:Connect(function()
			runIsolated(function()
				selectAndPlaySong(songId)
			end)
		end)
	end
end

addCycler(songsPage, "Song Filter Mode", { "MissingStars", "HasTrack", "Unplayed", "All" }, "songFilter", function(v)
	return FILTER_LABELS[v] or tostring(v)
end)
for _, ch in songsPage:GetChildren() do
	if ch:IsA("Frame") and ch.BackgroundColor3 == palette.card then
		local btn = ch:FindFirstChildWhichIsA("TextButton")
		if btn then
			btn.Activated:Connect(function()
				task.defer(function()
					buildSongRows(searchBox.Text)
				end)
			end)
		end
	end
end

addButton(songsPage, "Random Filtered Song (Play)", function()
	local items = getFilteredSongs(searchBox.Text, cfg.songFilter)
	if #items == 0 then
		hub.statusText = "No matching songs for current filter"
		return
	end
	local picked = items[math.random(1, #items)]
	selectAndPlaySong(picked.song.id)
end, palette.accent)

addButton(songsPage, "Stop Current Song (StopMySong)", function()
	local r = Remotes:FindFirstChild("StopMySong")
	if r then
		r:FireServer()
		hub.statusText = "Sent StopMySong"
	end
end, palette.warn)

songCountLbl.Parent = songsPage
songsListFrame.Size = UDim2.new(1, 0, 0, 0)
songsListFrame.AutomaticSize = Enum.AutomaticSize.Y
songsListFrame.BackgroundTransparency = 1
songsListFrame.Parent = songsPage
local songsLayout = Instance.new("UIListLayout")
songsLayout.Padding = UDim.new(0, 4)
songsLayout.Parent = songsListFrame

buildSongRows("")
searchBox:GetPropertyChangedSignal("Text"):Connect(function()
	buildSongRows(searchBox.Text)
end)
trackConn(lp:GetAttributeChangedSignal("SongBestStars"):Connect(function()
	buildSongRows(searchBox.Text)
end))
trackConn(lp:GetAttributeChangedSignal("SongBestInstrumentStars"):Connect(function()
	buildSongRows(searchBox.Text)
end))
trackConn(lp:GetAttributeChangedSignal("EquippedInstrumentType"):Connect(function()
	buildSongRows(searchBox.Text)
end))

addSection(pianoPage, "FREEPLAY VIRTUAL PIANO / SHEET PLAYER")
local pianoStatusRow = Instance.new("TextLabel")
pianoStatusRow.Size = UDim2.new(1, 0, 0, 24)
pianoStatusRow.BackgroundColor3 = palette.card
pianoStatusRow.Font = Enum.Font.GothamBold
pianoStatusRow.TextSize = 11
pianoStatusRow.TextColor3 = palette.good
pianoStatusRow.Text = "Status: READY | 0 / 0"
pianoStatusRow.Parent = pianoPage
addCorner(pianoStatusRow, 6)

local sheetBox = Instance.new("TextBox")
sheetBox.Size = UDim2.new(1, 0, 0, 95)
sheetBox.BackgroundColor3 = palette.card
sheetBox.PlaceholderText = "Paste Virtual Piano sheet here (e.g. [tuo] s a p | {bpm:120})..."
sheetBox.PlaceholderColor3 = palette.muted
sheetBox.TextColor3 = palette.text
sheetBox.Font = Enum.Font.Code
sheetBox.TextSize = 11
sheetBox.TextXAlignment = Enum.TextXAlignment.Left
sheetBox.TextYAlignment = Enum.TextYAlignment.Top
sheetBox.MultiLine = true
sheetBox.TextWrapped = true
sheetBox.ClearTextOnFocus = false
sheetBox.Text = "[ut] o [yp] a [ts] | [ut] o [yp] a [ts]"
sheetBox.Parent = pianoPage
addCorner(sheetBox, 7)
addStroke(sheetBox)

addStepper(pianoPage, "Sheet Playback BPM", "pianoBpm", 5, 30, 320, function(v) return v .. " BPM" end)
addToggle(pianoPage, "Auto Sustain Pedal (Piano/Keyboard)", "freePlayPedal", function(v)
	pcall(FreePlayController.SetPedalLock, v)
end)
addButton(pianoPage, "Play Pasted Piano Sheet (FreePlay)", function()
	playPianoSheet(sheetBox.Text, cfg.pianoBpm)
end, palette.accent)
addButton(pianoPage, "Pause / Resume Playback", function()
	if hub.pianoPlaying then
		hub.pianoPaused = not hub.pianoPaused
		hub.pianoStatus = hub.pianoPaused and "PAUSED" or "PLAYING"
	end
end)
addButton(pianoPage, "Stop FreePlay Playback", stopFreePlayPlayback, palette.warn)

addSection(pianoPage, "BUILT-IN CHART PIANO MIDI JUKEBOX")
addStepper(pianoPage, "MIDI Speed Multiplier", "midiSpeed", 0.1, 0.4, 2.5, function(v)
	return string.format("%.1fx", v)
end)
addButton(pianoPage, "Switch Engine -> FreePlay Piano Mode", ensureFreePlayPianoReady)

local midiListFrame = Instance.new("Frame")
midiListFrame.Size = UDim2.new(1, 0, 0, 0)
midiListFrame.AutomaticSize = Enum.AutomaticSize.Y
midiListFrame.BackgroundTransparency = 1
midiListFrame.Parent = pianoPage
local midiLayout = Instance.new("UIListLayout")
midiLayout.Padding = UDim.new(0, 4)
midiLayout.Parent = midiListFrame

local builtMidiUi = false
local function buildMidiButtonsIfReady()
	if builtMidiUi or not hub.midiScanDone then
		return
	end
	builtMidiUi = true
	for _, m in hub.midiSongs do
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, 0, 0, 28)
		row.BackgroundColor3 = palette.card
		row.Parent = midiListFrame
		addCorner(row, 6)

		local lbl = Instance.new("TextLabel")
		lbl.Size = UDim2.new(1, -70, 1, 0)
		lbl.Position = UDim2.fromOffset(8, 0)
		lbl.BackgroundTransparency = 1
		lbl.Font = Enum.Font.Gotham
		lbl.TextSize = 11
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.TextColor3 = palette.text
		lbl.Text = string.format("%s (%d MIDI notes)", m.id, m.count)
		lbl.Parent = row

		local b = Instance.new("TextButton")
		b.Size = UDim2.fromOffset(56, 20)
		b.Position = UDim2.new(1, -62, 0.5, -10)
		b.BackgroundColor3 = palette.good
		b.Font = Enum.Font.GothamBold
		b.TextSize = 10
		b.TextColor3 = palette.bg
		b.Text = "Play"
		b.Parent = row
		addCorner(b, 5)
		local sid = m.id
		b.Activated:Connect(function()
			runIsolated(function()
				playBuiltInMidiSong(sid)
			end)
		end)
	end
end

addSection(cosmeticsPage, "HIGHWAY SKINS (CLIENT LIVE)")
local hwIds = {}
for _, h in ipairs(HighwaySkins.List or {}) do
	table.insert(hwIds, h.Id)
end
if not cfg.highwaySkin or not table.find(hwIds, cfg.highwaySkin) then
	cfg.highwaySkin = hwIds[1] or "Random"
end
addCycler(cosmeticsPage, "Highway Theme", hwIds, "highwaySkin", function(id)
	return tostring(id)
end, function(id)
	callSetting(SettingsState.SetHighwaySkin, id)
	hub.statusText = "Highway Skin -> " .. tostring(id)
end)

cfg.noteSpeedVal = tonumber(cfg.noteSpeedVal) or 1.0
addStepper(cosmeticsPage, "Note Speed Multiplier", "noteSpeedVal", 0.1, 0.5, 2.5, function(v)
	return string.format("%.1fx", v)
end, function(v)
	callSetting(SettingsState.SetNoteSpeedMultiplier, v)
end)

addSection(cosmeticsPage, "VISUAL / SFX QUICK SETTINGS")
addButton(cosmeticsPage, "Reduce Motion & Lag Off", function()
	callSetting(SettingsState.SetReduceMotionEnabled, false)
	callSetting(SettingsState.SetHitEffectEnabled, true)
	callSetting(SettingsState.SetHitSparkleEnabled, true)
	hub.statusText = "Enabled Full Effects"
end)
addButton(cosmeticsPage, "Performance / Max FPS Mode", function()
	callSetting(SettingsState.SetReduceMotionEnabled, true)
	callSetting(SettingsState.SetShakeEnabled, false)
	callSetting(SettingsState.SetHitSparkleEnabled, false)
	if setfpscap then
		setfpscap(240)
	end
	hub.statusText = "Enabled Performance Mode"
end)

addSection(cosmeticsPage, "INSTRUMENT SKINS (EQUIP REMOTE)")
for skinId, sDef in SkinConfig.Skins or {} do
	local idCopy = skinId
	local dispName = sDef.Name or skinId
	local cat = sDef.Category or "?"
	addButton(cosmeticsPage, string.format("Equip %s (%s)", dispName, cat), function()
		local r = Remotes:FindFirstChild("SetEquippedSkin")
		if r then
			r:FireServer(idCopy, true)
			hub.statusText = "Requested skin: " .. dispName
		end
	end)
end

addSection(cosmeticsPage, "HUB")
addButton(cosmeticsPage, "Unload Hub Cleanly", function()
	hub.Cleanup()
end, palette.warn)

selectTab("Control")

runIsolated(function()
	if cfg.noShake then
		callSetting(SettingsState.SetShakeEnabled, false)
	end
	if cfg.highwaySkin and SettingsState.GetHighwaySkin and SettingsState.GetHighwaySkin() ~= cfg.highwaySkin then
		callSetting(SettingsState.SetHighwaySkin, cfg.highwaySkin)
	end
	if cfg.noteSpeedVal and SettingsState.GetNoteSpeedMultiplier and SettingsState.GetNoteSpeedMultiplier() ~= cfg.noteSpeedVal then
		callSetting(SettingsState.SetNoteSpeedMultiplier, cfg.noteSpeedVal)
	end
	if cfg.freePlayPedal and FreePlayController.SetPedalLock then
		pcall(FreePlayController.SetPedalLock, cfg.freePlayPedal)
	end
end)

local function setUiVisible(visible)
	main.Visible = visible
	pill.Visible = true
	if visible then
		pill.Text = "Hide UI [-]"
		pill.TextColor3 = palette.text
		pillStroke.Color = palette.stroke
	else
		pill.Text = "Open UI [+]"
		pill.TextColor3 = palette.accent
		pillStroke.Color = palette.accent
	end
end
hub.setUiVisible = setUiVisible

local function updateMainScale()
	local abs = sg.AbsoluteSize
	if abs.X > 0 and abs.Y > 0 then
		mainScale.Scale = math.clamp(math.min(1, (abs.X - 24) / 570, (abs.Y - 24) / 445), 0.55, 1)
	end
end
updateMainScale()
trackConn(sg:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateMainScale))

local function bindDragToggle(handle, target, onClick)
	local dragging = false
	local moved = false
	local dragInput = nil
	local dragType = nil
	local startPos = nil
	local targetStart = nil

	trackConn(handle.InputBegan:Connect(function(inp)
		if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			moved = false
			dragInput = inp
			dragType = inp.UserInputType
			startPos = inp.Position
			targetStart = target.Position
		end
	end))

	trackConn(UIS.InputChanged:Connect(function(inp)
		if not dragging then
			return
		end
		local isSame = (inp == dragInput) or (dragType == Enum.UserInputType.MouseButton1 and inp.UserInputType == Enum.UserInputType.MouseMovement)
		if not isSame then
			return
		end
		local delta = inp.Position - startPos
		if delta.Magnitude >= 8 then
			moved = true
		end
		target.Position = UDim2.new(targetStart.X.Scale, targetStart.X.Offset + delta.X, targetStart.Y.Scale, targetStart.Y.Offset + delta.Y)
	end))

	trackConn(UIS.InputEnded:Connect(function(inp)
		if not dragging then
			return
		end
		local isEnd = (inp == dragInput) or (dragType == Enum.UserInputType.MouseButton1 and inp.UserInputType == Enum.UserInputType.MouseButton1)
		if not isEnd then
			return
		end
		local wasClick = not moved
		dragging = false
		dragInput = nil
		if wasClick and onClick then
			onClick()
		end
	end))
end

bindDragToggle(topBar, main, nil)
bindDragToggle(pill, pill, function()
	setUiVisible(not main.Visible)
end)

minBtn.Activated:Connect(function()
	setUiVisible(false)
end)
closeBtn.Activated:Connect(function()
	hub.Cleanup()
end)

local evResults = Remotes:FindFirstChild("ShowSongResults")
if evResults then
	trackConn(evResults.OnClientEvent:Connect(function()
		hub.resultsOpenAt = os.clock()
		hub.needResultsClose = true
	end))
end
local evFinished = Remotes:FindFirstChild("SongTrulyFinished")
if evFinished then
	trackConn(evFinished.OnClientEvent:Connect(function()
		hub.lastFinishAt = os.clock()
	end))
end
local evStatus = Remotes:FindFirstChild("SongSessionStatusUpdate")
if evStatus then
	trackConn(evStatus.OnClientEvent:Connect(function(isPlaying)
		if isPlaying == true then
			hub.needResultsClose = false
			hub.lastFarmActionAt = os.clock()
		end
	end))
end

trackConn(lp.OnTeleport:Connect(function(state)
	if state == Enum.TeleportState.Started and cfg.autoReloadOnTp then
		saveConfig(true)
		local qot = queue_on_teleport or (syn and syn.queue_on_teleport)
		if type(qot) == "function" then
			pcall(qot, string.format('repeat task.wait(0.25) until game:IsLoaded() and cloneref(game:GetService("Players")).LocalPlayer task.wait(1.5) if loadfile and isfile and isfile(%q) then loadfile(%q)() elseif loadstring and readfile and isfile and isfile(%q) then loadstring(readfile(%q))() end', SCRIPT_FILE, SCRIPT_FILE, SCRIPT_FILE, SCRIPT_FILE))
		end
	end
end))

trackConn(UIS.InputBegan:Connect(function(inp, gpe)
	if inp.UserInputType ~= Enum.UserInputType.Keyboard or inp.KeyCode == Enum.KeyCode.Unknown then
		return
	end
	if UIS:GetFocusedTextBox() then
		return
	end
	if hub.listeningKey then
		local targetKey = hub.listeningKey
		hub.listeningKey = false
		if inp.KeyCode ~= Enum.KeyCode.Escape then
			cfg[targetKey] = inp.KeyCode.Name
			saveConfig(true)
			hub.statusText = "UI Key -> " .. cfg[targetKey]
		else
			hub.statusText = "Keybind cancelled"
		end
		if hub.refreshers[targetKey] then
			hub.refreshers[targetKey]()
		end
		return
	end
	if gpe then
		return
	end
	if inp.KeyCode == getToggleKeyCode() then
		setUiVisible(not main.Visible)
	end
end))

trackThread(function()
	while hub.running do
		task.wait(0.4)
		if not cfg.autoFarmStars then
			continue
		end
		if not cfg.autoPlay then
			cfg.autoPlay = true
		end
		locateEngineClosures()
		locateFarmClosures()
		local inPreRoll = false
		if hub.fnPress then
			local okP, pr = pcall(debug.getupvalue, hub.fnPress, 5)
			if okP and pr ~= nil then
				inPreRoll = true
			end
		end
		if hub.live.playing or inPreRoll then
			hub.lastFarmActionAt = os.clock()
			continue
		end
		local now = os.clock()
		if hub.needResultsClose and now - hub.resultsOpenAt >= 1.2 then
			if hub.fnCloseResults then
				pcall(hub.fnCloseResults)
			end
			hub.needResultsClose = false
			hub.lastFarmActionAt = now
			hub.statusText = "StarFarm: Closed results"
			continue
		end
		if now - hub.lastFarmActionAt < 3.0 then
			continue
		end
		local inPartyReady = false
		if hub.fnRefreshReady then
			local ok1, u109 = pcall(debug.getupvalue, hub.fnRefreshReady, 1)
			local ok2, u108 = pcall(debug.getupvalue, hub.fnRefreshReady, 2)
			if ok1 and ok2 and u109 ~= nil and type(u108) == "table" then
				local st = u108[u109]
				if st == "joined" then
					local rReady = Remotes:FindFirstChild("SetReadyForInstrument")
					if rReady then
						rReady:FireServer(u109)
						hub.lastFarmActionAt = now
						hub.statusText = "StarFarm: Sent SetReadyForInstrument"
						continue
					end
				elseif st == "ready" then
					inPartyReady = true
				end
			end
		end
		if inPartyReady and now - hub.lastFarmActionAt < 8.0 then
			continue
		end
		local inst = getEquippedInst()
		if not inst then
			hub.statusText = "StarFarm: Equip an instrument / join stand"
			hub.lastFarmActionAt = now
			continue
		end
		local nextSong = pickNextFarmSong()
		if not nextSong then
			hub.statusText = "StarFarm: All 5* complete (" .. inst .. ")"
			cfg.autoFarmStars = false
			saveConfig(true)
			continue
		end
		hub.lastFarmSongId = nextSong.id
		hub.lastFarmActionAt = now
		selectAndPlaySong(nextSong.id)
		hub.statusText = string.format("StarFarm: %s (%d*)", nextSong.title, nextSong.curStars)
	end
end)

trackThread(function()
	local lastAP = cfg.autoPlay
	local lastAF = cfg.autoFarmStars
	while hub.running do
		local lv = hub.live
		topStats.Text = string.format("Inst: %s | %s | Score: %d | Combo: %d | Stars: %d", lv.inst, lv.song, math.floor(lv.score), math.floor(lv.combo), math.floor(lv.stars))
		hudLines.song.Text = lv.song
		hudLines.inst.Text = lv.inst
		hudLines.state.Text = lv.playing and string.format("ACTIVE (%.1fs / %d notes)", lv.elapsed, lv.noteTotal) or "IDLE"
		hudLines.score.Text = tostring(math.floor(lv.score))
		hudLines.combo.Text = tostring(math.floor(lv.combo))
		hudLines.acc.Text = string.format("%.1f%%", lv.acc)
		hudLines.hits.Text = string.format("%d / %d", lv.hits, lv.misses)
		hudLines.sp.Text = lv.spActive and "ACTIVE!" or string.format("%.0f%%", lv.spMeter)
		hudLines.stars.Text = tostring(math.floor(lv.stars))
		pianoStatusRow.Text = string.format("%s | %s", hub.pianoStatus, hub.pianoProgress)
		footer.Text = string.format("  Status: %s  |  [%s]", hub.statusText, cfg.toggleKeyName)
		if lastAP ~= cfg.autoPlay and hub.refreshers.autoPlay then
			lastAP = cfg.autoPlay
			pcall(hub.refreshers.autoPlay)
		end
		if lastAF ~= cfg.autoFarmStars and hub.refreshers.autoFarmStars then
			lastAF = cfg.autoFarmStars
			pcall(hub.refreshers.autoFarmStars)
		end
		buildMidiButtonsIfReady()
		task.wait(0.15)
	end
end)

pcall(function()
	StarterGui:SetCore("SendNotification", {
		Title = "Rhythm V3 Bot Ready",
		Text = cfg.toggleKeyName .. " to toggle HUD",
		Duration = 3,
	})
end)
